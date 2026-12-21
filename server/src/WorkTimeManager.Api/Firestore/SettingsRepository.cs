using Google.Cloud.Firestore;
using WorkTimeManager.Api.Contracts;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Firestore;

/// <summary>Zugriff auf <c>users/{uid}/settings/current</c>.</summary>
public sealed class SettingsRepository(FirestoreDb db)
{
    private DocumentReference SettingsDoc(string uid, string? profileId) =>
        ProfileScope.Collection(db, uid, "settings", profileId).Document("current");

    public async Task<SettingsDto> GetAsync(string uid, string? profileId, CancellationToken ct)
    {
        var snapshot = await SettingsDoc(uid, profileId).GetSnapshotAsync(ct);
        return snapshot.Exists
            ? FirestoreMappings.ToDto(snapshot.ConvertTo<SettingsDocument>())
            : new SettingsDto { VacationDaysPerYear = SettingsDto.DefaultVacationDaysPerYear };
    }

    /// <summary>
    /// Speichert die Einstellungen (PUT). <paramref name="alsoWrite"/> hängt weitere Schreibvorgänge an denselben Batch
    /// (Soll-Historie im Ledger, #536); ohne ihn und ohne Bundesland-Löschung ein einzelnes <c>SetAsync</c> wie bisher.
    /// </summary>
    public async Task SaveAsync(
        string uid, SettingsDto settings, string? profileId, CancellationToken ct, Action<WriteBatch>? alsoWrite = null)
    {
        var doc = SettingsDoc(uid, profileId);
        var document = FirestoreMappings.ToDocument(settings);
        var options = SetOptions.MergeFields(FirestoreMappings.SettingsMergeFields(settings));

        if (!FirestoreMappings.IsBundeslandDelete(settings) && alsoWrite is null)
        {
            await doc.SetAsync(document, options, ct);
            return;
        }

        var batch = db.StartBatch();
        batch.Set(doc, document, options);
        // bundesland "" = Feld entfernen (#279): MergeFields würde sonst null schreiben.
        if (FirestoreMappings.IsBundeslandDelete(settings))
            batch.Update(doc, new Dictionary<string, object> { ["bundesland"] = FieldValue.Delete });
        alsoWrite?.Invoke(batch);
        await batch.CommitAsync(ct);
    }

    /// <summary>
    /// Teil-Update (#597): schreibt nur die im Patch gesetzten Felder in einem einzigen
    /// Merge-Schreibvorgang (<c>SetOptions.MergeAll</c> auf genau diese Felder, ohne vorheriges Lesen).
    /// Alle anderen Felder bleiben unverändert; fehlt das Dokument, wird es mit diesen Feldern angelegt.
    /// <paramref name="alsoWrite"/> hängt weitere Schreibvorgänge an (Soll-Historie, #536), dann als ein Batch.
    /// </summary>
    public async Task PatchAsync(
        string uid, SettingsPatchDto patch, string? profileId, CancellationToken ct, Action<WriteBatch>? alsoWrite = null)
    {
        var doc = SettingsDoc(uid, profileId);
        var fields = FirestoreMappings.SettingsPatchFields(patch);
        if (alsoWrite is null)
        {
            await doc.SetAsync(fields, SetOptions.MergeAll, ct);
            return;
        }

        var batch = db.StartBatch();
        batch.Set(doc, fields, SetOptions.MergeAll);
        alsoWrite(batch);
        await batch.CommitAsync(ct);
    }
}
