using System.Text.Json;

namespace AskBot.Planner.Core;

/// <param name="Level">The quest's own level; 0 or less: it has none.</param>
/// <param name="From">The level it can be taken at.</param>
public readonly record struct QuestLevel(int Level, int From);

public readonly record struct ItemName(string Name, int Quality);

/// <summary>world.json, written by build_world.lua from forever-db. Never leaves this PC.</summary>
public sealed class World
{
    private World(string build, Dictionary<int, string> zones, Dictionary<int, Item> items, List<Mob> mobs, Dictionary<int, QuestLevel> quests,
        Dictionary<int, ItemName> names)
    {
        Names = names;
        Build = build;
        Zones = zones;
        Items = items;
        Mobs = mobs;
        Quests = quests;
    }

    public string Build { get; }
    public IReadOnlyDictionary<int, string> Zones { get; }
    public IReadOnlyDictionary<int, Item> Items { get; }
    public IReadOnlyList<Mob> Mobs { get; }

    /// <summary>Every item in the game, unlike Items: those mobs drop.</summary>
    public IReadOnlyDictionary<int, ItemName> Names { get; }
    public IReadOnlyDictionary<int, QuestLevel> Quests { get; }

    public static World Parse(ReadOnlySpan<byte> json)
    {
        var f = JsonSerializer.Deserialize<File>(json, JsonSerializerOptions.Web) ?? throw new JsonException("world.json is empty");
        var items = f.Items.ToDictionary(i => i.Key, i => new Item(i.Key, i.Value[0].GetString()!, i.Value[1].GetInt32(),
            i.Value[2].GetInt32(), i.Value[3].GetInt32(), i.Value[4].ValueKind == JsonValueKind.Null ? null : i.Value[4].GetInt64(),
            i.Value[5].GetInt32()));

        var usualDrop = UsualChances(f.Mobs.SelectMany(m => Drops(m.Drops)));
        var usualSkin = UsualChances(f.Mobs.SelectMany(m => Skins(m.Skin)));
        var coins = f.Mobs.Where(m => m is { Coin: not null, CoinKills: >= 10 })
            .ToLookup(m => (m.Min + m.Max) / 2, m => m.Coin!.Value);

        var mobs = f.Mobs.Select(m =>
        {
            var level = (m.Min + m.Max) / 2;
            var near = Enumerable.Range(level - 2, 5).SelectMany(l => coins[l]).Order().ToList();
            var usual = near.Count > 0 ? near[near.Count / 2] : 0;
            var drops = Drops(m.Drops).Select(d => Settle(d, items[d.Item], usualDrop[d.Item])).OfType<Drop>().ToList();
            return new Mob(m.Id, m.Name, m.Min, m.Max, m.Rank, m.Type, m.Respawn, m.Unknown + m.Drops.Length / 3 - drops.Count,
                // No coin in a few kills: a kind that carries none (beasts, elementals), not a poor sample.
                m.Coin is not { } c || (c == 0 && m.CoinKills >= 3) ? 0 : Blend(usual, Guesses.CoinWeight, c, m.CoinKills), m.Coin is null ? 0 : m.CoinKills,
                Pairs(m.Xp).ToDictionary(p => (int)p.A, p => p.B),
                SpawnCluster.Find(m.Spawns.Select(s => new Spawn((int)s[0], (int)s[1], s[2], s[3], s[4], s[5], s[6])).ToList()),
                drops,
                Skins(m.Skin).Select(d => d with { Chance = Blend(usualSkin[d.Item].Chance, Guesses.ChanceWeight, d.Chance, d.Corpses) }).ToList());
        }).ToList();
        return new World(f.Build, f.Zones, items, mobs,
            (f.Quests ?? []).ToDictionary(q => q.Key, q => new QuestLevel(q.Value[0], q.Value[1])),
            (f.Names ?? []).ToDictionary(n => n.Key, n => new ItemName(n.Value[0].GetString()!, n.Value[1].GetInt32())));
    }

    /// <summary>
    /// Ranking by value picks out lucky flukes (one green from 10 corpses is a "10%" chance), so a chance seen by
    /// players is pulled towards the item's usual one until enough corpses back it up, and one from the databases must be
    /// believable (see Guesses). Null: left out.
    /// </summary>
    public static Drop? Settle(Drop d, Item item, UsualChance usual)
    {
        var world = (item.Quality >= 2 || item.Class is 2 or 4) && item.Sources >= Guesses.WorldDropSources;
        var most = world && usual.Databases >= 5 ? usual.Chance * Guesses.WorldDropSpread : 1;
        if (d.Corpses > 0)
        {
            if (usual.Databases == 0 && usual.Corpses < Guesses.MinCorpses) return null;
            var settled = Blend(usual.Chance, Guesses.ChanceWeight, d.Chance, d.Corpses);
            return d with { Chance = d.Corpses < Guesses.WorldDropCorpses ? Math.Min(settled, most) : settled };
        }

        if (item.Quality >= 2 && d.Chance > Guesses.MaxUncountedChance) return null;
        if (!world) return d;
        // Too few known chances to say what's usual: only a small one is believed.
        if (usual.Databases < 5) return d.Chance > Guesses.MaxUncountedChance / 10 ? null : d;
        return d with { Chance = Math.Min(d.Chance, most) };
    }

    public static double Blend(double usual, double weight, double seen, double count) =>
        (weight * usual + count * seen) / (weight + count);

    /// <summary>The middle of the databases' chances for the item, else all players' loot of it taken together.</summary>
    private static Dictionary<int, UsualChance> UsualChances(IEnumerable<Drop> all) => all.GroupBy(d => d.Item).ToDictionary(g => g.Key, g =>
    {
        var classic = g.Where(d => d.Corpses == 0).Select(d => d.Chance).Order().ToList();
        var corpses = g.Sum(d => d.Corpses);
        return new UsualChance(classic.Count > 0 ? classic[classic.Count / 2] : g.Sum(d => d.Chance * d.Corpses) / corpses, classic.Count, corpses);
    });

    private static IEnumerable<Drop> Drops(double[] flat)
    {
        for (var i = 0; i + 2 < flat.Length; i += 3) yield return new Drop((int)flat[i], flat[i + 1] / 10000, (int)flat[i + 2]);
    }

    private static IEnumerable<Drop> Skins(double[] flat) =>
        Pairs(flat).Select(p => new Drop((int)p.A, p.B / 10000, (int)Guesses.SkinnedCorpses));

    private static IEnumerable<(double A, double B)> Pairs(double[] flat)
    {
        for (var i = 0; i + 1 < flat.Length; i += 2) yield return (flat[i], flat[i + 1]);
    }

    private sealed record File(string Build, Dictionary<int, string> Zones, Dictionary<int, JsonElement[]> Items, List<MobFile> Mobs,
        Dictionary<int, int[]>? Quests = null, Dictionary<int, JsonElement[]>? Names = null);

    private sealed record MobFile(int Id, string Name, int Min, int Max, int Rank, string? Type, double? Coin, int CoinKills,
        double? Respawn, int Unknown, double[] Xp, double[][] Spawns, double[] Drops, double[] Skin);
}

/// <param name="Databases">How many database chances it's the middle of; 0: worked out from players' loot.</param>
/// <param name="Corpses">All corpses looted by players of mobs seen to drop it.</param>
public readonly record struct UsualChance(double Chance, int Databases, int Corpses);

/// <param name="Binding">1 on pickup, 2 on equip, 4 quest, 0 none or unknown.</param>
/// <param name="Sources">How many kinds of mob drop it.</param>
public sealed record Item(int Id, string Name, int Quality, int Class, int Binding, long? VendorSell, int Sources)
{
    /// <summary>Never worth listing: soulbound, grey, and white weapons and armour.</summary>
    public bool VendorOnly => Binding is 1 or 4 || Quality == 0 || (Quality == 1 && Class is 2 or 4);
}

/// <param name="Corpses">How many looted corpses the chance comes from; 0: the databases, which don't say.</param>
public sealed record Drop(int Item, double Chance, int Corpses);

/// <param name="Rank">0 normal, 1 elite, 2 rare elite, 3 boss, 4 rare.</param>
/// <param name="UnknownDrops">Drops left out: chance not known, or not believable.</param>
/// <param name="Coin">Average copper per kill, settled like the drop chances.</param>
public sealed record Mob(int Id, string Name, int MinLevel, int MaxLevel, int Rank, string? Type, double? Respawn, int UnknownDrops,
    double Coin, int CoinKills, IReadOnlyDictionary<int, double> Xp, IReadOnlyList<SpawnCluster> Clusters,
    IReadOnlyList<Drop> Drops, IReadOnlyList<Drop> Skins);

/// <param name="Share">1 / the number of kinds of mob that use this spawn point: it holds one at a time.</param>
public readonly record struct Spawn(int Zone, int Continent, double X, double Y, double MapX, double MapY, double Share);

/// <summary>Spawns near enough to farm as one spot.</summary>
/// <param name="Count">Mobs there at a time (shared spawn points count in part).</param>
/// <param name="Spacing">Average yards from one mob to the nearest other.</param>
public sealed record SpawnCluster(int Zone, double Count, double Spacing, double MapX, double MapY)
{
    public static List<SpawnCluster> Find(IReadOnlyList<Spawn> spawns)
    {
        const double link = Guesses.LinkYards;
        var cells = new Dictionary<(int, int, int), List<int>>();
        for (var i = 0; i < spawns.Count; i++)
        {
            var key = Cell(spawns[i]);
            if (!cells.TryGetValue(key, out var list)) cells[key] = list = [];
            list.Add(i);
        }

        var seen = new bool[spawns.Count];
        var nearest = new double[spawns.Count];
        Array.Fill(nearest, double.PositiveInfinity);
        var result = new List<SpawnCluster>();
        for (var i = 0; i < spawns.Count; i++)
        {
            if (seen[i]) continue;
            var group = new List<int>();
            var queue = new Queue<int>([i]);
            seen[i] = true;
            while (queue.TryDequeue(out var a))
            {
                group.Add(a);
                var (c, cx, cy) = Cell(spawns[a]);
                for (var dx = -1; dx <= 1; dx++)
                for (var dy = -1; dy <= 1; dy++)
                {
                    if (!cells.TryGetValue((c, cx + dx, cy + dy), out var list)) continue;
                    foreach (var b in list)
                    {
                        if (b == a) continue;
                        var d = Math.Sqrt(Math.Pow(spawns[a].X - spawns[b].X, 2) + Math.Pow(spawns[a].Y - spawns[b].Y, 2));
                        if (d > link) continue;
                        nearest[a] = Math.Min(nearest[a], d);
                        if (seen[b]) continue;
                        seen[b] = true;
                        queue.Enqueue(b);
                    }
                }
            }

            var count = group.Sum(g => spawns[g].Share);
            // With only some of the points holding this mob, the next one is further off (by area, so a square root).
            var spacing = group.Count > 1 ? group.Average(g => nearest[g]) / Math.Sqrt(count / group.Count) : 0;
            var zone = group.CountBy(g => spawns[g].Zone).MaxBy(z => z.Value).Key;
            // The spot to go to: the spawn nearest the middle, so it isn't in a lake between two camps.
            double mx = group.Average(g => spawns[g].X), my = group.Average(g => spawns[g].Y);
            var centre = spawns[group.Where(g => spawns[g].Zone == zone)
                .MinBy(g => Math.Pow(spawns[g].X - mx, 2) + Math.Pow(spawns[g].Y - my, 2))];
            result.Add(new SpawnCluster(zone, count, spacing, centre.MapX, centre.MapY));
        }

        return result;

        static (int, int, int) Cell(Spawn s) => (s.Continent, (int)Math.Floor(s.X / link), (int)Math.Floor(s.Y / link));
    }
}
