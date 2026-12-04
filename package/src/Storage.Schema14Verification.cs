#nullable enable
using System.Globalization;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport.Storage;

internal static partial class StorageRollupVerification
{
    /// <summary>
    /// Verification of the rows derived in schema 14 (the result columns of message_rollup, mail_stat_hour, smtp_tls_hour), by exact recomputation. Called on the staged copy, before the
    /// snapshot transaction of Verify; a mismatch throws StorageFailure (Failure(14)). The hourly statistics are compared with the recomputation of
    /// their rows (the statements of the engine), both ways, unless their queue is not empty (the rows that wait are counted by the next collection).
    /// </summary>
    private static void VerifySchema14Derived(SqliteConnection db, bool storedOrder)
    {
        VerifyMessageResults(db, storedOrder);
        VerifyDerivedHours(db, "mail_stat_hour", "mail_stat_dirty",
            "SELECT hour_ms,lower(server),direction,status,duration_class,size_class,n,bytes,duration_ms FROM mail_stat_hour",
            "WITH rec(h,s,dr,fam,dc,sc,n,b,du) AS (" + Store.MailStatRecomputeSql("") + ") SELECT h,lower(s),dr,fam,dc,sc,n,b,du FROM rec");
        VerifyDerivedHours(db, "smtp_tls_hour", "smtp_tls_dirty",
            "SELECT hour_ms,lower(server),direction,lower(connector),tls,cipher,kex,n FROM smtp_tls_hour",
            "WITH rec(h,s,dr,cn,tl,ci,kx,n) AS (" + Store.TlsRecomputeSql("") + ") SELECT h,lower(s),dr,lower(cn),tl,ci,kx,n FROM rec");
    }

    /// <summary>The family, the result, the sendings and the marks of every message equal the result of the model, recomputed from its events (the engine's check).</summary>
    private static void VerifyMessageResults(SqliteConnection db, bool storedOrder)
    {
        try
        {
            Store.VerifyResultsCore(sql =>
            {
                var command = db.CreateCommand();
                command.CommandText = sql;
                command.CommandTimeout = 0;
                return command;
            }, null, storedOrder);
        }
        catch (System.IO.InvalidDataException error)
        {
            throw new StorageFailure("InvalidMessageResults: derived rollup verification failed (" + error.Message + "); no destination was published.");
        }
    }

    private static void VerifyDerivedHours(SqliteConnection db, string table, string queue, string stored, string recomputed)
    {
        if (Count(db, "SELECT EXISTS(SELECT 1 FROM " + queue + ");") != 0) return;
        string rows = "SELECT COUNT(*) FROM (SELECT * FROM (" + stored + ") EXCEPT SELECT * FROM (" + recomputed + "));";
        string missing = "SELECT COUNT(*) FROM (SELECT * FROM (" + recomputed + ") EXCEPT SELECT * FROM (" + stored + "));";
        if (Count(db, rows) != 0 || Count(db, missing) != 0)
            throw new StorageFailure("InvalidMailStatistics: " + table + " differs from the rows it is derived from; no destination was published.");
    }

    private static long Count(SqliteConnection db, string sql)
    {
        using var command = db.CreateCommand();
        command.CommandText = sql;
        command.CommandTimeout = 0;
        return System.Convert.ToInt64(command.ExecuteScalar(), CultureInfo.InvariantCulture);
    }
}
