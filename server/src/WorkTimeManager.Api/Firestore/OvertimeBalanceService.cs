using System.Diagnostics;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Firestore;

/// <summary>
/// Gleitzeit-Saldo im Backend (#536, Plan 0.1, 1.2–1.5, 2.4, 2.5). Einzige Stelle, die
/// <list type="bullet">
/// <item>über die Umstellung eines Profils entscheidet (nur in <see cref="GetBalanceAsync"/>, wenn
/// <c>server_config/overtime_ledger</c> es erlaubt) und sie einmalig per <c>CreateAsync</c> festschreibt,</item>
/// <item>den Saldo eines umgestellten Profils über <see cref="OvertimeBalanceCalculator"/> rechnet (bei jedem Abruf
/// vollständig, ohne Cache),</item>
/// <item>die alten Endpunkte (<c>GET/PUT /api/overtime</c>) und die Soll-Historie bei Einstellungsänderungen an den
/// Umstellungs-Status anpasst.</item>
/// </list>
/// Ohne <c>overtime/ledger</c> (nicht umgestellt) verhalten sich alle Wege wie vor #536.
/// </summary>
public sealed class OvertimeBalanceService(
    IOvertimeBalanceStore store,
    IOvertimeLedgerConfigSource config,
    TimeProvider time,
    ILogger<OvertimeBalanceService> logger)
{
    /// <summary>Zone des Bezugstags für Clients, die keinen Tag senden (alte Versionen, PUT der Einstellungen).</summary>
    public static readonly TimeZoneInfo DefaultTimeZone = TimeZoneInfo.FindSystemTimeZoneById("Europe/Berlin");

    /// <summary>Heutiger Kalendertag in Europe/Berlin.</summary>
    public DateOnly TodayInDefaultZone() =>
        DateOnly.FromDateTime(TimeZoneInfo.ConvertTime(time.GetUtcNow(), DefaultTimeZone).DateTime);

    /// <summary>
    /// <c>GET /api/overtime/balance</c>: Saldo am Ende von <paramref name="date"/> (Bezugstag des Clients). Ist das Profil
    /// nicht umgestellt und berechtigt (Plan 0.1), wird es hier umgestellt (Startwert nach Plan 2.4 mit
    /// <paramref name="timeZone"/>); sonst Modus <c>legacy</c> mit dem gespeicherten Saldo.
    /// </summary>
    public async Task<OvertimeBalanceDto> GetBalanceAsync(
        string uid, string? profileId, DateOnly date, TimeZoneInfo timeZone, CancellationToken ct)
    {
        var ledger = await store.GetLedgerAsync(uid, profileId, ct);
        if (ledger is null)
        {
            var source = (await config.GetOvertimeLedgerConfigAsync(ct)).SourceFor(uid, date);
            var legacy = await store.GetLegacyBalanceAsync(uid, profileId, ct);
            if (source is null) return FirestoreMappings.ToLegacyBalanceDto(legacy, date);
            ledger = await ActivateAsync(uid, profileId, date, timeZone, legacy, source, ct);
        }

        return FirestoreMappings.ToDto(await CalculateAsync(uid, profileId, ledger, date, ct));
    }

    /// <summary>
    /// <c>GET /api/overtime</c> (alte Clients, F9). Nicht umgestellt: gespeicherter Saldo wie bisher. Umgestellt: neu
    /// gerechneter Saldo zum heutigen Tag in Europe/Berlin, <c>lastUpdated</c> = spätestes gezähltes <c>workEnd</c>
    /// (sonst Zeitpunkt der Umstellung), damit die „lastUpdated ist heute“-Heuristik alter Clients nicht doppelt zählt.
    /// </summary>
    public async Task<OvertimeDto> GetOvertimeAsync(string uid, string? profileId, CancellationToken ct)
    {
        var ledger = await store.GetLedgerAsync(uid, profileId, ct);
        return ledger is null
            ? await store.GetLegacyBalanceAsync(uid, profileId, ct)
            : await LedgerOvertimeAsync(uid, profileId, ledger, ct);
    }

    /// <summary>
    /// Saldo für die Berichte (#536 Teil A5): <c>totalOvertimeMs</c> des Monatsberichts (#535, F5: aktueller Saldo, nicht
    /// Monatsende) und <c>currentBalanceMs</c> der Prognose (#532). Nicht umgestellt: gespeicherter Saldo
    /// (<c>minutes × 60 000</c>) wie vor #536, ohne die Steuerung zu lesen. Umgestellt: Saldo am Ende von
    /// <paramref name="date"/> wie <see cref="GetBalanceAsync"/>; fehlt der Tag (alte Clients), gilt heute in Europe/Berlin.
    /// Stellt nie um (das bleibt <see cref="GetBalanceAsync"/>).
    /// </summary>
    public async Task<long> GetReportBalanceMsAsync(
        string uid, string? profileId, DateOnly? date, CancellationToken ct)
    {
        var ledger = await store.GetLedgerAsync(uid, profileId, ct);
        if (ledger is null) return (await store.GetLegacyBalanceAsync(uid, profileId, ct)).Minutes * 60_000L;
        var result = await CalculateAsync(uid, profileId, ledger, date ?? TodayInDefaultZone(), ct);
        return result.BalanceMs;
    }

    /// <summary>
    /// <c>PUT /api/overtime</c> (Entscheidung 4). Nicht umgestellt: speichern wie bisher (inkl. <c>keepLastUpdated</c>,
    /// #406). Umgestellt: nichts schreiben, Antwort wie <see cref="GetOvertimeAsync"/>.
    /// </summary>
    public async Task<OvertimeDto> SaveOvertimeAsync(
        string uid, string? profileId, int minutes, bool keepLastUpdated, CancellationToken ct)
    {
        var ledger = await store.GetLedgerAsync(uid, profileId, ct);
        if (ledger is null)
        {
            await store.SaveLegacyBalanceAsync(uid, profileId, minutes, keepLastUpdated, ct);
            return await store.GetLegacyBalanceAsync(uid, profileId, ct);
        }

        logger.LogInformation("PUT /api/overtime für ein umgestelltes Profil angenommen, aber nicht angewendet (#536).");
        return await LedgerOvertimeAsync(uid, profileId, ledger, ct);
    }

    /// <summary>
    /// <c>PUT /api/settings</c>. Umgestelltes Profil: ändern sich Wochenstunden oder Arbeitstage, wird die Soll-Historie ab
    /// heute (Europe/Berlin, alte Clients senden keinen Tag) im selben Batch fortgeschrieben (Plan 1.5).
    /// </summary>
    public async Task SaveSettingsAsync(string uid, string? profileId, SettingsDto settings, CancellationToken ct)
    {
        var ledger = await store.GetLedgerAsync(uid, profileId, ct);
        var history = ledger is null
            ? null
            : ChangedHistory(ledger, TodayInDefaultZone(), settings.WeeklyTargetHours, settings.Workdays);
        await store.SaveSettingsAsync(uid, profileId, settings, history, ct);
    }

    /// <summary>
    /// <c>PATCH /api/settings</c>. Ohne <c>weeklyTargetHours</c>/<c>workdays</c> im Patch: unverändert ein Merge ohne
    /// Lesen. Sonst bei umgestelltem Profil Soll-Historie ab <c>effectiveDate</c> (fehlt: heute in Europe/Berlin); das
    /// nicht gesendete der beiden Felder kommt aus den gespeicherten Einstellungen.
    /// </summary>
    public async Task PatchSettingsAsync(string uid, string? profileId, SettingsPatchDto patch, CancellationToken ct)
    {
        IReadOnlyList<TargetPeriod>? history = null;
        if (patch.WeeklyTargetHours is not null || patch.Workdays is not null)
        {
            var ledger = await store.GetLedgerAsync(uid, profileId, ct);
            if (ledger is not null)
            {
                var current = await store.GetSettingsAsync(uid, profileId, ct);
                var from = FirestoreMappings.ParseDay(patch.EffectiveDate) ?? TodayInDefaultZone();
                history = ChangedHistory(
                    ledger, from, patch.WeeklyTargetHours ?? current.WeeklyTargetHours, patch.Workdays ?? current.Workdays);
            }
        }
        await store.PatchSettingsAsync(uid, profileId, patch, history, ct);
    }

    // ── Korrekturbuchungen (Teil A4, Plan 1.3, Entscheidung 2) ───────────────────

    /// <summary>
    /// Versuche für eine Korrektur-Buchung oder -Löschung, wenn sich das Ledger zwischen Lesen und Schreiben ändert. Jede
    /// Runde gelingt mindestens einem der parallelen Schreiber; bei fünf gleichzeitigen kommt jeder durch.
    /// </summary>
    public const int MaxCorrectionWriteAttempts = 5;

    /// <summary><c>GET /api/overtime/corrections</c>; <c>null</c>, wenn das Profil nicht umgestellt ist.</summary>
    public async Task<IReadOnlyList<OvertimeCorrectionDto>?> GetCorrectionsAsync(
        string uid, string? profileId, CancellationToken ct)
    {
        var ledger = await store.GetLedgerAsync(uid, profileId, ct);
        return ledger is null ? null : FirestoreMappings.ToCorrectionDtos(ledger);
    }

    /// <summary>
    /// <c>POST /api/overtime/corrections</c>. Bucht <c>amountMs</c> oder bei <c>targetBalanceMs</c> die Differenz zum Saldo am
    /// Ende von <c>date</c> (im Backend gerechnet, nie ein Client-Wert). Geschrieben wird nur ein Map-Feld, und nur wenn das
    /// Ledger seit dem Lesen unverändert ist; sonst neu lesen und neu rechnen (parallele Buchungen gehen nicht verloren und
    /// die Differenz bezieht sich immer auf den aktuellen Stand). Stellt nie um: ohne Ledger <c>LedgerInactive</c>.
    /// </summary>
    public async Task<CorrectionAddResult> AddCorrectionAsync(
        string uid, string? profileId, OvertimeCorrectionInput input, CancellationToken ct)
    {
        for (var attempt = 0; attempt < MaxCorrectionWriteAttempts; attempt++)
        {
            var document = await store.GetLedgerAsync(uid, profileId, ct);
            if (document is null) return new(CorrectionAddStatus.LedgerInactive);
            var ledger = FirestoreMappings.ToDomain(document);
            if (input.Date < ledger.StartDate) return new(CorrectionAddStatus.BeforeStart);
            if ((document.Corrections?.Count ?? 0) >= OvertimeLedgerRules.MaxCorrections)
                return new(CorrectionAddStatus.TooMany);

            var entriesTask = store.GetEntriesAsync(uid, ledger.StartDate, input.Date, profileId, ct);
            var settingsTask = store.GetSettingsAsync(uid, profileId, ct);
            await Task.WhenAll(entriesTask, settingsTask);
            var entries = entriesTask.Result;
            var settings = settingsTask.Result;

            long amountMs;
            if (input.AmountMs is { } amount)
            {
                amountMs = amount;
            }
            else
            {
                var before = OvertimeBalanceCalculator.Calculate(entries, ledger, input.Date, settings);
                amountMs = OvertimeLedgerRules.DifferenceToTarget(input.TargetBalanceMs!.Value, before.BalanceMs);
                if (amountMs == 0)
                    return new(CorrectionAddStatus.Unchanged, null, FirestoreMappings.ToDto(before));
                if (!OvertimeLedgerRules.IsValidCorrectionMs(amountMs))
                    return new(CorrectionAddStatus.AmountOutOfRange);
            }

            var id = Guid.NewGuid().ToString("N");
            var data = FirestoreMappings.ToCorrectionData(input.Date, amountMs, input.Note, time.GetUtcNow());
            if (!await store.TryAddCorrectionAsync(uid, profileId, id, data, document.UpdateTime, ct)) continue;

            // Saldo nach der Buchung ohne erneutes Lesen: dieselben Einträge, Ledger um die neue Korrektur ergänzt.
            var booked = ledger with
            {
                Corrections = [.. ledger.Corrections, new OvertimeCorrection(id, input.Date, amountMs, input.Note)],
            };
            var after = OvertimeBalanceCalculator.Calculate(entries, booked, input.Date, settings);
            logger.LogInformation("Gleitzeit-Korrektur gebucht (#536): {Minutes} min.", amountMs / 60_000);
            return new(CorrectionAddStatus.Created, FirestoreMappings.ToDto(id, data), FirestoreMappings.ToDto(after));
        }

        logger.LogWarning(
            "Gleitzeit-Korrektur nach {Attempts} Versuchen nicht gebucht: Ledger wurde parallel geändert (#536).",
            MaxCorrectionWriteAttempts);
        return new(CorrectionAddStatus.Conflict);
    }

    /// <summary>
    /// <c>DELETE /api/overtime/corrections/{id}</c>. Löscht nur das Map-Feld, unter derselben Bedingung wie
    /// <see cref="AddCorrectionAsync"/> (hat ein anderes Gerät dieselbe Korrektur schon gelöscht, ergibt das <c>NotFound</c>).
    /// </summary>
    public async Task<CorrectionDeleteStatus> DeleteCorrectionAsync(
        string uid, string? profileId, string id, CancellationToken ct)
    {
        for (var attempt = 0; attempt < MaxCorrectionWriteAttempts; attempt++)
        {
            var document = await store.GetLedgerAsync(uid, profileId, ct);
            if (document is null) return CorrectionDeleteStatus.LedgerInactive;
            if (document.Corrections is null || !document.Corrections.ContainsKey(id)) return CorrectionDeleteStatus.NotFound;
            if (await store.TryDeleteCorrectionAsync(uid, profileId, id, document.UpdateTime, ct))
                return CorrectionDeleteStatus.Deleted;
        }

        logger.LogWarning(
            "Gleitzeit-Korrektur nach {Attempts} Versuchen nicht gelöscht: Ledger wurde parallel geändert (#536).",
            MaxCorrectionWriteAttempts);
        return CorrectionDeleteStatus.Conflict;
    }

    private static IReadOnlyList<TargetPeriod>? ChangedHistory(
        OvertimeLedgerDocument ledger, DateOnly from, double weeklyTargetHours, IReadOnlyList<int> workdays)
    {
        var domain = FirestoreMappings.ToDomain(ledger);
        var updated = OvertimeLedgerRules.ApplyTargetChange(
            domain.TargetHistory, domain.StartDate, from, weeklyTargetHours, workdays);
        return OvertimeLedgerRules.SameHistory(domain.TargetHistory, updated) ? null : updated;
    }

    private async Task<OvertimeLedgerDocument> ActivateAsync(
        string uid, string? profileId, DateOnly date, TimeZoneInfo timeZone, OvertimeDto legacy, string source,
        CancellationToken ct)
    {
        var entriesTask = store.GetEntriesAsync(uid, date, date, profileId, ct);
        var settingsTask = store.GetSettingsAsync(uid, profileId, ct);
        await Task.WhenAll(entriesTask, settingsTask);

        var activation = OvertimeBalanceCalculator.Activate(
            entriesTask.Result, legacy.Minutes, legacy.LastUpdated, date, timeZone, settingsTask.Result);
        var document = FirestoreMappings.ToLedgerDocument(
            activation, legacy, settingsTask.Result, source, time.GetUtcNow());

        if (await store.TryCreateLedgerAsync(uid, profileId, document, ct))
        {
            logger.LogInformation(
                "Gleitzeit-Saldo umgestellt (#536): Quelle {Source}, Stichtag {StartDate}, Anpassung {AdjustmentMinutes} min.",
                source, document.StartDate, document.StartAdjustmentMinutes);
            return document;
        }

        // Paralleler Abruf eines zweiten Geräts war schneller: dessen Ledger gilt.
        return await store.GetLedgerAsync(uid, profileId, ct)
            ?? throw new InvalidOperationException("overtime/ledger existiert laut CreateAsync, ist aber nicht lesbar.");
    }

    private async Task<OvertimeBalanceResult> CalculateAsync(
        string uid, string? profileId, OvertimeLedgerDocument document, DateOnly date, CancellationToken ct)
    {
        var watch = Stopwatch.StartNew();
        var ledger = FirestoreMappings.ToDomain(document);
        var entriesTask = date >= ledger.StartDate
            ? store.GetEntriesAsync(uid, ledger.StartDate, date, profileId, ct)
            : Task.FromResult<IReadOnlyList<WorkEntryDto>>(Array.Empty<WorkEntryDto>());
        var settingsTask = store.GetSettingsAsync(uid, profileId, ct);
        await Task.WhenAll(entriesTask, settingsTask);

        var result = OvertimeBalanceCalculator.Calculate(entriesTask.Result, ledger, date, settingsTask.Result);
        logger.LogInformation(
            "Gleitzeit-Saldo gerechnet (#536): {Months} Monate in {ElapsedMs} ms.",
            result.Months.Count, watch.ElapsedMilliseconds);
        return result;
    }

    private async Task<OvertimeDto> LedgerOvertimeAsync(
        string uid, string? profileId, OvertimeLedgerDocument ledger, CancellationToken ct)
    {
        var result = await CalculateAsync(uid, profileId, ledger, TodayInDefaultZone(), ct);
        return FirestoreMappings.ToOvertimeDto(result, ledger.ActivatedAt.ToDateTimeOffset());
    }
}

/// <summary>Ergebnis von <see cref="OvertimeBalanceService.AddCorrectionAsync"/>.</summary>
public enum CorrectionAddStatus
{
    /// <summary>Gebucht (201).</summary>
    Created,
    /// <summary>„Saldo anpassen“ ergab die Differenz 0, nichts gebucht (200, <c>correction: null</c>).</summary>
    Unchanged,
    /// <summary>Profil nicht umgestellt (409 <c>ledger_inactive</c>).</summary>
    LedgerInactive,
    /// <summary><c>date</c> vor dem Stichtag (400 <c>before_start</c>).</summary>
    BeforeStart,
    /// <summary>Schon <see cref="OvertimeLedgerRules.MaxCorrections"/> Korrekturen (400 <c>too_many_corrections</c>).</summary>
    TooMany,
    /// <summary>Differenz zu <c>targetBalanceMs</c> über 100 000 min (400 <c>invalid_amount</c>).</summary>
    AmountOutOfRange,
    /// <summary>Ledger wurde bei jedem Versuch parallel geändert (409 <c>concurrent_update</c>).</summary>
    Conflict,
}

/// <summary><see cref="CorrectionAddStatus"/> mit Buchung (nur <c>Created</c>) und Saldo (<c>Created</c>/<c>Unchanged</c>).</summary>
public sealed record CorrectionAddResult(
    CorrectionAddStatus Status, OvertimeCorrectionDto? Correction = null, OvertimeBalanceDto? Balance = null);

/// <summary>Ergebnis von <see cref="OvertimeBalanceService.DeleteCorrectionAsync"/>.</summary>
public enum CorrectionDeleteStatus
{
    Deleted,
    NotFound,
    LedgerInactive,
    Conflict,
}
