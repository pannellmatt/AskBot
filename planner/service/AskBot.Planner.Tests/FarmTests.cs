using System.Text;
using System.Text.Json;
using AskBot.Planner.Core;

namespace AskBot.Planner.Tests;

public class FarmMathTests
{
    [Fact]
    public void The_plans_worked_example()
    {
        var kph = FarmMath.KillsPerHour(killSeconds: 20, walkSeconds: 6, spawns: 10, respawnSeconds: 300);
        Assert.Equal(120, kph, 6);
        var kills = kph * 2;
        var drop = FarmMath.ValueDrop(kills, new DropInput(0.5, new SalePrice(200, 100, false, 0), 50));
        Assert.Equal((120, 30, 30), (drop.Units, drop.AhUnits, drop.Absorb));
        Assert.Equal(4845 + 4500, drop.Copper, 6);
        var total = kills * 100 + drop.Copper;
        Assert.Equal(16672.5, total / 2, 6);
        Assert.True(FarmMath.Crowded(drop, total));
    }

    [Theory]
    [InlineData(200, 0, false, 50)] // nothing sells
    [InlineData(200, 100, true, 50)] // little history
    [InlineData(200, 100, false, 190)] // the vendor pays as much as the AH after its cut
    public void Goes_to_the_vendor(double quote, double sold, bool thin, double vendor)
    {
        var drop = FarmMath.ValueDrop(10, new DropInput(1, new SalePrice(quote, sold, thin, 0), vendor));
        Assert.Equal((10 * vendor, 0), (drop.Copper, drop.AhUnits));
        Assert.False(FarmMath.Crowded(drop, drop.Copper));
    }

    [Fact]
    public void An_unknown_vendor_price_counts_as_nothing() =>
        Assert.Equal(0, FarmMath.ValueDrop(10, new DropInput(1, null, null)).Copper);

    [Theory]
    [InlineData(18, 18, 135)]
    [InlineData(18, 20, 148.5)]
    [InlineData(18, 17, 120)]
    [InlineData(19, 10, 0)]
    public void Classics_xp_rule(int level, double mob, double xp) => Assert.Equal(xp, FarmMath.ClassicXp(level, mob), 6);

    [Fact]
    public void Xp_with_a_rested_bonus_in_it_is_not_believed()
    {
        Assert.True(FarmMath.Believable(150, 20, 21));
        Assert.False(FarmMath.Believable(290, 20, 20));
    }

    [Fact]
    public void Respawns_limit_kills() => Assert.Equal(36, FarmMath.KillsPerHour(5, 1, 3, 300), 6);
}

public class MarketTests
{
    [Fact]
    public void Sale_prices_match_engine_js()
    {
        using var file = JsonDocument.Parse(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "Fixtures", "sellstats.json")));
        var scan = file.RootElement.GetProperty("scan").GetInt64();
        foreach (var c in file.RootElement.GetProperty("cases").EnumerateArray())
        {
            var points = c.GetProperty("points").EnumerateArray()
                .Select(p => new PricePoint(p[0].GetInt64(), p[1].GetInt64(), p[2].GetInt64(), p[3].GetInt32())).ToList();
            var actual = House.Stats(points, scan);
            var expected = c.GetProperty("expected");
            Assert.Equal(expected.ValueKind == JsonValueKind.Null, actual is null);
            if (actual is null) continue;
            Assert.Equal(expected.GetProperty("quote").GetDouble(), actual.Quote, 6);
            Assert.Equal(expected.GetProperty("soldPerDay").GetDouble(), actual.SoldPerDay, 6);
            Assert.Equal(expected.GetProperty("thin").GetBoolean(), actual.Thin);
        }
    }

    [Theory]
    [InlineData(1, 9, 70.0, "AskBot")]
    [InlineData(2, 9, 6.25, "Auctionator")] // AskBot's 0 doesn't beat a real price
    [InlineData(3, 9, 9.0, "forever-db")]
    [InlineData(2_000, 0, 0.0, "forever-db")]
    [InlineData(4, null, 0.0, "AskBot")] // everyone who knows it says 0
    [InlineData(5, null, null, "unknown")]
    public void Vendor_price_order(int item, int? foreverDb, double? copper, string source)
    {
        var market = Market.Parse("""{"houses":{},"askbot":{"1":70,"2":0,"4":0},"auctionator":{"1":60,"2":6.25}}"""u8);
        Assert.Equal(new VendorPrice(copper, source), market.Vendor(item, foreverDb));
    }

    [Fact]
    public void Random_suffixes_are_one_item_at_the_middle_price()
    {
        static string Rows(int price) => string.Join(' ', Enumerable.Range(0, 5).Select(i => $"{1000000 + i * 43200},{price},{price},{(i % 2 == 0 ? 10 : 5)}"));
        var house = new House("x", 1000000 + 4 * 43200, new Dictionary<string, string>
        {
            ["7:1"] = Rows(100), ["7:2"] = Rows(900), ["7:-3"] = Rows(300), ["70"] = Rows(5),
        });
        var price = house.Price(7)!;
        Assert.Equal((300, 3, false), (price.Quote, price.Suffixes, price.Thin));
        Assert.Equal(3 * house.Price(70)!.SoldPerDay, price.SoldPerDay, 6);
        Assert.Null(house.Price(8));
    }
}

public class WorldTests
{
    private static Item Green(int sources) => new(1, "x", 2, 4, 2, 100, sources);

    [Fact]
    public void Few_corpses_with_no_usual_chance_are_left_out()
    {
        var pooled = new UsualChance(1, 0, 1);
        Assert.Null(World.Settle(new Drop(1, 1, 1), Green(1), pooled));
        Assert.NotNull(World.Settle(new Drop(1, 0.5, 40), Green(1), pooled with { Corpses = 40 }));
    }

    [Fact]
    public void A_fluke_is_pulled_to_the_usual_chance() =>
        Assert.Equal((100 * 0.01 + 1) / 110, World.Settle(new Drop(1, 0.1, 10), Green(3), new UsualChance(0.01, 9, 10))!.Chance, 9);

    [Fact]
    public void Unbelievable_database_chances_are_left_out_or_capped()
    {
        Assert.Null(World.Settle(new Drop(1, 0.45, 0), Green(3), new UsualChance(0.45, 1, 0)));
        Assert.Null(World.Settle(new Drop(1, 0.0314, 0), Green(250), new UsualChance(0.0314, 1, 0)));
        Assert.Equal(0.001, World.Settle(new Drop(1, 0.03, 0), Green(250), new UsualChance(0.0001, 200, 0))!.Chance, 9);
        Assert.Equal(0.001, World.Settle(new Drop(1, 0.1, 30), Green(250), new UsualChance(0.0001, 200, 30))!.Chance, 9);
        // Cloth differs a lot from mob to mob: left alone.
        Assert.Equal(0.4, World.Settle(new Drop(1, 0.4, 0), new Item(1, "Cloth", 1, 7, 0, 1, 800), new UsualChance(0.01, 200, 0))!.Chance);
    }

    [Theory]
    [InlineData(0, 16, 0)] // carries none
    [InlineData(40, 10, 70)] // few kills: halfway to the usual 100
    public void Coin_is_settled_unless_there_is_none(int coin, int kills, double expected)
    {
        static string Mob(int id, int coin, int kills) =>
            $$"""{"id":{{id}},"name":"m","min":20,"max":20,"rank":0,"type":null,"coin":{{coin}},"coinKills":{{kills}},"respawn":null,"unknown":0,"xp":[],"spawns":[[1,0,0,0,5,5,1]],"drops":[],"skin":[]}""";
        var world = World.Parse(Encoding.UTF8.GetBytes(
            $$"""{"build":"b","zones":{},"items":{},"mobs":[{{Mob(1, coin, kills)}},{{Mob(2, 100, 900)}},{{Mob(3, 100, 900)}}]}"""));
        Assert.Equal(expected, world.Mobs[0].Coin, 6);
    }

    [Fact]
    public void Spawns_split_into_spots()
    {
        Spawn At(double x, double share = 1) => new(1, 0, x, 0, x, 0, share);
        var spots = SpawnCluster.Find([At(0), At(50), At(100), At(500), At(510)]);
        Assert.Equal([3, 2], spots.Select(s => s.Count));
        Assert.Equal([50, 10], spots.Select(s => s.Spacing));
        Assert.Equal(50, spots[0].MapX);
        // Half the points hold another mob: half as many, and the next one further away.
        var shared = Assert.Single(SpawnCluster.Find([At(0, 0.5), At(50, 0.5)]));
        Assert.Equal(1, shared.Count);
        Assert.Equal(50 * Math.Sqrt(2), shared.Spacing, 6);
    }
}

public class FarmRankerTests
{
    private const string Prices = """{"houses":{"h":{"scan":1000,"items":{}}},"askbot":{"10":100,"11":100,"12":100},"auctionator":{}}""";

    private static string Spawns(int n) => string.Join(',', Enumerable.Range(0, n).Select(i => $"[1,0,{i * 20},0,50,50,1]"));

    private static string Mob(int id, int level, int rank, int spawns, string drops, string xp = "") =>
        $$"""{"id":{{id}},"name":"m{{id}}","min":{{level}},"max":{{level}},"rank":{{rank}},"type":null,"coin":10,"coinKills":50,"respawn":null,"unknown":0,"xp":[{{xp}}],"spawns":[{{Spawns(spawns)}}],"drops":[{{drops}}],"skin":[12,5000]}""";

    private readonly FarmRanker _ranker = new(World.Parse(Encoding.UTF8.GetBytes($$"""
        {"build":"b","zones":{"1":"Zone"},"items":{"10":["Ten",1,7,0,5,9],"11":["Eleven",1,7,0,5,9],"12":["Hide",1,7,0,5,9]},"mobs":[
        {{Mob(1, 20, 0, 20, "10,5000,0", "20,99")}},{{Mob(2, 20, 1, 20, "10,9000,0")}},{{Mob(3, 20, 4, 20, "10,9000,0")}},
        {{Mob(4, 30, 0, 20, "10,9000,0")}},{{Mob(5, 12, 0, 20, "11,8000,0")}},{{Mob(6, 20, 0, 2, "10,9000,0")}},{{Mob(7, 21, 0, 5, "10,9000,0")}}]}
        """)), Market.Parse(Encoding.UTF8.GetBytes(Prices)));

    private static readonly House House = new("h", 1000, new Dictionary<string, string>());
    private static readonly FarmRequest Request = new(20, 20, 2, false, false);

    private static int[] Ids(IEnumerable<FarmResult> farms) => farms.Select(f => f.NpcId).ToArray();

    [Fact]
    public void Leaves_out_elites_rares_stragglers_and_other_levels() => Assert.Equal([5, 1, 7], Ids(_ranker.Farms(Request, House, 10)));

    [Fact]
    public void Elites_when_asked() => Assert.Equal(2, _ranker.Farms(Request with { IncludeElites = true }, House, 10)[0].NpcId);

    [Fact]
    public void Only_mobs_that_drop_the_item() => Assert.Equal([5], Ids(_ranker.Farms(Request with { ItemId = 11 }, House, 10)));

    [Fact]
    public void Only_the_zone() => Assert.Empty(_ranker.Farms(Request with { ZoneId = 2 }, House, 10));

    [Fact]
    public void Skinning_adds_hides_only_when_asked()
    {
        double Gold(bool skin) => _ranker.Farms(Request with { Skinning = skin }, House, 10).Single(f => f.NpcId == 1).CopperPerHour;
        Assert.True(Gold(true) > Gold(false));
    }

    [Fact]
    public void Grinds_need_12_mobs_and_xp_needs_your_level()
    {
        Assert.Equal([5, 1], Ids(_ranker.GoldGrind(Request, House, 10)));
        var xp = Assert.Single(_ranker.XpGrind(Request, House, 10));
        Assert.Equal((1, 99, true), (xp.NpcId, xp.XpPerKill, xp.XpConfirmed));
    }

    [Fact]
    public void Unrecorded_xp_follows_Classics_rule()
    {
        var xp = _ranker.XpGrind(Request with { Level = 19 }, House, 10).Single(f => f.NpcId == 1);
        Assert.Equal((5 * 19 + 45) * 1.05, xp.XpPerKill, 6);
        Assert.False(xp.XpConfirmed);
    }
}

public class PlayedTests
{
    // Two mobs alike in every way, 20 at a spot 20 yards apart; 10 drops from both, 12 is listed for neither.
    private static readonly World World = World.Parse(Encoding.UTF8.GetBytes($$"""
        {"build":"b","zones":{"1":"Zone"},"items":{"10":["Ten",1,7,0,5,9],"12":["Twelve",1,7,0,5,9]},"mobs":[{{Mob(1)}},{{Mob(2)}}]}
        """));

    private static string Mob(int id) =>
        $$"""{"id":{{id}},"name":"m{{id}}","min":20,"max":20,"rank":0,"type":null,"coin":10,"coinKills":90,"respawn":null,"unknown":0,"xp":[],"spawns":[{{string.Join(',', Enumerable.Range(0, 20).Select(i => $"[1,0,{i * 20},0,50,50,1]"))}}],"drops":[10,5000,0],"skin":[]}""";

    private static readonly House House = new("h", 1000, new Dictionary<string, string>());
    private static readonly FarmRequest Request = new(20, null, 2, false, false);
    private const double Walk = 20 / Guesses.YardsPerSecond;

    private static FarmRanker Ranker(string played) => new(World, Market.Parse(Encoding.UTF8.GetBytes(
        "{\"played\":" + played + ""","houses":{},"askbot":{"10":100,"12":100},"auctionator":{}}""")));

    private static string Me(string kills, string loot = "") =>
        $$"""{"chars":[{"name":"Old","class":"MAGE","level":60,"last":1,"kills":[]},{"name":"Me","class":"HUNTER","level":20,"last":2,"kills":[{{kills}}]}],"loot":[{{loot}}],"skin":[]}""";

    [Fact]
    public void Guesses_until_there_are_kills()
    {
        Assert.Equal(new Pace(20, 4, 0, 0), Ranker("null").PaceOf(Request));
        Assert.Equal(new Pace(20, 4, 0, 0), Ranker(Me("[1,20,4,40,4,100,0,0]")).PaceOf(Request)); // too few
        Assert.Equal(new Pace(20, 4, 0, 0), Ranker(Me("[1,12,90,900,80,2000,0,0]")).PaceOf(Request)); // too long ago
    }

    [Fact]
    public void Kills_with_extra_buffs_are_kept_apart()
    {
        // 10 s fights and 120 XP; 5 s and 180 XP with extra buffs on.
        var ranker = Ranker(Me("[1,20,50,500,50,1250,5,600,0],[1,20,50,250,50,1000,5,900,1]"));
        Assert.Equal((10, 50, false, 50), Of(false));
        Assert.Equal((5, 50, true, 50), Of(true));
        Assert.Equal([120, 180], new[] { false, true }.Select(b => ranker.XpGrind(Request with { Buffed = b }, House, 10).Single(f => f.NpcId == 1).XpPerKill));
        Assert.Equal([25, 20], new[] { false, true }.Select(b => ranker.Farms(Request with { Buffed = b }, House, 10).Single(f => f.NpcId == 1).YourSeconds!.Value));

        // Enough fights but too few in a row: only the time between them is from all kills, not guessed.
        var mixed = Ranker(Me("[1,20,50,500,50,1250,0,0,0],[1,20,5,25,4,100,0,0,1]")).PaceOf(Request with { Buffed = true });
        Assert.Equal((5, 54, true), (mixed.FightSeconds, mixed.Gaps, mixed.OtherFromAll));
        Assert.NotEqual(Guesses.LootSeconds, mixed.OtherSeconds);
        Assert.False(ranker.PaceOf(Request with { Buffed = true }).OtherFromAll);

        // Too few of the kind asked for: all of them.
        ranker = Ranker(Me("[1,20,4,40,4,100,0,0,0],[1,20,4,20,4,80,0,0,1]"));
        Assert.Equal((7.5, 8, null, 0), Of(true));

        (double, int, bool?, int) Of(bool buffed)
        {
            var pace = ranker.PaceOf(Request with { Buffed = buffed });
            return (pace.FightSeconds, pace.Fights, pace.Buffed, pace.BuffedFights);
        }
    }

    [Fact]
    public void Your_times_carry_over_to_mobs_you_have_not_fought()
    {
        // 10 s fights, 25 s from kill to kill.
        var ranker = Ranker(Me("[1,20,100,1000,100,2500,0,0]"));
        var pace = ranker.PaceOf(Request);
        Assert.Equal((10, 100, 100), (pace.FightSeconds, pace.Fights, pace.Gaps));
        Assert.Equal(15 - Walk, pace.OtherSeconds, 6);
        var farms = ranker.Farms(Request, House, 10);
        Assert.All(farms, f => Assert.Equal(144, f.KillsPerHour, 6));
        Assert.Equal((0, null), (farms.Single(f => f.NpcId == 2).TimedKills, farms.Single(f => f.NpcId == 2).YourSeconds));
        Assert.Equal((100, 25.0), (farms.Single(f => f.NpcId == 1).TimedKills, farms.Single(f => f.NpcId == 1).YourSeconds));
    }

    [Fact]
    public void Real_pace_takes_over_even_when_respawns_are_faster_than_guessed()
    {
        // 12 s a kill is 300 an hour: the guessed respawn allows only 240.
        var farm = Ranker(Me("[1,20,990,4950,990,11880,0,0]")).Farms(Request, House, 10).Single(f => f.NpcId == 1);
        Assert.Equal(3600 / World.Blend(15, 10, 12, 990), farm.KillsPerHour, 6);
        Assert.DoesNotContain(farm.Warnings, w => w.Contains("respawn"));
    }

    [Fact]
    public void A_typed_time_is_a_what_if_for_every_mob()
    {
        var farms = Ranker(Me("[1,20,100,1000,100,2500,0,0]")).Farms(Request with { KillSeconds = 60 }, House, 10);
        Assert.All(farms, f => Assert.Equal(3600 / (60 + 4 + Walk), f.KillsPerHour, 6));
    }

    [Fact]
    public void Your_loot_moves_the_chances_and_gives_the_counts()
    {
        // 100 corpses: 10 dropped 30 times, 60 in all; the unlisted 12 dropped 20 times; 5,000 copper.
        var farm = Ranker(Me("", "[1,100,5000,10,30,60,12,20,20]")).Farms(Request, House, 10).Single(f => f.NpcId == 1);
        var ten = farm.Drops.Single(d => d.ItemId == 10);
        Assert.Equal(0.4, ten.Chance, 9);
        Assert.Equal(0.4 * farm.KillsPerHour * 61 / 31, ten.UnitsPerHour, 6);
        Assert.Equal(0.1, farm.Drops.Single(d => d.ItemId == 12).Chance, 9);
        Assert.Equal(30 * farm.KillsPerHour, farm.CoinPerHour, 6);
        Assert.Equal(100, farm.YourCorpses);
        // The count per drop holds for the mob you haven't looted too.
        var other = Ranker(Me("", "[1,100,5000,10,30,60]")).Farms(Request, House, 10).Single(f => f.NpcId == 2);
        Assert.Equal(0.5 * other.KillsPerHour * 61 / 31, other.Drops[0].UnitsPerHour, 6);
    }

    [Fact]
    public void Xp_seen_in_game_is_confirmed()
    {
        var farm = Ranker(Me("[1,20,0,0,0,0,4,600]")).XpGrind(Request, House, 10).Single(f => f.NpcId == 1);
        Assert.Equal((150, true), (farm.XpPerKill, farm.XpConfirmed));
    }

    [Fact]
    public void The_character_last_played_is_the_default()
    {
        var played = Market.Parse(Encoding.UTF8.GetBytes("{\"played\":" + Me("") + ""","houses":{},"askbot":{},"auctionator":{}}""")).Played;
        Assert.Equal(["Me", "Old", "Me"], new[] { null, "Old", "gone" }.Select(n => played.Find(n)!.Name));
    }

    [Fact]
    public void Exports_every_farm_for_the_game()
    {
        var market = Market.Parse(Encoding.UTF8.GetBytes("{\"played\":" + Me("[1,20,100,1000,100,2500,0,0]") + ""","houses":{},"askbot":{"10":100},"auctionator":{}}"""));
        var lua = FarmExport.Lua(World, market, new House("a \"b\"", 1000, new Dictionary<string, string>()), 2000);
        Assert.Contains("version = 1, built = 2000, scan = 1000,", lua);
        Assert.Contains("""house = "a \"b\"", forever = "b",""", lua);
        // 10 copper and half of an item worth 100 a kill; nothing depends on how fast you kill.
        Assert.Contains("\"2|m2|20|20|1|50|50|20|2.86|300|60|0||10|,10:5000,\",", lua);
    }
}

public class TerritoryTests
{
    // A mob in the Barrens (20 there) and in Ashenvale (15), and one only in Westfall.
    private static readonly World World = World.Parse(Encoding.UTF8.GetBytes(
        "{\"build\":\"b\",\"zones\":{\"1413\":\"The Barrens\",\"1440\":\"Ashenvale\",\"1436\":\"Westfall\"},\"items\":{},\"mobs\":["
        + Mob(1, Spot(1413, 0, 20) + "," + Spot(1440, 9000, 15)) + "," + Mob(2, Spot(1436, 0, 20)) + "]}"));

    private static readonly FarmRanker Ranker = new(World, Market.Parse("""{"houses":{},"askbot":{},"auctionator":{}}"""u8));
    private static readonly House House = new("eu Alliance", 1000, new Dictionary<string, string>());

    private static string Spot(int zone, int at, int count) =>
        string.Join(',', Enumerable.Range(0, count).Select(i => $"[{zone},1,{at + i * 20},0,50,50,1]"));

    private static string Mob(int id, string spawns) =>
        $$"""{"id":{{id}},"name":"m","min":20,"max":20,"rank":0,"type":null,"coin":10,"coinKills":90,"respawn":3000,"unknown":0,"xp":[],"spawns":[{{spawns}}],"drops":[],"skin":[]}""";

    [Theory]
    [InlineData(null, null, "The Barrens,Westfall")]
    [InlineData('A', null, "Ashenvale,Westfall")] // its other spot, not left out altogether
    [InlineData('H', null, "The Barrens")]
    [InlineData('A', 1413, "The Barrens")] // asked for by name
    public void The_other_sides_home_zones_are_left_out(char? side, int? zone, string zones)
    {
        var request = new FarmRequest(20, null, 2, false, false, ZoneId: zone, Side: side);
        Assert.Equal(zones, string.Join(',', Ranker.Farms(request, House, 10).Select(f => f.Zone).Order(StringComparer.Ordinal).OrderBy(z => z == "Westfall")));
        Assert.All(Ranker.XpGrind(request, House, 10), f => Assert.Contains(f.Zone, zones));
    }

    [Fact]
    public void The_side_is_the_auction_houses() =>
        Assert.Equal(['A', 'H', null], new[] { "eu-forever-pve Alliance", "eu-forever-pve Horde", "h" }.Select(Territory.SideOf));

    [Fact]
    public void The_game_gets_each_sides_spot()
    {
        var lua = FarmExport.Lua(World, Market.Parse("""{"houses":{},"askbot":{},"auctionator":{}}"""u8), House, 1);
        Assert.Equal(["1|m|20|20|1440|", "2|m|20|20|1436|", "1|m|20|20|1413|"],
            lua.Split('\n').Where(l => l.StartsWith("\"")).Select(l => l[1..16]));
    }
}
