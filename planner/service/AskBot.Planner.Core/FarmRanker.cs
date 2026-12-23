namespace AskBot.Planner.Core;

/// <summary>Mobs friendly to either side are left out of the world data, so there is no faction here.</summary>
public sealed record FarmRequest(int Level, double KillSeconds, double HoursPerDay, bool Skinning, bool IncludeElites,
    int? ItemId = null, int? ZoneId = null);

public sealed record DropValue(int ItemId, string Name, int Quality, double Chance, string ChanceSource, double UnitsPerHour,
    double CopperPerHour, string PriceSource, bool Crowded, bool Skinned);

public sealed record FarmResult(int NpcId, string Name, int MinLevel, int MaxLevel, bool Elite, string Zone, double MapX, double MapY,
    double Spawns, double KillsPerHour, double CopperPerHour, double CoinPerHour, double XpPerKill, bool XpConfirmed, double XpPerHour,
    bool Crowded, IReadOnlyList<DropValue> Drops, IReadOnlyList<string> Warnings);

/// <summary>One drop of a farm, ready to value.</summary>
/// <param name="Vendor">Copper a vendor pays; null: unknown, counted as 0.</param>
public readonly record struct DropInput(double Chance, SalePrice? Sale, double? Vendor);

public readonly record struct DropOutcome(double Copper, double Units, double AhUnits, double Absorb);

/// <summary>Section 6 of the plan: kills per hour, what drops are worth, gold per hour.</summary>
public static class FarmMath
{
    public static double KillsPerHour(double killSeconds, double walkSeconds, double spawns, double respawnSeconds) =>
        Math.Min(3600 / (killSeconds + Guesses.LootSeconds + walkSeconds), 3600 * spawns / respawnSeconds);

    /// <summary>A day's worth of one drop: the AH takes only so many, at a falling price, and a vendor gets the rest.</summary>
    public static DropOutcome ValueDrop(double killsPerDay, DropInput drop)
    {
        var units = killsPerDay * drop.Chance;
        var vendor = drop.Vendor ?? 0;
        if (drop.Sale is not { Thin: false, SoldPerDay: > 0 } sale) return new(units * vendor, units, 0, 0);
        var net = sale.Quote * (1 - Guesses.AuctionCut);
        if (vendor >= net) return new(units * vendor, units, 0, 0);
        var absorb = sale.SoldPerDay * Guesses.MarketShare;
        var ah = Math.Min(units, absorb);
        return new(ah * net * (1 - Guesses.Slide * ah / (2 * absorb)) + (units - ah) * vendor, units, ah, absorb);
    }

    /// <summary>More drops than the market takes, on a drop that makes over a fifth of the farm's value.</summary>
    public static bool Crowded(DropOutcome drop, double farmValue) =>
        drop.Absorb > 0 && drop.Units > drop.Absorb && drop.Copper > 0.2 * farmValue;

    /// <summary>Classic's rule for a mob at or above your level. Not confirmed for Forever.</summary>
    public static double ClassicXp(int level, double mobLevel) =>
        (5 * level + 45) * (1 + 0.05 * Math.Max(0, mobLevel - level));
}

/// <summary>Ranks every open-world mob by gold or XP an hour.</summary>
public sealed class FarmRanker(World world, Market market)
{
    private const int MinGrindSpawns = 12;

    /// <summary>Best gold an hour first.</summary>
    public List<FarmResult> Farms(FarmRequest request, House house, int count) =>
        Rank(request, house, m => m.MinLevel >= request.Level - 10 && m.MaxLevel <= request.Level + 2,
            Guesses.MinSpawns, r => r.CopperPerHour, count);

    /// <summary>The best normal mobs to grind for gold.</summary>
    public List<FarmResult> GoldGrind(FarmRequest request, House house, int count) =>
        Rank(request with { IncludeElites = false }, house, m => m.MinLevel >= request.Level - 10 && m.MaxLevel <= request.Level + 2,
            MinGrindSpawns, r => r.CopperPerHour, count);

    /// <summary>The best normal mobs to grind for XP: your level to 2 above.</summary>
    public List<FarmResult> XpGrind(FarmRequest request, House house, int count) =>
        Rank(request with { IncludeElites = false }, house, m => m.MinLevel >= request.Level && m.MaxLevel <= request.Level + 2 && m.Type != "Critter",
            MinGrindSpawns, r => r.XpPerHour, count);

    private List<FarmResult> Rank(FarmRequest request, House house, Func<Mob, bool> fits, double minSpawns, Func<FarmResult, double> by, int count) =>
        world.Mobs
            // Rares and bosses: one spawn, often hours apart, so gold an hour means nothing.
            .Where(m => (m.Rank == 0 || (m.Rank == 1 && request.IncludeElites)) && fits(m))
            .Where(m => request.ItemId is not { } id || m.Drops.Any(d => d.Item == id) || (request.Skinning && m.Skins.Any(d => d.Item == id)))
            .Select(m => Evaluate(m, request, house, minSpawns))
            .OfType<FarmResult>()
            .Where(r => by(r) > 0)
            .OrderByDescending(by)
            .Take(count)
            .ToList();

    private FarmResult? Evaluate(Mob mob, FarmRequest request, House house, double minSpawns)
    {
        SpawnCluster? spot = null;
        double kph = 0;
        foreach (var c in mob.Clusters)
        {
            if (c.Count < minSpawns || (request.ZoneId is { } z && c.Zone != z)) continue;
            var k = FarmMath.KillsPerHour(request.KillSeconds, c.Spacing / Guesses.YardsPerSecond, c.Count, mob.Respawn ?? Guesses.RespawnSeconds);
            if (k > kph) (spot, kph) = (c, k);
        }

        if (spot is null) return null;
        var kills = kph * request.HoursPerDay;
        var valued = new List<(DropValue Value, DropOutcome Outcome, bool NoVendor)>();
        foreach (var d in mob.Drops) valued.Add(Value(d, false));
        if (request.Skinning) foreach (var d in mob.Skins) valued.Add(Value(d, true));

        var coin = kills * mob.Coin;
        var total = coin + valued.Sum(v => v.Outcome.Copper);
        var drops = valued.Select(v => v.Value with { Crowded = FarmMath.Crowded(v.Outcome, total) })
            .OrderByDescending(d => d.CopperPerHour).ToList();
        var crowded = drops.Any(d => d.Crowded);
        var shown = drops.Take(8).ToList();
        if (request.ItemId is { } wanted && shown.All(d => d.ItemId != wanted) && drops.Find(d => d.ItemId == wanted) is { } extra) shown.Add(extra);

        var confirmed = mob.Xp.TryGetValue(request.Level, out var xp);
        if (!confirmed) xp = FarmMath.ClassicXp(request.Level, (mob.MinLevel + mob.MaxLevel) / 2.0);

        var warnings = new List<string>();
        if (mob.Respawn is null) warnings.Add($"respawn time not known, {Guesses.RespawnSeconds:0} s used");
        if (mob.CoinKills == 0) warnings.Add("coin not known, counted as 0");
        else if (mob.CoinKills < 10) warnings.Add($"coin from only {mob.CoinKills} kills");
        if (mob.UnknownDrops > 0) warnings.Add($"drops left out, chance not known or not believable: {mob.UnknownDrops}");
        var missing = valued.Count(v => v.NoVendor);
        if (missing > 0) warnings.Add($"drops with no known vendor price, counted as 0: {missing}");

        return new FarmResult(mob.Id, mob.Name, mob.MinLevel, mob.MaxLevel, mob.Rank == 1, world.Zones.GetValueOrDefault(spot.Zone, "?"),
            Math.Round(spot.MapX, 1), Math.Round(spot.MapY, 1), Math.Round(spot.Count, 1), kph, total / request.HoursPerDay,
            coin / request.HoursPerDay, xp, confirmed, xp * kph, crowded, shown, warnings);

        (DropValue, DropOutcome, bool) Value(Drop d, bool skinned)
        {
            var item = world.Items[d.Item];
            var sale = item.VendorOnly ? null : house.Price(item.Id);
            var vendor = market.Vendor(item.Id, item.VendorSell);
            var o = FarmMath.ValueDrop(kills, new DropInput(d.Chance, sale, vendor.Copper));
            var source = o.AhUnits > 0
                ? (sale!.Suffixes > 0 ? $"AH, middle of {sale.Suffixes} suffixes" : "AH") + (o.Units > o.AhUnits ? $" + vendor ({vendor.Source})" : "")
                : vendor.Copper is null ? "?" : $"vendor ({vendor.Source})" + (sale is { Thin: true } ? ", little AH history" : "");
            var chance = skinned ? "skinned by players" : d.Corpses >= Guesses.ChanceWeight ? $"players, {d.Corpses} corpses"
                : d.Corpses > 0 ? $"mostly the usual chance: only {d.Corpses} corpses" : "database, not counted";
            return (new DropValue(item.Id, item.Name, item.Quality, d.Chance, chance, o.Units / request.HoursPerDay,
                o.Copper / request.HoursPerDay, source, false, skinned), o, vendor.Copper is null);
        }
    }
}
