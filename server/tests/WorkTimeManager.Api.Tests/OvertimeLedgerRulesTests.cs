using WorkTimeManager.Api.Domain;

namespace WorkTimeManager.Api.Tests;

/// <summary>#536: Berechtigung zur Umstellung (Plan 0.1) und Soll-Historie (Plan 1.5), ohne Firestore.</summary>
public class OvertimeLedgerRulesTests
{
    private static readonly DateOnly Day = new(2026, 12, 10);

    private static OvertimeLedgerConfig Config(bool enabled, DateOnly? activeFrom, params string[] testers) =>
        new(enabled, testers.ToHashSet(StringComparer.Ordinal), activeFrom);

    [Fact]
    public void Disabled_NobodyIsEligible()
    {
        Assert.Null(OvertimeLedgerConfig.Disabled.SourceFor("u1", Day));
        Assert.Null(Config(false, new DateOnly(2000, 1, 1), "u1").SourceFor("u1", Day));
    }

    [Fact]
    public void Tester_IsEligibleWithoutActiveFrom()
    {
        var config = Config(true, null, "u1");
        Assert.Equal("tester", config.SourceFor("u1", Day));
        Assert.Null(config.SourceFor("u2", Day));
    }

    [Theory]
    [InlineData(2027, 1, 19, null)]
    [InlineData(2027, 1, 20, "rollout")]
    [InlineData(2027, 2, 1, "rollout")]
    public void ActiveFrom_ComparesWithClientReferenceDay(int y, int m, int d, string? expected)
    {
        var config = Config(true, new DateOnly(2027, 1, 20));
        Assert.Equal(expected, config.SourceFor("u2", new DateOnly(y, m, d)));
    }

    [Fact]
    public void TesterWinsOverRollout()
    {
        var config = Config(true, new DateOnly(2027, 1, 20), "u1");
        Assert.Equal("tester", config.SourceFor("u1", new DateOnly(2027, 2, 1)));
    }

    private static readonly DateOnly Start = new(2026, 12, 1);
    private static readonly TargetPeriod Initial = new(Start, 40, [1, 2, 3, 4, 5]);

    [Fact]
    public void ApplyTargetChange_AppendsNewPeriod()
    {
        var result = OvertimeLedgerRules.ApplyTargetChange([Initial], Start, Day, 30, [5, 1, 2]);

        Assert.Equal(2, result.Count);
        Assert.Equal(Initial, result[0] with { Workdays = result[0].Workdays });
        Assert.Equal(Day, result[1].From);
        Assert.Equal(30, result[1].WeeklyTargetHours);
        Assert.Equal([1, 2, 5], result[1].Workdays);
    }

    [Fact]
    public void ApplyTargetChange_SameDayReplaces()
    {
        var first = OvertimeLedgerRules.ApplyTargetChange([Initial], Start, Day, 30, [1, 2, 3]);
        var second = OvertimeLedgerRules.ApplyTargetChange(first, Start, Day, 20, [1, 2]);

        Assert.Equal(2, second.Count);
        Assert.Equal(20, second[1].WeeklyTargetHours);
    }

    [Fact]
    public void ApplyTargetChange_UnchangedValues_KeepHistory()
    {
        var result = OvertimeLedgerRules.ApplyTargetChange([Initial], Start, Day, 40, [5, 4, 3, 2, 1]);
        Assert.True(OvertimeLedgerRules.SameHistory([Initial], result));
    }

    [Fact]
    public void ApplyTargetChange_BackToEarlierValue_OnSameDay_RemovesPeriod()
    {
        var changed = OvertimeLedgerRules.ApplyTargetChange([Initial], Start, Day, 30, [1, 2, 3]);
        var back = OvertimeLedgerRules.ApplyTargetChange(changed, Start, Day, 40, [1, 2, 3, 4, 5]);
        Assert.True(OvertimeLedgerRules.SameHistory([Initial], back));
    }

    [Fact]
    public void ApplyTargetChange_EarlierDate_DropsLaterPeriods()
    {
        var later = new TargetPeriod(new DateOnly(2026, 12, 20), 20, [1]);
        var result = OvertimeLedgerRules.ApplyTargetChange([Initial, later], Start, Day, 30, [1, 2]);

        Assert.Equal([Start, Day], result.Select(p => p.From));
    }

    [Fact]
    public void ApplyTargetChange_BeforeStartDate_ReplacesFromStartDate()
    {
        var result = OvertimeLedgerRules.ApplyTargetChange([Initial], Start, new DateOnly(2026, 11, 1), 30, [1]);

        var period = Assert.Single(result);
        Assert.Equal(Start, period.From);
        Assert.Equal(30, period.WeeklyTargetHours);
    }

    [Fact]
    public void ApplyTargetChange_EmptyHistory_CreatesPeriod()
    {
        var period = Assert.Single(OvertimeLedgerRules.ApplyTargetChange([], Start, Day, 38.5, [1, 2, 3, 4]));
        Assert.Equal(Day, period.From);
    }
}
