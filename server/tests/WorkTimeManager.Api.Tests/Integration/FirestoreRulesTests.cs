using System.Net;
using System.Text;
using System.Text.Json;
using Google.Cloud.Firestore;

namespace WorkTimeManager.Api.Tests.Integration;

/// <summary>
/// #536: <c>web/firestore.rules</c> gegen den Firestore-Emulator (ohne Emulator übersprungen). Lädt die Regeln selbst in
/// den Emulator und greift über die REST-API mit unsignierten Emulator-Tokens zu (wie ein Client); das Admin-SDK der
/// übrigen Tests umgeht die Regeln. Geprüft: <c>overtime/ledger</c> lesbar und löschbar für den Nutzer, aber nicht
/// anlegbar oder änderbar; <c>overtime/balance</c> weiter schreibbar; <c>server_config</c> für Clients gesperrt.
/// </summary>
[Collection(FirestoreEmulatorCollection.Name)]
public class FirestoreRulesTests(FirestoreEmulatorFixture fixture)
{
    private const string Project = FirestoreEmulatorFixture.ProjectId;
    private static readonly HttpClient Http = new();

    private static string NewUid() => $"user-{Guid.NewGuid():N}";

    private static string Host => Environment.GetEnvironmentVariable("FIRESTORE_EMULATOR_HOST")!;

    private static string DocUrl(string path) =>
        $"http://{Host}/v1/projects/{Project}/databases/(default)/documents/{path}";

    private async Task RequireEmulatorWithRules()
    {
        Skip.If(fixture.SkipReason is not null, fixture.SkipReason);
        var rules = await File.ReadAllTextAsync(Path.Combine(AppContext.BaseDirectory, "firestore.rules"));
        var body = JsonSerializer.Serialize(new { rules = new { files = new[] { new { name = "firestore.rules", content = rules } } } });
        using var response = await Http.PutAsync(
            $"http://{Host}/emulator/v1/projects/{Project}:securityRules",
            new StringContent(body, Encoding.UTF8, "application/json"));
        Assert.True(response.IsSuccessStatusCode, await response.Content.ReadAsStringAsync());
    }

    /// <summary>Unsigniertes Token, wie es der Emulator für Clients annimmt (<c>alg: none</c>).</summary>
    private static string Token(string uid)
    {
        static string B64(object value) => Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(value))
            .TrimEnd('=').Replace('+', '-').Replace('/', '_');
        var now = DateTimeOffset.UtcNow.ToUnixTimeSeconds();
        var header = B64(new Dictionary<string, object> { ["alg"] = "none", ["typ"] = "JWT" });
        var payload = B64(new Dictionary<string, object>
        {
            ["iss"] = $"https://securetoken.google.com/{Project}",
            ["aud"] = Project,
            ["iat"] = now,
            ["exp"] = now + 3600,
            ["auth_time"] = now,
            ["sub"] = uid,
            ["user_id"] = uid,
            ["firebase"] = new Dictionary<string, object>
            {
                ["sign_in_provider"] = "custom",
                ["identities"] = new Dictionary<string, object>(),
            },
        });
        return $"{header}.{payload}.";
    }

    private static async Task<HttpStatusCode> Send(HttpMethod method, string path, string uid)
    {
        using var request = new HttpRequestMessage(method, DocUrl(path));
        request.Headers.Authorization = new System.Net.Http.Headers.AuthenticationHeaderValue("Bearer", Token(uid));
        if (method == HttpMethod.Patch)
            request.Content = new StringContent("""{"fields":{"minutes":{"integerValue":"5"}}}""", Encoding.UTF8, "application/json");
        using var response = await Http.SendAsync(request);
        return response.StatusCode;
    }

    private Task SeedLedger(string path) =>
        fixture.Db!.Document(path).SetAsync(new Dictionary<string, object> { ["startDate"] = "2026-12-09", ["startMinutes"] = 0 });

    [SkippableTheory]
    [InlineData(null)]
    [InlineData("p2")]
    public async Task Ledger_OwnerCanReadAndDelete_ButNotCreateOrUpdate(string? profileId)
    {
        await RequireEmulatorWithRules();
        var uid = NewUid();
        var overtime = profileId is null ? $"users/{uid}/overtime" : $"users/{uid}/profiles/{profileId}/overtime";

        // Anlegen (kein Dokument vorhanden) verboten.
        Assert.Equal(HttpStatusCode.Forbidden, await Send(HttpMethod.Patch, $"{overtime}/ledger", uid));

        await SeedLedger($"{overtime}/ledger");
        Assert.Equal(HttpStatusCode.OK, await Send(HttpMethod.Get, $"{overtime}/ledger", uid));
        Assert.Equal(HttpStatusCode.Forbidden, await Send(HttpMethod.Get, $"{overtime}/ledger", NewUid()));
        Assert.Equal(HttpStatusCode.Forbidden, await Send(HttpMethod.Patch, $"{overtime}/ledger", uid));
        Assert.Equal(HttpStatusCode.Forbidden, await Send(HttpMethod.Delete, $"{overtime}/ledger", NewUid()));

        // Alter Saldo bleibt für Legacy-Clients schreibbar; Löschen (Mobile: Profil löschen) erlaubt.
        Assert.Equal(HttpStatusCode.OK, await Send(HttpMethod.Patch, $"{overtime}/balance", uid));
        Assert.Equal(HttpStatusCode.OK, await Send(HttpMethod.Delete, $"{overtime}/ledger", uid));
        Assert.False((await fixture.Db!.Document($"{overtime}/ledger").GetSnapshotAsync()).Exists);
    }

    [SkippableFact]
    public async Task ServerConfig_IsClosedForClients()
    {
        await RequireEmulatorWithRules();
        var uid = NewUid();
        await fixture.Db!.Document("server_config/overtime_ledger")
            .SetAsync(new Dictionary<string, object> { ["enabled"] = true }, SetOptions.MergeAll);

        Assert.Equal(HttpStatusCode.Forbidden, await Send(HttpMethod.Get, "server_config/overtime_ledger", uid));
        Assert.Equal(HttpStatusCode.Forbidden, await Send(HttpMethod.Patch, "server_config/overtime_ledger", uid));
        Assert.Equal(HttpStatusCode.Forbidden, await Send(HttpMethod.Delete, "server_config/overtime_ledger", uid));
    }
}
