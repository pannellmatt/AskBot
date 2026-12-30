using System.Collections.Concurrent;
using AskBot.Planner.Core;

namespace AskBot.Planner.Service;

/// <summary>What your characters' recipes would bring in each house: worked out in the background after each snapshot, or when you learn something.</summary>
public sealed class CraftFinder(AuctionStore store, UsualPrices usual, BuildService builds, WorldService worlds)
{
    /// <param name="Who">The characters who know it, the most skilled first.</param>
    public sealed record Craft(Recipe Recipe, string Profession, IReadOnlyList<string> Who, long? Lowest, int Quantity, double? SoldPerDay, UsualPrice Usual, CraftOffer Offer)
    {
        /// <summary>What a vendor pays for one craft.</summary>
        public double? VendorPays { get; init; }
    }

    /// <param name="Who">The character it was worked out for: they know what has to be made first.</param>
    /// <param name="Auction">What the auction house would bring for one craft, after its cut; null: not known.</param>
    public sealed record Vendored(Recipe Recipe, string Profession, string Who, VendorRun Run, double? Auction);

    private sealed record Ready(long At, Market Market, World? World, IReadOnlyList<Craft> Crafts, IReadOnlyList<Vendored> Vendor);

    private readonly ConcurrentDictionary<int, Ready> _ready = new();

    public IReadOnlyList<Craft>? Of(int house) => _ready.GetValueOrDefault(house)?.Crafts;

    /// <summary>What pays when sold to a vendor.</summary>
    public IReadOnlyList<Vendored>? ForVendor(int house) => _ready.GetValueOrDefault(house)?.Vendor;

    public void Update(int house)
    {
        if (store.GetBoard(house) is not { } board || builds.Market is not { } market || usual.Of(house) is not { Count: > 0 } prices) return;
        var world = worlds.Current;
        if (_ready.TryGetValue(house, out var r) && r.At == board.At && ReferenceEquals(r.Market, market) && ReferenceEquals(r.World, world)) return;

        var recipes = market.Crafters.SelectMany(c => c.Recipes.Select(x => (Crafter: c, Recipe: x))).GroupBy(x => (x.Crafter.Profession, x.Recipe.Item)).ToList();
        var mats = recipes.SelectMany(g => g.First().Recipe.Mats).Select(m => (m.Item, 0)).ToHashSet();
        var listed = store.Listed(house, mats).ToDictionary(g => g.Key.Item, g => (IReadOnlyList<(long, int)>)[.. g.OrderBy(a => a.Unit).Select(a => (a.Unit, a.Quantity))]);
        var lines = board.Lines.Where(l => l.Variant == 0).ToDictionary(l => l.Item);
        IReadOnlyList<(long, int)> Listed(int item) => listed.GetValueOrDefault(item) ?? [];
        var own = market.Crafters.GroupBy(c => c.Name).ToDictionary(g => g.Key, g => (IReadOnlyDictionary<int, Recipe>)g.SelectMany(c => c.Recipes).GroupBy(x => x.Item).ToDictionary(x => x.Key, x => x.First()));
        var found = new List<Craft>();
        var vendored = new List<Vendored>();
        foreach (var g in recipes)
        {
            var recipe = g.First().Recipe;
            var line = lines.GetValueOrDefault(recipe.Item);
            var offer = prices.TryGetValue((recipe.Item, 0), out var u)
                ? CraftOffer.Of(recipe, line?.Min, line?.Quantity ?? 0, u, line?.SoldPerDay ?? 0, market.Seller, Listed, i => prices.TryGetValue((i, 0), out var m) ? m.Fair : null) : null;
            var pays = market.Vendor(recipe.Item, world?.Items.GetValueOrDefault(recipe.Item)?.VendorSell).Copper;
            if (pays > 0 && VendorRun.Best(g.Select(x => (x.Crafter.Name, x.Recipe)), pays.Value, who => own[who], market.Seller, Listed) is { } best)
            {
                vendored.Add(new Vendored(recipe, g.Key.Profession, best.Who, best.Run, offer is null ? null : offer.Safe + offer.Mats));
            }

            if (offer is null) continue;
            found.Add(new Craft(recipe, g.Key.Profession, [.. g.OrderByDescending(x => x.Crafter.Rank).Select(x => x.Crafter.Name)], line is { Quantity: > 0 } ? line.Min : null,
                line?.Quantity ?? 0, line?.SoldPerDay, u!, offer) { VendorPays = pays * recipe.Made });
        }

        _ready[house] = new Ready(board.At, market, world, found, vendored);
    }
}
