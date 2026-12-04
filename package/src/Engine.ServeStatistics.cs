// =============================================================================
//  Exchange Log Report - engine, portal: mail statistics
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The mail statistics in the portal: GET /api/smtp/statistics (route registered in Engine.Serve.cs), which takes the parameters of every selection
//  and direction (Inbound, Outbound or Internal; Receive, Send and the spellings of the tracking log are accepted). The answer has the shape of
//  ext.mailStatistics of the report description. It is read from the hourly tables, so that the figures that need no scan are immediate; the delivery
//  times and sizes are exact below ExactRows messages, the domains and the refusal reasons are read from the rows below the row limits and left out
//  above them (the page then offers a report for the period). The description of the report asks for the summary of the tiles only.
// =============================================================================
using System;
using System.Collections.Generic;
using System.Globalization;

namespace ExchangeLogReport
{
    internal sealed partial class ServeRead
    {
        /// <summary>The messages whose delivery times and sizes are sorted for exact figures, the tracked messages a scan of domains may read, the transactions a scan of sessions and refusal reasons may read.</summary>
        internal const long StatisticsExactRows = 100000, StatisticsDomainRows = 300000, StatisticsTransactionRows = 300000;

        /// <summary>
        /// The statistics of the selection (at most ModuleSelectionDays); with summary, the tiles and the description only, which the report
        /// description carries for any selection.
        /// </summary>
        internal object MailStatistics(ServeFilter f, bool summary = false)
        {
            if (!summary) LimitSelection(f);
            int direction = StatisticsDirection(f.Direction);
            if (f.User != null) return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", "UserFilter" } };
            using (var c = Command("SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE name='mail_stat_dirty') AND (EXISTS(SELECT 1 FROM mail_stat_dirty) OR EXISTS(SELECT 1 FROM smtp_tls_dirty));"))
                if (Long(c.ExecuteScalar()) != 0) throw new ServeError(503, "MailStatPending", "A writable client committed rows that are not counted in the mail statistics yet; finish collection reconciliation first.");
            var q = new MailStatQuery
            {
                From = f.From, To = f.To, Servers = f.Server == null ? new string[0] : new[] { f.Server }, Direction = direction, Zone = _options.Zone, Summary = summary,
                ExactRowsMax = StatisticsExactRows, DomainRowsMax = StatisticsDomainRows, TransactionRowsMax = StatisticsTransactionRows, Cancel = _cancel, Edge = Edges(f.To).Only
            };
            return MailStatFigures.Compute(sql => Command(sql), q).Ext;
        }

        /// <summary>What the report description says of the mail statistics in the portal: whether they can be asked for, with no figure read.</summary>
        internal object MailStatisticsPresence(ServeFilter f)
        {
            if (f.User != null) return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", false }, { "reason", "UserFilter" } };
            using (var c = Command("SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE name='mail_stat_dirty') AND (EXISTS(SELECT 1 FROM mail_stat_dirty) OR EXISTS(SELECT 1 FROM smtp_tls_dirty));"))
                if (Long(c.ExecuteScalar()) != 0) throw new ServeError(503, "MailStatPending", "A writable client committed rows that are not counted in the mail statistics yet; finish collection reconciliation first.");
            return new Dictionary<string, object>(StringComparer.Ordinal) { { "available", true }, { "served", true } };
        }

        /// <summary>The direction of a request: -1 for none; the names the portal and the SMTP logs use are accepted in any letter case.</summary>
        internal static int StatisticsDirection(string text)
        {
            if (string.IsNullOrWhiteSpace(text)) return -1;
            switch (text.Trim().ToLowerInvariant())
            {
                case "inbound": case "incoming": case "receive": return Store.StatDirectionInbound;
                case "outbound": case "outgoing": case "send": case "originating": return Store.StatDirectionOutbound;
                case "internal": return Store.StatDirectionInternal;
                default: throw new ServeError(400, "InvalidDirection", "direction must be Inbound, Outbound or Internal.");
            }
        }
    }
}
