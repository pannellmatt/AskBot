using System.Text.Json;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>An item to keep an eye on.</summary>
/// <param name="Bought">How many you hold; null: none noted. Paid and Target are copper for one.</param>
public sealed record Watch(int House, int Item, int Variant, int? Bought, long? Paid, long? Target)
{
    public const int MostUnits = 1_000_000;
    public const long MostCopper = 10_000_000_000;

    public bool Valid => Item > 0 && Variant >= 0 && Bought is null or (> 0 and <= MostUnits) && Paid is null or (>= 0 and <= MostCopper) && Target is null or (> 0 and <= MostCopper);

    /// <summary>With what AskBot recorded in place of what you didn't type. Not for random enchantments, which it doesn't tell apart.</summary>
    public Watch Filled((int Count, long Each)? holding) =>
        Variant != 0 || holding is not { } h ? this : this with { Bought = Bought ?? h.Count, Paid = Paid ?? h.Each };

    /// <summary>The lowest price for one that gets back what you paid, after the auction house's cut.</summary>
    public long? BreakEven => Paid is { } paid ? (long)Math.Ceiling(paid / (1 - Guesses.AuctionCut)) : null;

    /// <summary>What the prices say to do, the most pressing first. Filled in first, so that it knows what you have.</summary>
    /// <param name="stands">The lowest price against a steady usual one; null: nothing to go by.</param>
    /// <param name="chance">That a dip comes back enough for a profit in 12 to 48 hours; null: not in a dip.</param>
    /// <param name="evenShare">Of the last week, how much of it the price was at break-even or above.</param>
    public (string Do, string Why) Advice(long? low, double? stands, double? chance, double? evenShare)
    {
        var have = Bought is > 0;
        if (low is not { } price) return ("None listed", have ? "You could name your price." : "");
        var gain = BreakEven is { } even && price >= even;
        if (Target is { } target && price >= target) return (have ? "Sell" : "Target reached", "It has reached your target price.");
        if (stands >= Guesses.AboveUsual)
        {
            return (have ? gain || Paid is null ? "Sell" : "Consider selling" : "Don't buy", "Well above its usual price: about 6 in 7 of those were cheaper a day or two later."
                + (have && !gain && Paid is not null ? " It would still be a loss." : ""));
        }

        if (chance >= Guesses.WorthAChance) return (have ? "Hold" : "Could buy", $"In a dip, with a {chance * 100:0}% chance of a profit in 12 to 48 hours if bought now.");
        if (chance is not null) return (have ? "Falling" : "Don't buy yet", $"In a dip, with only a {chance * 100:0}% chance of a profit in 12 to 48 hours if bought now.");
        if (!have) return ("Wait", "Neither cheap nor dear for this item.");
        if (gain) return ("Could sell", "Above your break-even.");
        return ("Your call", "Nothing points either way." + evenShare switch
        {
            null => "",
            0 => " It hasn't been at your break-even in the last week.",
            < 0.01 => " It was at your break-even for under 1% of the last week.",
            { } share => $" It was at your break-even or above for {share * 100:0}% of the last week.",
        });
    }

    /// <summary>What you'd make selling them all at this price, after the auction house's cut. Null: no holding noted.</summary>
    public double? Profit(long price) => Bought is { } n && Paid is { } paid ? n * (price * (1 - Guesses.AuctionCut) - paid) : null;
}

/// <summary>watchlist.json in the data folder: shared by every browser that opens this planner.</summary>
public sealed class WatchList(IOptions<PlannerOptions> options)
{
    public const int Most = 200;

    private static readonly JsonSerializerOptions Json = new(JsonSerializerOptions.Web) { WriteIndented = true };
    private readonly Lock _lock = new();

    private string FilePath => Path.Combine(options.Value.DataFolder, "watchlist.json");

    public IReadOnlyList<Watch> Read()
    {
        lock (_lock) return Load();
    }

    /// <summary>Adds it, or replaces the one for the same item in the same place.</summary>
    /// <returns>False if the list is full.</returns>
    public bool Set(Watch watch)
    {
        lock (_lock)
        {
            var list = Load();
            var at = list.FindIndex(w => Same(w, watch));
            if (at >= 0) list[at] = watch;
            else if (list.Count >= Most) return false;
            else list.Add(watch);
            Save(list);
            return true;
        }
    }

    public void Remove(Watch watch)
    {
        lock (_lock)
        {
            var list = Load();
            if (list.RemoveAll(w => Same(w, watch)) > 0) Save(list);
        }
    }

    private static bool Same(Watch a, Watch b) => (a.House, a.Item, a.Variant) == (b.House, b.Item, b.Variant);

    // A broken file is an error, not an empty list: saving over it would lose what you typed.
    private List<Watch> Load() => File.Exists(FilePath) ? JsonSerializer.Deserialize<List<Watch>>(File.ReadAllBytes(FilePath), Json) ?? [] : [];

    private void Save(List<Watch> list)
    {
        File.WriteAllText(FilePath + ".new", JsonSerializer.Serialize(list, Json));
        File.Move(FilePath + ".new", FilePath, overwrite: true);
    }
}
