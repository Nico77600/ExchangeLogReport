// =============================================================================
//  Exchange Log Report - engine, part 2d: what the protection of the data folder needs from the database
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  RecentCollectorAccounts: the accounts of the last runs that collected, so that the host keeps their entry when it sets the permissions of the
//  data folder back. The account of a run is recorded as a security identifier (the host passes it); the runs of earlier versions hold DOMAIN\name.
//  Read-only, no upgrade, no write: an account that cannot read the folder gets an empty list.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.Data.Sqlite;

namespace ExchangeLogReport
{
    public sealed partial class Store
    {
        /// <summary>The distinct accounts of the last runs that collected (at most count runs), most recent first; empty when the database cannot be read.</summary>
        public static string[] RecentCollectorAccounts(string path, int count)
        {
            var accounts = new List<string>();
            try
            {
                var builder = new SqliteConnectionStringBuilder { DataSource = SqlitePath(path), Mode = SqliteOpenMode.ReadOnly, Cache = SqliteCacheMode.Private, Pooling = false };
                using (var connection = new SqliteConnection(builder.ToString()))
                {
                    connection.Open();
                    using (var c = connection.CreateCommand())
                    {
                        c.CommandText = "SELECT account FROM run WHERE (mode='Collect' OR files>0) AND status IN('Completed','Incomplete') AND account IS NOT NULL AND account<>'' ORDER BY id DESC LIMIT @n;";
                        c.Parameters.AddWithValue("@n", Math.Max(1, count));
                        using (var r = c.ExecuteReader())
                            while (r.Read()) { string account = r.GetString(0); if (!accounts.Contains(account, StringComparer.OrdinalIgnoreCase)) accounts.Add(account); }
                    }
                }
            }
            catch (SqliteException) { }
            return accounts.ToArray();
        }
    }
}
