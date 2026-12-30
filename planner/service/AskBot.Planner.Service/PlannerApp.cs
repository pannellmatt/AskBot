using System.Net;
using System.Reflection;
using Microsoft.Extensions.Options;
using Serilog;

namespace AskBot.Planner.Service;

/// <summary>Builds the web application: only for its own pages, and this PC only unless Listen and Hosts say otherwise.</summary>
public static class PlannerApp
{
    public const string PostHeader = "X-AskBot-Planner";

    /// <summary>The only files served from the planner folder.</summary>
    private static readonly Dictionary<string, string> Pages = new()
    {
        ["index.html"] = "text/html; charset=utf-8",
        ["sales.html"] = "text/html; charset=utf-8",
        ["grind.html"] = "text/html; charset=utf-8",
        ["farm.html"] = "text/html; charset=utf-8",
        ["myfarms.html"] = "text/html; charset=utf-8",
        ["market.html"] = "text/html; charset=utf-8",
        ["upgrades.html"] = "text/html; charset=utf-8",
        ["farm.js"] = "text/javascript; charset=utf-8",
        ["engine.js"] = "text/javascript; charset=utf-8",
        ["status.js"] = "text/javascript; charset=utf-8",
        ["LICENSES.txt"] = "text/plain; charset=utf-8",
    };

    private static readonly string Version =
        typeof(PlannerApp).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "?";

    public static WebApplication Create(IDictionary<string, string?>? settings = null)
    {
        var builder = WebApplication.CreateBuilder(new WebApplicationOptions { ContentRootPath = AppContext.BaseDirectory });
        // Only our own settings: not URLS or Kestrel endpoints from the environment, which could open other addresses.
        builder.Configuration.Sources.Clear();
        if (settings is null)
        {
            builder.Configuration.AddJsonFile(Path.Combine(PlannerOptions.DefaultDataFolder, "config.json"), optional: true);
        }
        else
        {
            builder.Configuration.AddInMemoryCollection(settings);
        }

        var section = builder.Configuration.GetSection(PlannerOptions.Section);
        var options = section.Get<PlannerOptions>() ?? new PlannerOptions();
        builder.Services.Configure<PlannerOptions>(section);
        builder.Services.PostConfigure<PlannerOptions>(o =>
        {
            if (o.PlannerFolder.Length > 0) return;
            if (!BundledFiles.Any)
            {
                o.PlannerFolder = PlannerOptions.FindPlannerFolder();
                return;
            }

            o.PlannerFolder = BundledFiles.Extract(o.DataFolder);
            var lua = Path.Combine(o.PlannerFolder, "luajit.exe");
            if (o.LuaJit.Length == 0 && File.Exists(lua)) o.LuaJit = lua;
        });

        Directory.CreateDirectory(options.DataFolder);
        // Its own logger, closed with the application (AddSerilog's configure overload shares a static one).
        var logger = new LoggerConfiguration()
            .MinimumLevel.Information()
            .MinimumLevel.Override("Microsoft.AspNetCore", Serilog.Events.LogEventLevel.Warning)
            .WriteTo.File(Path.Combine(options.DataFolder, "logs", "planner-.log"),
                rollingInterval: RollingInterval.Day, retainedFileCountLimit: 14, fileSizeLimitBytes: 10_000_000)
            .CreateLogger();
        builder.Services.AddSerilog(logger, dispose: true);

        builder.WebHost.UseKestrel(k =>
        {
            k.AddServerHeader = false;
            k.Listen(IPAddress.Parse(options.Listen), options.Port);
        });
        builder.Services.AddSingleton(TimeProvider.System);
        builder.Services.AddSingleton<SourceFiles>();
        builder.Services.AddSingleton<LuaRunner>();
        builder.Services.AddSingleton<BuildService>();
        builder.Services.AddSingleton<WorldService>();
        builder.Services.AddSingleton<GearService>();
        builder.Services.AddHostedService<SavedVariablesWatcher>();
        builder.Services.AddHostedService<RemoteCopy>();
        builder.Services.AddSingleton<HttpMessageHandler>(_ => new SocketsHttpHandler
        {
            AutomaticDecompression = DecompressionMethods.All,
            PooledConnectionLifetime = TimeSpan.FromMinutes(15),
        });
        builder.Services.AddSingleton<BlizzardClient>();
        builder.Services.AddSingleton<AuctionStore>();
        builder.Services.AddSingleton<WatchList>();
        builder.Services.AddSingleton<UsualPrices>();
        builder.Services.AddSingleton<DealFinder>();
        builder.Services.AddSingleton<CraftFinder>();
        builder.Services.AddSingleton<AuctionCollector>();
        builder.Services.AddHostedService(s => s.GetRequiredService<AuctionCollector>());

        var app = builder.Build();
        app.Use(GuardAsync(options));
        MapRoutes(app);
        return app;
    }

    private static Func<HttpContext, RequestDelegate, Task> GuardAsync(PlannerOptions options)
    {
        string[] hosts = [.. options.Hosts.Prepend("localhost").Prepend("127.0.0.1").Select(h => $"{h}:{options.Port}")];
        return async (context, next) =>
        {
            // Another site's name pointed at this server (DNS rebinding) arrives with that site's Host.
            if (!hosts.Contains(context.Request.Host.Value, StringComparer.OrdinalIgnoreCase))
            {
                context.Response.StatusCode = StatusCodes.Status403Forbidden;
                return;
            }

            var headers = context.Response.Headers;
            headers.XContentTypeOptions = "nosniff";
            headers.XFrameOptions = "DENY";
            // Without this, any website could read data.js or sales.js through a <script> tag.
            headers["Cross-Origin-Resource-Policy"] = "same-origin";

            // Other sites can't send this header without a CORS preflight, which is never answered.
            if (!HttpMethods.IsGet(context.Request.Method) && !HttpMethods.IsHead(context.Request.Method)
                && context.Request.Headers[PostHeader] != "1")
            {
                context.Response.StatusCode = StatusCodes.Status403Forbidden;
                return;
            }

            await next(context);
        };
    }

    private static void MapRoutes(WebApplication app)
    {
        var startedAt = app.Services.GetRequiredService<TimeProvider>().GetUtcNow().ToUnixTimeSeconds();

        app.MapGet("/", (HttpContext c, IOptions<PlannerOptions> o) => Page(c, o.Value, "index.html"));
        foreach (var name in Pages.Keys)
        {
            app.MapGet("/" + name, (HttpContext c, IOptions<PlannerOptions> o) => Page(c, o.Value, name));
        }

        app.MapGet("/data.js", (HttpContext c, BuildService b) => Data(c, b.Current?.DataJs));
        app.MapGet("/sales.js", (HttpContext c, BuildService b) => Data(c, b.Current?.SalesJs));

        // For status.js on a page opened as a file: says only that the service is running, so any page may load it.
        app.MapGet("/api/here", (HttpContext c) =>
        {
            c.Response.Headers.CacheControl = "no-store";
            c.Response.Headers["Cross-Origin-Resource-Policy"] = "cross-origin";
            return Results.NoContent();
        });

        app.MapGet("/api/status", (HttpContext c, BuildService b, WorldService w, SourceFiles s, AuctionStore a, AuctionCollector ac, IOptions<PlannerOptions> o) =>
        {
            c.Response.Headers.CacheControl = "no-store";
            return Results.Ok(new
            {
                version = Version,
                startedAt,
                building = b.Building,
                data = b.Current is { } d ? new { builtAt = d.BuiltAt, savedAt = b.LastGood?.SavedAt } : null,
                lastBuild = b.Last,
                world = new { build = w.Current?.Build, error = w.Error },
                filesSavedAt = s.Read().SavedAt,
                auctions = o.Value.ApiHouses.OrderBy(h => h.Key).Select(h =>
                {
                    var x = a.Summarise(h.Key);
                    return new { house = h.Key, name = h.Value, x.First, x.Last, x.Snapshots, hours = Math.Round(x.Hours, 1), error = ac.Error(h.Key) };
                }),
            });
        });

        MarketEndpoints.Map(app);
        FarmEndpoints.Map(app);
        UpgradeEndpoint.Map(app);

        // Not tied to the request: closing the page doesn't stop the build.
        app.MapPost("/api/rebuild", async (BuildService b, IHostApplicationLifetime life) =>
            await b.TryBuildAsync(life.ApplicationStopping) is { } result
                ? Results.Ok(result)
                : Results.Conflict(new { error = "A rebuild is already running" }));
    }

    private static IResult Page(HttpContext context, PlannerOptions options, string name)
    {
        context.Response.Headers.CacheControl = "no-cache";
        var path = Path.Combine(options.PlannerFolder, name);
        return File.Exists(path)
            ? Results.File(path, Pages[name])
            : Results.Text($"{name} not found: check PlannerFolder in config.json", statusCode: StatusCodes.Status404NotFound);
    }

    private static IResult Data(HttpContext context, byte[]? content)
    {
        context.Response.Headers.CacheControl = "no-store";
        return content is null ? Results.NotFound() : Results.Bytes(content, "text/javascript; charset=utf-8");
    }
}
