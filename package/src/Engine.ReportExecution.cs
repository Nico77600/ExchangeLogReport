// =============================================================================
//  Exchange Log Report - ordered CPU workers and estimated report-buffer budget
//  Author: Nicolas Fabert
// =============================================================================
using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.ExceptionServices;
using System.Threading.Tasks;

namespace ExchangeLogReport
{
    public static partial class ReportBuilder
    {
        sealed class Pending<T> { public Task<T> Task; public long Bytes; }

        // Database readers and output writers stay on the caller; only independent CPU work runs in parallel.
        static IEnumerable<TOut> OrderedWork<TIn, TOut>(IEnumerable<TIn> source, ReportRequest q, Func<TIn, long> estimate, Func<TIn, TOut> transform, long inputBytes = 0)
        {
            var pending = new Queue<Pending<TOut>>();
            long bytes = 0;
            try
            {
                foreach (var item in source)
                {
                    long cost = Math.Max(1, estimate(item));
                    while (pending.Count > 0 && (pending.Count >= q.EffectiveParallelism || cost > q.WorkingBudgetBytes - inputBytes - bytes))
                    {
                        var next = pending.Dequeue();
                        try { yield return next.Task.GetAwaiter().GetResult(); }
                        finally { bytes -= next.Bytes; q.Scratch.Working(inputBytes + bytes); }
                    }
                    if (q.EffectiveParallelism == 1)
                    {
                        q.Scratch.Working(inputBytes + cost);
                        try { yield return transform(item); }
                        finally { q.Scratch.Working(inputBytes); }
                    }
                    else
                    {
                        bytes += cost;
                        q.Scratch.Working(inputBytes + bytes);
                        pending.Enqueue(new Pending<TOut> { Bytes = cost, Task = Task.Run(() => transform(item)) });
                    }
                }
                while (pending.Count > 0)
                {
                    var next = pending.Dequeue();
                    try { yield return next.Task.GetAwaiter().GetResult(); }
                    finally { bytes -= next.Bytes; q.Scratch.Working(inputBytes + bytes); }
                }
            }
            finally
            {
                var all = Task.WhenAll(pending.Select(x => x.Task));
                try { all.GetAwaiter().GetResult(); }
                // The owning report surfaces these after the primary failure, including consumer failures.
                catch (Exception error)
                {
                    if (all.Exception != null) q.Scratch.WorkerFailures.AddRange(all.Exception.InnerExceptions);
                    else q.Scratch.WorkerFailures.Add(error);
                }
                finally { q.Scratch.Working(0); }
            }
        }
    }
}
