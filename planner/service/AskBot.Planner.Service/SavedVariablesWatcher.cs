using System.Threading.Channels;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>
/// Rebuilds when the game writes its saved files, or the forever-db addon is updated. File events give a quick start; a slow poll catches
/// anything they miss, and retries a failed build.
/// </summary>
public sealed class SavedVariablesWatcher(
    IOptions<PlannerOptions> options,
    SourceFiles sources,
    BuildService builds,
    WorldService world,
    AddonExporter exporter,
    TimeProvider time,
    ILogger<SavedVariablesWatcher> log) : BackgroundService
{
    private static readonly TimeSpan Recheck = TimeSpan.FromSeconds(1);

    private readonly Channel<bool> _signal =
        Channel.CreateBounded<bool>(new BoundedChannelOptions(1) { FullMode = BoundedChannelFullMode.DropWrite });

    private FileSystemWatcher? _watcher;
    private volatile bool _watcherBroken;

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var o = options.Value;
        var tracker = new ChangeTracker(TimeSpan.FromSeconds(o.SettleSeconds));
        var worldTracker = new ChangeTracker(TimeSpan.FromSeconds(o.SettleSeconds));
        await builds.LoadSavedAsync(stoppingToken);

        while (!stoppingToken.IsCancellationRequested)
        {
            var action = ChangeAction.None;
            try
            {
                EnsureWatcher();
                var fingerprint = sources.Read().Fingerprint;
                action = tracker.Observe(fingerprint, time.GetUtcNow());
                if (action == ChangeAction.Build)
                {
                    await builds.BuildAsync(stoppingToken);
                    tracker.Attempted(fingerprint);
                    await exporter.WriteAsync(stoppingToken);
                    continue; // Look again at once: the files may have changed during the build.
                }

                // No file events for these: an addon update is noticed at the next poll.
                var addon = sources.ReadWorld();
                var worldAction = worldTracker.Observe(addon, time.GetUtcNow());
                if (worldAction == ChangeAction.Build)
                {
                    await world.UpdateAsync(addon, stoppingToken);
                    worldTracker.Attempted(addon);
                    await exporter.WriteAsync(stoppingToken);
                }
                else if (worldAction == ChangeAction.Wait)
                {
                    action = ChangeAction.Wait;
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException)
            {
                log.LogWarning(e, "Couldn't check the saved files");
            }

            if (action == ChangeAction.Wait)
            {
                await Task.Delay(Recheck, time, stoppingToken);
                continue;
            }

            if (!await WaitForSignalAsync(TimeSpan.FromSeconds(o.PollSeconds), stoppingToken)
                && builds.Last is { Ok: false })
            {
                tracker.Forget();
            }
        }
    }

    /// <returns>False if the poll time passed without a file event.</returns>
    private async Task<bool> WaitForSignalAsync(TimeSpan poll, CancellationToken ct)
    {
        using var timer = new CancellationTokenSource(poll, time);
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct, timer.Token);
        try
        {
            await _signal.Reader.ReadAsync(linked.Token);
            return true;
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            return false;
        }
    }

    private void EnsureWatcher()
    {
        if (_watcher is not null && !_watcherBroken) return;
        _watcher?.Dispose();
        _watcher = null;
        if (!Directory.Exists(sources.AccountRoot)) return; // The poll tries again.

        var watcher = new FileSystemWatcher(sources.AccountRoot)
        {
            IncludeSubdirectories = true,
            NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.FileName | NotifyFilters.Size,
        };
        foreach (var name in (string[])["AuctionDB.lua", "Auctionator.lua", "AskBot.lua"]) watcher.Filters.Add(name);
        watcher.Changed += (_, _) => Signal();
        watcher.Created += (_, _) => Signal();
        watcher.Renamed += (_, _) => Signal();
        watcher.Error += (_, e) =>
        {
            log.LogWarning(e.GetException(), "File watcher failed; starting it again");
            _watcherBroken = true;
            Signal();
        };
        _watcherBroken = false;
        watcher.EnableRaisingEvents = true;
        _watcher = watcher;
        log.LogInformation("Watching {Folder}", sources.AccountRoot);
    }

    private void Signal() => _signal.Writer.TryWrite(true);

    public override void Dispose()
    {
        _watcher?.Dispose();
        base.Dispose();
    }
}
