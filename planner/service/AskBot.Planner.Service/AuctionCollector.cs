using System.Collections.Concurrent;
using System.Text.Json;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>With ApiHouses set, saves each new snapshot Blizzard publishes of them (about hourly), and deletes old ones.</summary>
public sealed class AuctionCollector(IOptions<PlannerOptions> options, BlizzardClient client, AuctionStore store, UsualPrices usual, DealFinder deals, CraftFinder crafts, TimeProvider time, ILogger<AuctionCollector> log)
    : BackgroundService
{
    private readonly ConcurrentDictionary<int, string?> _errors = new();

    public string? Error(int house) => _errors.GetValueOrDefault(house);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var o = options.Value;
        if (o.ApiHouses.Count == 0) return;
        await Task.Yield();
        DateTimeOffset cleaned = default;
        while (!stoppingToken.IsCancellationRequested)
        {
            foreach (var house in o.ApiHouses.Keys.Order()) await CollectAsync(house, stoppingToken);
            if (time.GetUtcNow() - cleaned > TimeSpan.FromHours(24))
            {
                try
                {
                    store.DeleteBefore(time.GetUtcNow().AddDays(-Math.Clamp(o.ApiKeepDays, 1, 29)).ToUnixTimeSeconds());
                    cleaned = time.GetUtcNow();
                }
                catch (Exception e) when (e is SqliteException or IOException)
                {
                    log.LogWarning(e, "Couldn't delete old auction data");
                }
            }

            await Task.Delay(TimeSpan.FromMinutes(o.ApiPollMinutes), time, stoppingToken);
        }
    }

    private async Task CollectAsync(int house, CancellationToken ct)
    {
        try
        {
            var since = store.Summarise(house).Last is { } last ? DateTimeOffset.FromUnixTimeSeconds(last) : (DateTimeOffset?)null;
            if (await client.GetAsync(house, since, ct) is { } snapshot)
            {
                var start = time.GetTimestamp();
                var rows = store.Save(house, snapshot.At.ToUnixTimeSeconds(), snapshot.Auctions);
                store.GetBoard(house); // Now, so that no page waits for it.
                log.LogInformation("Auction house {House}: {Auctions} auctions at {At:u}, {Rows} rows saved in {Seconds:0.0} s",
                    house, snapshot.Auctions.Count, snapshot.At, rows, time.GetElapsedTime(start).TotalSeconds);
            }

            usual.Update(house); // Also after a start, when nothing is new.
            deals.Update(house);
            crafts.Update(house);
            _errors[house] = null;
        }
        catch (Exception e) when (!ct.IsCancellationRequested
            && e is IOException or HttpRequestException or OperationCanceledException or JsonException or SqliteException or UnauthorizedAccessException)
        {
            if (Error(house) != e.Message) log.LogWarning("Auction house {House} not updated: {Error}", house, e.Message);
            _errors[house] = e.Message;
        }
    }
}
