using Google.Cloud.Firestore;
using Grpc.Core;
using WorkTimeManager.Api.Firestore.Documents;

namespace WorkTimeManager.Api.Firestore;

/// <summary>
/// Zugriff auf <c>users/{uid}[/profiles/{id}]/overtime/ledger</c> (#536). Liegt in der Collection <c>overtime</c>, damit
/// Profil- und Konto-Löschung es ohne Änderung mit erfassen.
/// </summary>
public sealed class OvertimeLedgerRepository(FirestoreDb db)
{
    public const string DocumentId = "ledger";

    internal DocumentReference LedgerDoc(string uid, string? profileId) =>
        ProfileScope.Collection(db, uid, "overtime", profileId).Document(DocumentId);

    public async Task<OvertimeLedgerDocument?> GetAsync(string uid, string? profileId, CancellationToken ct)
    {
        var snapshot = await LedgerDoc(uid, profileId).GetSnapshotAsync(ct);
        return snapshot.Exists ? snapshot.ConvertTo<OvertimeLedgerDocument>() : null;
    }

    /// <summary>
    /// Legt das Ledger an (Umstellung, Plan 1.1). <c>false</c>, wenn es schon existiert (parallele Umstellung von einem
    /// zweiten Gerät): dann gilt das vorhandene.
    /// </summary>
    public async Task<bool> TryCreateAsync(
        string uid, string? profileId, OvertimeLedgerDocument document, CancellationToken ct)
    {
        try
        {
            await LedgerDoc(uid, profileId).CreateAsync(document, ct);
            return true;
        }
        catch (RpcException ex) when (ex.StatusCode == StatusCode.AlreadyExists)
        {
            return false;
        }
    }

    /// <summary>Ersetzt die Soll-Historie im selben Batch wie das Settings-Update (Plan 1.5).</summary>
    public void AddTargetHistoryUpdate(
        WriteBatch batch, string uid, string? profileId, IReadOnlyList<Domain.TargetPeriod> history) =>
        batch.Update(LedgerDoc(uid, profileId), "targetHistory", FirestoreMappings.ToDocument(history));
}
