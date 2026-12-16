using System.Security.Claims;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Firestore;

namespace WorkTimeManager.Api.Endpoints;

internal static class OvertimeEndpoints
{
    public sealed record SaveOvertimeRequest(int Minutes, bool? KeepLastUpdated = null);

    /// <summary>Fehler-Codes von <c>GET /api/overtime/balance</c> (Problem-Details, Feld <c>code</c>).</summary>
    internal const string InvalidDateCode = "invalid_date";
    internal const string InvalidTimeZoneCode = "invalid_tz";

    public static RouteGroupBuilder MapOvertimeEndpoints(this RouteGroupBuilder group)
    {
        var overtime = group.MapGroup("/overtime").WithTags("Overtime");

        // Nicht umgestellt: gespeicherter Saldo wie bisher; umgestellt: neu gerechnet (#536, F9).
        overtime.MapGet("/", async (
            string? profileId, ClaimsPrincipal user, OvertimeBalanceService service, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            return Results.Ok(await service.GetOvertimeAsync(uid, profileId, ct));
        })
        .WithName("GetOvertime");

        // Nicht umgestellt: speichern wie bisher; umgestellt: angenommen, nicht angewendet (#536, Entscheidung 4).
        overtime.MapPut("/", async (
            SaveOvertimeRequest request, string? profileId,
            ClaimsPrincipal user, OvertimeBalanceService service, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            return Results.Ok(await service.SaveOvertimeAsync(
                uid, profileId, request.Minutes, request.KeepLastUpdated == true, ct));
        })
        .WithName("SaveOvertime");

        // Saldo mit Stand und Verlauf (#536, Plan 1.3); einzige Stelle, die ein Profil umstellt.
        overtime.MapGet("/balance", async (
            string? date, string? tz, string? profileId,
            ClaimsPrincipal user, OvertimeBalanceService service, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            if (date is null || !FirestoreMappings.IsValidEffectiveDate(date))
                return BadRequest(InvalidDateCode, "date muss ein Kalendertag yyyy-MM-dd (2000-2100) sein.");
            var zone = OvertimeBalanceService.DefaultTimeZone;
            if (!string.IsNullOrEmpty(tz) && !ReportEndpoints.TryParseTimeZone(tz, out zone))
                return BadRequest(InvalidTimeZoneCode, "tz muss eine gültige IANA-Zeitzone sein (z. B. Europe/Berlin).");
            var day = FirestoreMappings.ParseDay(date)!.Value;
            return Results.Ok(await service.GetBalanceAsync(uid, profileId, day, zone, ct));
        })
        .Produces<OvertimeBalanceDto>()
        .ProducesProblem(StatusCodes.Status400BadRequest)
        .WithName("GetOvertimeBalance");

        return group;
    }

    private static IResult BadRequest(string code, string detail) =>
        Results.Problem(
            statusCode: StatusCodes.Status400BadRequest,
            title: "Ungültige Anfrage",
            detail: detail,
            extensions: new Dictionary<string, object?> { ["code"] = code });
}
