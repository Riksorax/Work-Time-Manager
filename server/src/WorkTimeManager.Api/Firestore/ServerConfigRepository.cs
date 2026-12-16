using Google.Cloud.Firestore;
using WorkTimeManager.Api.Domain;

namespace WorkTimeManager.Api.Firestore;

/// <summary>Quelle der Umstellungs-Steuerung (#536, Plan 0.1); im Test durch eine Fälschung ersetzbar.</summary>
public interface IOvertimeLedgerConfigSource
{
    Task<OvertimeLedgerConfig> GetOvertimeLedgerConfigAsync(CancellationToken ct);
}

/// <summary>
/// Liest <c>server_config/overtime_ledger</c> (#536). Nur das Backend liest es (Admin-SDK, für Clients per Rules gesperrt);
/// gepflegt wird es in der Firebase-Konsole. Ergebnis wird <see cref="CacheDuration"/> lang gemerkt, auch „fehlt“.
/// Lesefehler werden nicht gemerkt und an den Aufrufer weitergereicht.
/// </summary>
public sealed class ServerConfigRepository : IOvertimeLedgerConfigSource
{
    public const string Collection = "server_config";
    public const string OvertimeLedgerDocumentId = "overtime_ledger";
    public static readonly TimeSpan CacheDuration = TimeSpan.FromMinutes(5);

    private readonly Func<CancellationToken, Task<IDictionary<string, object>?>> _load;
    private readonly TimeProvider _time;
    private readonly ILogger<ServerConfigRepository> _logger;
    private volatile CacheEntry? _cache;

    private sealed record CacheEntry(OvertimeLedgerConfig Config, DateTimeOffset ExpiresAt);

    public ServerConfigRepository(FirestoreDb db, TimeProvider time, ILogger<ServerConfigRepository> logger)
        : this(ct => LoadAsync(db, ct), time, logger)
    {
    }

    /// <summary>Für Tests: Rohfelder des Dokuments (<c>null</c> = fehlt) ohne Firestore.</summary>
    internal ServerConfigRepository(
        Func<CancellationToken, Task<IDictionary<string, object>?>> load, TimeProvider time,
        ILogger<ServerConfigRepository> logger)
    {
        _load = load;
        _time = time;
        _logger = logger;
    }

    public async Task<OvertimeLedgerConfig> GetOvertimeLedgerConfigAsync(CancellationToken ct)
    {
        var now = _time.GetUtcNow();
        if (_cache is { } cached && now < cached.ExpiresAt) return cached.Config;

        var fields = await _load(ct);
        var config = FirestoreMappings.ToOvertimeLedgerConfig(fields);
        if (fields is not null && fields.TryGetValue("activeFrom", out var raw) && raw is not null && config.ActiveFrom is null)
            _logger.LogWarning("server_config/overtime_ledger: activeFrom ist kein Kalendertag yyyy-MM-dd und wird ignoriert.");
        _cache = new CacheEntry(config, now + CacheDuration);
        return config;
    }

    private static async Task<IDictionary<string, object>?> LoadAsync(FirestoreDb db, CancellationToken ct)
    {
        var snapshot = await db.Collection(Collection).Document(OvertimeLedgerDocumentId).GetSnapshotAsync(ct);
        return snapshot.Exists ? snapshot.ToDictionary() : null;
    }
}
