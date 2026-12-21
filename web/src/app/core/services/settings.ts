import { Injectable, Injector, inject, runInInjectionContext } from '@angular/core';
import { Firestore, doc, onSnapshot } from '@angular/fire/firestore';
import { BehaviorSubject, Observable, combineLatest, switchMap } from 'rxjs';
import { AuthService } from '../auth/auth';
import { ApiClient, SettingsPatchPayload } from './api-client';
import { WorkProfileService } from './work-profile';
import { DEFAULT_SETTINGS, UserSettings } from '../../shared/models';
import { normalizeBundesland } from '../../shared/utils/bundesland.util';
import { toDateKey } from '../../shared/utils/german-holidays.util';
import { normalizeVacationDays } from '../../shared/utils/vacation-days.util';
import { normalizeWorkdays } from '../../shared/utils/workdays.util';
import { profileIdForApi, profileScopedPath } from '../../shared/utils/work-profile-path.util';
import { recordGuestTargetChange } from './guest-overtime-ledger';

const LS_KEY = 'user_settings';

/**
 * Migriert das alte `workdaysPerWeek`-Feld (Anzahl) in das neue `workdays`-
 * Feld (konkrete ISO-Wochentage), damit bestehende Nutzer ihr bisheriges
 * Verhalten ("erste N Tage ab Montag") behalten. Siehe #217.
 */
function migrateWorkdays(raw: Partial<UserSettings> & { workdaysPerWeek?: number }): Partial<UserSettings> {
  if (raw.workdays == null && typeof raw.workdaysPerWeek === 'number') {
    const count = Math.min(Math.max(raw.workdaysPerWeek, 0), 7);
    return { ...raw, workdays: Array.from({ length: count }, (_, i) => i + 1) };
  }
  return raw;
}

/** Merged Rohdaten (Firestore/localStorage) mit Defaults und normalisiert den Urlaubsanspruch. */
function mergeSettings(raw: Partial<UserSettings> & { workdaysPerWeek?: number }): UserSettings {
  const merged = { ...DEFAULT_SETTINGS, ...migrateWorkdays(raw) };
  return {
    ...merged,
    // Heilt bereits gespeicherte Duplikate ([1,1,2,2,…], Fehler im Arbeitstage-Dialog), die das tägliche Soll verfälschten.
    workdays: normalizeWorkdays(merged.workdays),
    vacationDaysPerYear: normalizeVacationDays(raw.vacationDaysPerYear),
    bundesland: normalizeBundesland(raw.bundesland),
    // Dashboard-Anzeige (#526): fehlt/ungültig = Standard (Ort aus, Home-Office an)
    showWorkLocationOnDashboard: typeof raw.showWorkLocationOnDashboard === 'boolean'
      ? raw.showWorkLocationOnDashboard : DEFAULT_SETTINGS.showWorkLocationOnDashboard,
    showHomeOfficeOnDashboard: typeof raw.showHomeOfficeOnDashboard === 'boolean'
      ? raw.showHomeOfficeOnDashboard : DEFAULT_SETTINGS.showHomeOfficeOnDashboard,
  };
}

/**
 * Gast-Einstellungen aus localStorage (mit Defaults gemergt). Modulfunktion statt Methode, damit `OvertimeService` die
 * Gast-Einstellungen für den Saldo (#536) ohne Firestore-Abhängigkeit lesen kann; auch nach der Anmeldung (Datenübernahme).
 */
export function readLocalSettings(): UserSettings {
  const raw = localStorage.getItem(LS_KEY);
  if (!raw) return { ...DEFAULT_SETTINGS };
  try {
    return mergeSettings(JSON.parse(raw) as Partial<UserSettings>);
  } catch { return { ...DEFAULT_SETTINGS }; }
}

/** Body für `PATCH /settings` (#597): nur gesetzte Felder, Abwahl des Bundeslands als `""`, Bezugstag bei Soll-Feldern. */
function toPatchPayload(patch: Partial<UserSettings>): SettingsPatchPayload {
  const { bundesland, ...rest } = patch;
  const body: SettingsPatchPayload = { ...rest };
  if (bundesland !== undefined) body.bundesland = bundesland ?? '';
  // Wie TodayService (lokale Felder, nie toISOString), aber frisch: das Signal kann in gedrosselten Tabs nachhinken.
  if (patch.weeklyTargetHours !== undefined || patch.workdays !== undefined) body.effectiveDate = toDateKey(new Date());
  return body;
}

@Injectable({ providedIn: 'root' })
export class SettingsService {
  private readonly firestore   = inject(Firestore);
  private readonly auth        = inject(AuthService);
  private readonly injector    = inject(Injector);
  private readonly api         = inject(ApiClient);
  private readonly workProfile = inject(WorkProfileService);

  private readonly _local$ = new BehaviorSubject<UserSettings>(this._localGet());
  /** Ende der PATCH-Kette (#597): ein Teil-Update zur Zeit, Fehler brechen die Kette nicht. */
  private _patchTail: Promise<unknown> = Promise.resolve();

  getSettings(): Observable<UserSettings> {
    return combineLatest([this.auth.user$, this.workProfile.activeProfileId$]).pipe(
      switchMap(([user, profileId]) => {
        if (!user) return this._local$.asObservable();

        return new Observable<UserSettings>(observer => {
          let unsub: (() => void) | undefined;
          runInInjectionContext(this.injector, () => {
            const ref = doc(this.firestore, `${profileScopedPath(user.uid, 'settings', profileId)}/current`);
            unsub = onSnapshot(ref,
              snap => observer.next(mergeSettings((snap.data() ?? {}) as Partial<UserSettings>)),
              err  => observer.error(err),
            );
          });
          return () => unsub?.();
        });
      })
    );
  }

  /**
   * Einmaliger Abruf der Einstellungen eines festen Profils (#385): eingeloggt `GET /settings` mit explizitem Profil
   * (kein Lag-Fenster des Profil-Observables), ausgeloggt localStorage. Fehler werden geworfen. `getSettings()` bleibt
   * für reaktive Aufrufer unverändert.
   */
  async getSettingsOnce(profileId?: string): Promise<UserSettings> {
    if (!this.auth.uid) return this._localGet();
    const raw = await this.api.getSettings(
      profileId === undefined ? this.workProfile.activeProfileIdForApi : profileIdForApi(profileId),
    );
    return mergeSettings((raw ?? {}) as Partial<UserSettings>);
  }

  /** `opts.clearBundesland`: nur bei expliziter Abwahl, sendet `""` ans Backend (Details `ApiClient.saveSettings`). */
  async saveSettings(settings: UserSettings, opts?: { clearBundesland?: boolean }): Promise<void> {
    // Eingeloggt: Schreibvorgang über die API; getSettings bleibt onSnapshot (Hybrid).
    if (this.auth.uid) await this.api.saveSettings(settings, this.workProfile.activeProfileIdForApi, opts);
    else               this._localSave(settings);
  }

  /**
   * Teil-Update (#597): sendet nur die übergebenen Felder. Eingeloggt `PATCH /settings` (kein Lesen-Ändern-Schreiben),
   * serialisiert: ein PATCH zur Zeit in Aufrufreihenfolge, zwei Änderungen verschiedener Felder überschreiben sich nie.
   * Profil und `effectiveDate` (nur bei Wochenstunden/Arbeitstagen: heutiger lokaler Kalendertag) gelten zum Aufruf,
   * nicht zum Senden. `bundesland: null` = Abwahl (`""` ans Backend). Fehler erreichen den Aufrufer, die Kette läuft
   * weiter. Gast: lokal in den gespeicherten Stand gemergt.
   */
  updateSettings(patch: Partial<UserSettings>): Promise<void> {
    if (!this.auth.uid) {
      this._localSave({ ...this._localGet(), ...patch });
      return Promise.resolve();
    }
    const profileId = this.workProfile.activeProfileIdForApi;
    const body = toPatchPayload(patch);
    const run = this._patchTail.then(() => this.api.patchSettings(body, profileId));
    this._patchTail = run.catch(() => undefined);
    return run;
  }

  // ── localStorage ─────────────────────────────────────────────────────────

  private _localGet(): UserSettings {
    return readLocalSettings();
  }

  /**
   * Gast-Speichern. Ändern sich Wochenstunden oder Arbeitstage und ist der Gast auf den Saldo-Ledger umgestellt (#536),
   * gelten sie für den Saldo ab heute (Soll-Historie, Plan 1.5; lokaler Kalendertag wie `effectiveDate`).
   */
  private _localSave(settings: UserSettings): void {
    const before = this._localGet();
    localStorage.setItem(LS_KEY, JSON.stringify(settings));
    if (before.weeklyTargetHours !== settings.weeklyTargetHours
      || before.workdays.join(',') !== settings.workdays.join(',')) {
      recordGuestTargetChange(
        { weeklyTargetHours: settings.weeklyTargetHours, workdays: settings.workdays }, toDateKey(new Date()),
      );
    }
    this._local$.next(settings);
  }
}
