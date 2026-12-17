import { Injectable, inject } from '@angular/core';
import { HttpClient, HttpParams } from '@angular/common/http';
import { Observable, firstValueFrom, map } from 'rxjs';
import { environment } from '../../../environments/environment';
import { normalizeWorkLocations, readWorkLocations } from '../../shared/utils/work-locations.util';
import { Break, Bundesland, UserSettings, WorkEntry, WorkEntryType, WorkProfile } from '../../shared/models';
import { YearlyLeaveReport } from '../../domain/models/leave.models';
import { DailyStat, MonthlyReport, WeeklyReport } from '../../domain/models/reports.models';
import { OvertimeForecast, TrendGranularity, TrendReport } from '../../domain/models/trend.models';
import { YearlyComparison } from '../../domain/models/yearly-comparison.models';
import { HomeOfficeReport } from '../../domain/models/home-office.models';
import { InsightsReport } from '../../domain/models/insights.models';
import {
  OvertimeBalance,
  OvertimeCorrectionEntry,
  OvertimeCorrectionRequest,
  OvertimeCorrectionResult,
} from '../../domain/models/overtime-balance.models';
import { calendarDateFromUtcMidnight, parseEntryId } from '../../shared/utils/entry-day.util';
import {
  roundToMinute,
  roundToMinuteOrUndefined,
  toStoredMinutes,
} from '../../shared/utils/time-precision.util';

/** PUT-/settings-Body: wie `UserSettings`, `bundesland` zusätzlich `""` (= löschen). */
export type SettingsPayload = Omit<UserSettings, 'bundesland'> & { bundesland: Bundesland | '' | null };

/**
 * PATCH-/settings-Body (#597): nur gesetzte Felder werden gemergt, `bundesland: ""` löscht. `effectiveDate` ist der lokale
 * Bezugstag (`yyyy-MM-dd`) einer Soll-Änderung; das Backend prüft ihn, wertet ihn aber erst mit der Soll-Historie (#536) aus.
 */
export type SettingsPatchPayload = Partial<Omit<UserSettings, 'bundesland'>> & {
  bundesland?: Bundesland | '';
  effectiveDate?: string;
};

// ─── Backend-DTO-Formen (JSON, camelCase, ISO-8601-Daten, Zeiten in ms) ──────

interface WorkEntryDto {
  id: string;
  date: string;
  workStart: string | null;
  workEnd: string | null;
  type: string;
  isManuallyEntered: boolean;
  manualOvertimeMinutes: number | null;
  description: string | null;
  isHomeOffice?: boolean | null;
  workLocations?: string[] | null;
  breaks: BreakDto[];
}
interface BreakDto {
  id: string;
  name: string;
  isAutomatic: boolean;
  start: string;
  end: string | null;
}
interface OvertimeDto { minutes: number; lastUpdated: string | null; }
interface OvertimeBalanceDto {
  mode: string; date: string; balanceMs: number; referenceDayMs: number;
  startDate?: string | null; startBalanceMs?: number | null; correctionsMs?: number;
  openEntryDates?: string[] | null;
  months?: { month: string; overtimeMs: number; correctionsMs: number; endBalanceMs: number }[] | null;
  lastUpdated?: string | null;
}
interface OvertimeCorrectionDto { id: string; date: string; amountMs: number; note?: string | null; createdAt?: string | null; }
interface OvertimeCorrectionResultDto { correction: OvertimeCorrectionDto | null; balance: OvertimeBalanceDto; }
interface ProfileDto { uid: string; isPremium: boolean; }
interface WorkProfileDto { id: string; name: string; }
interface DailyStatDto { targetMs: number; workedMs: number; overtimeMs: number; }
/** `netWorkedMs` additiv (#551): fehlt es (älteres Backend), gilt der Brutto-Wert. */
interface ReportDayDto { date: string; workedMs: number; netWorkedMs?: number | null; }
interface WeeklyReportDto {
  weekNumber: number; start: string; end: string;
  totalWorkedMs: number; totalBreaksMs: number; workDays: number;
  avgPerDayMs: number; overtimeMs: number; days: ReportDayDto[];
}
interface ReportWeekDto { weekNumber: number; totalWorkedMs: number; netWorkedMs?: number | null; }
interface MonthlyReportDto {
  month: string; totalWorkedMs: number; totalBreaksMs: number; workDays: number;
  avgPerDayMs: number; avgPerWeekMs: number; monthlyOvertimeMs: number;
  totalOvertimeMs: number; weeks: ReportWeekDto[]; days: ReportDayDto[];
}
interface TrendBucketDto {
  key: string; start: string; end: string;
  workedMs: number; targetMs: number; overtimeMs: number; cumulativeOvertimeMs: number; hasData: boolean;
}
interface WeeklyTrendDto {
  lastWeekKey: string; lastWeekWorkedMs: number; averageWorkedMs: number; deltaMs: number; comparedWeeks: number;
}
interface OvertimeForecastDto {
  targetDate: string; currentBalanceMs: number; averageWeeklyOvertimeMs: number; weeksUsed: number;
  remainingWeeks: number; projectedBalanceMs: number;
}
interface TrendReportDto {
  granularity: TrendGranularity; buckets: TrendBucketDto[]; weeklyTrend: WeeklyTrendDto | null;
  forecast?: OvertimeForecastDto | null;
}

/** `yyyy-MM-dd` (ggf. mit Zeitanteil) als lokale Mitternacht dieses Kalendertags; ungültig → `null`. */
function calendarDayFromIso(value: string | null | undefined): Date | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(value ?? '');
  return m ? new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3])) : null;
}

/** `OvertimeBalanceDto` → `OvertimeBalance` (#536): unbekannter Modus = legacy, fehlende Listen = `[]`. */
function mapBalance(dto: OvertimeBalanceDto, date: string): OvertimeBalance {
  return {
    mode: dto.mode === 'ledger' ? 'ledger' : 'legacy',
    date: dto.date ?? date,
    balanceMs: dto.balanceMs ?? 0,
    referenceDayMs: dto.referenceDayMs ?? 0,
    startDate: dto.startDate ?? null,
    startBalanceMs: dto.startBalanceMs ?? null,
    correctionsMs: dto.correctionsMs ?? 0,
    openEntryDates: dto.openEntryDates ?? [],
    months: dto.months ?? [],
    lastUpdated: dto.lastUpdated ? new Date(dto.lastUpdated) : null,
  };
}

/** `OvertimeCorrectionDto` → `OvertimeCorrectionEntry` (#536, W4): fehlende Notiz = `null`. */
function mapCorrection(dto: OvertimeCorrectionDto): OvertimeCorrectionEntry {
  return {
    id: dto.id,
    date: dto.date,
    amountMs: dto.amountMs,
    note: dto.note ?? null,
    createdAt: dto.createdAt ? new Date(dto.createdAt) : null,
  };
}

function mapForecast(dto: OvertimeForecastDto | null | undefined): OvertimeForecast | null {
  const targetDate = dto ? calendarDayFromIso(dto.targetDate) : null;
  if (!dto || !targetDate) return null;
  return {
    targetDate,
    currentBalance: dto.currentBalanceMs,
    averageWeeklyOvertime: dto.averageWeeklyOvertimeMs,
    weeksUsed: dto.weeksUsed,
    remainingWeeks: dto.remainingWeeks,
    projectedBalance: dto.projectedBalanceMs,
  };
}

/**
 * Typisierter Client für die .NET-Backend-API. Übernimmt das Mapping zwischen
 * Backend-DTOs und den Domain-Modellen. Das Firebase-ID-Token wird vom
 * `authInterceptor` angehängt.
 */
@Injectable({ providedIn: 'root' })
export class ApiClient {
  private readonly http = inject(HttpClient);
  private readonly base = `${environment.apiUrl}/api`;

  // ── Work-Entries ──────────────────────────────────────────────────────────

  saveWorkEntry(entry: WorkEntry, profileId?: string): Promise<void> {
    return firstValueFrom(
      this.http.put<WorkEntryDto>(`${this.base}/work-entries`, this.toDto(entry), { params: this._params(profileId) })
        .pipe(map(() => void 0))
    );
  }

  deleteWorkEntry(id: string, profileId?: string): Promise<void> {
    const [y, m, d] = id.split('-').map(Number);
    return firstValueFrom(
      this.http.delete<void>(`${this.base}/work-entries/${y}/${m}/${d}`, { params: this._params(profileId) })
    );
  }

  async getWorkEntriesForMonth(year: number, month: number, profileId?: string): Promise<WorkEntry[]> {
    const dtos = await firstValueFrom(
      this.http.get<WorkEntryDto[]>(`${this.base}/work-entries/${year}/${month}`, { params: this._params(profileId) })
    );
    return dtos.map(dto => this.fromDto(dto));
  }

  // ── Overtime ──────────────────────────────────────────────────────────────

  async getOvertimeMs(profileId?: string): Promise<number> {
    const dto = await firstValueFrom(
      this.http.get<OvertimeDto>(`${this.base}/overtime`, { params: this._params(profileId) })
    );
    return (dto.minutes ?? 0) * 60_000;
  }

  async getOvertimeLastUpdate(profileId?: string): Promise<Date | null> {
    const dto = await firstValueFrom(
      this.http.get<OvertimeDto>(`${this.base}/overtime`, { params: this._params(profileId) })
    );
    return dto.lastUpdated ? new Date(dto.lastUpdated) : null;
  }

  /**
   * `opts.keepLastUpdated` (Backend ab #408): das Backend lässt `lastUpdated` unangetastet. Das Feld wird nur bei
   * `true` gesendet, sonst bleibt der Body `{ minutes }` (Default = bisheriges Verhalten; ältere API-Stände ignorieren es).
   */
  saveOvertimeMs(ms: number, profileId?: string, opts?: { keepLastUpdated?: boolean }): Promise<void> {
    const body = opts?.keepLastUpdated
      ? { minutes: toStoredMinutes(ms), keepLastUpdated: true }
      : { minutes: toStoredMinutes(ms) };
    return firstValueFrom(
      this.http.put<OvertimeDto>(`${this.base}/overtime`, body, { params: this._params(profileId) })
        .pipe(map(() => void 0))
    );
  }

  /**
   * Gleitzeit-Saldo (#536, Plan 1.3): `GET /overtime/balance?date=&tz=&profileId=`. `date` = lokaler Kalendertag des Clients
   * (`yyyy-MM-dd`), `timeZone` = IANA-Zone (nur bei der Umstellung genutzt). Der Aufruf stellt ein berechtigtes Profil um
   * (einzige Stelle). Unbekannter Modus gilt als `legacy`; fehlende Listen werden zu `[]`.
   */
  async getOvertimeBalance(date: string, timeZone: string, profileId?: string): Promise<OvertimeBalance> {
    const params = (this._params(profileId) ?? new HttpParams()).set('date', date).set('tz', timeZone);
    const dto = await firstValueFrom(this.http.get<OvertimeBalanceDto>(`${this.base}/overtime/balance`, { params }));
    return mapBalance(dto, date);
  }

  /**
   * Korrekturbuchungen (#536, W4): `GET /overtime/corrections?profileId=`, absteigend wie vom Backend geliefert. Ein nicht
   * umgestelltes Profil antwortet 409 `ledger_inactive`; Fehler werden als `HttpErrorResponse` geworfen.
   */
  async getOvertimeCorrections(profileId?: string): Promise<OvertimeCorrectionEntry[]> {
    const dtos = await firstValueFrom(
      this.http.get<OvertimeCorrectionDto[] | null>(`${this.base}/overtime/corrections`, { params: this._params(profileId) }),
    );
    return (dtos ?? []).map(mapCorrection);
  }

  /**
   * Korrektur buchen (#536, W4): `POST /overtime/corrections`, Body nur mit gesetzten Feldern (`date`, genau eins von
   * `amountMs`/`targetBalanceMs`, `note` nur mit Text). 201/200 → `{ correction, balance }` (`correction` `null` bei Differenz 0).
   * Fehler (Problem-Details mit `code`/`field`) werden als `HttpErrorResponse` geworfen.
   */
  async addOvertimeCorrection(req: OvertimeCorrectionRequest, profileId?: string): Promise<OvertimeCorrectionResult> {
    const body: Record<string, unknown> = { date: req.date };
    if (req.amountMs !== undefined) body['amountMs'] = req.amountMs;
    if (req.targetBalanceMs !== undefined) body['targetBalanceMs'] = req.targetBalanceMs;
    if (req.note) body['note'] = req.note;
    const dto = await firstValueFrom(
      this.http.post<OvertimeCorrectionResultDto>(`${this.base}/overtime/corrections`, body, { params: this._params(profileId) }),
    );
    return {
      correction: dto.correction ? mapCorrection(dto.correction) : null,
      balance: mapBalance(dto.balance, req.date),
    };
  }

  /** Korrektur löschen (#536, W4): `DELETE /overtime/corrections/{id}` → 204; 404 `not_found`, 409 `ledger_inactive`. */
  async deleteOvertimeCorrection(id: string, profileId?: string): Promise<void> {
    await firstValueFrom(this.http.delete<void>(
      `${this.base}/overtime/corrections/${encodeURIComponent(id)}`, { params: this._params(profileId) },
    ));
  }

  // ── Settings ──────────────────────────────────────────────────────────────

  async getSettings(profileId?: string): Promise<UserSettings> {
    return firstValueFrom(
      this.http.get<UserSettings>(`${this.base}/settings`, { params: this._params(profileId) })
    );
  }

  /**
   * `bundesland`: `null` = Backend lässt den Wert unangetastet, `""` = löschen.
   * `""` wird ausschließlich mit `opts.clearBundesland` (explizite Abwahl) gesendet, nie automatisch.
   */
  saveSettings(settings: UserSettings, profileId?: string, opts?: { clearBundesland?: boolean }): Promise<void> {
    const payload: SettingsPayload = {
      ...settings,
      bundesland: opts?.clearBundesland && settings.bundesland === null ? '' : settings.bundesland,
    };
    return firstValueFrom(
      this.http.put<UserSettings>(`${this.base}/settings`, payload, { params: this._params(profileId) })
        .pipe(map(() => void 0))
    );
  }

  /**
   * Teil-Update (#597): `PATCH /settings` mit genau den übergebenen Feldern, ohne vorheriges Lesen. Fehler (400 als
   * Problem Details mit `code`) werden als `HttpErrorResponse` geworfen.
   */
  patchSettings(patch: SettingsPatchPayload, profileId?: string): Promise<void> {
    return firstValueFrom(
      this.http.patch<UserSettings>(`${this.base}/settings`, patch, { params: this._params(profileId) })
        .pipe(map(() => void 0))
    );
  }

  // ── Profile ───────────────────────────────────────────────────────────────

  async getProfile(): Promise<ProfileDto> {
    return firstValueFrom(this.http.get<ProfileDto>(`${this.base}/profile`));
  }

  // ── Arbeitszeit-Profile (siehe #138/#239/#244) ──────────────────────────────

  async getWorkProfiles(): Promise<WorkProfile[]> {
    return firstValueFrom(this.http.get<WorkProfileDto[]>(`${this.base}/work-profiles`));
  }

  async addWorkProfile(name: string): Promise<WorkProfile> {
    return firstValueFrom(this.http.post<WorkProfileDto>(`${this.base}/work-profiles`, { name }));
  }

  async deleteWorkProfile(id: string): Promise<void> {
    await firstValueFrom(this.http.delete<void>(`${this.base}/work-profiles/${id}`));
  }

  // ── Reports (reaktiv) ─────────────────────────────────────────────────────

  getDailyReport(year: number, month: number, day: number, profileId?: string): Observable<DailyStat> {
    return this.http.get<DailyStatDto>(`${this.base}/reports/daily/${year}/${month}/${day}`, { params: this._params(profileId) }).pipe(
      map(dto => ({ target: dto.targetMs, worked: dto.workedMs, overtime: dto.overtimeMs }))
    );
  }

  // Berichts-Tage kommen als UTC-Mitternacht eines Kalendertags: als lokaler Kalendertag lesen (#407).
  getWeeklyReport(year: number, month: number, day: number, profileId?: string): Observable<WeeklyReport> {
    return this.http.get<WeeklyReportDto>(`${this.base}/reports/weekly/${year}/${month}/${day}`, { params: this._params(profileId) }).pipe(
      map(dto => ({
        weekNumber: dto.weekNumber,
        start: calendarDateFromUtcMidnight(new Date(dto.start)),
        end: calendarDateFromUtcMidnight(new Date(dto.end)),
        totalWorked: dto.totalWorkedMs,
        totalBreaks: dto.totalBreaksMs,
        workDays: dto.workDays,
        avgPerDay: dto.avgPerDayMs,
        overtime: dto.overtimeMs,
        days: dto.days.map(d => ({
          date: calendarDateFromUtcMidnight(new Date(d.date)),
          worked: d.workedMs,
          netWorked: d.netWorkedMs ?? d.workedMs,
        })),
      }))
    );
  }

  /**
   * `date` (#536, `yyyy-MM-dd`): lokaler Bezugstag für `totalOvertimeMs` eines umgestellten Profils (Saldo am Ende dieses
   * Tags); ohne `date` nimmt das Backend heute in Europe/Berlin.
   */
  getMonthlyReport(year: number, month: number, profileId?: string, date?: string): Observable<MonthlyReport> {
    let params = this._params(profileId);
    if (date) params = (params ?? new HttpParams()).set('date', date);
    return this.http.get<MonthlyReportDto>(`${this.base}/reports/monthly/${year}/${month}`, { params }).pipe(
      map(dto => ({
        month: calendarDateFromUtcMidnight(new Date(dto.month)),
        totalWorked: dto.totalWorkedMs,
        totalBreaks: dto.totalBreaksMs,
        workDays: dto.workDays,
        avgPerDay: dto.avgPerDayMs,
        avgPerWeek: dto.avgPerWeekMs,
        monthlyOvertime: dto.monthlyOvertimeMs,
        totalOvertime: dto.totalOvertimeMs,
        weeks: dto.weeks.map(w => ({
          weekNumber: w.weekNumber,
          totalWorked: w.totalWorkedMs,
          netWorked: w.netWorkedMs ?? w.totalWorkedMs,
        })),
        days: dto.days.map(d => ({
          date: calendarDateFromUtcMidnight(new Date(d.date)),
          worked: d.workedMs,
          netWorked: d.netWorkedMs ?? d.workedMs,
        })),
      }))
    );
  }

  /**
   * Trend (#531): 12 Wochen bzw. 12 Monate bis zum Bezugstag `date` (lokaler Kalendertag, kommt vom Client, das
   * Backend nutzt keine Server-Uhr). `start`/`end` sind UTC-Mitternacht und werden als lokaler Kalendertag gelesen (#407).
   */
  getTrendReport(date: Date, granularity: TrendGranularity, profileId?: string): Observable<TrendReport> {
    const params = (this._params(profileId) ?? new HttpParams()).set('granularity', granularity);
    const url = `${this.base}/reports/trend/${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()}`;
    return this.http.get<TrendReportDto>(url, { params }).pipe(
      map(dto => ({
        granularity: dto.granularity,
        buckets: (dto.buckets ?? []).map(b => ({
          key: b.key,
          start: calendarDateFromUtcMidnight(new Date(b.start)),
          end: calendarDateFromUtcMidnight(new Date(b.end)),
          worked: b.workedMs,
          target: b.targetMs,
          overtime: b.overtimeMs,
          cumulativeOvertime: b.cumulativeOvertimeMs,
          hasData: b.hasData,
        })),
        weeklyTrend: dto.weeklyTrend
          ? {
              lastWeekKey: dto.weeklyTrend.lastWeekKey,
              lastWeekWorked: dto.weeklyTrend.lastWeekWorkedMs,
              averageWorked: dto.weeklyTrend.averageWorkedMs,
              delta: dto.weeklyTrend.deltaMs,
              comparedWeeks: dto.weeklyTrend.comparedWeeks,
            }
          : null,
        forecast: mapForecast(dto.forecast),
      }))
    );
  }

  // ── Helpers ───────────────────────────────────────────────────────────────

  /**
   * Jahres-Urlaubsübersicht. Die Aufschlüsselung (`months`, `vacationPeriods`, `sickPeriods`, #284) kommt fertig vom
   * Backend; fehlt ein Feld (älteres Backend), gilt eine leere Liste.
   */
  getYearlyLeave(year: number, profileId?: string): Observable<YearlyLeaveReport> {
    return this.http.get<YearlyLeaveReport>(`${this.base}/reports/yearly/${year}`, { params: this._params(profileId) }).pipe(
      map(dto => ({
        ...dto,
        months: dto.months ?? [],
        vacationPeriods: dto.vacationPeriods ?? [],
        sickPeriods: dto.sickPeriods ?? [],
      })),
    );
  }

  /**
   * Jahresvergleich mit dem Vorjahr (#530): `year` 2001–2100. `until` (`MM-dd`) nur für das laufende Jahr mitgeben
   * (Stichtagsvergleich, das Backend nutzt keine Server-Uhr); ohne `until` gilt das ganze Jahr.
   */
  getYearlyComparison(year: number, until?: string, profileId?: string): Observable<YearlyComparison> {
    let params = this._params(profileId) ?? new HttpParams();
    if (until) params = params.set('until', until);
    return this.http.get<YearlyComparison>(`${this.base}/reports/yearly-comparison/${year}`, { params });
  }

  /**
   * Home-Office-Jahresauswertung (#537): `year` 2000–2100. Zählregel nur im Backend; fehlende Listen (älteres Backend)
   * werden zu `[]`, ein fehlender Anteil zu `null`.
   */
  getHomeOfficeReport(year: number, profileId?: string): Observable<HomeOfficeReport> {
    return this.http.get<HomeOfficeReport>(`${this.base}/reports/home-office/${year}`, { params: this._params(profileId) }).pipe(
      map(dto => ({
        ...dto,
        homeOfficeRatio: dto.homeOfficeRatio ?? null,
        months: dto.months ?? [],
        homeOfficeDates: dto.homeOfficeDates ?? [],
      })),
    );
  }

  /**
   * Arbeitszeit-Insights (#537): drei ganze Kalendermonate bis einschließlich des Monats von `date` (lokaler Kalendertag,
   * das Backend nutzt keine Server-Uhr). `timeZone` (IANA, Pflicht) bestimmt die Startstunde der Heatmap. Fehlende Listen
   * (älteres Backend) werden zu `[]`; `from`/`to` bleiben Kalendertage `yyyy-MM-dd` (nie über eine Zeitzone gelesen).
   */
  getInsightsReport(date: Date, timeZone: string, profileId?: string): Observable<InsightsReport> {
    const params = (this._params(profileId) ?? new HttpParams()).set('tz', timeZone);
    const url = `${this.base}/reports/insights/${date.getFullYear()}/${date.getMonth() + 1}/${date.getDate()}`;
    return this.http.get<InsightsReport>(url, { params }).pipe(
      map(dto => ({
        ...dto,
        weekdayAverages: dto.weekdayAverages ?? [],
        startTimeHeatmap: dto.startTimeHeatmap ?? [],
        overtimeStreak: dto.overtimeStreak ?? { currentStreak: 0, longestStreak: 0, isWarning: false, warningThresholdDays: 5 },
      })),
    );
  }

  private _params(profileId?: string): HttpParams | undefined {
    return profileId ? new HttpParams().set('profileId', profileId) : undefined;
  }

  // ── Mapping ───────────────────────────────────────────────────────────────

  private toDto(entry: WorkEntry): WorkEntryDto {
    return {
      id: entry.id,
      // UTC-Mitternacht aus lokalen Y/M/D — verhindert Tag-Verschiebung (analog Firestore-Mapping)
      date: new Date(Date.UTC(entry.date.getFullYear(), entry.date.getMonth(), entry.date.getDate())).toISOString(),
      workStart: roundToMinuteOrUndefined(entry.workStart)?.toISOString() ?? null,
      workEnd: roundToMinuteOrUndefined(entry.workEnd)?.toISOString() ?? null,
      type: entry.type ?? WorkEntryType.Work,
      isManuallyEntered: entry.isManuallyEntered ?? false,
      manualOvertimeMinutes: entry.manualOvertimeMinutes ?? null,
      description: entry.description ?? null,
      // undefined -> null: Backend lässt ein gespeichertes Flag dann unangetastet (#277)
      isHomeOffice: entry.isHomeOffice ?? null,
      // undefined -> null: Backend lässt gespeicherte Orte unangetastet, [] entfernt sie (#526). Bereinigt wie das Backend.
      workLocations: entry.workLocations === undefined ? null : normalizeWorkLocations(entry.workLocations),
      breaks: entry.breaks.map(b => ({
        id: b.id,
        name: b.name,
        isAutomatic: b.isAutomatic,
        start: roundToMinute(b.start).toISOString(),
        end: roundToMinuteOrUndefined(b.end)?.toISOString() ?? null,
      })),
    };
  }

  private fromDto(dto: WorkEntryDto): WorkEntry {
    return {
      id: dto.id,
      // Kalendertag aus der id, nie aus den lokalen Feldern der UTC-Mitternacht (#407): sonst westlich von UTC der Vortag.
      date: parseEntryId(dto.id) ?? calendarDateFromUtcMidnight(new Date(dto.date)),
      workStart: dto.workStart ? roundToMinute(new Date(dto.workStart)) : undefined,
      workEnd: dto.workEnd ? roundToMinute(new Date(dto.workEnd)) : undefined,
      type: (dto.type as WorkEntryType) ?? WorkEntryType.Work,
      isManuallyEntered: dto.isManuallyEntered ?? false,
      manualOvertimeMinutes: dto.manualOvertimeMinutes ?? undefined,
      description: dto.description ?? undefined,
      isHomeOffice: dto.isHomeOffice ?? false,
      workLocations: readWorkLocations(dto.workLocations),
      breaks: (dto.breaks ?? []).map((b): Break => ({
        id: b.id,
        name: b.name,
        isAutomatic: b.isAutomatic ?? false,
        start: roundToMinute(new Date(b.start)),
        end: b.end ? roundToMinute(new Date(b.end)) : undefined,
      })),
    };
  }
}
