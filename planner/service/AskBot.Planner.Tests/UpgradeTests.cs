using System.Text;
using AskBot.Planner.Core;

namespace AskBot.Planner.Tests;

public class UpgradeTests
{
    private const string Json = """
        {"version":"v1","classes":{
          "SHAMAN":{"default":2,"specs":[{"name":"Elemental","weights":{"SP":1,"SPELLCRIT":8,"SPELLHIT":8,"INT":0.8}},
            {"name":"Enhancement","weights":{"STR":1,"AGI":0.6,"DPS":5,"HIT":9,"CRIT":9,"ARMOR":0.02}}],
            "weapons":["Axes","Two-Handed Axes","Maces","Staves"],"armor":[2,3],"shield":true,"dual":false},
          "ROGUE":{"default":1,"specs":[{"name":"Combat","weights":{"AGI":1,"DPS":5}}],"weapons":["Swords"],"armor":[2,2],"shield":false,"dual":true}},
        "sim":{"version":"v1","specs":[{"class":"SHAMAN","name":"Enhancement","dps":1000,"weights":{"STR":0.5,"CRIT":0.7,"DPS":3},"hit":[[0,0],[60,100],[240,100]]}]},
        "suffixes":{"9":{"n":"of the Bear","by":{"4":{"STR":3}}}},
        "items":[
          {"id":1,"n":"Mail Hat","q":2,"t":1,"a":3,"l":10,"il":15,"s":{"STR":9},"src":[["quest","Q",0,77]]},
          {"id":2,"n":"Leather Hat","q":2,"t":1,"a":2,"l":10,"il":15,"s":{"STR":4},"src":[["quest","Q2",0,78]]},
          {"id":3,"n":"Horde Hat","q":3,"t":1,"a":2,"l":10,"il":15,"s":{"STR":50},"src":[["quest","Q3",2,79]]},
          {"id":4,"n":"Ring","q":2,"t":11,"l":10,"il":15,"b":2,"rs":1,"p":4,"s":{"STR":1},"src":[["world","World drop",0]]},
          {"id":5,"n":"Late Hat","q":2,"t":1,"a":2,"il":30,"s":{"STR":40},"src":[["quest","Q4",0,80]]},
          {"id":6,"n":"Big Axe","q":2,"t":13,"w":1,"h":4,"d":20,"l":10,"il":15,"s":{},"src":[["dungeon","D",0]]},
          {"id":7,"n":"Small Axe","q":2,"t":13,"w":1,"h":2,"d":15,"l":10,"il":15,"s":{},"src":[["dungeon","D",0]]},
          {"id":8,"n":"Shield","q":2,"t":13,"w":7,"h":3,"l":10,"il":15,"s":{"STR":30},"src":[["dungeon","D",0]]},
          {"id":9,"n":"Sword","q":2,"t":13,"w":9,"h":2,"d":99,"l":10,"il":15,"s":{},"src":[["dungeon","D",0]]},
          {"id":10,"n":"Goggles","q":2,"t":1,"a":1,"l":10,"il":15,"pr":"Engineering","pk":100,"s":{"STR":80},"src":[["crafted","Engineering",0]]},
          {"id":11,"n":"Bound Hat","q":2,"t":1,"a":1,"l":10,"il":15,"b":1,"s":{"STR":70},"src":[["crafted","Tailoring",0]]}]}
        """;

    private static readonly GearData Data = GearData.Parse(Encoding.UTF8.GetBytes(Json));
    private static readonly HashSet<string> All = ["quest", "dungeon", "world", "crafted", "ah"];
    private static readonly House House = new("eu Alliance", 100_000, new Dictionary<string, string>
    {
        ["4:9"] = "90000,500,600,2 99000,700,800,1", ["4"] = "1000,5,5,1",
    });

    private static WornGear Me(int level = 15, Dictionary<int, string>? worn = null, string[]? skills = null, int[]? done = null) => new("Me", "SHAMAN", 'A', level,
        "Enhancement", 1, worn ?? [], new Dictionary<int, PlainGear> { [16] = new("Worn Mace", false, 0, 3) }, (skills ?? []).ToHashSet(), (done ?? []).ToHashSet());

    private static UpgradeResult Find(WornGear me, HashSet<string>? sources = null, double? maxPrice = null) =>
        new UpgradeFinder(Data).Find(new UpgradeRequest("SHAMAN", null, me.Level, 'A', sources ?? All, maxPrice), me, House);

    private static SlotResult At(UpgradeResult r, Slot slot) => r.Slots[(int)slot];

    [Fact]
    public void Leaves_out_what_the_character_cant_have()
    {
        Assert.Equal("Leather Hat", At(Find(Me()), Slot.Head).Best!.Name); // mail from 40; the other side's; not until 25
        Assert.Equal("Late Hat", At(Find(Me(25)), Slot.Head).Best!.Name);
        Assert.Null(At(Find(Me(done: [78])), Slot.Head).Best);
        Assert.Null(At(Find(Me(), sources: ["dungeon"]), Slot.Head).Best);
        Assert.Equal("train Mail", At(Find(Me(40, skills: ["Axes"], done: [80])), Slot.Head).Best!.Needs);
    }

    [Theory]
    [InlineData(24, 20, 21)] // 3 below the quest's level
    [InlineData(24, 23, 23)] // not before it can be taken
    [InlineData(0, 12, 12)] // a quest without a level of its own
    public void A_reward_counts_from_when_its_quest_can_be_done(int quest, int from, int first)
    {
        var finder = new UpgradeFinder(Data, new Dictionary<int, QuestLevel> { [80] = new(quest, from) });
        SlotResult Head(int level) => At(finder.Find(new UpgradeRequest("SHAMAN", null, level, 'A', All), Me(level), House), Slot.Head);
        Assert.NotEqual("Late Hat", Head(first - 1).Best!.Name);
        Assert.Equal(("Late Hat", first, false), (Head(first).Best!.Name, Head(first).Best!.Level, Head(first).Best!.LevelGuessed));
        Assert.True(At(Find(Me(25)), Slot.Head).Best!.LevelGuessed); // no quest levels: from the item level
    }

    [Fact]
    public void Nothing_is_suggested_for_no_gain()
    {
        var elemental = new UpgradeFinder(Data).Find(new UpgradeRequest("SHAMAN", "Elemental", 15, 'A', All), Me(worn: new() { [1] = "2" }), House);
        Assert.True(At(elemental, Slot.Head).Best!.IsWorn);
        Assert.All(elemental.Slots.Skip(1).Where(s => s.Slot != Slot.MainHand), s => Assert.Null(s.Best));
    }

    [Theory]
    [InlineData("Leather Hat", "Axes")]
    [InlineData("Goggles", "Engineering")]
    [InlineData("Bound Hat", "Tailoring")]
    public void Some_gear_is_only_for_a_profession(string best, string skill) =>
        Assert.Equal(best, At(Find(Me(skills: [skill]) with { Ranks = new Dictionary<string, int> { [skill] = 100 } }), Slot.Head).Best!.Name);

    [Fact]
    public void Too_low_a_profession_wont_do_and_knowing_only_professions_says_nothing_of_weapons()
    {
        var r = Find(Me(skills: ["Engineering"]) with { Ranks = new Dictionary<string, int> { ["Engineering"] = 99 } });
        Assert.Equal("Leather Hat", At(r, Slot.Head).Best!.Name);
        Assert.Null(At(r, Slot.MainHand).Best!.Needs);
    }

    [Fact]
    public void Auction_house_suffixes_are_items_of_their_own_at_their_price()
    {
        var ring = At(Find(Me()), Slot.Ring1).Best!;
        Assert.Equal(("Ring of the Bear", 4.0, 700.0), (ring.Name, ring.Score, ring.Price));
        // The plain one was last seen long before the scan, so it isn't for sale: it counts as the drop it is.
        Assert.Null(At(Find(Me(), maxPrice: 600), Slot.Ring1).Best!.Price);
    }

    [Fact]
    public void Worn_gear_keeps_its_suffix_whatever_other_bonuses_it_has() =>
        Assert.Equal(("Ring of the Bear", 4.0), (At(Find(Me(worn: new() { [11] = "4:555:9" })), Slot.Ring1).Now!.Name, At(Find(Me(worn: new() { [11] = "4:9" })), Slot.Ring1).Now!.Score));

    [Fact]
    public void Weapons_are_chosen_as_a_pair_and_gains_are_against_what_is_worn()
    {
        var r = Find(Me(worn: new() { [1] = "2", [16] = "555" }));
        Assert.Equal(("Small Axe", "Shield"), (At(r, Slot.MainHand).Best!.Name, At(r, Slot.OffHand).Best!.Name)); // 75 + 30 beats 100
        Assert.Equal(("Worn Mace", 60.0), (At(r, Slot.MainHand).Now!.Name, At(r, Slot.MainHand).Gain));
        Assert.Contains(At(r, Slot.MainHand).Others, o => o.Item.Name == "Big Axe" && o.Gain == 85);
        Assert.True(At(r, Slot.Head).Best!.IsWorn);
        Assert.Equal(19, r.Now); // the hat's 4 and the mace's 15
    }

    [Fact]
    public void Swords_need_a_class_that_learns_them_or_the_skill()
    {
        Assert.DoesNotContain(At(Find(Me()), Slot.MainHand).Others, o => o.Item.Name == "Sword");
        Assert.Equal("Sword", At(Find(Me(skills: ["Swords"])), Slot.MainHand).Best!.Name);
    }

    [Fact]
    public void Simulated_weights_only_at_60_with_hit_worth_nothing_past_the_cap()
    {
        var rules = Data.Classes["SHAMAN"];
        Assert.False(Data.SpecFor(rules, null, 59).Simulated);
        Assert.False(Data.SpecFor(rules, "Elemental", 60).Simulated);
        var spec = Data.SpecFor(rules, null, 60);
        Assert.Equal([0, 50, 100, 100, 100], new[] { 0.0, 3, 6, 12, 99 }.Select(h => UpgradeFinder.HitValue(spec, h)));
        Assert.Equal(0.7 * 14 * 2, UpgradeFinder.Score(new Dictionary<string, double> { ["CRIT"] = 2, ["HIT"] = 5 }, spec), 6);
        // Spells and weapons share one rating.
        Assert.Equal(16, UpgradeFinder.Score(new Dictionary<string, double> { ["CRIT"] = 1, ["HIT"] = 1 }, rules.Specs[0]), 6);
    }

    [Fact]
    public void Matches_trying_every_set_and_never_breaks_the_rules()
    {
        var spec = Data.SpecFor(Data.Classes["SHAMAN"], null, 60);
        var random = new Random(1);
        Slot[] used = [Slot.Head, Slot.Ring1, Slot.Ring2, Slot.MainHand, Slot.OffHand];
        for (var round = 0; round < 150; round++)
        {
            var id = 0;
            Candidate Item(int hand = 0)
            {
                var item = new GearItem(++id, "x", 2, 0, 0, 0, hand, 0, 0, 1, 1, random.Next(2) == 0, 0, [], null, random.Next(3) == 0 ? 5 : 0, 1, null, false,
                    new Dictionary<string, double>(), [], null);
                var score = random.Next(60);
                return new Candidate(item, 0, "x", score, score * 0.5, random.Next(5), null, false, [], item.Stats, item.Unique ? 1 : 2, null);
            }

            var lists = Enum.GetValues<Slot>().Select(_ => new List<Candidate>()).ToArray();
            lists[(int)Slot.Head] = [Item(), Item(), Item(), Item()];
            lists[(int)Slot.Ring1] = lists[(int)Slot.Ring2] = [Item(), Item(), Item(), Item()];
            lists[(int)Slot.MainHand] = [Item(1), Item(4), Item(4)];
            lists[(int)Slot.OffHand] = [Item(3), Item(3)];

            var best = double.NegativeInfinity;
            var set = new Candidate?[lists.Length];
            void Every(int n)
            {
                if (n == used.Length)
                {
                    if (UpgradeFinder.Legal(set)) best = Math.Max(best, UpgradeFinder.Value(set, spec));
                    return;
                }

                foreach (var c in lists[(int)used[n]].Prepend(null))
                {
                    set[(int)used[n]] = c;
                    Every(n + 1);
                }
            }

            Every(0);
            var found = UpgradeFinder.Optimise(lists, new Candidate?[lists.Length], spec);
            Assert.True(UpgradeFinder.Legal(found));
            Assert.Equal(best, UpgradeFinder.Value(found, spec), 6);
        }
    }
}
