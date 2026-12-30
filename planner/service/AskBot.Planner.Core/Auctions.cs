namespace AskBot.Planner.Core;

/// <summary>How long an auction has left, as Blizzard's API gives it.</summary>
public enum TimeLeft : byte { Short, Medium, Long, VeryLong }

/// <param name="Variant">The random-enchantment bonus ID; 0: none.</param>
/// <param name="Unit">Copper for one.</param>
public readonly record struct Auction(long Id, int Item, int Variant, int Quantity, long Unit, TimeLeft Left);

/// <summary>One item in one snapshot. Quantity 0: none listed any more, so no price.</summary>
/// <param name="Sold">Estimated sales since the snapshot before.</param>
/// <param name="Added">Newly listed since then.</param>
public readonly record struct ItemState(long Min, long Median, int Quantity, double Sold, int Added);

/// <summary>Turns an auction house's full list into one line per item, and estimates sales from what left it.</summary>
public static class AuctionReducer
{
    /// <summary>Further apart than this, too much happens unseen to estimate sales.</summary>
    public static readonly TimeSpan MaxGap = TimeSpan.FromHours(2);

    /// <summary>The least time an auction in this band still had. The game's usual limits: Forever's aren't confirmed.</summary>
    private static TimeSpan Least(TimeLeft left) => left switch
    {
        TimeLeft.VeryLong => TimeSpan.FromHours(12),
        TimeLeft.Long => TimeSpan.FromHours(2),
        TimeLeft.Medium => TimeSpan.FromMinutes(30),
        _ => TimeSpan.Zero,
    };

    /// <param name="before">The snapshot before, or null: then no sales or new listings are counted.</param>
    public static Dictionary<(int Item, int Variant), ItemState> Reduce(IReadOnlyList<Auction> now, IReadOnlyList<Auction>? before, TimeSpan gap)
    {
        var sold = new Dictionary<(int, int), double>();
        var added = new Dictionary<(int, int), int>();
        if (before is not null)
        {
            var current = now.ToDictionary(a => a.Id, a => a.Quantity);
            foreach (var a in before)
            {
                var units = current.TryGetValue(a.Id, out var left)
                    ? Math.Max(0, a.Quantity - left)
                    : a.Quantity * (Least(a.Left) > gap ? 1 - Guesses.CancelShare : Guesses.SoldShare);
                sold[(a.Item, a.Variant)] = sold.GetValueOrDefault((a.Item, a.Variant)) + units;
            }

            var known = before.Select(a => a.Id).ToHashSet();
            foreach (var a in now)
            {
                if (!known.Contains(a.Id)) added[(a.Item, a.Variant)] = added.GetValueOrDefault((a.Item, a.Variant)) + a.Quantity;
            }
        }

        var result = new Dictionary<(int, int), ItemState>();
        foreach (var group in now.GroupBy(a => (a.Item, a.Variant)))
        {
            var list = group.OrderBy(a => a.Unit).ToList();
            var total = list.Sum(a => a.Quantity);
            var seen = 0;
            var median = list.First(a => (seen += a.Quantity) * 2L >= total).Unit;
            result[group.Key] = new ItemState(list[0].Unit, median, total, sold.GetValueOrDefault(group.Key), added.GetValueOrDefault(group.Key));
        }

        foreach (var (key, units) in sold) result.TryAdd(key, new ItemState(0, 0, 0, units, 0));
        return result;
    }
}
