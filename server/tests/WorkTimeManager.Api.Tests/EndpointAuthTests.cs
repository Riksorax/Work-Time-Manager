using System.Net;
using System.Net.Http.Json;
using Microsoft.AspNetCore.Mvc.Testing;
using WorkTimeManager.Api.Contracts;

namespace WorkTimeManager.Api.Tests;

/// <summary>
/// Alle Geschäftslogik-Endpunkte müssen ohne gültiges Firebase-Token mit 401 antworten —
/// die Autorisierung greift vor dem Handler, daher ohne echte Firestore-Credentials testbar.
/// </summary>
public class EndpointAuthTests : IClassFixture<WebApplicationFactory<Program>>
{
    private readonly HttpClient _client;

    public EndpointAuthTests(WebApplicationFactory<Program> factory) => _client = factory.CreateClient();

    [Theory]
    [InlineData("/api/work-entries/2026/6")]
    [InlineData("/api/work-entries/2026/6/5")]
    [InlineData("/api/overtime")]
    [InlineData("/api/overtime?profileId=abc")]
    [InlineData("/api/overtime/balance?date=2026-12-09")]
    [InlineData("/api/overtime/balance?date=2026-12-09&tz=Europe/Berlin&profileId=abc")]
    [InlineData("/api/overtime/balance")]
    [InlineData("/api/overtime/corrections")]
    [InlineData("/api/overtime/corrections?profileId=abc")]
    [InlineData("/api/settings")]
    [InlineData("/api/profile")]
    [InlineData("/api/work-profiles")]
    [InlineData("/api/reports/daily/2026/6/5")]
    [InlineData("/api/reports/weekly/2026/6/5")]
    [InlineData("/api/reports/monthly/2026/6")]
    [InlineData("/api/reports/monthly/2026/6?date=2026-06-05&profileId=abc")]
    [InlineData("/api/reports/yearly/2026")]
    [InlineData("/api/reports/yearly/2026?profileId=abc")]
    [InlineData("/api/reports/trend/2026/11/14?granularity=week")]
    [InlineData("/api/reports/trend/2026/11/14?granularity=month&profileId=abc")]
    [InlineData("/api/reports/trend/2026/11/14")]
    [InlineData("/api/reports/yearly-comparison/2026")]
    [InlineData("/api/reports/yearly-comparison/2026?until=11-14")]
    [InlineData("/api/reports/yearly-comparison/2026?until=11-14&profileId=abc")]
    [InlineData("/api/reports/yearly-comparison/2026?profileId=abc")]
    [InlineData("/api/reports/home-office/2026")]
    [InlineData("/api/reports/home-office/2026?profileId=abc")]
    [InlineData("/api/reports/insights/2026/11/26?tz=Europe/Berlin")]
    [InlineData("/api/reports/insights/2026/11/26?tz=America/Los_Angeles&profileId=abc")]
    [InlineData("/api/reports/insights/2026/11/26")]
    public async Task Get_WithoutToken_ReturnsUnauthorized(string url)
    {
        var response = await _client.GetAsync(url);
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task PutWorkEntry_WithoutToken_ReturnsUnauthorized()
    {
        var entry = new WorkEntryDto { Id = "2026-06-05", Date = DateTimeOffset.UtcNow };
        var response = await _client.PutAsJsonAsync("/api/work-entries", entry);
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task DeleteWorkEntry_WithoutToken_ReturnsUnauthorized()
    {
        var response = await _client.DeleteAsync("/api/work-entries/2026/6/5");
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task PutOvertime_WithoutToken_ReturnsUnauthorized()
    {
        var overtime = new OvertimeDto { Minutes = 30 };
        var response = await _client.PutAsJsonAsync("/api/overtime", overtime);
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Theory]
    [InlineData("/api/overtime/corrections")]
    [InlineData("/api/overtime/corrections?profileId=abc")]
    public async Task PostOvertimeCorrection_WithoutToken_ReturnsUnauthorized(string url)
    {
        var response = await _client.PostAsJsonAsync(url, new { date = "2026-12-09", amountMs = 60_000 });
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Theory]
    [InlineData("/api/overtime/corrections/abc")]
    [InlineData("/api/overtime/corrections/abc?profileId=p2")]
    public async Task DeleteOvertimeCorrection_WithoutToken_ReturnsUnauthorized(string url)
    {
        var response = await _client.DeleteAsync(url);
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task PutSettings_WithoutToken_ReturnsUnauthorized()
    {
        var settings = new SettingsDto();
        var response = await _client.PutAsJsonAsync("/api/settings", settings);
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Theory]
    [InlineData("/api/settings")]
    [InlineData("/api/settings?profileId=abc")]
    public async Task PatchSettings_WithoutToken_ReturnsUnauthorized(string url)
    {
        var response = await _client.PatchAsJsonAsync(url, new SettingsPatchDto { WeeklyTargetHours = 38 });
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task PostWorkProfile_WithoutToken_ReturnsUnauthorized()
    {
        var response = await _client.PostAsJsonAsync("/api/work-profiles", new { name = "Zweitjob" });
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }

    [Fact]
    public async Task DeleteWorkProfile_WithoutToken_ReturnsUnauthorized()
    {
        var response = await _client.DeleteAsync("/api/work-profiles/some-id");
        Assert.Equal(HttpStatusCode.Unauthorized, response.StatusCode);
    }
}
