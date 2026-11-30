// =============================================================================
//  Exchange Log Report - engine, portal: queues
// -----------------------------------------------------------------------------
//  Author  : Nicolas Fabert
//  Version : 3.1.0
//
//  The queue history in the portal: GET /api/queues (route registered in Engine.Serve.cs). It reads the history tables of the selection and
//  the stored mail events with the same code as the report (QueueHistory, Engine.ReportQueues.cs), so a report and the portal give the same
//  figures for the same period.
// =============================================================================
using System;
using System.Linq;

namespace ExchangeLogReport
{
    internal sealed partial class ServeRead
    {
        /// <summary>The queue history of the selection; the summary the report description carries when called by it.</summary>
        internal object Queues(ServeFilter f)
        {
            var zone = _options.Zone;
            var selection = new QueueHistory.Selection
            {
                From = f.From, To = f.To,
                Servers = f.Server == null ? new string[0] : new[] { f.Server },
                Known = SourceServers().ToArray(),
                LocalSeconds = ms => TimeUtil.ToLocalSeconds(ms, zone),
                Command = Command,
                // The page asks for this answer when it starts: the time in server is read over the last day of the selection only.
                TimeInServerDays = 1
            };
            return QueueHistory.Build(selection);
        }
    }
}
