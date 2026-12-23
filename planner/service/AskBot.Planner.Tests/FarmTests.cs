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
