namespace AskBot.Planner.Core;

/// <summary>What an item's cheapest one usually costs: the middle over time of its lowest price in the last month.</summary>
/// <param name="Steady">It doesn't swing much, so being far from it means something.</param>
public readonly record struct UsualPrice(long Copper, bool Steady)
{
    private const long Hour = 3600, Day = 86400;

    /// <summary>How many were usually listed in the last week. Null: not known.</summary>
    public double? Listed { get; init; }

    /// <summary>The same for the last week and the last three days. Null: not known.</summary>
    public long? Week { get; init; }
    public long? Recent { get; init; }

    /// <summary>What to count on: the week's when it has been getting cheaper. The month's then missed by 43%, the week's by 21% (scans of a month).</summary>
    public long Fair => Math.Min(Copper, Week ?? Copper);

    /// <summary>
    /// Hardly any are left and the price has jumped: the next seller brings it back. 50 of 51 such crafts were cheaper within two days,
    /// and an hourly update can catch a gap that is gone by the next.
    /// </summary>
    public bool IsGap(long? lowest, int quantity) =>
        lowest is { } low && quantity > 0 && Listed >= Guesses.GapListed && quantity <= Listed * Guesses.GapSupply && low >= (Recent ?? Fair) * Guesses.FarOver;

    /// <summary>The middle over time of how many were listed in the last week. Null with under a day and a half of it.</summary>
    public static double? ListedFrom(IReadOnlyList<(long At, long Quantity)> counts, long now)
    {
        // One more than there were, as 0 stands for not known below.
        return From([.. counts.Select(c => (c.At, c.Quantity + 1))], now, 7)?.Copper - 1;
    }

    /// <param name="lows">Lowest prices, oldest first; each holds until the next. 0: none listed.</param>
    /// <returns>Null with under a day and a half of prices.</returns>
    public static UsualPrice? From(IReadOnlyList<(long At, long Low)> lows, long now, int days = 30)
    {
        // Not the last hours: a price that has just moved isn't the usual one yet.
        var held = Held(lows, now - days * Day, now - 6 * Hour);
        var total = held.Sum(h => h.For);
        if (total < 36 * Hour) return null;
        held.Sort();
        return new UsualPrice(At(0.5), At(0.75) < At(0.25) * Guesses.SteadySwing);

        long At(double share)
        {
            long seen = 0;
            return held.First(h => (seen += h.For) >= total * share).Low;
        }
    }

    /// <summary>The share of the last week, as far as it is known, that the lowest price was at least this. Null with under a day and a half of prices.</summary>
    public static double? ShareAtLeast(IReadOnlyList<(long At, long Low)> lows, long now, long price)
    {
        var held = Held(lows, now - 7 * Day, now);
        var total = held.Sum(h => h.For);
        return total < 36 * Hour ? null : held.Where(h => h.Low >= price).Sum(h => h.For) / (double)total;
    }

    private static List<(long Low, long For)> Held(IReadOnlyList<(long At, long Low)> lows, long from, long to)
    {
        var held = new List<(long Low, long For)>();
        for (var i = 0; i < lows.Count; i++)
        {
            var start = Math.Max(from, lows[i].At);
            // Between scans days apart nobody knows: a price counts for about a day at most.
            var end = Math.Min(Math.Min(to, i + 1 < lows.Count ? lows[i + 1].At : to), lows[i].At + 26 * Hour);
            if (lows[i].Low > 0 && end > start) held.Add((lows[i].Low, end - start));
        }

        return held;
    }
}
