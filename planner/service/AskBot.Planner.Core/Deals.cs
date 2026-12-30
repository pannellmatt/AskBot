namespace AskBot.Planner.Core;

/// <summary>An item's state from a time until its next one. Quantity 0: none listed, so no price.</summary>
/// <param name="Watched">From Blizzard's hourly data, so it did hold until the next. Else from a scan, which only knows its own moment.</param>
public readonly record struct PriceAt(long At, long Low, long Median, int Quantity, bool Watched);

/// <summary>An item well under its usual price, and what is known about it at that time.</summary>
public sealed record Dip(long At, long Low, long Usual, double[] Signals, double LeaveADay, double AgainstLowest, double AgainstListed, double AgainstMedian,
    double LastDay, double AgainstWeek, int Dips);

/// <param name="After">The lowest prices seen 12 to 48 hours later, oldest first.</param>
public sealed record PastDip(Dip Dip, IReadOnlyList<(long At, long Low)> After)
{
    /// <summary>What buying it then and reselling in that time made: 0.1 is 10% after the auction house's cut. Null: no price seen before <paramref name="known"/>.</summary>
    public double? Result(long known = long.MaxValue)
    {
        var seen = After.Where(a => a.At < known).Select(a => (double)a.Low).ToList();
        return seen.Count == 0 ? null : Deals.Middle(seen) * (1 - Guesses.Undercut) * (1 - Guesses.AuctionCut) / Dip.Low - 1;
    }
}

/// <summary>Finds dips in an item's history, and what became of them.</summary>
public static class Deals
{
    private const long Hour = 3600, Day = 86400, Step = 6 * Hour, Stale = 26 * Hour;

    /// <summary>Resold between these many hours later.</summary>
    public const int From = 12, To = 48;

    /// <param name="series">Oldest first. Only what is up to <paramref name="at"/> is used.</param>
    /// <returns>Null: not a dip, or too little to go by.</returns>
    public static Dip? Look(IReadOnlyList<PriceAt> series, long at)
    {
        var end = Last(series, at);
        if (end < 0 || series[end] is not { Quantity: >= Guesses.DipListed, Low: >= Guesses.WorthALook, Median: > 0 } now || at - now.At > Stale) return null;
        List<(long, long)> lows = [.. series.Take(end + 1).Where(p => p.At > at - 32 * Day).Select(p => (p.At, p.Quantity > 0 ? p.Low : 0))];
        if (UsualPrice.From(lows, at) is not { } usual) return null;
        if (now.Low > usual.Copper * Guesses.DipUnder) return null;

        // Every six hours, so that scans and hourly data look alike.
        var past = new List<PriceAt>();
        for (var t = at - 30 * Day; t < at; t += Step)
        {
            if (Last(series, t) is >= 0 and var i && t - series[i].At <= Stale) past.Add(series[i] with { At = t });
        }

        var priced = past.Where(p => p is { Quantity: > 0, Low: > 0 }).ToList();
        if (priced.Count < 4) return null;
        double left = 0;
        for (var i = 1; i < past.Count; i++) left += Math.Max(0, past[i - 1].Quantity - past[i].Quantity);
        left += Math.Max(0, past[^1].Quantity - now.Quantity);
        var leave = left / Math.Max(1, (at - past[0].At) / (double)Day);

        // Earlier dips that came back to within 5% of usual, and peaks.
        int dips = 0, peaks = 0;
        bool low = false, high = false;
        foreach (var p in priced)
        {
            if (!low && p.Low < usual.Copper * 0.85) low = true;
            else if (low && p.Low >= usual.Copper * 0.95) (low, dips) = (false, dips + 1);
            if (!high && p.Low > usual.Copper * 1.15) (high, peaks) = (true, peaks + 1);
            else if (high && p.Low <= usual.Copper * 1.05) high = false;
        }

        var lowest = (double)now.Low / priced.Min(p => p.Low);
        var listed = now.Quantity / Math.Max(1.0, Middle(past.Select(p => (double)p.Quantity)));
        var median = (double)now.Median / usual.Copper;
        var recent = priced.Where(p => p.At > at - Day).Select(p => (double)p.Low).ToList();
        var lastDay = recent.Count == 0 ? 1 : Middle(recent) / usual.Copper;
        var week = (double)now.Low / (UsualPrice.From(lows, at, 7) ?? usual).Copper;
        double[] signals =
        [
            Math.Log((double)now.Low / usual.Copper), Math.Log(lowest), Math.Log(median), Math.Log(1 + leave), Math.Log(0.05 + leave / now.Quantity),
            Math.Log(now.Quantity), Math.Log(listed), Math.Log(lastDay), Math.Min(4, dips), Math.Min(4, peaks), Math.Log(week),
        ];
        return new Dip(at, now.Low, usual.Copper, signals, leave, lowest, listed, median, lastDay, week, dips);
    }

    /// <summary>Every dip in the history whose outcome is known by now.</summary>
    public static IEnumerable<PastDip> Past(IReadOnlyList<PriceAt> series, long now)
    {
        series = [.. series.Where(p => p.Quantity == 0 || p.Low > 0)];
        var last = long.MinValue / 2;
        foreach (var p in series)
        {
            var (from, to) = (p.At + From * Hour, Math.Min(now, p.At + To * Hour));
            if (p.At > now - Day) yield break;
            // Hourly rows of one item are nearly the same dip: one in six hours is enough. Scans are further apart, or few.
            if (p.At < last + (p.Watched ? Step : 1) || Look(series, p.At) is not { LeaveADay: >= Guesses.DipLeaves } dip) continue;
            // Scans count once each; hourly data every three hours, as its prices hold.
            List<(long At, long Low)> after = [.. series.Where(s => !s.Watched && s.Quantity > 0 && s.At >= from && s.At <= to).Select(s => (s.At, s.Low))];
            for (var t = from; t <= to; t += 3 * Hour)
            {
                if (Last(series, t) is >= 0 and var i && series[i] is { Watched: true, Quantity: > 0 } s && t - s.At <= Stale) after.Add((t, s.Low));
            }

            if (after.Count == 0) continue;
            last = p.At;
            yield return new PastDip(dip, after);
        }
    }

    /// <summary>The last state at or before a time; -1: none.</summary>
    private static int Last(IReadOnlyList<PriceAt> series, long at)
    {
        int lo = 0, hi = series.Count;
        while (lo < hi)
        {
            var mid = (lo + hi) / 2;
            if (series[mid].At <= at) lo = mid + 1;
            else hi = mid;
        }

        return lo - 1;
    }

    internal static double Middle(IEnumerable<double> values)
    {
        var sorted = values.Order().ToList();
        return sorted[sorted.Count / 2];
    }
}

/// <summary>The chance that a dip can be resold at a profit, learned from past dips (logistic regression).</summary>
public sealed class DealModel
{
    /// <summary>With fewer past dips than this to learn from, no chance is given.</summary>
    public const int Enough = 300;

    private double[] _mean = [], _spread = [], _weights = [];
    private double _base;

    /// <summary>How it did on days it had not seen, for each band of the chance it gave.</summary>
    /// <param name="Middle">The middle result; 0.1 is 10% profit.</param>
    /// <param name="Poor">A quarter did worse than this.</param>
    public sealed record Band(double From, int Dips, double Won, double Middle, double Poor);

    /// <param name="Days">Days tested, each by a model that knew only what was known before it.</param>
    public sealed record Record(int Learned, int Days, IReadOnlyList<Band> Bands);

    public Record Tested { get; private set; } = new(0, 0, []);

    public IReadOnlyList<double> Weights => _weights;

    /// <returns>Null with too few to learn from.</returns>
    public static DealModel? Learn(IReadOnlyList<PastDip> past)
    {
        // The newest are enough, and this has to run on a Raspberry Pi.
        past = [.. past.OrderByDescending(p => p.Dip.At).Take(40000)];
        if (Fit(past, long.MaxValue) is not { } model) return null;
        var tested = new List<(double Chance, double Result)>();
        var days = 0;
        foreach (var day in past.GroupBy(p => p.Dip.At / 86400).OrderByDescending(g => g.Key).Take(14))
        {
            // What was known when that day's first dip was seen.
            if (Fit(past, day.Min(p => p.Dip.At)) is not { } then) continue;
            days++;
            tested.AddRange(day.Select(p => (then.Chance(p.Dip), p.Result()!.Value)));
        }

        double[] from = [0.7, 0.6, 0.5, 0];
        model.Tested = new Record(past.Count, days, [.. from.Select((f, i) =>
        {
            var results = tested.Where(t => t.Chance >= f && (i == 0 || t.Chance < from[i - 1])).Select(t => t.Result).Order().ToList();
            return results.Count == 0 ? new Band(f, 0, 0, 0, 0)
                : new Band(f, results.Count, results.Count(r => r > 0) / (double)results.Count, results[results.Count / 2], results[results.Count / 4]);
        })]);
        return model;
    }

    /// <summary>The middle result of past dips given about this chance; null: not tested yet.</summary>
    public double? Typical(double chance) => Tested.Bands.First(b => chance >= b.From) is { Dips: > 0 } band ? band.Middle : null;

    public double Chance(Dip dip)
    {
        var sum = _base;
        for (var j = 0; j < _weights.Length; j++) sum += _weights[j] * Scale(dip.Signals[j], j);
        return 1 / (1 + Math.Exp(-sum));
    }

    /// <summary>In words, what speaks for a dip and what against, as far as the model learned that it matters.</summary>
    public (IReadOnlyList<string> Good, IReadOnlyList<string> Bad) Reasons(Dip d)
    {
        List<string> good = [], bad = [];
        var under = $"{Math.Round((1 - (double)d.Low / d.Usual) * 100)}% under usual";
        Add(0, under, "only " + under);
        Add(1, d.AgainstLowest <= 1 ? "its lowest price in a month" : d.AgainstLowest < 1.1 ? "close to its lowest in a month" : null,
            d.AgainstLowest > 1.1 ? $"was {Math.Round((1 - 1 / d.AgainstLowest) * 100)}% cheaper within the last month" : null);
        Add(2, d.AgainstMedian > 0.95 ? "most sellers still ask the usual price or more" : null, d.AgainstMedian < 0.85 ? "most sellers have dropped their price too" : null);
        Add(3, $"at least {Math.Round(d.LeaveADay):N0} leave the auction house a day", $"only about {Math.Round(d.LeaveADay):N0} leave the auction house a day");
        Add(6, d.AgainstListed < 0.8 ? "fewer listed than usual" : null, d.AgainstListed > 1.25 ? $"{d.AgainstListed:0.0} times as many listed as usual" : null);
        Add(7, d.LastDay > 0.95 ? "a sudden drop: near its usual price over the last day" : null, d.LastDay < 0.9 ? "already low for the last day" : null);
        Add(10, d.AgainstWeek < 0.8 ? $"{Math.Round((1 - d.AgainstWeek) * 100)}% under last week's price" : null, d.AgainstWeek > 0.95 ? "no cheaper than it was all last week" : null);
        Add(8, d.Dips > 0 ? d.Dips == 1 ? "dipped and came back once before" : $"dipped and came back {d.Dips} times before" : null, null);
        return (good, bad);

        void Add(int j, string? up, string? down)
        {
            var part = _weights[j] * Scale(d.Signals[j], j);
            if (part > 0.05 && up is not null) good.Add(up);
            if (part < -0.05 && down is not null) bad.Add(down);
        }
    }

    // Capped: one odd number mustn't decide it alone.
    private double Scale(double value, int j) => Math.Clamp((value - _mean[j]) / _spread[j], -3, 3);

    private static DealModel? Fit(IReadOnlyList<PastDip> all, long known)
    {
        var past = all.Select(p => (p.Dip, Result: p.Result(known))).Where(p => p.Result is not null).ToList();
        if (past.Count < Enough) return null;
        var n = past[0].Dip.Signals.Length;
        var m = new DealModel { _mean = new double[n], _spread = new double[n], _weights = new double[n] };
        for (var j = 0; j < n; j++)
        {
            m._mean[j] = past.Average(p => p.Dip.Signals[j]);
            var spread = Math.Sqrt(past.Average(p => Math.Pow(p.Dip.Signals[j] - m._mean[j], 2)));
            m._spread[j] = spread > 1e-9 ? spread : 1;
        }

        var x = past.Select(p => p.Dip.Signals.Select(m.Scale).ToArray()).ToArray();
        var step = new double[n];
        for (var round = 0; round < 300; round++)
        {
            Array.Clear(step);
            double total = 0;
            for (var i = 0; i < x.Length; i++)
            {
                var sum = m._base;
                for (var j = 0; j < n; j++) sum += m._weights[j] * x[i][j];
                var off = 1 / (1 + Math.Exp(-sum)) - (past[i].Result > 0 ? 1 : 0);
                total += off;
                for (var j = 0; j < n; j++) step[j] += off * x[i][j];
            }

            m._base -= total / x.Length;
            for (var j = 0; j < n; j++) m._weights[j] -= step[j] / x.Length + 0.01 * m._weights[j];
        }

        return m;
    }
}
