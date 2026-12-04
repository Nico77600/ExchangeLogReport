#nullable enable
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport.Storage;

internal static partial class StorageRollupVerification
{
    /// <summary>
    /// Verification of the rows derived in schema 15, by exact recomputation, on the staged copy and before the snapshot transaction of Verify. Schema 15
    /// has no derived row yet.
    /// </summary>
    private static void VerifySchema15Derived(SqliteConnection db)
    {
    }
}
