using WorkTimeManager.Api.Domain;
using WorkTimeManager.Api.Endpoints;

namespace WorkTimeManager.Api.Tests;

/// <summary>#536 Teil A4: Prüfung des Bodys von <c>POST /api/overtime/corrections</c> ohne Firestore.</summary>
public class OvertimeCorrectionRequestTests
{
    private const long Min = 60_000L;

    [Theory]
    [InlineData("", "invalid_json", null)]
    [InlineData("nicht json", "invalid_json", null)]
    [InlineData("[]", "invalid_json", null)]
    [InlineData("""{"date":"2026-12-09","amountMs":60000,"foo":1}""", "unknown_field", "foo")]
    [InlineData("""{"amountMs":60000}""", "invalid_date", "date")]
    [InlineData("""{"date":null,"amountMs":60000}""", "invalid_date", "date")]
    [InlineData("""{"date":"09.12.2026","amountMs":60000}""", "invalid_date", "date")]
    [InlineData("""{"date":"2026-02-30","amountMs":60000}""", "invalid_date", "date")]
    [InlineData("""{"date":"1999-12-31","amountMs":60000}""", "invalid_date", "date")]
    [InlineData("""{"date":"2101-01-01","amountMs":60000}""", "invalid_date", "date")]
    [InlineData("""{"date":20261209,"amountMs":60000}""", "invalid_date", "date")]
    [InlineData("""{"date":"2026-12-09"}""", "invalid_amount", null)]
    [InlineData("""{"date":"2026-12-09","amountMs":null,"targetBalanceMs":null}""", "invalid_amount", null)]
    [InlineData("""{"date":"2026-12-09","amountMs":60000,"targetBalanceMs":0}""", "invalid_amount", null)]
    [InlineData("""{"date":"2026-12-09","amountMs":0}""", "invalid_amount", "amountMs")]
    [InlineData("""{"date":"2026-12-09","amountMs":90000}""", "invalid_amount", "amountMs")]
    [InlineData("""{"date":"2026-12-09","amountMs":60000.5}""", "invalid_amount", "amountMs")]
    [InlineData("""{"date":"2026-12-09","amountMs":"60000"}""", "invalid_amount", "amountMs")]
    [InlineData("""{"date":"2026-12-09","amountMs":6000060000}""", "invalid_amount", "amountMs")]
    [InlineData("""{"date":"2026-12-09","amountMs":-6000060000}""", "invalid_amount", "amountMs")]
    [InlineData("""{"date":"2026-12-09","targetBalanceMs":30000}""", "invalid_amount", "targetBalanceMs")]
    [InlineData("""{"date":"2026-12-09","targetBalanceMs":6000060000}""", "invalid_amount", "targetBalanceMs")]
    [InlineData("""{"date":"2026-12-09","targetBalanceMs":true}""", "invalid_amount", "targetBalanceMs")]
    [InlineData("""{"date":"2026-12-09","amountMs":60000,"note":5}""", "invalid_note", "note")]
    public void Invalid_ReturnsCodeAndField(string json, string code, string? field)
    {
        var error = OvertimeCorrectionRequest.TryParse(json, out var input);

        Assert.NotNull(error);
        Assert.Equal((code, field), (error.Code, error.Field));
        Assert.Null(input);
    }

    [Fact]
    public void NoteLongerThan200AfterTrim_IsInvalid()
    {
        var json = $$"""{"date":"2026-12-09","amountMs":60000,"note":"  {{new string('x', 201)}}  "}""";

        var error = OvertimeCorrectionRequest.TryParse(json, out _);

        Assert.Equal(("invalid_note", "note"), (error?.Code, error?.Field));
    }

    [Fact]
    public void Amount_IsParsed_NoteTrimmed_LimitsInclusive()
    {
        var json = $$"""{"Date":"2026-12-09","AMOUNTMS":-6000000000,"note":"  {{new string('x', 200)}}  "}""";

        var error = OvertimeCorrectionRequest.TryParse(json, out var input);

        Assert.Null(error);
        Assert.Equal(new DateOnly(2026, 12, 9), input!.Date);
        Assert.Equal(-OvertimeLedgerRules.MaxCorrectionMinutes * Min, input.AmountMs);
        Assert.Null(input.TargetBalanceMs);
        Assert.Equal(200, input.Note!.Length);
    }

    [Theory]
    [InlineData("""{"date":"2026-12-09","targetBalanceMs":0}""", 0L)]
    [InlineData("""{"date":"2026-12-09","targetBalanceMs":-5400000,"note":"   ","amountMs":null}""", -5_400_000L)]
    public void TargetBalance_IsParsed_EmptyNoteIsNull(string json, long target)
    {
        var error = OvertimeCorrectionRequest.TryParse(json, out var input);

        Assert.Null(error);
        Assert.Equal(target, input!.TargetBalanceMs);
        Assert.Null(input.AmountMs);
        Assert.Null(input.Note);
    }

    [Theory]
    [InlineData(0, 0, 0)]
    [InlineData(90 * Min, 30 * Min, 60 * Min)]
    [InlineData(0, 90 * Min, -90 * Min)]
    [InlineData(60 * Min, 60 * Min - 30_000, 1 * Min)]   // halbe Minute: kaufmännisch von der Null weg
    [InlineData(60 * Min, 60 * Min + 30_000, -1 * Min)]
    [InlineData(60 * Min, 60 * Min - 29_999, 0)]
    public void DifferenceToTarget_RoundsToWholeMinutes(long target, long balance, long expected) =>
        Assert.Equal(expected, OvertimeLedgerRules.DifferenceToTarget(target, balance));
}
