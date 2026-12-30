namespace AskBot.Planner.Core;

/// <param name="Made">How many one craft makes.</param>
public sealed record Recipe(int Item, int Made, string Name, IReadOnlyList<(int Item, int Count)> Mats);

/// <summary>A character's profession, with the recipes AskBot has seen in its window.</summary>
public sealed record Crafter(string Name, string Profession, int Rank, IReadOnlyList<Recipe> Recipes);

/// <summary>Which professions make an item, learn from it, or use it.</summary>
public sealed class Trades
{
    public const string Materials = "Materials", Other = "Everything else";

    private readonly Dictionary<int, SortedSet<string>> _made = [], _taught = [], _used = [];

    public IReadOnlyList<string> Names { get; }

    public Trades(IEnumerable<(string Profession, int Item, int Teacher, IReadOnlyList<int> Mats)> recipes)
    {
        var names = new SortedSet<string>();
        foreach (var r in recipes)
        {
            names.Add(r.Profession);
            Add(_made, r.Item);
            Add(_taught, r.Teacher);
            foreach (var m in r.Mats) Add(_used, m);

            void Add(Dictionary<int, SortedSet<string>> to, int item)
            {
                if (item <= 0) return;
                if (!to.TryGetValue(item, out var set)) to[item] = set = [];
                set.Add(r.Profession);
            }
        }

        Names = [.. names];
    }

    /// <summary>The one heading an item goes under: the profession that makes it or learns from it, else Materials or Other.</summary>
    public string Group(int item) => _made.GetValueOrDefault(item)?.Min ?? _taught.GetValueOrDefault(item)?.Min ?? (_used.ContainsKey(item) ? Materials : Other);

    /// <summary>Made, learned from or used by any of these professions.</summary>
    public bool Any(int item, IReadOnlySet<string> professions) =>
        new[] { _made, _taught, _used }.Any(d => d.TryGetValue(item, out var set) && set.Overlaps(professions));
}

/// <summary>What one craft would bring, with all its mats bought.</summary>
/// <param name="Make">How many crafts: your share of a day's sales, as far as the mats for sale go.</param>
/// <param name="Mats">Copper a craft, on average over that many.</param>
/// <param name="Now">Profit a craft at today's lowest price; null: none listed.</param>
/// <param name="Usual">Profit a craft at the usual price.</param>
/// <param name="Low">At most half as many listed as usual.</param>
/// <param name="Rise">Today's lowest price against last week's: 0.2 is 20% up.</param>
public sealed record CraftOffer(int Make, double Mats, double? Now, double Usual, bool Low, double? Rise)
{
    /// <summary>The lower of the two: a price that jumped soon comes down again.</summary>
    public double Safe => Math.Min(Now ?? Usual, Usual);

    public bool Pays => Safe > 0 && Safe >= Mats * Guesses.CraftMargin && Safe * Make >= Guesses.WorthCrafting;
    /// <summary>Up on last week and over the usual price: such prices came down again.</summary>
    public bool Rising => Rise >= Guesses.RisingPrice && Now > Usual;

    /// <param name="vendor">What a vendor sells a mat for without limit; null: none does.</param>
    /// <param name="listed">What is for sale of a mat, cheapest first.</param>
    /// <returns>Null: a mat can't be bought.</returns>
    public static CraftOffer? Of(Recipe recipe, long? lowest, int quantity, UsualPrice usual, double soldPerDay,
        Func<int, long?> vendor, Func<int, IReadOnlyList<(long Unit, int Quantity)>> listed)
    {
        var make = Math.Clamp((int)Math.Round(soldPerDay * Guesses.MarketShare / recipe.Made), 1, Guesses.MostCrafts);
        foreach (var (item, count) in recipe.Mats)
        {
            if (vendor(item) is null) make = Math.Min(make, (int)Math.Min(make, listed(item).Sum(l => (long)l.Quantity) / count));
        }

        if (make == 0) return null;
        double cost = 0;
        foreach (var (item, count) in recipe.Mats)
        {
            long need = (long)count * make;
            var shop = vendor(item);
            foreach (var (unit, n) in listed(item))
            {
                if (need == 0 || unit >= shop) break;
                var take = Math.Min(need, n);
                cost += take * unit;
                need -= take;
            }

            cost += need * (shop ?? 0);
        }

        var mats = cost / make;
        double Profit(long price) => price * (1 - Guesses.Undercut) * (1 - Guesses.AuctionCut) * recipe.Made - mats;
        var now = quantity > 0 ? lowest : null;
        return new CraftOffer(make, mats, now is { } p ? Profit(p) : null, Profit(usual.Copper),
            usual.Listed >= Guesses.UsuallyListed && quantity <= usual.Listed * Guesses.LowSupply, now is { } q && usual.Week is { } week ? (double)q / week - 1 : null);
    }
}
