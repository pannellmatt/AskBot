using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using AskBot.Planner.Service;
using Microsoft.AspNetCore.Builder;

namespace AskBot.Planner.Tests;

/// <summary>The real service on a free port, with a small stand-in for build.lua (needs LuaJIT).</summary>
public abstract class ServiceFixture : IAsyncLifetime
{
    // Copies AuctionDB.lua's text into data.js. "BROKEN" fails, "HANG" never ends, "CUT" writes half a file.
    private const string FakeBuild = """
        local root, out = arg[1], arg[2]
        local f = assert(io.open(root .. "/WTF/Account/ME/SavedVariables/AuctionDB.lua", "rb"))
        local text = f:read("*a"); f:close()
        if text == "BROKEN" then error("Can't read AuctionDB.lua", 0) end
        while text == "HANG" do end
        local d = io.open(out .. "/data.js", "wb")
        d:write("window.PLANNER_DATA={built:123,text:'", text, "'", text == "CUT" and "" or ",names:{}};\n"); d:close()
        local s = io.open(out .. "/sales.js", "wb")
        s:write("window.SALES_DATA={built:123,rows:[],\nlisted:[]};\n"); s:close()
        local p = io.open(out .. "/prices.json", "wb")
        p:write('{"houses":{"h":{"scan":1000,"items":{}}},"askbot":{"10":100},"auctionator":{}}'); p:close()
        """;

    protected readonly string _root = Directory.CreateTempSubdirectory("askbot-planner-").FullName;
    protected readonly int _port = FreePort();
    protected readonly HttpClient _http = new();
    protected WebApplication _app = null!;

    /// <summary>Seconds; long, since a busy build server can take a while to start LuaJIT.</summary>
    protected virtual string BuildTimeout => "60";

    protected string Saved => Path.Combine(_root, "wow", "WTF", "Account", "ME", "SavedVariables", "AuctionDB.lua");

    public async Task InitializeAsync()
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Saved)!);
        Directory.CreateDirectory(Path.Combine(_root, "planner"));
        await File.WriteAllTextAsync(Path.Combine(_root, "planner", "build.lua"), FakeBuild);
        await File.WriteAllTextAsync(Path.Combine(_root, "planner", "index.html"), "<p>page</p>");
        await File.WriteAllTextAsync(Saved, "one");
        _http.BaseAddress = new Uri($"http://127.0.0.1:{_port}");
        await StartAsync();
        await WaitForAsync(async () => (await StatusAsync()).GetProperty("lastBuild").ValueKind == JsonValueKind.Object);
        var first = (await StatusAsync()).GetProperty("lastBuild");
        Assert.True(first.GetProperty("ok").GetBoolean(), first.ToString());
        Assert.Contains("'one'", await DataAsync());
    }

    protected Task StartAsync()
    {
        _app = PlannerApp.Create(new Dictionary<string, string?>
        {
            ["Planner:WowFolder"] = Path.Combine(_root, "wow"),
            ["Planner:PlannerFolder"] = Path.Combine(_root, "planner"),
            ["Planner:DataFolder"] = Path.Combine(_root, "data"),
            ["Planner:Port"] = _port.ToString(),
            ["Planner:SettleSeconds"] = "0.5",
            ["Planner:BuildTimeoutSeconds"] = BuildTimeout,
            ["Planner:Hosts:0"] = "planner.home",
        });
        return _app.StartAsync();
    }

    public async Task DisposeAsync()
    {
        _http.Dispose();
        await _app.StopAsync();
        await _app.DisposeAsync();
        Directory.Delete(_root, recursive: true);
    }

    protected async Task<string> DataAsync()
    {
        using var response = await _http.GetAsync("/data.js");
        return await response.Content.ReadAsStringAsync();
    }

    protected async Task<JsonElement> StatusAsync() =>
        JsonDocument.Parse(await _http.GetStringAsync("/api/status")).RootElement;

    protected static async Task WaitForAsync(Func<Task<bool>> condition)
    {
        var until = DateTime.UtcNow.AddSeconds(60);
        while (!await condition())
        {
            Assert.True(DateTime.UtcNow < until, "Timed out");
            await Task.Delay(50);
        }
    }

    private static int FreePort()
    {
        using var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        return ((IPEndPoint)listener.LocalEndpoint).Port;
    }
}

// Classes run in parallel, so the cases that wait for builds each have their own.
public abstract class FailedBuildFixture : ServiceFixture
{
    protected async Task FailedBuildKeepsDataAsync(string content, string error)
    {
        await File.WriteAllTextAsync(Saved, content);
        await WaitForAsync(async () => !(await StatusAsync()).GetProperty("lastBuild").GetProperty("ok").GetBoolean());
        Assert.Contains(error, (await StatusAsync()).GetProperty("lastBuild").GetProperty("error").GetString());
        Assert.Contains("'one'", await DataAsync());
        Assert.Empty(Directory.GetDirectories(Path.Combine(_root, "data"), "build-*"));

        // And it is still there after a restart.
        await _app.StopAsync();
        await _app.DisposeAsync();
        await StartAsync();
        await WaitForAsync(async () => (await DataAsync()).Contains("'one'"));
    }
}

public sealed class BrokenFileTests : FailedBuildFixture
{
    [Fact]
    public Task A_broken_file_keeps_the_last_good_data() => FailedBuildKeepsDataAsync("BROKEN", "Can't read AuctionDB.lua");
}

public sealed class CutOutputTests : FailedBuildFixture
{
    [Fact]
    public Task Half_written_output_keeps_the_last_good_data() => FailedBuildKeepsDataAsync("CUT", "data.js is incomplete");
}

public sealed class HungBuildTests : FailedBuildFixture
{
    protected override string BuildTimeout => "5";

    [Fact]
    public Task A_hung_build_keeps_the_last_good_data() => FailedBuildKeepsDataAsync("HANG", "longer than 5 s");
}

public sealed class NewFileTests : ServiceFixture
{
    [Fact]
    public async Task The_archive_for_another_computer_keeps_paths_and_times()
    {
        var file = new FileInfo(Saved);
        using var memory = new MemoryStream();
        await RemoteCopy.WriteArchiveAsync(memory, Path.Combine(_root, "wow"), [file, new FileInfo(Saved + ".missing")], default);
        memory.Position = 0;
        await using var zip = new System.IO.Compression.GZipStream(memory, System.IO.Compression.CompressionMode.Decompress);
        await using var tar = new System.Formats.Tar.TarReader(zip);
        var entry = (await tar.GetNextEntryAsync())!;
        Assert.Equal("WTF/Account/ME/SavedVariables/AuctionDB.lua", entry.Name);
        Assert.Equal(file.LastWriteTimeUtc, entry.ModificationTime.UtcDateTime, TimeSpan.FromMilliseconds(1));
        Assert.Null(await tar.GetNextEntryAsync());
    }

    [Fact]
    public async Task A_new_saved_file_updates_the_data()
    {
        await File.WriteAllTextAsync(Saved, "two");
        await WaitForAsync(async () => (await DataAsync()).Contains("'two'"));
        Assert.True((await StatusAsync()).GetProperty("lastBuild").GetProperty("ok").GetBoolean());
    }
}

public sealed class HttpTests : ServiceFixture
{
    [Fact]
    public async Task Only_its_own_addresses_are_answered()
    {
        foreach (var (host, expected) in new[]
        {
            ($"localhost:{_port}", HttpStatusCode.OK), ($"127.0.0.1:{_port}", HttpStatusCode.OK),
            ($"planner.home:{_port}", HttpStatusCode.OK), ("planner.home:1", HttpStatusCode.Forbidden),
            ("evil.example", HttpStatusCode.Forbidden), ($"evil.example:{_port}", HttpStatusCode.Forbidden),
            ("127.0.0.1", HttpStatusCode.Forbidden), ("127.0.0.1:1", HttpStatusCode.Forbidden),
        })
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, "/data.js") { Headers = { Host = host } };
            using var response = await _http.SendAsync(request);
            Assert.Equal(expected, response.StatusCode);
        }
    }

    [Fact]
    public async Task Rebuild_needs_the_header()
    {
        using var refused = await _http.PostAsync("/api/rebuild", null);
        Assert.Equal(HttpStatusCode.Forbidden, refused.StatusCode);

        using var request = new HttpRequestMessage(HttpMethod.Post, "/api/rebuild") { Headers = { { PlannerApp.PostHeader, "1" } } };
        using var accepted = await _http.SendAsync(request);
        Assert.Equal(HttpStatusCode.OK, accepted.StatusCode);
    }

    [Fact]
    public async Task Data_is_not_cached_or_readable_by_other_sites()
    {
        using var data = await _http.GetAsync("/data.js");
        Assert.True(data.Headers.CacheControl!.NoStore);
        Assert.Equal("same-origin", data.Headers.GetValues("Cross-Origin-Resource-Policy").Single());
        Assert.False(data.Headers.Contains("Access-Control-Allow-Origin"));
    }

    [Fact]
    public async Task A_page_opened_as_a_file_can_tell_the_service_is_running()
    {
        using var here = await _http.GetAsync("/api/here");
        Assert.Equal(HttpStatusCode.NoContent, here.StatusCode);
        Assert.Equal("cross-origin", here.Headers.GetValues("Cross-Origin-Resource-Policy").Single());
        Assert.Empty(await here.Content.ReadAsByteArrayAsync());
    }

    [Theory]
    [InlineData("/", HttpStatusCode.OK)]
    [InlineData("/index.html", HttpStatusCode.OK)]
    [InlineData("/build.lua", HttpStatusCode.NotFound)]
    [InlineData("/..%2fdata%2fdata%2fdata.js", HttpStatusCode.NotFound)]
    public async Task Only_the_pages_are_served(string path, HttpStatusCode expected)
    {
        using var response = await _http.GetAsync(path);
        Assert.Equal(expected, response.StatusCode);
    }

    [Fact]
    public void Install_keeps_other_settings()
    {
        var path = Path.Combine(_root, "config.json");
        File.WriteAllText(path, """{"Planner":{"Account":"ME","WowFolder":"D:\\WoW"}}""");
        Installer.WriteConfig(path, @"C:\planner", null);
        var planner = JsonDocument.Parse(File.ReadAllText(path)).RootElement.GetProperty("Planner");
        Assert.Equal(("ME", @"D:\WoW", @"C:\planner"), (planner.GetProperty("Account").GetString(),
            planner.GetProperty("WowFolder").GetString(), planner.GetProperty("PlannerFolder").GetString()));
    }
}

public sealed class FarmEndpointTests : ServiceFixture
{
    [Fact]
    public async Task Says_why_there_is_no_world_data_then_ranks_once_there_is()
    {
        // The stand-in planner folder has no build_world.lua yet, as when forever-db is missing.
        await WaitForAsync(async () => (await StatusAsync()).GetProperty("world").GetProperty("error").GetString()!.Contains("build_world.lua"));
        using (var none = await _http.GetAsync("/api/farms"))
        {
            Assert.Equal(HttpStatusCode.ServiceUnavailable, none.StatusCode);
            Assert.Contains("build_world.lua", await none.Content.ReadAsStringAsync());
        }

        var spawns = string.Join(',', Enumerable.Range(0, 20).Select(i => $"[1,0,{i * 20},0,50,50,1]"));
        await File.WriteAllTextAsync(Path.Combine(_root, "planner", "build_world.lua"), $$"""
            local f = io.open(arg[2], "wb")
            f:write('{"build":"b1","zones":{"1":"Zone"},"items":{"10":["Ten",1,7,0,5,9]},"mobs":[{"id":1,"name":"Mob","min":20,"max":20,"rank":0,"type":null,"coin":10,"coinKills":50,"respawn":null,"unknown":0,"xp":[],"spawns":[{{spawns}}],"drops":[10,5000,0],"skin":[]}]}')
            f:close()
            """);
        // Noticed when the watcher next looks: a changed saved file makes it look now.
        await File.WriteAllTextAsync(Saved, "three");
        await WaitForAsync(async () => (await _http.GetAsync("/api/farms")).IsSuccessStatusCode);

        var farms = JsonDocument.Parse(await _http.GetStringAsync("/api/farms?level=20&killSeconds=20")).RootElement;
        Assert.Equal("Mob", farms.GetProperty("result").GetProperty("farms")[0].GetProperty("name").GetString());
        using (var vendorOnly = await _http.GetAsync("/api/farms?level=20&vendorOnly=true")) Assert.Equal(HttpStatusCode.OK, vendorOnly.StatusCode);
        using (var onlyMine = await _http.GetAsync("/api/farms?level=20&onlyMine=true")) Assert.Equal(HttpStatusCode.OK, onlyMine.StatusCode);
        var mine = JsonDocument.Parse(await _http.GetStringAsync("/api/myfarms?character=gone")).RootElement;
        Assert.Equal((0, 0, 0), (mine.GetProperty("mobs").GetArrayLength(), mine.GetProperty("spots").GetArrayLength(), mine.GetProperty("sessions").GetArrayLength()));
        var grind = JsonDocument.Parse(await _http.GetStringAsync("/api/grind?level=20")).RootElement.GetProperty("result");
        Assert.Equal((1, 1), (grind.GetProperty("gold").GetArrayLength(), grind.GetProperty("xp").GetArrayLength()));
        Assert.Contains("Ten", await _http.GetStringAsync("/api/items?q=te"));

        foreach (var bad in new[] { "level=0", "level=61", "level=x", "killSeconds=0", "killSeconds=NaN", "hoursPerDay=0", "zone=x" })
        {
            using var response = await _http.GetAsync("/api/farms?" + bad);
            Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        }
    }
}

public sealed class UpgradeEndpointTests : ServiceFixture
{
    [Fact]
    public async Task Answers_for_the_saved_character_and_refuses_nonsense()
    {
        using (var none = await _http.GetAsync("/api/upgrades")) Assert.Equal(HttpStatusCode.ServiceUnavailable, none.StatusCode);

        await File.WriteAllTextAsync(Path.Combine(_root, "planner", "gear.json"), """
            {"version":"v9","classes":{"MAGE":{"default":1,"specs":[{"name":"Fire","weights":{"INT":2}}],"weapons":[],"armor":[1,1],"shield":false,"dual":false},
              "ROGUE":{"default":1,"specs":[{"name":"Combat","weights":{"AGI":1}}],"weapons":[],"armor":[2,2],"shield":false,"dual":true}},
             "sim":{"version":"v9","specs":[]},"suffixes":{},
             "items":[{"id":1,"n":"Old Hat","q":2,"t":1,"a":1,"l":5,"il":10,"s":{"INT":1}},
              {"id":2,"n":"New Hat","q":2,"t":1,"a":1,"l":10,"il":15,"s":{"INT":5},"src":[["dungeon","Deep",0]]}]}
            """);
        await File.WriteAllTextAsync(Path.Combine(_root, "planner", "build.lua"), """
            local function put(name, text) local f = io.open(arg[2] .. "/" .. name, "wb"); f:write(text); f:close() end
            put("data.js", "window.PLANNER_DATA={built:124,names:{}};\n")
            put("sales.js", "window.SALES_DATA={built:124,rows:[],\nlisted:[]};\n")
            local p = io.open(arg[2] .. "/prices.json", "wb")
            p:write('{"houses":{},"askbot":{},"auctionator":{},"worn":[{"name":"Me-R","class":"MAGE","side":"Horde","spec":"Fire","level":12,"at":5,"items":{"1":"1"},"plain":{},"skills":[],"quests":[]}]}')
            p:close()
            """);
        await File.WriteAllTextAsync(Saved, "worn");
        JsonElement answer = default;
        await WaitForAsync(async () => (answer = JsonDocument.Parse(await _http.GetStringAsync("/api/upgrades?class=MAGE")).RootElement).GetProperty("character").ValueKind == JsonValueKind.String);
        var head = answer.GetProperty("slots")[0];
        Assert.Equal(("Me-R", "MAGE", 12, "v9"), (answer.GetProperty("character").GetString(), answer.GetProperty("class").GetString(),
            answer.GetProperty("level").GetInt32(), answer.GetProperty("itemVersion").GetString()));
        Assert.Equal(("Old Hat", "New Hat", 8.0), (head.GetProperty("now").GetProperty("name").GetString(), head.GetProperty("best").GetProperty("name").GetString(),
            head.GetProperty("gain").GetDouble()));

        foreach (var bad in new[] { "level=0", "level=61", "level=x", "maxGold=-1", "maxGold=NaN", "class=NOBODY" })
        {
            using var response = await _http.GetAsync("/api/upgrades?" + bad);
            Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        }
    }
}
