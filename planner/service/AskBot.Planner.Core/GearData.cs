using System.Text.Json;
using System.Text.Json.Serialization;

namespace AskBot.Planner.Core;

/// <summary>Where an item comes from: quest, dungeon, raid, mob, world, vendor, crafted, rep, pvp or ah.</summary>
/// <param name="Side">Only for that side; null: both.</param>
public sealed record GearSource(string Kind, string Text, char? Side = null, int Quest = 0);

/// <param name="Type">1 head, 2 neck, 3 shoulder, 4 back, 5 chest, 6 wrist, 7 hands, 8 waist, 9 legs, 10 feet, 11 finger, 12 trinket, 13 weapon, 14 ranged.</param>
/// <param name="Armor">1 cloth, 2 leather, 3 mail, 4 plate.</param>
/// <param name="Weapon">1 axe, 2 dagger, 3 fist, 4 mace, 5 held in the off hand, 6 polearm, 7 shield, 8 staff, 9 sword.</param>
/// <param name="Hand">1 main, 2 either, 3 off, 4 both.</param>
/// <param name="Ranged">1 bow, 2 crossbow, 3 gun, 4 thrown, 5 wand, 6 idol, 7 libram, 8 totem.</param>
/// <param name="Points">What a random suffix shares out; null if it can't have one.</param>
/// <param name="Profession">The profession it takes to wear it.</param>
/// <param name="ProfessionRank">The skill in it that takes.</param>
/// <param name="HasEffect">A proc, a use or another effect that no stat shows.</param>
public sealed record GearItem(int Id, string Name, int Quality, int Type, int Armor, int Weapon, int Hand, int Ranged, double Dps,
    int RequiredLevel, int ItemLevel, bool Unique, int Bind, IReadOnlyList<int> Classes, char? Side, int LimitCategory, int LimitQuantity,
    string? Set, bool HasEffect, IReadOnlyDictionary<string, double> Stats, IReadOnlyList<GearSource> Sources, int? Points, string? Profession = null, int ProfessionRank = 0)
{
    public const int Weapons = 13, RangedSlot = 14, Shield = 7, Held = 5, TwoHand = 4;

    /// <summary>The data gives level 1 for "no required level", whatever the item.</summary>
    public bool HasLevel => RequiredLevel > 1;

    private int GuessedLevel => Math.Max(1, ItemLevel - Guesses.GearLevelBelowItem);

    /// <summary>The level it can be had and worn at from a source, and whether that is a guess.</summary>
    public (int Level, bool Guessed) LevelFrom(GearSource source, IReadOnlyDictionary<int, QuestLevel>? quests)
    {
        if (source.Kind == "ah") return (Math.Max(1, RequiredLevel), false);
        if (source.Kind != "quest") return HasLevel ? (RequiredLevel, false) : (GuessedLevel, true);
        if (quests is null || !quests.TryGetValue(source.Quest, out var q)) return HasLevel ? (RequiredLevel, false) : (GuessedLevel, true);
        return (Math.Max(Math.Max(1, RequiredLevel), Math.Max(q.From, q.Level - Guesses.QuestLevelsAhead)), false);
    }
}

public sealed record Suffix(string Name, IReadOnlyDictionary<int, IReadOnlyDictionary<string, double>> ByPoints);

/// <param name="Hit">DPS gained by hit rating on gear (points of a rising line); empty: hit has a weight like other stats.</param>
public sealed record GearSpec(string Name, IReadOnlyDictionary<string, double> Weights, IReadOnlyList<(double Percent, double Value)> Hit, double Dps = 0)
{
    public bool Simulated => Hit.Count > 0;
}

/// <param name="Armor">The heaviest armour before level 40 and from it.</param>
public sealed record ClassRules(string Name, int DefaultSpec, IReadOnlyList<GearSpec> Specs, IReadOnlySet<string> Weapons, (int Before, int From40) Armor,
    bool Shield, bool DualWield);

/// <summary>gear.json, made by tools/build_gear.js: items, random suffixes, and each class's rules and weights.</summary>
public sealed class GearData
{
    private readonly Dictionary<(string Class, string Spec), GearSpec> _simulated;

    private GearData(File f)
    {
        Version = f.Version;
        SimulatorVersion = f.Sim.Version;
        Items = f.Items.ToDictionary(i => i.Id, i => i.ToItem());
        Suffixes = f.Suffixes.ToDictionary(s => s.Key, s => new Suffix(s.Value.N,
            s.Value.By.ToDictionary(b => b.Key, b => (IReadOnlyDictionary<string, double>)b.Value)));
        Classes = f.Classes.ToDictionary(c => c.Key, c => new ClassRules(c.Key, c.Value.Default - 1,
            [.. c.Value.Specs.Select(s => new GearSpec(s.Name, s.Weights, []))], c.Value.Weapons.ToHashSet(),
            (c.Value.Armor[0], c.Value.Armor[1]), c.Value.Shield, c.Value.Dual));
        // In the file, hit is in rating: 10 to a percent.
        _simulated = f.Sim.Specs.ToDictionary(s => (s.Class, s.Name),
            s => new GearSpec(s.Name, s.Weights, [.. s.Hit.Select(h => (h[0] / 10, h[1]))], s.Dps));
    }

    public string Version { get; }
    public string SimulatorVersion { get; }
    public IReadOnlyDictionary<int, GearItem> Items { get; }
    public IReadOnlyDictionary<int, Suffix> Suffixes { get; }
    public IReadOnlyDictionary<string, ClassRules> Classes { get; }

    /// <summary>At 60 the simulator's weights where there are some; otherwise AskBot's own, as in game.</summary>
    public GearSpec SpecFor(ClassRules rules, string? name, int level)
    {
        // "Feral (bear)" and the like are specs of their own.
        var spec = rules.Specs.FirstOrDefault(s => s.Name.Equals(name, StringComparison.OrdinalIgnoreCase)) ?? rules.Specs[rules.DefaultSpec];
        return level >= 60 && _simulated.TryGetValue((rules.Name, spec.Name), out var simulated) ? simulated : spec;
    }

    public static GearData Parse(ReadOnlySpan<byte> json) =>
        new(JsonSerializer.Deserialize<File>(json, JsonSerializerOptions.Web) ?? throw new JsonException("gear.json is empty"));

    internal static char? Side(int n) => n switch { 1 => 'A', 2 => 'H', _ => null };

    private sealed record File(string Version, Dictionary<string, ClassFile> Classes, SimFile Sim, Dictionary<int, SuffixFile> Suffixes, List<ItemFile> Items);

    private sealed record ClassFile(int Default, List<SpecFile> Specs, List<string> Weapons, int[] Armor, bool Shield, bool Dual);

    private sealed record SpecFile(string Name, Dictionary<string, double> Weights);

    private sealed record SimFile(string Version, List<SimSpecFile> Specs);

    private sealed record SimSpecFile(string Class, string Name, double Dps, Dictionary<string, double> Weights, double[][] Hit);

    private sealed record SuffixFile(string N, Dictionary<int, Dictionary<string, double>> By);

    private sealed record ItemFile(int Id, string N, int Q, int T, Dictionary<string, double> S, int A, int W, int H, int R, double D, int L, int Il,
        int U, int B, int[]? C, int F, int Lc, int Lq, string? Set, int X, JsonElement[][]? Src, int Rs, int P, string? Pr, int Pk)
    {
        // The game's class numbers.
        private static readonly string[] ClassNames =
            ["", "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "", "SHAMAN", "MAGE", "WARLOCK", "", "DRUID"];

        [JsonIgnore]
        public static IReadOnlyList<string> Names => ClassNames;

        public GearItem ToItem() => new(Id, N, Q, T, A, W, H, R, D, L, Il, U == 1, B, C ?? [], Side(F), Lc, Lq, Set, X == 1, S,
            [.. (Src ?? []).Select(s => new GearSource(s[0].GetString()!, s[1].GetString()!, Side(s[2].GetInt32()), s.Length > 3 ? s[3].GetInt32() : 0))],
            Rs == 1 ? P : null, Pr, Pk);
    }

    /// <summary>The game's number of a class, as items list them.</summary>
    public static int ClassNumber(string name) => ItemFile.Names.ToList().IndexOf(name);
}
