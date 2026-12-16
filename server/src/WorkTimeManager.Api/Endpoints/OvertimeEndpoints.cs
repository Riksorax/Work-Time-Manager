using System.Security.Claims;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Domain;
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

        MapCorrectionEndpoints(overtime);
        return group;
    }

    /// <summary>
    /// Korrekturbuchungen (#536 Teil A4, Plan 1.3): nur für umgestellte Profile (sonst 409 <c>ledger_inactive</c>), stellen
    /// nie um. Geschrieben wird nur über das Backend (Admin-SDK); die Rules sperren <c>overtime/ledger</c> für Clients.
    /// </summary>
    private static void MapCorrectionEndpoints(RouteGroupBuilder overtime)
    {
        overtime.MapGet("/corrections", async (
            string? profileId, ClaimsPrincipal user, OvertimeBalanceService service, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            return await service.GetCorrectionsAsync(uid, profileId, ct) is { } list
                ? Results.Ok(list)
                : LedgerInactive();
        })
        .Produces<IReadOnlyList<OvertimeCorrectionDto>>()
        .ProducesProblem(StatusCodes.Status409Conflict)
        .WithName("GetOvertimeCorrections");

        // Body selbst lesen, damit Typfehler und unbekannte Felder eine 400 mit code/field ergeben (wie PATCH /settings).
        overtime.MapPost("/corrections", async (
            HttpRequest request, string? profileId,
            ClaimsPrincipal user, OvertimeBalanceService service, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            using var reader = new StreamReader(request.Body);
            var body = await reader.ReadToEndAsync(ct);
            if (OvertimeCorrectionRequest.TryParse(body, out var input) is { } error)
                return CorrectionProblem(StatusCodes.Status400BadRequest, error);

            var result = await service.AddCorrectionAsync(uid, profileId, input!, ct);
            return result.Status switch
            {
                CorrectionAddStatus.Created => Results.Json(
                    new OvertimeCorrectionResultDto(result.Correction, result.Balance!),
                    statusCode: StatusCodes.Status201Created),
                CorrectionAddStatus.Unchanged => Results.Ok(new OvertimeCorrectionResultDto(null, result.Balance!)),
                CorrectionAddStatus.LedgerInactive => LedgerInactive(),
                CorrectionAddStatus.BeforeStart => CorrectionProblem(StatusCodes.Status400BadRequest, new(
                    OvertimeCorrectionError.BeforeStart, "date", "date liegt vor dem Stichtag des Saldos.")),
                CorrectionAddStatus.TooMany => CorrectionProblem(StatusCodes.Status400BadRequest, new(
                    OvertimeCorrectionError.TooManyCorrections, null,
                    $"Höchstens {OvertimeLedgerRules.MaxCorrections} Korrekturen je Profil.")),
                CorrectionAddStatus.AmountOutOfRange => CorrectionProblem(StatusCodes.Status400BadRequest, new(
                    OvertimeCorrectionError.InvalidAmount, "targetBalanceMs",
                    "Die Differenz zum aktuellen Saldo ist größer als 100 000 min.")),
                _ => ConcurrentUpdate(),
            };
        })
        .Accepts<CreateOvertimeCorrectionDto>("application/json")
        .Produces<OvertimeCorrectionResultDto>(StatusCodes.Status201Created)
        .Produces<OvertimeCorrectionResultDto>()
        .ProducesProblem(StatusCodes.Status400BadRequest)
        .ProducesProblem(StatusCodes.Status409Conflict)
        .WithName("CreateOvertimeCorrection");

        overtime.MapDelete("/corrections/{id}", async (
            string id, string? profileId, ClaimsPrincipal user, OvertimeBalanceService service, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            return await service.DeleteCorrectionAsync(uid, profileId, id, ct) switch
            {
                CorrectionDeleteStatus.Deleted => Results.NoContent(),
                CorrectionDeleteStatus.NotFound => CorrectionProblem(StatusCodes.Status404NotFound, new(
                    OvertimeCorrectionError.NotFound, null, "Korrektur nicht gefunden.")),
                CorrectionDeleteStatus.LedgerInactive => LedgerInactive(),
                _ => ConcurrentUpdate(),
            };
        })
        .Produces(StatusCodes.Status204NoContent)
        .ProducesProblem(StatusCodes.Status404NotFound)
        .ProducesProblem(StatusCodes.Status409Conflict)
        .WithName("DeleteOvertimeCorrection");
    }

    private static IResult LedgerInactive() => CorrectionProblem(StatusCodes.Status409Conflict, new(
        OvertimeCorrectionError.LedgerInactive, null,
        "Der Gleitzeit-Saldo dieses Profils ist noch nicht umgestellt; Korrekturen gibt es erst danach."));

    private static IResult ConcurrentUpdate() => CorrectionProblem(StatusCodes.Status409Conflict, new(
        OvertimeCorrectionError.ConcurrentUpdate, null,
        "Der Saldo wurde gleichzeitig geändert. Bitte erneut versuchen."));

    private static IResult CorrectionProblem(int status, OvertimeCorrectionError error) =>
        Results.Problem(
            statusCode: status,
            title: "Korrektur nicht möglich",
            detail: error.Message,
            extensions: new Dictionary<string, object?> { ["code"] = error.Code, ["field"] = error.Field });

    private static IResult BadRequest(string code, string detail) =>
        Results.Problem(
            statusCode: StatusCodes.Status400BadRequest,
            title: "Ungültige Anfrage",
            detail: detail,
            extensions: new Dictionary<string, object?> { ["code"] = code });
}
