using Google.Cloud.Firestore;
using Microsoft.Extensions.Logging.Abstractions;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Firestore;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Tests;

/// <summary>#536 Teil A3: Mapping des Ledgers und des Steuerdokuments, Cache von <see cref="ServerConfigRepository"/>.</summary>
public class OvertimeLedgerMappingTests
{
    private static readonly DateTimeOffset Now = new(2026, 12, 9, 10, 0, 0, TimeSpan.Zero);

    [Fact]
    public void ToDomain_ConvertsMinutesAndSkipsInvalidDays()
    {
        var doc = new OvertimeLedgerDocument
        {
            StartDate = "2026-12-01",
            StartMinutes = -45,
            Corrections = new()
            {
                ["a"] = new OvertimeCorrectionData { Date = "2026-12-03", Minutes = 90, Note = "Abgleich" },
                ["b"] = new OvertimeCorrectionData { Date = "kaputt", Minutes = 5 },
            },
            TargetHistory =
            [
                new TargetPeriodData { From = "2026-12-10", WeeklyTargetHours = 30, Workdays = [1, 2, 3] },
                new TargetPeriodData { From = "2026-12-01", WeeklyTargetHours = 40, Workdays = [1, 2, 3, 4, 5] },
                new TargetPeriodData { From = "", WeeklyTargetHours = 1, Workdays = [1] },
            ],
        };

        var ledger = FirestoreMappings.ToDomain(doc);

        Assert.Equal(new DateOnly(2026, 12, 1), ledger.StartDate);
        Assert.Equal(-45 * 60_000L, ledger.StartBalanceMs);
        var correction = Assert.Single(ledger.Corrections);
        Assert.Equal(new OvertimeCorrection("a", new DateOnly(2026, 12, 3), 90 * 60_000L, "Abgleich"), correction);
        Assert.Equal([new DateOnly(2026, 12, 1), new DateOnly(2026, 12, 10)], ledger.TargetHistory.Select(p => p.From));
    }

    [Fact]
    public void ToDomain_InvalidStartDate_Throws()
    {
        Assert.Throws<InvalidOperationException>(() =>
            FirestoreMappings.ToDomain(new OvertimeLedgerDocument { StartDate = "2026-13-01" }));
    }

    [Fact]
    public void TargetHistory_RoundTrips()
    {
        IReadOnlyList<TargetPeriod> history =
            [new(new DateOnly(2026, 12, 9), 38.5, [1, 2, 3, 4]), new(new DateOnly(2026, 12, 1), 40, [1, 2, 3, 4, 5])];

        var docs = FirestoreMappings.ToDocument(history);

        Assert.Equal(["2026-12-01", "2026-12-09"], docs.Select(d => d.From));
        Assert.True(OvertimeLedgerRules.SameHistory(history, FirestoreMappings.ToDomain(docs)));
    }

    [Fact]
    public void ToLedgerDocument_FillsAllFields()
    {
        var activation = new OvertimeActivation(new DateOnly(2026, 12, 9), 40, -60, true);
        var legacy = new OvertimeDto { Minutes = 100, LastUpdated = Now.AddHours(-1) };
        var settings = new SettingsDto { WeeklyTargetHours = 35, Workdays = [5, 1] };

        var doc = FirestoreMappings.ToLedgerDocument(activation, legacy, settings, "rollout", Now);

        Assert.Equal(1, doc.Version);
        Assert.Equal("2026-12-09", doc.StartDate);
        Assert.Equal(40, doc.StartMinutes);
        Assert.Equal(-60, doc.StartAdjustmentMinutes);
        Assert.Equal(100, doc.LegacyMinutes);
        Assert.Equal(Timestamp.FromDateTimeOffset(Now.AddHours(-1)), doc.LegacyLastUpdated);
        Assert.Equal(Timestamp.FromDateTimeOffset(Now), doc.ActivatedAt);
        Assert.Equal("rollout", doc.Source);
        Assert.Empty(doc.Corrections);
        var period = Assert.Single(doc.TargetHistory);
        Assert.Equal(("2026-12-09", 35.0), (period.From, period.WeeklyTargetHours));
        Assert.Equal([1, 5], period.Workdays);
    }

    private static OvertimeBalanceResult Result(long balanceMs, DateTimeOffset? lastWorkEnd) => new(
        new DateOnly(2026, 12, 9), balanceMs, 1_800_000, new DateOnly(2026, 11, 20), 600_000, 5_400_000,
        [new DateOnly(2026, 12, 1)], [new OvertimeBalanceMonth("2026-11", 1, 2, 3)], lastWorkEnd);

    [Fact]
    public void ToDto_Ledger_UsesWireFormats()
    {
        var dto = FirestoreMappings.ToDto(Result(45_240_000, Now));

        Assert.Equal("ledger", dto.Mode);
        Assert.Equal("2026-12-09", dto.Date);
        Assert.Equal(45_240_000, dto.BalanceMs);
        Assert.Equal(1_800_000, dto.ReferenceDayMs);
        Assert.Equal("2026-11-20", dto.StartDate);
        Assert.Equal(600_000, dto.StartBalanceMs);
        Assert.Equal(5_400_000, dto.CorrectionsMs);
        Assert.Equal(["2026-12-01"], dto.OpenEntryDates);
        Assert.Equal(new OvertimeBalanceMonthDto("2026-11", 1, 2, 3), Assert.Single(dto.Months));
        Assert.Null(dto.LastUpdated);
    }

    [Fact]
    public void ToLegacyBalanceDto_UsesStoredBalance()
    {
        var dto = FirestoreMappings.ToLegacyBalanceDto(new OvertimeDto { Minutes = -7, LastUpdated = Now }, new DateOnly(2026, 12, 9));

        Assert.Equal(("legacy", "2026-12-09", -7 * 60_000L, 0L), (dto.Mode, dto.Date, dto.BalanceMs, dto.ReferenceDayMs));
        Assert.Null(dto.StartDate);
        Assert.Null(dto.StartBalanceMs);
        Assert.Empty(dto.Months);
        Assert.Empty(dto.OpenEntryDates);
        Assert.Equal(Now, dto.LastUpdated);
    }

    [Theory]
    [InlineData(90_000, 2)]      // 1,5 min → 2
    [InlineData(-90_000, -2)]    // −1,5 min → −2 (kaufmännisch)
    [InlineData(89_999, 1)]
    [InlineData(-60_000, -1)]
    public void ToOvertimeDto_RoundsToMinutes(long balanceMs, int expected)
    {
        Assert.Equal(expected, FirestoreMappings.ToOvertimeDto(Result(balanceMs, Now), Now.AddDays(-3)).Minutes);
    }

    [Fact]
    public void ToOvertimeDto_LastUpdated_FallsBackToActivatedAt()
    {
        Assert.Equal(Now, FirestoreMappings.ToOvertimeDto(Result(0, Now), Now.AddDays(-3)).LastUpdated);
        Assert.Equal(Now.AddDays(-3), FirestoreMappings.ToOvertimeDto(Result(0, null), Now.AddDays(-3)).LastUpdated);
    }

    // ── server_config/overtime_ledger ───────────────────────────────────────

    [Fact]
    public void Config_MissingDocument_IsDisabled()
    {
        Assert.Same(OvertimeLedgerConfig.Disabled, FirestoreMappings.ToOvertimeLedgerConfig(null));
    }

    [Fact]
    public void Config_ReadsAllFields()
    {
        var config = FirestoreMappings.ToOvertimeLedgerConfig(new Dictionary<string, object>
        {
            ["enabled"] = true,
            ["testerUids"] = new List<object> { "u1", " u2 ", 5L, "" },
            ["activeFrom"] = "2027-01-20",
        });

        Assert.True(config.Enabled);
        Assert.Equal(["u1", "u2"], config.TesterUids.Order());
        Assert.Equal(new DateOnly(2027, 1, 20), config.ActiveFrom);
    }

    [Theory]
    [InlineData("true")]
    [InlineData(1L)]
    public void Config_EnabledMustBeBoolTrue(object value)
    {
        var config = FirestoreMappings.ToOvertimeLedgerConfig(new Dictionary<string, object> { ["enabled"] = value });
        Assert.False(config.Enabled);
    }

    [Fact]
    public void Config_InvalidActiveFromAndTesters_AreIgnored()
    {
        var config = FirestoreMappings.ToOvertimeLedgerConfig(new Dictionary<string, object>
        {
            ["enabled"] = true,
            ["testerUids"] = "u1",
            ["activeFrom"] = Timestamp.FromDateTimeOffset(Now),
        });

        Assert.Empty(config.TesterUids);
        Assert.Null(config.ActiveFrom);
    }

    [Fact]
    public async Task ServerConfig_IsCachedForFiveMinutes_EvenWhenMissing()
    {
        var time = new FixedTimeProvider(Now);
        var loads = 0;
        IDictionary<string, object>? fields = null;
        var repo = new ServerConfigRepository(
            _ => { loads++; return Task.FromResult(fields); }, time, NullLogger<ServerConfigRepository>.Instance);

        Assert.False((await repo.GetOvertimeLedgerConfigAsync(default)).Enabled);
        fields = new Dictionary<string, object> { ["enabled"] = true };
        time.Now = Now.AddMinutes(4).AddSeconds(59);
        Assert.False((await repo.GetOvertimeLedgerConfigAsync(default)).Enabled);
        Assert.Equal(1, loads);

        time.Now = Now.AddMinutes(5);
        Assert.True((await repo.GetOvertimeLedgerConfigAsync(default)).Enabled);
        Assert.Equal(2, loads);
    }

    [Fact]
    public async Task ServerConfig_ReadErrorIsNotCached()
    {
        var calls = 0;
        var repo = new ServerConfigRepository(
            _ => ++calls == 1
                ? Task.FromException<IDictionary<string, object>?>(new InvalidOperationException("offline"))
                : Task.FromResult<IDictionary<string, object>?>(new Dictionary<string, object> { ["enabled"] = true }),
            new FixedTimeProvider(Now), NullLogger<ServerConfigRepository>.Instance);

        await Assert.ThrowsAsync<InvalidOperationException>(() => repo.GetOvertimeLedgerConfigAsync(default));
        Assert.True((await repo.GetOvertimeLedgerConfigAsync(default)).Enabled);
    }
}
