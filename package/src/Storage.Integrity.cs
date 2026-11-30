// Storage maintenance: the full verification of the integrity ledger (Database-Storage.cmd --verify-integrity).
// Author  : Nicolas Fabert
// Version : 3.1.0
//
// Reads every seal and every sealed mail-flow row again: the database is opened read-only and never changed, the process runs at a lower priority and Ctrl+C
// stops it. A copy made by --storage-copy carries the ledger as content (the row ids and the canonical digests survive VACUUM INTO, a repack and a
// migration), so the same command verifies the source and the copy.
#nullable enable
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text.Json;
using ExchangeLogReport;

namespace ExchangeLogReport.Storage;

internal static class StorageIntegrity
{
    private static readonly JsonSerializerOptions JsonOptions = new(JsonSerializerDefaults.Web) { WriteIndented = true };

    /// <summary>Exit code 0: every seal and range verifies. 2: something does not (the findings are in the JSON and on the error stream), or the database cannot be verified.</summary>
    public static int Run(StorageOptions options)
    {
        try
        {
            if (!File.Exists(options.Database)) throw new StorageFailure("The database does not exist.");
            if (Store.RequiresUpgrade(options.Database))
                throw new StorageFailure("This database was written by an earlier version and has no ledger yet: the first collection of this version starts it.");
            string? expected = null;
            if (options.PublicKey is not null)
            {
                expected = IntegrityLedger.KeyIdOfText(File.ReadAllText(options.PublicKey));
                if (expected is null) throw new StorageFailure("The public key file is not a public key (a PEM, or the base64 of a SubjectPublicKeyInfo).");
            }
            try { Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.BelowNormal; } catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { }
            using var store = new Store(options.Database, true, null);
            IntegrityVerification result = store.VerifyIntegrityInteractive(expected);
            var report = new
            {
                success = result.Valid, operation = "verifyintegrity", cancelled = result.Cancelled, seals = result.Seals, ranges = result.Ranges, rows = result.Rows,
                adoptedMessageEvents = result.AdoptedMessages, adoptedSmtpTransactions = result.AdoptedSmtp, seconds = Math.Round(result.Seconds, 1),
                findings = result.Findings.Select(f => new { code = f.Code, text = f.Text }).ToArray()
            };
            Console.WriteLine(JsonSerializer.Serialize(report, JsonOptions));
            if (!result.Valid)
            {
                foreach (IntegrityNote finding in result.Findings.Where(f => f.Code is not ("Adopted" or "ChainRestarted"))) Console.Error.WriteLine(finding.Text);
                if (result.Cancelled) Console.Error.WriteLine("The verification was stopped before the end.");
                return 2;
            }
            return 0;
        }
        catch (Exception error)
        {
            string message = error is StorageFailure ? error.Message : StorageCli.Describe(error);
            Console.Error.WriteLine("Storage operation failed: " + message);
            Console.WriteLine(JsonSerializer.Serialize(new { success = false, operation = "verifyintegrity", error = message }, JsonOptions));
            return 2;
        }
    }
}
