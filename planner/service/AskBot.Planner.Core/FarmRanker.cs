namespace AskBot.Planner.Core;

/// <param name="Buffed">Use your kills with extra buffs on; otherwise those without.</param>
/// <param name="Side">'A' or 'H': spots in the other side's home zones are left out, unless ZoneId asks for one. Null: none are.</param>
/// <param name="VendorOnly">Count coin and vendor prices only, whatever the auction house pays.</param>
/// <param name="OnlyMine">Only mobs the character has killed.</param>
/// <param name="KillSeconds">A what-if, used for every mob; null: your own times, as AskBot recorded them.</param>
public sealed record FarmRequest(int Level, double? KillSeconds, double HoursPerDay, bool Skinning, bool IncludeElites,
    int? ItemId = null, int? ZoneId = null, string? Character = null, char? Side = null, bool Buffed = false,
    bool VendorOnly = false, bool OnlyMine = false);

/// <summary>How fast you kill at a level.</summary>
/// <param name="OtherSeconds">Between fights besides the run to the next mob: looting, resting.</param>
/// <param name="Fights">How many timed kills the fight time is from; 0: guessed or typed.</param>
/// <param name="Gaps">How many kill-to-kill times OtherSeconds is from; 0: guessed.</param>
/// <param name="Buffed">Which kills these are: with extra buffs on, without, or null for all.</param>
/// <param name="OtherFromAll">OtherSeconds is from all kills, as too few of this kind were in a row.</param>
/// <param name="BuffedFights">How many kills with extra buffs on are timed near the level.</param>
public sealed record Pace(double FightSeconds, double OtherSeconds, int Fights, int Gaps, bool? Buffed = null, int BuffedFights = 0, bool OtherFromAll = false);

public sealed record DropValue(int ItemId, string Name, int Quality, double Chance, string ChanceSource, double UnitsPerHour,
    double CopperPerHour, string PriceSource, bool Crowded, bool Skinned);

public sealed record FarmResult(int NpcId, string Name, int MinLevel, int MaxLevel, bool Elite, int ZoneId, string Zone, double MapX, double MapY,
    double Spawns, double WalkSeconds, double KillsPerHour, double CopperPerHour, double CoinPerHour, double XpPerKill, bool XpConfirmed, double XpPerHour,
    int TimedKills, double? YourSeconds, int YourCorpses, bool Crowded, IReadOnlyList<DropValue> Drops, IReadOnlyList<string> Warnings);

/// <summary>One drop of a farm, ready to value.</summary>
/// <param name="Vendor">Copper a vendor pays; null: unknown, counted as 0.</param>
/// <param name="PerDrop">How many come in one drop.</param>
public readonly record struct DropInput(double Chance, SalePrice? Sale, double? Vendor, double PerDrop = 1);

public readonly record struct DropOutcome(double Copper, double Units, double AhUnits, double Absorb);

/// <summary>Section 6 of the plan: kills per hour, what drops are worth, gold per hour.</summary>
public static class FarmMath
{
    public static double KillsPerHour(double killSeconds, double walkSeconds, double spawns, double respawnSeconds,
        double otherSeconds = Guesses.LootSeconds) => Math.Min(3600 / (killSeconds + otherSeconds + walkSeconds), 3600 * spawns / respawnSeconds);

    /// <summary>A day's worth of one drop: the AH takes only so many, at a falling price, and a vendor gets the rest.</summary>
    public static DropOutcome ValueDrop(double killsPerDay, DropInput drop)
    {
        var units = killsPerDay * drop.Chance * drop.PerDrop;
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

    /// <summary>Classic's rule for a normal mob. The middle of the XP recorded in Forever agrees with it.</summary>
    public static double ClassicXp(int level, double mobLevel)
    {
        var full = 5 * level + 45;
        var below = level - mobLevel;
        if (below <= 0) return full * (1 - 0.05 * below);
        var zeroAt = level switch
        {
            < 8 => 5, < 10 => 6, < 12 => 7, < 16 => 8, < 20 => 9, < 30 => 11,
            < 40 => 12, < 45 => 13, < 50 => 14, < 55 => 15, < 60 => 16, _ => 17,
        };
        return full * Math.Max(0, 1 - below / zeroAt);
    }

    /// <summary>Is XP recorded for a normal mob believable, or is a rested bonus in it?</summary>
    public static bool Believable(double xp, int level, int maxMobLevel) => xp <= Guesses.MaxXpOverRule * ClassicXp(level, maxMobLevel);
}

/// <summary>Ranks every open-world mob by gold or XP an hour.</summary>
public sealed class FarmRanker(World world, Market market)
{
    private const int MinGrindSpawns = 12;

    private readonly Dictionary<int, Mob> _mobs = world.Mobs.ToDictionary(m => m.Id);

    /// <summary>Your average fight, and what goes on between fights, from kills near the level; guesses until there are enough.</summary>
    public Pace PaceOf(FarmRequest request)
    {
        if (request.KillSeconds is { } typed) return new Pace(typed, Guesses.LootSeconds, 0, 0);
        // All kills together while there are too few of the kind asked for: better than a guess.
        var buffed = PaceOf(request, true);
        var pace = request.Buffed ? buffed : PaceOf(request, false);
        if (pace.Fights == 0 || pace.Gaps == 0)
        {
            var all = PaceOf(request, null);
            pace = pace.Fights == 0 ? all : pace with { OtherSeconds = all.OtherSeconds, Gaps = all.Gaps, OtherFromAll = all.Gaps > 0 };
        }

        return pace with { BuffedFights = buffed.Fights };
    }

    private Pace PaceOf(FarmRequest request, bool? buffed)
    {
        double fight = 0, between = 0;
        int fights = 0, gaps = 0;
        foreach (var k in market.Played.Find(request.Character)?.Kills ?? [])
        {
            if (buffed is { } b && k.Buffed != b) continue;
            if (Math.Abs(k.Level - request.Level) > Guesses.PaceLevels || !_mobs.TryGetValue(k.Npc, out var mob) || mob.Rank != 0) continue;
            fights += k.Fights;
            fight += k.FightSeconds;
            if (k.Fights == 0 || k.Gaps == 0) continue;
            gaps += k.Gaps;
            var walk = mob.Clusters.MaxBy(c => c.Count) is { } spot ? spot.Spacing / Guesses.YardsPerSecond : 0;
            between += k.GapSeconds - k.Gaps * (k.FightSeconds / k.Fights + walk);
        }

        return new Pace(fights >= Guesses.MinTimedKills ? fight / fights : Guesses.KillSeconds,
            gaps >= Guesses.MinTimedKills ? Math.Max(0, between / gaps) : Guesses.LootSeconds,
            fights >= Guesses.MinTimedKills ? fights : 0, gaps >= Guesses.MinTimedKills ? gaps : 0, buffed);
    }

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

    private List<FarmResult> Rank(FarmRequest request, House house, Func<Mob, bool> fits, double minSpawns, Func<FarmResult, double> by, int count)
    {
        var pace = PaceOf(request);
        var mine = request.OnlyMine ? (market.Played.Find(request.Character)?.Kills ?? []).Select(k => k.Npc).ToHashSet() : null;
        return world.Mobs
            .Where(m => mine is null || mine.Contains(m.Id))
            // Rares and bosses: one spawn, often hours apart, so gold an hour means nothing.
            .Where(m => (m.Rank == 0 || (m.Rank == 1 && request.IncludeElites)) && fits(m))
            .Where(m => request.ItemId is not { } id || m.Drops.Any(d => d.Item == id) || (request.Skinning && m.Skins.Any(d => d.Item == id)))
            .Select(m => Evaluate(m, request, pace, house, minSpawns))
            .OfType<FarmResult>()
            .Where(r => by(r) > 0)
            .OrderByDescending(by)
            .Take(count)
            .ToList();
    }

    /// <summary>What this mob should make with your usual speed, leaving out your own kills and loot of it. Null: no known spot.</summary>
    public FarmResult? Expected(Mob mob, FarmRequest request, House house) => Evaluate(mob, request, PaceOf(request), house, 0, ownResults: false);

    private FarmResult? Evaluate(Mob mob, FarmRequest request, Pace pace, House house, double minSpawns, int shownDrops = 8, bool ownResults = true)
    {
        // Your own times and loot of this very mob, unless a what-if is typed.
        var played = market.Played;
        var mine = ownResults && request.KillSeconds is null ? played.Find(request.Character)?.Near(request.Level, mob.Id, pace.Buffed) : null;
        var fight = mine is { Fights: > 0 } ? World.Blend(pace.FightSeconds, Guesses.PaceWeight, mine.FightSeconds / mine.Fights, mine.Fights) : pace.FightSeconds;
        var myLoot = ownResults ? played.Loot.GetValueOrDefault(mob.Id) : null;
        var mySkins = ownResults ? played.Skins.GetValueOrDefault(mob.Id) : null;

        SpawnCluster? spot = null;
        double kph = 0;
        foreach (var c in mob.Clusters)
        {
            if (c.Count < minSpawns || (request.ZoneId is { } z && c.Zone != z)) continue;
            if (request.ZoneId is null && Territory.IsHostile(c.Zone, request.Side)) continue;
            var k = FarmMath.KillsPerHour(fight, c.Spacing / Guesses.YardsPerSecond, c.Count, mob.Respawn ?? Guesses.RespawnSeconds, pace.OtherSeconds);
            if (k > kph) (spot, kph) = (c, k);
        }

        if (spot is null) return null;
        // Your real pace there has the respawns and the running in it, so it takes over from the estimate as kills add up.
        if (mine is { Gaps: > 0 }) kph = 3600 / World.Blend(3600 / kph, Guesses.PaceWeight, mine.GapSeconds / mine.Gaps, mine.Gaps);
        var kills = kph * request.HoursPerDay;
        var valued = new List<(DropValue Value, DropOutcome Outcome, bool NoVendor)>();
        foreach (var d in WithYours(mob.Drops, myLoot)) valued.Add(Value(d, false, myLoot));
        if (request.Skinning) foreach (var d in WithYours(mob.Skins, mySkins)) valued.Add(Value(d, true, mySkins));

        var coin = kills * (myLoot is null ? mob.Coin
            : World.Blend(mob.Coin, Guesses.CoinWeight + mob.CoinKills, myLoot.Copper / myLoot.Corpses, myLoot.Corpses));
        var total = coin + valued.Sum(v => v.Outcome.Copper);
        var drops = valued.Select(v => v.Value with { Crowded = FarmMath.Crowded(v.Outcome, total) })
            .OrderByDescending(d => d.CopperPerHour).ToList();
        var crowded = drops.Any(d => d.Crowded);
        var shown = drops.Take(shownDrops).ToList();
        if (request.ItemId is { } wanted && shown.All(d => d.ItemId != wanted) && drops.Find(d => d.ItemId == wanted) is { } extra) shown.Add(extra);

        var confirmed = mob.Xp.TryGetValue(request.Level, out var xp)
            && (mob.Rank != 0 || FarmMath.Believable(xp, request.Level, mob.MaxLevel));
        if (mine is { XpKills: > 0 } && market.Played.Find(request.Character)!.Kills.OrderBy(k => k.Buffed != request.Buffed).FirstOrDefault(k =>
                k.Npc == mob.Id && k.Level == request.Level && k.XpKills > 0 && (pace.Buffed is null || k.Buffed == pace.Buffed)) is { } seen) (confirmed, xp) = (true, seen.Xp / seen.XpKills);
        if (!confirmed) xp = FarmMath.ClassicXp(request.Level, (mob.MinLevel + mob.MaxLevel) / 2.0) * (mob.Rank == 0 ? 1 : 2);

        var warnings = new List<string>();
        if (mob.Respawn is null && mine is not { Gaps: >= 30 }) warnings.Add($"respawn time not known, {Guesses.RespawnSeconds:0} s used");
        var coinKills = mob.CoinKills + (myLoot?.Corpses ?? 0);
        if (coinKills == 0) warnings.Add("coin not known, counted as 0");
        else if (coinKills < 10) warnings.Add($"coin from only {coinKills} kills");
        if (mob.UnknownDrops > 0) warnings.Add($"drops left out, chance not known or not believable: {mob.UnknownDrops}");
        var missing = valued.Count(v => v.NoVendor);
        if (missing > 0) warnings.Add($"drops with no known vendor price, counted as 0: {missing}");

        return new FarmResult(mob.Id, mob.Name, mob.MinLevel, mob.MaxLevel, mob.Rank == 1, spot.Zone, world.Zones.GetValueOrDefault(spot.Zone, "?"),
            Math.Round(spot.MapX, 1), Math.Round(spot.MapY, 1), Math.Round(spot.Count, 1), spot.Spacing / Guesses.YardsPerSecond, kph, total / request.HoursPerDay,
            coin / request.HoursPerDay, xp, confirmed, xp * kph,
            mine?.Gaps ?? 0, mine is { Gaps: > 0 } ? mine.GapSeconds / mine.Gaps : null, myLoot?.Corpses ?? 0, crowded, shown, warnings);

        double SkinCount(int item) => mySkins?.Items.GetValueOrDefault(item) is { Times: > 0 } c ? (double)c.Count / c.Times : 1;

        // Drops you've had that were left out of the list for want of a believable chance.
        IEnumerable<Drop> WithYours(IReadOnlyList<Drop> known, Loot? loot) => loot is null || loot.Corpses < Guesses.MinOwnCorpses ? known
            : known.Concat(loot.Items.Keys.Where(i => world.Items.ContainsKey(i) && known.All(d => d.Item != i)).Select(i => new Drop(i, 0, 0)));

        (DropValue, DropOutcome, bool) Value(Drop d, bool skinned, Loot? loot)
        {
            var item = world.Items[d.Item];
            var had = loot?.Items.GetValueOrDefault(item.Id).Times ?? 0;
            var corpses = loot?.Corpses ?? 0;
            // Under 1% your own luck says little until you've had three. Not listed at all: your own count, on the low side.
            var rate = corpses == 0 || (d.Chance is > 0 and < 0.01 && had < 3) ? d.Chance
                : World.Blend(d.Chance, Guesses.ChanceWeight, (double)had / corpses, corpses);
            var sale = item.VendorOnly || request.VendorOnly ? null : house.Price(item.Id);
            var vendor = market.Vendor(item.Id, item.VendorSell);
            var o = FarmMath.ValueDrop(kills, new DropInput(rate, sale, vendor.Copper, skinned ? SkinCount(item.Id) : played.PerDrop(item.Id)));
            var source = o.AhUnits > 0
                ? (sale!.Suffixes > 0 ? $"AH, middle of {sale.Suffixes} suffixes" : "AH") + (o.Units > o.AhUnits ? $" + vendor ({vendor.Source})" : "")
                : vendor.Copper is null ? "?" : $"vendor ({vendor.Source})" + (sale is { Thin: true } ? ", little AH history" : "");
            var chance = skinned ? "skinned by players" : d.Corpses >= Guesses.ChanceWeight ? $"players, {d.Corpses} corpses"
                : d.Corpses > 0 ? $"mostly the usual chance: only {d.Corpses} corpses" : "database, not counted";
            if (corpses > 0) chance = d.Chance == 0 ? $"your {corpses} corpses only" : $"your {corpses} corpses, and {chance}";
            return (new DropValue(item.Id, item.Name, item.Quality, rate, chance, o.Units / request.HoursPerDay,
                o.Copper / request.HoursPerDay, source, false, skinned), o, vendor.Copper is null);
        }
    }
}
