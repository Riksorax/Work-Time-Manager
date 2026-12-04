using System.Reflection;
using System.Text.Json;
using Google.Cloud.Firestore;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Endpoints;
using WorkTimeManager.Api.Firestore;

namespace WorkTimeManager.Api.Tests;

/// <summary>#597: Body-Prüfung und Merge-Felder von <c>PATCH /api/settings</c> (ohne Firestore).</summary>
public class SettingsPatchTests
{
    private static SettingsPatchDto ParseOk(string json)
    {
        var error = SettingsPatchRequest.TryParse(json, out var patch);
        Assert.Null(error);
        Assert.NotNull(patch);
        return patch;
    }

    private static SettingsPatchError ParseError(string json)
    {
        var error = SettingsPatchRequest.TryParse(json, out var patch);
        Assert.NotNull(error);
        Assert.Null(patch);
        return error;
    }

    // ── Merge-Felder je Kombination ──────────────────────────────────────────

    [Theory]
    [InlineData("""{"weeklyTargetHours":38.5}""", "weeklyTargetHours")]
    [InlineData("""{"workdays":[1,2,3]}""", "workdays")]
    [InlineData("""{"notificationsEnabled":false}""", "notificationsEnabled")]
    [InlineData("""{"notificationTime":"07:30"}""", "notificationTime")]
    [InlineData("""{"notificationDays":[]}""", "notificationDays")]
    [InlineData("""{"notifyWorkStart":true}""", "notifyWorkStart")]
    [InlineData("""{"notifyWorkEnd":false}""", "notifyWorkEnd")]
    [InlineData("""{"notifyBreaks":true}""", "notifyBreaks")]
    [InlineData("""{"vacationDaysPerYear":0}""", "vacationDaysPerYear")]
    [InlineData("""{"bundesland":"bayern"}""", "bundesland")]
    [InlineData("""{"showWorkLocationOnDashboard":false}""", "showWorkLocationOnDashboard")]
    [InlineData("""{"showHomeOfficeOnDashboard":false}""", "showHomeOfficeOnDashboard")]
    public void SingleField_MergesOnlyThatField(string json, string field)
    {
        var fields = FirestoreMappings.SettingsPatchFields(ParseOk(json));
        Assert.Equal([field], fields.Keys);
    }

    [Fact]
    public void SeveralFields_MergeExactlyThoseWithValues()
    {
        var fields = FirestoreMappings.SettingsPatchFields(ParseOk(
            """{"weeklyTargetHours":30,"workdays":[1,2,3,4],"vacationDaysPerYear":25,"effectiveDate":"2026-12-04"}"""));

        Assert.Equal(["vacationDaysPerYear", "weeklyTargetHours", "workdays"], fields.Keys.Order());
        Assert.Equal(30d, fields["weeklyTargetHours"]);
        Assert.Equal(new List<int> { 1, 2, 3, 4 }, fields["workdays"]);
        Assert.Equal(25, fields["vacationDaysPerYear"]);
    }

    [Fact]
    public void FalseAndZero_AreSetValues_NotOmitted()
    {
        var fields = FirestoreMappings.SettingsPatchFields(ParseOk(
            """{"notificationsEnabled":false,"weeklyTargetHours":0,"vacationDaysPerYear":0}"""));

        Assert.Equal(false, fields["notificationsEnabled"]);
        Assert.Equal(0d, fields["weeklyTargetHours"]);
        Assert.Equal(0, fields["vacationDaysPerYear"]);
    }

    [Fact]
    public void NullValue_CountsAsNotSet()
    {
        var fields = FirestoreMappings.SettingsPatchFields(ParseOk("""{"bundesland":null,"notifyBreaks":true}"""));
        Assert.Equal(["notifyBreaks"], fields.Keys);
    }

    [Fact]
    public void EmptyBundesland_DeletesField()
    {
        var fields = FirestoreMappings.SettingsPatchFields(ParseOk("""{"bundesland":""}"""));
        Assert.Same(FieldValue.Delete, fields["bundesland"]);
    }

    [Fact]
    public void EffectiveDate_IsNotWritten()
    {
        var patch = ParseOk("""{"workdays":[1],"effectiveDate":"2026-12-04"}""");
        Assert.Equal("2026-12-04", patch.EffectiveDate);
        Assert.DoesNotContain("effectiveDate", FirestoreMappings.SettingsPatchFields(patch).Keys);
    }

    [Fact]
    public void FieldNames_AreCaseInsensitiveLikePut()
    {
        var fields = FirestoreMappings.SettingsPatchFields(ParseOk("""{"WeeklyTargetHours":20}"""));
        Assert.Equal(20d, fields["weeklyTargetHours"]);
    }

    /// <summary>Drift: jedes Feld von <see cref="SettingsDto"/> muss per PATCH änderbar sein.</summary>
    [Fact]
    public void KnownFields_CoverAllSettingsDtoFieldsPlusEffectiveDate()
    {
        var expected = typeof(SettingsDto).GetProperties(BindingFlags.Public | BindingFlags.Instance)
            .Select(p => JsonNamingPolicy.CamelCase.ConvertName(p.Name))
            .Append("effectiveDate")
            .Order();
        Assert.Equal(expected, SettingsPatchRequest.KnownFields.Order());
    }

    // ── Fehlerfälle ──────────────────────────────────────────────────────────

    [Theory]
    [InlineData("")]
    [InlineData("   ")]
    [InlineData("{")]
    [InlineData("null")]
    [InlineData("[]")]
    [InlineData("42")]
    public void NotAJsonObject_IsInvalidJson(string json)
    {
        Assert.Equal(SettingsPatchError.InvalidJson, ParseError(json).Code);
    }

    [Theory]
    [InlineData("{}")]
    [InlineData("""{"bundesland":null}""")]
    [InlineData("""{"effectiveDate":"2026-12-04"}""")]
    public void NoSettingsField_IsEmptyPatch(string json)
    {
        Assert.Equal(SettingsPatchError.EmptyPatch, ParseError(json).Code);
    }

    [Theory]
    [InlineData("""{"weeklyTargetHours":40,"foo":1}""", "foo")]
    [InlineData("""{"workdaysPerWeek":5}""", "workdaysPerWeek")]
    [InlineData("""{"isPremium":true}""", "isPremium")]
    public void UnknownField_IsRejectedWithName(string json, string field)
    {
        var error = ParseError(json);
        Assert.Equal(SettingsPatchError.UnknownField, error.Code);
        Assert.Equal(field, error.Field);
        Assert.Contains(field, error.Message);
    }

    [Theory]
    [InlineData("""{"weeklyTargetHours":"viel"}""", "weeklyTargetHours")]
    [InlineData("""{"workdays":"1,2"}""", "workdays")]
    [InlineData("""{"workdays":[1.5]}""", "workdays")]
    [InlineData("""{"notificationsEnabled":"ja"}""", "notificationsEnabled")]
    [InlineData("""{"vacationDaysPerYear":2.5}""", "vacationDaysPerYear")]
    [InlineData("""{"bundesland":5}""", "bundesland")]
    public void WrongType_IsInvalidValueWithField(string json, string field)
    {
        var error = ParseError(json);
        Assert.Equal(SettingsPatchError.InvalidValue, error.Code);
        Assert.Equal(field, error.Field);
    }

    [Theory]
    [InlineData("""{"weeklyTargetHours":-0.5}""", "weeklyTargetHours")]
    [InlineData("""{"weeklyTargetHours":168.01}""", "weeklyTargetHours")]
    [InlineData("""{"workdays":[]}""", "workdays")]
    [InlineData("""{"workdays":[0,1]}""", "workdays")]
    [InlineData("""{"workdays":[1,8]}""", "workdays")]
    [InlineData("""{"workdays":[1,1,2]}""", "workdays")]
    [InlineData("""{"notificationTime":"7:30"}""", "notificationTime")]
    [InlineData("""{"notificationTime":"24:00"}""", "notificationTime")]
    [InlineData("""{"notificationTime":"12:60"}""", "notificationTime")]
    [InlineData("""{"notificationTime":"12-30"}""", "notificationTime")]
    [InlineData("""{"notificationDays":[2,2]}""", "notificationDays")]
    [InlineData("""{"notificationDays":[7,8]}""", "notificationDays")]
    [InlineData("""{"vacationDaysPerYear":-1}""", "vacationDaysPerYear")]
    [InlineData("""{"vacationDaysPerYear":367}""", "vacationDaysPerYear")]
    [InlineData("""{"bundesland":"Bayern"}""", "bundesland")]
    [InlineData("""{"bundesland":"atlantis"}""", "bundesland")]
    [InlineData("""{"workdays":[1],"effectiveDate":"04.12.2026"}""", "effectiveDate")]
    [InlineData("""{"workdays":[1],"effectiveDate":"2026-02-30"}""", "effectiveDate")]
    [InlineData("""{"workdays":[1],"effectiveDate":"1999-12-31"}""", "effectiveDate")]
    [InlineData("""{"workdays":[1],"effectiveDate":"2101-01-01"}""", "effectiveDate")]
    [InlineData("""{"workdays":[1],"effectiveDate":"2026-12-04T00:00:00Z"}""", "effectiveDate")]
    public void OutOfRange_IsInvalidValueWithField(string json, string field)
    {
        var error = ParseError(json);
        Assert.Equal(SettingsPatchError.InvalidValue, error.Code);
        Assert.Equal(field, error.Field);
    }

    [Fact]
    public void OneInvalidField_RejectsWholePatch()
    {
        var error = ParseError("""{"notifyBreaks":true,"workdays":[9]}""");
        Assert.Equal("workdays", error.Field);
    }

    // ── Grenzwerte gültig ────────────────────────────────────────────────────

    [Theory]
    [InlineData("""{"weeklyTargetHours":0}""")]
    [InlineData("""{"weeklyTargetHours":168}""")]
    [InlineData("""{"workdays":[7,1,3]}""")]
    [InlineData("""{"workdays":[1,2,3,4,5,6,7]}""")]
    [InlineData("""{"notificationTime":"00:00"}""")]
    [InlineData("""{"notificationTime":"23:59"}""")]
    [InlineData("""{"notificationDays":[1,2,3,4,5,6,7]}""")]
    [InlineData("""{"vacationDaysPerYear":366}""")]
    [InlineData("""{"bundesland":"nordrheinWestfalen"}""")]
    [InlineData("""{"notifyBreaks":true,"effectiveDate":"2000-01-01"}""")]
    [InlineData("""{"notifyBreaks":true,"effectiveDate":"2100-12-31"}""")]
    [InlineData("""{"notifyBreaks":true,"effectiveDate":"2028-02-29"}""")]
    public void BoundaryValues_AreAccepted(string json)
    {
        ParseOk(json);
    }
}
