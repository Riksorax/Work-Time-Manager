using Google.Cloud.Firestore;
using Microsoft.Extensions.Logging.Abstractions;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Tests;

/// <summary>
/// #536 Teil A4: Korrekturbuchungen in <see cref="OvertimeBalanceService"/> mit Fälschungen statt Firestore. Feste Uhr und
/// feste Offsets (+01:00 = Europe/Berlin im Dezember); nichts hängt von Datum oder Zone der Maschine ab.
/// </summary>
public class OvertimeCorrectionServiceTests
{
    private const string Uid = "user-1";
    private const long Min = 60_000L;
    private static readonly TimeSpan Berlin = TimeSpan.FromHours(1);

    /// <summary>Stichtag Di 01.12.2026, Bezugstag Mi 09.12.2026.</summary>
    private static readonly DateOnly Start = new(2026, 12, 1);
    private static readonly DateOnly Today = new(2026, 12, 9);

    private static readonly DateTimeOffset Now = new(2026, 12, 9, 20, 0, 0, Berlin);

    private readonly FakeOvertimeBalanceStore _store = new();
    private readonly FakeLedgerConfig _config = new(OvertimeLedgerConfig.Disabled);
    private readonly FixedTimeProvider _time = new(Now);

    private OvertimeBalanceService Service => new(_store, _config, _time, NullLogger<OvertimeBalanceService>.Instance);

    private static string K(string? profileId = null) => FakeOvertimeBalanceStore.Key(Uid, profileId);

    private static DateTimeOffset At(DateOnly day, int hour) => new(day.Year, day.Month, day.Day, hour, 0, 0, Berlin);

    /// <summary>Arbeitstag 8 h + <paramref name="extraHours"/> (Soll 40 h / 5 Tage = 8 h).</summary>
    private static WorkEntryDto Work(DateOnly day, int extraHours) => new()
    {
        Id = FirestoreMappings.DayString(day),
        Date = new DateTimeOffset(day.Year, day.Month, day.Day, 0, 0, 0, TimeSpan.Zero),
        WorkStart = At(day, 8),
        WorkEnd = At(day, 16 + extraHours),
    };

    private OvertimeLedgerDocument SeedLedger(int startMinutes = 0, string? profileId = null)
    {
        var doc = new OvertimeLedgerDocument
        {
            StartDate = FirestoreMappings.DayString(Start),
            StartMinutes = startMinutes,
            ActivatedAt = Timestamp.FromDateTimeOffset(At(Start, 7)),
            Source = "tester",
            TargetHistory = FirestoreMappings.ToDocument([new TargetPeriod(Start, 40, [1, 2, 3, 4, 5])]),
        };
        _store.Ledgers[K(profileId)] = doc;
        _store.Settings[K(profileId)] = new SettingsDto { WeeklyTargetHours = 40, Workdays = [1, 2, 3, 4, 5] };
        return doc;
    }

    private static OvertimeCorrectionData Data(string date, int minutes, DateTimeOffset createdAt, string? note = null) =>
        new() { Date = date, Minutes = minutes, Note = note, CreatedAt = Timestamp.FromDateTimeOffset(createdAt) };

    private static OvertimeCorrectionInput Amount(long ms, DateOnly? date = null, string? note = null) =>
        new(date ?? Today, ms, null, note);

    private static OvertimeCorrectionInput Target(long ms, DateOnly? date = null) => new(date ?? Today, null, ms, null);

    // ── Legacy-Profil: 409 ledger_inactive, nichts wird geschrieben ───────────────

    [Fact]
    public async Task LegacyProfile_ListAddDelete_AreInactive_AndNothingIsWritten()
    {
        _store.Legacy[K()] = new OvertimeDto { Minutes = 30 };
        _config.Config = new OvertimeLedgerConfig(true, new HashSet<string> { Uid }, null);

        var list = await Service.GetCorrectionsAsync(Uid, null, default);
        var add = await Service.AddCorrectionAsync(Uid, null, Amount(60 * Min), default);
        var delete = await Service.DeleteCorrectionAsync(Uid, null, "abc", default);

        Assert.Null(list);
        Assert.Equal(CorrectionAddStatus.LedgerInactive, add.Status);
        Assert.Equal(CorrectionDeleteStatus.LedgerInactive, delete);
        Assert.Empty(_store.Ledgers);
        Assert.Empty(_store.CorrectionWrites);
        Assert.Equal(0, _store.CreateAttempts);
        Assert.Equal(0, _config.Reads);
    }

    // ── Liste ───────────────────────────────────────────────────────────────────

    [Fact]
    public async Task List_IsSortedByDateThenCreatedAt_Descending()
    {
        var doc = SeedLedger();
        doc.Corrections["a"] = Data("2026-12-02", 30, At(Start, 9), "älter");
        doc.Corrections["b"] = Data("2026-12-05", -15, At(Start, 9));
        doc.Corrections["c"] = Data("2026-12-02", 45, At(Start, 10));
        doc.Corrections["kaputt"] = Data("05.12.2026", 99, At(Start, 11));

        var list = await Service.GetCorrectionsAsync(Uid, null, default);

        Assert.NotNull(list);
        Assert.Equal(["b", "c", "a"], list.Select(c => c.Id));
        var a = list[2];
        Assert.Equal(("2026-12-02", 30 * Min, "älter", At(Start, 9)), (a.Date, a.AmountMs, a.Note, a.CreatedAt));
    }

    [Fact]
    public async Task List_EmptyLedger_ReturnsEmptyList() =>
        Assert.Empty((await (SeedLedgerAndService()).GetCorrectionsAsync(Uid, null, default))!);

    private OvertimeBalanceService SeedLedgerAndService()
    {
        SeedLedger();
        return Service;
    }

    // ── Anlegen mit amountMs ────────────────────────────────────────────────────

    [Fact]
    public async Task AddAmount_WritesCorrection_AndReturnsBalanceIncludingIt()
    {
        SeedLedger(startMinutes: 100);
        _store.Entries[K()] = [Work(new DateOnly(2026, 12, 7), 1)];

        var result = await Service.AddCorrectionAsync(Uid, null, Amount(-90 * Min, note: "Abgleich"), default);

        Assert.Equal(CorrectionAddStatus.Created, result.Status);
        var (id, data) = Assert.Single(_store.CorrectionWrites);
        Assert.Equal(32, id.Length);
        Assert.Equal(("2026-12-09", -90, "Abgleich"), (data.Date, data.Minutes, data.Note));
        Assert.Equal(Now, data.CreatedAt.ToDateTimeOffset());
        Assert.Equal(new OvertimeCorrectionDto(id, "2026-12-09", -90 * Min, "Abgleich", Now), result.Correction);
        Assert.Equal("ledger", result.Balance!.Mode);
        Assert.Equal("2026-12-09", result.Balance.Date);
        Assert.Equal((100 + 60 - 90) * Min, result.Balance.BalanceMs);
        Assert.Equal(-90 * Min, result.Balance.CorrectionsMs);
    }

    [Fact]
    public async Task AddAmount_OnStartDate_IsAllowed_BeforeStartDate_IsRejected()
    {
        SeedLedger();

        var onStart = await Service.AddCorrectionAsync(Uid, null, Amount(15 * Min, Start), default);
        var before = await Service.AddCorrectionAsync(Uid, null, Amount(15 * Min, Start.AddDays(-1)), default);

        Assert.Equal(CorrectionAddStatus.Created, onStart.Status);
        Assert.Equal(CorrectionAddStatus.BeforeStart, before.Status);
        Assert.Single(_store.CorrectionWrites);
    }

    [Fact]
    public async Task Add_AtLimit_IsRejected_WithoutWriting()
    {
        var doc = SeedLedger();
        for (var i = 0; i < OvertimeLedgerRules.MaxCorrections; i++)
            doc.Corrections[$"c{i}"] = Data("2026-12-02", 1, At(Start, 9));

        var result = await Service.AddCorrectionAsync(Uid, null, Amount(Min), default);

        Assert.Equal(CorrectionAddStatus.TooMany, result.Status);
        Assert.Empty(_store.CorrectionWrites);
    }

    [Fact]
    public async Task AddAmount_InOtherProfile_TouchesOnlyThatProfile()
    {
        SeedLedger(profileId: "p2");

        var inDefault = await Service.AddCorrectionAsync(Uid, null, Amount(Min), default);
        var inP2 = await Service.AddCorrectionAsync(Uid, "p2", Amount(Min), default);

        Assert.Equal(CorrectionAddStatus.LedgerInactive, inDefault.Status);
        Assert.Equal(CorrectionAddStatus.Created, inP2.Status);
        Assert.Single(_store.Ledgers[K("p2")].Corrections);
        Assert.False(_store.Ledgers.ContainsKey(K()));
    }

    // ── „Saldo anpassen“ mit targetBalanceMs ────────────────────────────────────

    [Fact]
    public async Task AddTarget_BooksDifferenceToBalanceAtEndOfDate()
    {
        var doc = SeedLedger(startMinutes: 100);
        // Einträge: +60 (07.12.) und +120 (09.12., Bezugstag); Korrektur nach dem Bezugstag zählt nicht.
        _store.Entries[K()] = [Work(new DateOnly(2026, 12, 7), 1), Work(Today, 2)];
        doc.Corrections["vorher"] = Data("2026-12-03", -30, At(Start, 9));
        doc.Corrections["danach"] = Data("2026-12-10", 999, At(Start, 9));

        var result = await Service.AddCorrectionAsync(Uid, null, Target(200 * Min), default);

        // Saldo zum 09.12.: 100 + 60 + 120 − 30 = 250 min → Differenz −50 min.
        Assert.Equal(CorrectionAddStatus.Created, result.Status);
        Assert.Equal(-50 * Min, result.Correction!.AmountMs);
        Assert.Equal(-50, Assert.Single(_store.CorrectionWrites).Correction.Minutes);
        Assert.Equal(200 * Min, result.Balance!.BalanceMs);
        Assert.Equal(120 * Min, result.Balance.ReferenceDayMs);
    }

    [Fact]
    public async Task AddTarget_WithZeroDifference_WritesNothing_AndReturnsBalance()
    {
        SeedLedger(startMinutes: 100);
        _store.Entries[K()] = [Work(Today, 1)];

        var result = await Service.AddCorrectionAsync(Uid, null, Target(160 * Min), default);

        Assert.Equal(CorrectionAddStatus.Unchanged, result.Status);
        Assert.Null(result.Correction);
        Assert.Equal(160 * Min, result.Balance!.BalanceMs);
        Assert.Empty(_store.CorrectionWrites);
    }

    [Fact]
    public async Task AddTarget_DifferenceAboveLimit_IsRejected()
    {
        SeedLedger(startMinutes: -OvertimeLedgerRules.MaxCorrectionMinutes);

        var result = await Service.AddCorrectionAsync(Uid, null, Target(Min), default);

        Assert.Equal(CorrectionAddStatus.AmountOutOfRange, result.Status);
        Assert.Empty(_store.CorrectionWrites);
    }

    [Fact]
    public async Task AddTarget_BeforeStartDate_IsRejected()
    {
        SeedLedger();

        var result = await Service.AddCorrectionAsync(Uid, null, Target(0, Start.AddDays(-3)), default);

        Assert.Equal(CorrectionAddStatus.BeforeStart, result.Status);
    }

    // ── Parallele Buchungen ─────────────────────────────────────────────────────

    [Fact]
    public async Task AddTarget_ParallelBookingInBetween_RetriesWithFreshBalance_NothingIsLost()
    {
        var doc = SeedLedger(startMinutes: 100);
        var first = true;
        _store.BeforeCorrectionWrite = key =>
        {
            if (!first) return;
            first = false;
            // Ein zweites Gerät bucht +30 min, nachdem dieser Aufruf den Saldo gelesen hat.
            doc.Corrections["parallel"] = Data("2026-12-09", 30, Now);
            _store.Touch(key);
        };

        var result = await Service.AddCorrectionAsync(Uid, null, Target(160 * Min), default);

        Assert.Equal(CorrectionAddStatus.Created, result.Status);
        Assert.Equal(30 * Min, result.Correction!.AmountMs);       // 160 − (100 + 30), nicht 160 − 100
        Assert.Equal(2, _store.Ledgers[K()].Corrections.Count);
        Assert.Equal(160 * Min, result.Balance!.BalanceMs);
    }

    [Fact]
    public async Task Add_PersistentConflict_GivesUpAfterRetries()
    {
        SeedLedger();
        var attempts = 0;
        _store.BeforeCorrectionWrite = key =>
        {
            attempts++;
            _store.Touch(key);
        };

        var result = await Service.AddCorrectionAsync(Uid, null, Amount(Min), default);

        Assert.Equal(CorrectionAddStatus.Conflict, result.Status);
        Assert.Equal(OvertimeBalanceService.MaxCorrectionWriteAttempts, attempts);
        Assert.Empty(_store.CorrectionWrites);
    }

    [Fact]
    public async Task Add_LedgerDeletedInBetween_IsInactive()
    {
        SeedLedger();
        _store.BeforeCorrectionWrite = key => _store.Ledgers.Remove(key);

        var result = await Service.AddCorrectionAsync(Uid, null, Amount(Min), default);

        Assert.Equal(CorrectionAddStatus.LedgerInactive, result.Status);
    }

    // ── Löschen ─────────────────────────────────────────────────────────────────

    [Fact]
    public async Task Delete_RemovesCorrection_AndBalanceNoLongerContainsIt()
    {
        var doc = SeedLedger(startMinutes: 10);
        doc.Corrections["weg"] = Data("2026-12-05", 45, At(Start, 9));
        doc.Corrections["bleibt"] = Data("2026-12-06", 5, At(Start, 9));

        var status = await Service.DeleteCorrectionAsync(Uid, null, "weg", default);
        var balance = await Service.GetBalanceAsync(Uid, null, Today, OvertimeBalanceService.DefaultTimeZone, default);

        Assert.Equal(CorrectionDeleteStatus.Deleted, status);
        Assert.Equal(["weg"], _store.CorrectionDeletes);
        Assert.Equal(["bleibt"], doc.Corrections.Keys);
        Assert.Equal(15 * Min, balance.BalanceMs);
    }

    [Fact]
    public async Task Delete_UnknownId_IsNotFound_AndOtherProfileIsNotTouched()
    {
        SeedLedger();
        SeedLedger(profileId: "p2").Corrections["nur-p2"] = Data("2026-12-05", 45, At(Start, 9));

        var status = await Service.DeleteCorrectionAsync(Uid, null, "nur-p2", default);

        Assert.Equal(CorrectionDeleteStatus.NotFound, status);
        Assert.Empty(_store.CorrectionDeletes);
        Assert.Single(_store.Ledgers[K("p2")].Corrections);
    }

    [Fact]
    public async Task Delete_ParallelDeleteOfSameId_SecondIsNotFound()
    {
        var doc = SeedLedger();
        doc.Corrections["x"] = Data("2026-12-05", 45, At(Start, 9));
        var first = true;
        _store.BeforeCorrectionWrite = key =>
        {
            if (!first) return;
            first = false;
            doc.Corrections.Remove("x");   // anderes Gerät löscht zuerst
            _store.Touch(key);
        };

        var status = await Service.DeleteCorrectionAsync(Uid, null, "x", default);

        Assert.Equal(CorrectionDeleteStatus.NotFound, status);
    }
}
