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

public enum AdviceKind { Sell, Make, Fine, Hold, Wait }

public sealed record CraftAdvice(string Do, AdviceKind Kind, string Why);

/// <summary>What one craft would bring, with all its mats bought.</summary>
/// <param name="Make">How many crafts: your share of a day's sales, as far as the mats for sale go.</param>
/// <param name="Mats">Copper a craft, on average over that many.</param>
/// <param name="Now">Profit a craft at today's lowest price; null: none listed.</param>
/// <param name="Usual">Profit a craft at the usual price.</param>
/// <param name="Low">At most half as many listed as usual.</param>
/// <param name="Price">Today's lowest price against the usual one: 1.2 is 20% over. Null: none listed.</param>
/// <param name="MatsPrice">The same for its mats together. Null: one has no usual price yet.</param>
/// <param name="Supply">How many are listed against the usual number. Null: not known.</param>
public sealed record CraftOffer(int Make, double Mats, double? Now, double Usual, bool Low, double? Price, double? MatsPrice, double? Supply)
{
    /// <summary>The lower of the two: a price that jumped soon comes down again.</summary>
    public double Safe => Math.Min(Now ?? Usual, Usual);

    /// <summary>Today's price is a gap between sellers (UsualPrice.IsGap): nothing to make more for.</summary>
    public bool Gap { get; init; }

    public bool Pays => Safe > 0 && Safe >= Mats * Guesses.CraftMargin && Safe * Make >= Guesses.WorthCrafting;

    /// <summary>Whether to make it and sell it now, or wait. The shares are what happened in a month of scans (see Guesses.FarOver).</summary>
    public CraftAdvice Advice
    {
        get
        {
            if (Gap)
            {
                return new("Brief gap", AdviceKind.Hold, "Hardly any are left, so the price has jumped. It nearly always drops again when the next seller lists: list what you have now, but don't make more for it.");
            }

            var cheap = MatsPrice <= Guesses.Under;
            var dear = MatsPrice >= Guesses.Over;
            var mats = MatsPrice is not { } m ? "" : cheap ? $" Mats are {Off(m)} under usual." : dear ? $" Mats are {Off(m)} over usual, and usually come down." : " Mats cost about the usual.";
            if (!Pays) return Yours("Don't make more", "Making more doesn't pay."); // Only shown for what you already have.
            if (Price is not { } price)
            {
                return dear ? new("Wait for mats", AdviceKind.Wait, "None are listed, so you could name your price." + mats)
                    : new("Make and list", AdviceKind.Sell, "None are listed: ask about the usual price." + mats);
            }

            if (price >= Guesses.FarOver)
            {
                return new("Sell now", AdviceKind.Sell, $"{Off(price)} over its usual price. {(price >= 1.7 ? "8" : "6")} in 10 like that were cheaper within two days, so make only what you can sell today." + mats);
            }

            if (price >= Guesses.Over) return new("Sell soon", AdviceKind.Sell, $"{Off(price)} over its usual price. Half like that were cheaper within two days." + mats);
            if (price > Guesses.Under)
            {
                return dear ? new("Wait for mats", AdviceKind.Wait, "It sells for about the usual price." + mats)
                    : cheap ? new("Make now", AdviceKind.Make, "It sells for about the usual price, so sell when you like." + mats)
                    : new("Fine to make", AdviceKind.Fine, "It sells for about the usual price." + mats);
            }

            var why = $"{Off(price)} under its usual price. {Later()}.{mats}";
            return cheap ? new("Make now, sell later", AdviceKind.Make, why) : dear ? new("Wait", AdviceKind.Wait, why) : new("Hold", AdviceKind.Hold, why);
        }
    }

    /// <summary>
    /// How many to make. Make is all the market takes; half of that if you'd have to wait for the price, and half again until a full day of sales is known.
    /// Halving is caution, not something measured. What you have comes off.
    /// </summary>
    public int Suggest(int have, int made, double hours)
    {
        if (!Pays || Gap) return 0;
        double most = Make;
        if (Price <= Guesses.Under) most /= 2;
        if (hours < 24) most /= 2;
        most = Math.Max(1, Math.Round(most, MidpointRounding.AwayFromZero));
        return (int)Math.Max(0, Math.Ceiling(most - (double)have / made));
    }

    /// <summary>The advice, given what you have: with enough of it, what to do with those.</summary>
    public CraftAdvice AdviceFor(int have, int made, double hours) =>
        Pays && !Gap && have > 0 && Suggest(have, made, hours) == 0 ? Yours("Sell yours first", "You have enough for now.") : Advice;

    /// <summary>What a vendor pays for a craft beats both today's price and the usual one, after the cut.</summary>
    public bool VendorPaysMore(double? pays) => pays > Math.Max(Now ?? Usual, Usual) + Mats;

    /// <summary>The advice when a vendor pays more than the auction house. Null: it doesn't, or there is nothing to sell or make.</summary>
    /// <param name="pays">What a vendor pays for one craft.</param>
    public CraftAdvice? VendorAdvice(double? pays, VendorRun? run, int have)
    {
        if (!VendorPaysMore(pays)) return null;
        const string more = "A vendor pays more than the auction house does after its cut.";
        return run is not null ? new("Make for a vendor", AdviceKind.Make, more + " See Show: Sell to a vendor.")
            : have > 0 ? new("Vendor yours", AdviceKind.Wait, more + " Making more doesn't pay.") : null;
    }

    private CraftAdvice Yours(string otherwise, string end) => Price switch
    {
        null => new(otherwise, AdviceKind.Wait, "None are listed: ask about the usual price for yours. " + end),
        >= Guesses.FarOver => new("Sell yours now", AdviceKind.Sell, $"{Off(Price.Value)} over its usual price, and {(Price >= 1.7 ? "8" : "6")} in 10 like that were cheaper within two days. {end}"),
        >= Guesses.Over => new("Sell yours soon", AdviceKind.Sell, $"{Off(Price.Value)} over its usual price. Half like that were cheaper within two days. {end}"),
        <= Guesses.Under => new("Hold yours", AdviceKind.Hold, $"{Off(Price.Value)} under its usual price. {Later()}. {end}"),
        _ => new(otherwise, AdviceKind.Wait, "It sells for about the usual price, so sell yours when you like. " + end),
    };

    private string Later() => Low ? "7 in 10 like that, in short supply, were dearer within a week"
        : Supply >= Guesses.Crowded ? "With so many listed, only half like that were dearer within a week" : "6 in 10 like that were dearer within a week";

    private static string Off(double ratio) => $"{Math.Round(Math.Abs(ratio - 1) * 100):0}%";

    /// <param name="vendor">What a vendor sells a mat for without limit; null: none does.</param>
    /// <param name="listed">What is for sale of a mat, cheapest first.</param>
    /// <returns>Null: a mat can't be bought.</returns>
    public static CraftOffer? Of(Recipe recipe, long? lowest, int quantity, UsualPrice usual, double soldPerDay,
        Func<int, long?> vendor, Func<int, IReadOnlyList<(long Unit, int Quantity)>> listed, Func<int, long?>? usualOf = null)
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

        // Cheapest against cheapest: what the batch costs is always more, as it uses up the cheapest.
        double? today = 0, normal = 0;
        foreach (var (item, count) in recipe.Mats)
        {
            var shop = vendor(item);
            today += count * Lower(shop, listed(item) is [var first, ..] ? first.Unit : null);
            normal += count * (usualOf?.Invoke(item) is { } u ? Lower(shop, u) : shop);
        }

        static long? Lower(long? a, long? b) => a is null ? b : b is null ? a : Math.Min(a.Value, b.Value);

        var mats = cost / make;
        double Profit(long price) => price * (1 - Guesses.Undercut) * (1 - Guesses.AuctionCut) * recipe.Made - mats;
        var now = quantity > 0 ? lowest : null;
        return new CraftOffer(make, mats, now is { } p ? Profit(p) : null, Profit(usual.Fair),
            usual.Listed >= Guesses.UsuallyListed && quantity <= usual.Listed * Guesses.LowSupply, now is { } q ? (double)q / usual.Fair : null, normal > 0 ? today / normal : null,
            usual.Listed > 0 ? quantity / usual.Listed : null) { Gap = usual.IsGap(lowest, quantity) };
    }
}
