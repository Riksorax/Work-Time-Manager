using Google.Cloud.Firestore;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Firestore;

/// <summary>
/// Datenzugriffe von <see cref="OvertimeBalanceService"/> (#536). Eine Schnittstelle statt der einzelnen Repositories,
/// damit der Dienst mit einer Fälschung ohne Firestore testbar ist.
/// </summary>
public interface IOvertimeBalanceStore
{
    Task<OvertimeLedgerDocument?> GetLedgerAsync(string uid, string? profileId, CancellationToken ct);

    /// <summary><c>false</c>, wenn das Ledger schon existiert (parallele Umstellung).</summary>
    Task<bool> TryCreateLedgerAsync(string uid, string? profileId, OvertimeLedgerDocument ledger, CancellationToken ct);

    /// <summary>
    /// Bucht <c>corrections.&lt;id&gt;</c>, nur wenn das Ledger noch den Schreibstand <paramref name="expectedUpdateTime"/>
    /// hat (<see cref="OvertimeLedgerDocument.UpdateTime"/> beim Lesen). <c>false</c>: inzwischen geändert oder gelöscht.
    /// </summary>
    Task<bool> TryAddCorrectionAsync(
        string uid, string? profileId, string id, OvertimeCorrectionData correction, Timestamp? expectedUpdateTime,
        CancellationToken ct);

    /// <summary>Löscht <c>corrections.&lt;id&gt;</c> unter derselben Bedingung wie <see cref="TryAddCorrectionAsync"/>.</summary>
    Task<bool> TryDeleteCorrectionAsync(
        string uid, string? profileId, string id, Timestamp? expectedUpdateTime, CancellationToken ct);

    Task<OvertimeDto> GetLegacyBalanceAsync(string uid, string? profileId, CancellationToken ct);

    Task SaveLegacyBalanceAsync(string uid, string? profileId, int minutes, bool keepLastUpdated, CancellationToken ct);

    Task<SettingsDto> GetSettingsAsync(string uid, string? profileId, CancellationToken ct);

    Task<IReadOnlyList<WorkEntryDto>> GetEntriesAsync(
        string uid, DateOnly from, DateOnly to, string? profileId, CancellationToken ct);

    /// <summary>PUT der Einstellungen; mit <paramref name="targetHistory"/> im selben Batch die Soll-Historie ersetzen.</summary>
    Task SaveSettingsAsync(
        string uid, string? profileId, SettingsDto settings, IReadOnlyList<TargetPeriod>? targetHistory,
        CancellationToken ct);

    /// <summary>PATCH der Einstellungen; mit <paramref name="targetHistory"/> im selben Batch die Soll-Historie ersetzen.</summary>
    Task PatchSettingsAsync(
        string uid, string? profileId, SettingsPatchDto patch, IReadOnlyList<TargetPeriod>? targetHistory,
        CancellationToken ct);
}

/// <summary>Firestore-Umsetzung von <see cref="IOvertimeBalanceStore"/> über die vorhandenen Repositories.</summary>
public sealed class FirestoreOvertimeBalanceStore(
    OvertimeLedgerRepository ledgers,
    OvertimeRepository overtime,
    SettingsRepository settings,
    WorkEntryRepository entries) : IOvertimeBalanceStore
{
    public Task<OvertimeLedgerDocument?> GetLedgerAsync(string uid, string? profileId, CancellationToken ct) =>
        ledgers.GetAsync(uid, profileId, ct);

    public Task<bool> TryCreateLedgerAsync(
        string uid, string? profileId, OvertimeLedgerDocument ledger, CancellationToken ct) =>
        ledgers.TryCreateAsync(uid, profileId, ledger, ct);

    public Task<bool> TryAddCorrectionAsync(
        string uid, string? profileId, string id, OvertimeCorrectionData correction, Timestamp? expectedUpdateTime,
        CancellationToken ct) =>
        ledgers.TryAddCorrectionAsync(uid, profileId, id, correction, expectedUpdateTime, ct);

    public Task<bool> TryDeleteCorrectionAsync(
        string uid, string? profileId, string id, Timestamp? expectedUpdateTime, CancellationToken ct) =>
        ledgers.TryDeleteCorrectionAsync(uid, profileId, id, expectedUpdateTime, ct);

    public Task<OvertimeDto> GetLegacyBalanceAsync(string uid, string? profileId, CancellationToken ct) =>
        overtime.GetAsync(uid, profileId, ct);

    public Task SaveLegacyBalanceAsync(
        string uid, string? profileId, int minutes, bool keepLastUpdated, CancellationToken ct) =>
        overtime.SaveAsync(uid, minutes, profileId, ct, keepLastUpdated);

    public Task<SettingsDto> GetSettingsAsync(string uid, string? profileId, CancellationToken ct) =>
        settings.GetAsync(uid, profileId, ct);

    public Task<IReadOnlyList<WorkEntryDto>> GetEntriesAsync(
        string uid, DateOnly from, DateOnly to, string? profileId, CancellationToken ct) =>
        entries.GetRangeAsync(uid, from, to, profileId, ct);

    public Task SaveSettingsAsync(
        string uid, string? profileId, SettingsDto dto, IReadOnlyList<TargetPeriod>? targetHistory,
        CancellationToken ct) =>
        settings.SaveAsync(uid, dto, profileId, ct, HistoryWrite(uid, profileId, targetHistory));

    public Task PatchSettingsAsync(
        string uid, string? profileId, SettingsPatchDto patch, IReadOnlyList<TargetPeriod>? targetHistory,
        CancellationToken ct) =>
        settings.PatchAsync(uid, patch, profileId, ct, HistoryWrite(uid, profileId, targetHistory));

    private Action<Google.Cloud.Firestore.WriteBatch>? HistoryWrite(
        string uid, string? profileId, IReadOnlyList<TargetPeriod>? history) =>
        history is null ? null : batch => ledgers.AddTargetHistoryUpdate(batch, uid, profileId, history);
}
