namespace AskBot.Planner.Core;

/// <summary>Crafting to sell to a vendor: the price never falls, so only the mats limit how many are worth making.</summary>
/// <param name="Crafts">How many until the next one's mats cost too much (or MostVendored).</param>
/// <param name="Mats">Copper a craft, on average over that many.</param>
/// <param name="Pays">What the vendor pays for one craft.</param>
/// <param name="Limit">The auction house mat that costs the most, and the price each at which a craft only breaks even. Null: every mat comes from vendors.</param>
/// <param name="Buy">Everything to buy for all of them.</param>
/// <param name="Make">What to make first, because buying it costs more.</param>
public sealed record VendorRun(int Crafts, double Mats, double Pays, (int Item, long Price)? Limit,
    IReadOnlyList<(int Item, int Count, bool Vendor)> Buy, IReadOnlyList<(int Item, int Count)> Make)
{
    private const int Deepest = 3;

    public double Profit => Pays - Mats;
    public double Total => Profit * Crafts;
    public bool Capped => Crafts >= Guesses.MostVendored;

    /// <param name="pays">What a vendor pays for one of the item.</param>
    /// <param name="own">What the same character can make, by item.</param>
    /// <param name="vendor">What a vendor sells a mat for without limit; null: none does.</param>
    /// <param name="listed">What is for sale of a mat, cheapest first.</param>
    /// <returns>Null: not even one is worth it.</returns>
    public static VendorRun? Of(Recipe recipe, double pays, IReadOnlyDictionary<int, Recipe> own,
        Func<int, long?> vendor, Func<int, IReadOnlyList<(long Unit, int Quantity)>> listed)
    {
        var back = pays * recipe.Made;
        var all = new Basket();
        Basket? first = null;
        var crafts = 0;
        while (crafts < Guesses.MostVendored)
        {
            var next = new Basket(all);
            if (!recipe.Mats.All(m => Add(next, m.Item, m.Count, 0))) break;
            var cost = next.Cost - all.Cost;
            if (back - cost < Math.Max(1, cost * Guesses.VendorMargin)) break;
            all = next;
            first ??= next;
            crafts++;
        }

        if (first is null) return null;
        (int, long)? limit = null;
        if (first.Bought.Where(b => !b.Key.Vendor).Select(b => (b.Key.Item, b.Value.Count, b.Value.Cost)).OrderByDescending(b => b.Cost).ToList() is [var dearest, ..])
        {
            limit = (dearest.Item, (long)Math.Floor((back - (first.Cost - dearest.Cost)) / dearest.Count));
        }

        return new VendorRun(crafts, (double)all.Cost / crafts, back, limit, [.. all.Bought.Select(b => (b.Key.Item, b.Value.Count, b.Key.Vendor))], [.. all.Made.Select(m => (m.Key, m.Value))]);

        // One at a time, each the cheapest way: a vendor, the next one listed, or made from its own mats.
        bool Add(Basket basket, int item, int count, int depth)
        {
            for (var i = 0; i < count; i++)
            {
                var shop = vendor(item);
                var rows = listed(item);
                var (row, used) = basket.At.GetValueOrDefault(item);
                long? auction = row < rows.Count ? rows[row].Unit : null;
                var fromVendor = shop is not null && !(auction < shop);
                var price = fromVendor ? shop : auction;
                if (depth < Deepest && own.TryGetValue(item, out var how) && how.Made == 1 && how.Item != recipe.Item)
                {
                    var made = new Basket(basket);
                    if (how.Mats.All(m => Add(made, m.Item, m.Count, depth + 1)) && (price is null || made.Cost - basket.Cost < price))
                    {
                        made.Made[item] = made.Made.GetValueOrDefault(item) + 1;
                        basket.Become(made);
                        continue;
                    }
                }

                if (price is not { } p) return false;
                if (!fromVendor) basket.At[item] = used + 1 >= rows[row].Quantity ? (row + 1, 0) : (row, used + 1);
                var (n, spent) = basket.Bought.GetValueOrDefault((item, fromVendor));
                basket.Bought[(item, fromVendor)] = (n + 1, spent + p);
                basket.Cost += p;
            }

            return true;
        }
    }

    /// <summary>The character who makes the most of it: one may know how to make a mat the others must buy. Null: worth it for none.</summary>
    public static (string Who, VendorRun Run)? Best(IEnumerable<(string Who, Recipe Recipe)> makers, double pays, Func<string, IReadOnlyDictionary<int, Recipe>> own,
        Func<int, long?> vendor, Func<int, IReadOnlyList<(long Unit, int Quantity)>> listed)
    {
        (string, VendorRun Run)? best = null;
        foreach (var (who, recipe) in makers)
        {
            if (Of(recipe, pays, own(who), vendor, listed) is { } run && run.Total >= Guesses.WorthVendoring && !(best?.Run.Total >= run.Total)) best = (who, run);
        }

        return best;
    }

    /// <summary>What has been bought so far, and how far down each item's listings that went.</summary>
    private sealed class Basket
    {
        public long Cost;
        public Dictionary<int, (int Row, int Used)> At = [];
        public Dictionary<(int Item, bool Vendor), (int Count, long Cost)> Bought = [];
        public Dictionary<int, int> Made = [];

        public Basket()
        {
        }

        public Basket(Basket from) => (Cost, At, Bought, Made) = (from.Cost, new(from.At), new(from.Bought), new(from.Made));

        public void Become(Basket other) => (Cost, At, Bought, Made) = (other.Cost, other.At, other.Bought, other.Made);
    }
}
