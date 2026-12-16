using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Tests;

/// <summary>Feste Uhr für Tests (kein Bezug zum Ausführungsdatum).</summary>
internal sealed class FixedTimeProvider(DateTimeOffset now) : TimeProvider
{
    public DateTimeOffset Now { get; set; } = now;
    public override DateTimeOffset GetUtcNow() => Now.ToUniversalTime();
}

internal sealed class FakeLedgerConfig(OvertimeLedgerConfig config) : IOvertimeLedgerConfigSource
{
    public OvertimeLedgerConfig Config { get; set; } = config;
    public int Reads { get; private set; }

    public Task<OvertimeLedgerConfig> GetOvertimeLedgerConfigAsync(CancellationToken ct)
    {
        Reads++;
        return Task.FromResult(Config);
    }
}

/// <summary>In-Memory-Ersatz für Firestore, ein Profil je Schlüssel (<c>uid|profileId</c>).</summary>
internal sealed class FakeOvertimeBalanceStore : IOvertimeBalanceStore
{
    public Dictionary<string, OvertimeLedgerDocument> Ledgers { get; } = new();
    public Dictionary<string, OvertimeDto> Legacy { get; } = new();
    public Dictionary<string, SettingsDto> Settings { get; } = new();
    public Dictionary<string, List<WorkEntryDto>> Entries { get; } = new();

    public int LedgerReads { get; private set; }
    public int CreateAttempts { get; private set; }
    public List<(int Minutes, bool KeepLastUpdated)> LegacySaves { get; } = new();
    public List<(SettingsDto Settings, IReadOnlyList<TargetPeriod>? History)> SettingsSaves { get; } = new();
    public List<(SettingsPatchDto Patch, IReadOnlyList<TargetPeriod>? History)> SettingsPatches { get; } = new();

    /// <summary>Läuft vor <see cref="TryCreateLedgerAsync"/> (z. B. paralleles Gerät legt zuerst an).</summary>
    public Action<string>? BeforeCreate { get; set; }

    public static string Key(string uid, string? profileId) =>
        $"{uid}|{(profileId is null or ProfileScope.DefaultProfileId ? "default" : profileId)}";

    public Task<OvertimeLedgerDocument?> GetLedgerAsync(string uid, string? profileId, CancellationToken ct)
    {
        LedgerReads++;
        return Task.FromResult(Ledgers.GetValueOrDefault(Key(uid, profileId)));
    }

    public Task<bool> TryCreateLedgerAsync(
        string uid, string? profileId, OvertimeLedgerDocument ledger, CancellationToken ct)
    {
        CreateAttempts++;
        var key = Key(uid, profileId);
        BeforeCreate?.Invoke(key);
        return Task.FromResult(Ledgers.TryAdd(key, ledger));
    }

    public Task<OvertimeDto> GetLegacyBalanceAsync(string uid, string? profileId, CancellationToken ct) =>
        Task.FromResult(Legacy.GetValueOrDefault(Key(uid, profileId)) ?? new OvertimeDto { Minutes = 0 });

    public Task SaveLegacyBalanceAsync(
        string uid, string? profileId, int minutes, bool keepLastUpdated, CancellationToken ct)
    {
        LegacySaves.Add((minutes, keepLastUpdated));
        var key = Key(uid, profileId);
        var old = Legacy.GetValueOrDefault(key);
        Legacy[key] = new OvertimeDto { Minutes = minutes, LastUpdated = keepLastUpdated ? old?.LastUpdated : DateTimeOffset.UnixEpoch };
        return Task.CompletedTask;
    }

    public Task<SettingsDto> GetSettingsAsync(string uid, string? profileId, CancellationToken ct) =>
        Task.FromResult(Settings.GetValueOrDefault(Key(uid, profileId)) ?? new SettingsDto());

    public Task<IReadOnlyList<WorkEntryDto>> GetEntriesAsync(
        string uid, DateOnly from, DateOnly to, string? profileId, CancellationToken ct)
    {
        var list = Entries.GetValueOrDefault(Key(uid, profileId)) ?? new List<WorkEntryDto>();
        return Task.FromResult<IReadOnlyList<WorkEntryDto>>(list
            .Where(e => EntryDays.Of(e) >= from && EntryDays.Of(e) <= to)
            .ToList());
    }

    public Task SaveSettingsAsync(
        string uid, string? profileId, SettingsDto settings, IReadOnlyList<TargetPeriod>? targetHistory,
        CancellationToken ct)
    {
        SettingsSaves.Add((settings, targetHistory));
        Settings[Key(uid, profileId)] = settings;
        ApplyHistory(uid, profileId, targetHistory);
        return Task.CompletedTask;
    }

    public Task PatchSettingsAsync(
        string uid, string? profileId, SettingsPatchDto patch, IReadOnlyList<TargetPeriod>? targetHistory,
        CancellationToken ct)
    {
        SettingsPatches.Add((patch, targetHistory));
        ApplyHistory(uid, profileId, targetHistory);
        return Task.CompletedTask;
    }

    private void ApplyHistory(string uid, string? profileId, IReadOnlyList<TargetPeriod>? history)
    {
        if (history is null) return;
        Ledgers[Key(uid, profileId)].TargetHistory = FirestoreMappings.ToDocument(history);
    }
}
