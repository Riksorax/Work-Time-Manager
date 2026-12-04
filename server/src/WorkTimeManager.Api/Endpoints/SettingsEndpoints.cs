using System.Security.Claims;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Firestore;

namespace WorkTimeManager.Api.Endpoints;

internal static class SettingsEndpoints
{
    public static RouteGroupBuilder MapSettingsEndpoints(this RouteGroupBuilder group)
    {
        var settings = group.MapGroup("/settings").WithTags("Settings");

        settings.MapGet("/", async (
            string? profileId, ClaimsPrincipal user, SettingsRepository repo, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            return Results.Ok(await repo.GetAsync(uid, profileId, ct));
        })
        .WithName("GetSettings");

        settings.MapPut("/", async (
            SettingsDto dto, string? profileId,
            ClaimsPrincipal user, SettingsRepository repo, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            if (!FirestoreMappings.IsValidVacationDays(dto.VacationDaysPerYear))
                return Results.BadRequest("vacationDaysPerYear muss zwischen 0 und 366 liegen.");
            if (!FirestoreMappings.IsValidBundesland(dto.Bundesland))
                return Results.BadRequest("bundesland muss einer der 16 Bundesland-Werte, leer oder nicht gesetzt sein.");
            await repo.SaveAsync(uid, dto, profileId, ct);
            return Results.Ok(await repo.GetAsync(uid, profileId, ct));
        })
        .WithName("SaveSettings");

        // Teil-Update (#597): nur gesetzte Felder mergen. Body selbst lesen, damit unbekannte
        // Felder und Typfehler eine 400 mit Meldung ergeben (statt einer leeren Binding-400).
        settings.MapPatch("/", async (
            HttpRequest request, string? profileId,
            ClaimsPrincipal user, SettingsRepository repo, CancellationToken ct) =>
        {
            if (user.GetUid() is not { } uid) return Results.Unauthorized();
            using var reader = new StreamReader(request.Body);
            var body = await reader.ReadToEndAsync(ct);
            if (SettingsPatchRequest.TryParse(body, out var patch) is { } error)
            {
                return Results.Problem(
                    statusCode: StatusCodes.Status400BadRequest,
                    title: "Ungültiger Einstellungs-Patch",
                    detail: error.Message,
                    extensions: new Dictionary<string, object?> { ["code"] = error.Code, ["field"] = error.Field });
            }
            await repo.PatchAsync(uid, patch!, profileId, ct);
            return Results.Ok(await repo.GetAsync(uid, profileId, ct));
        })
        .Accepts<SettingsPatchDto>("application/json")
        .Produces<SettingsDto>()
        .ProducesProblem(StatusCodes.Status400BadRequest)
        .WithName("PatchSettings");

        return group;
    }
}
