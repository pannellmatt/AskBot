using System.Text.Json;

namespace AskBot.Planner.Core;

/// <summary>Your own kills at one mob and level, as AskBot timed them in game (Farming.lua).</summary>
/// <param name="Gaps">Kill-to-kill times in farming runs; GapSeconds adds up looting, running, resting and waiting too.</param>
/// <param name="Xp">Without the rested bonus.</param>
/// <param name="Buffed">With an extra buff on: food, elixirs, other players' or world buffs.</param>
public sealed record Kills(int Npc, int Level, int Fights, double FightSeconds, int Gaps, double GapSeconds, int XpKills, double Xp, bool Buffed = false);

/// <summary>What you looted from one kind of mob, on all your characters.</summary>
public sealed record Loot(int Corpses, double Copper, IReadOnlyDictionary<int, LootCount> Items);

public readonly record struct LootCount(int Times, int Count);

public sealed record Character(string Name, string? Class, int Level, long LastKill, IReadOnlyList<Kills> Kills)
{
    /// <summary>All kills of the mob (or of every mob) within a few levels of the one given: older ones were by a weaker you.</summary>
    /// <param name="buffed">Only kills with extra buffs on, or only those without; null: all.</param>
    public Kills Near(int level, int? npc = null, bool? buffed = null)
    {
        var near = Kills.Where(k => (npc is null || k.Npc == npc) && (buffed is null || k.Buffed == buffed) && Math.Abs(k.Level - level) <= Guesses.PaceLevels).ToList();
        return new Kills(npc ?? 0, level, near.Sum(k => k.Fights), near.Sum(k => k.FightSeconds), near.Sum(k => k.Gaps),
            near.Sum(k => k.GapSeconds), near.Sum(k => k.XpKills), near.Sum(k => k.Xp));
    }
}

/// <summary>Everything AskBot recorded of your own farming; empty until you've played with it.</summary>
public sealed class Played
{
    public static readonly Played None = new([], new Dictionary<int, Loot>(), new Dictionary<int, Loot>());

    private readonly Dictionary<int, double> _perDrop;

    public Played(IReadOnlyList<Character> characters, IReadOnlyDictionary<int, Loot> loot, IReadOnlyDictionary<int, Loot> skins)
    {
        Characters = characters.OrderByDescending(c => c.LastKill).ToList();
        Loot = loot;
        Skins = skins;
        _perDrop = loot.Values.SelectMany(l => l.Items).GroupBy(i => i.Key).ToDictionary(g => g.Key, g =>
            (Guesses.CountWeight + g.Sum(i => i.Value.Count)) / (Guesses.CountWeight + g.Sum(i => i.Value.Times)));
    }

    /// <summary>The last one to kill something first.</summary>
    public IReadOnlyList<Character> Characters { get; }

    public IReadOnlyDictionary<int, Loot> Loot { get; }
    public IReadOnlyDictionary<int, Loot> Skins { get; }

    /// <summary>How many come in one drop, from all your loot of it. forever-db doesn't say, so 1 until you've seen some.</summary>
    public double PerDrop(int item) => _perDrop.GetValueOrDefault(item, 1);

    /// <summary>The character asked for, else the last one played.</summary>
    public Character? Find(string? name) => Characters.FirstOrDefault(c => c.Name == name) ?? Characters.FirstOrDefault();

    internal static Played From(File? f) => f is null ? None : new Played(
        f.Chars.Select(c => new Character(c.Name, c.Class, c.Level, c.Last, c.Kills.Select(k =>
            new Kills((int)k[0], (int)k[1], (int)k[2], k[3], (int)k[4], k[5], (int)k[6], k[7], k.Length > 8 && k[8] != 0)).ToList())).ToList(),
        Read(f.Loot), Read(f.Skin));

    private static Dictionary<int, Loot> Read(double[][] rows) => rows.ToDictionary(r => (int)r[0], r =>
        new Loot((int)r[1], r[2], r.Skip(3).Chunk(3).ToDictionary(i => (int)i[0], i => new LootCount((int)i[1], (int)i[2]))));

    /// <summary>Rows as build.lua writes them.</summary>
    internal sealed record File(List<CharacterFile> Chars, double[][] Loot, double[][] Skin);

    internal sealed record CharacterFile(string Name, string? Class, int Level, long Last, double[][] Kills);
}
