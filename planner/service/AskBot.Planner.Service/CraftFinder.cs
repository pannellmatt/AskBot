using System.Collections.Concurrent;
using AskBot.Planner.Core;

namespace AskBot.Planner.Service;

/// <summary>What your characters' recipes would bring in each house: worked out in the background after each snapshot, or when you learn something.</summary>
public sealed class CraftFinder(AuctionStore store, UsualPrices usual, BuildService builds)
{
    /// <param name="Who">The characters who know it, the most skilled first.</param>
    public sealed record Craft(Recipe Recipe, string Profession, IReadOnlyList<string> Who, long? Lowest, int Quantity, double? SoldPerDay, UsualPrice Usual, CraftOffer Offer);

    private readonly ConcurrentDictionary<int, (long At, Market Market, IReadOnlyList<Craft> Crafts)> _ready = new();

    public IReadOnlyList<Craft>? Of(int house) => _ready.TryGetValue(house, out var r) ? r.Crafts : null;

    public void Update(int house)
    {
        if (store.GetBoard(house) is not { } board || builds.Market is not { } market || usual.Of(house) is not { Count: > 0 } prices) return;
        if (_ready.TryGetValue(house, out var r) && r.At == board.At && ReferenceEquals(r.Market, market)) return;

        var recipes = market.Crafters.SelectMany(c => c.Recipes.Select(x => (Crafter: c, Recipe: x))).GroupBy(x => (x.Crafter.Profession, x.Recipe.Item)).ToList();
        var mats = recipes.SelectMany(g => g.First().Recipe.Mats).Select(m => (m.Item, 0)).ToHashSet();
        var listed = store.Listed(house, mats).ToDictionary(g => g.Key.Item, g => (IReadOnlyList<(long, int)>)[.. g.OrderBy(a => a.Unit).Select(a => (a.Unit, a.Quantity))]);
        var lines = board.Lines.Where(l => l.Variant == 0).ToDictionary(l => l.Item);
        var found = new List<Craft>();
        foreach (var g in recipes)
        {
            var recipe = g.First().Recipe;
            var line = lines.GetValueOrDefault(recipe.Item);
            if (!prices.TryGetValue((recipe.Item, 0), out var u)
                || CraftOffer.Of(recipe, line?.Min, line?.Quantity ?? 0, u, line?.SoldPerDay ?? 0, market.Seller, i => listed.GetValueOrDefault(i) ?? [],
                    i => prices.TryGetValue((i, 0), out var m) ? m.Copper : null) is not { } offer) continue;
            found.Add(new Craft(recipe, g.Key.Profession, [.. g.OrderByDescending(x => x.Crafter.Rank).Select(x => x.Crafter.Name)], line is { Quantity: > 0 } ? line.Min : null,
                line?.Quantity ?? 0, line?.SoldPerDay, u, offer));
        }

        _ready[house] = (board.At, market, found);
    }
}
