using System.Text;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>Writes the AskBot_Data addon, which AskBot reads in game. The game loads it at login or /reload.</summary>
public sealed class AddonExporter(
    IOptions<PlannerOptions> options,
    BuildService builds,
    WorldService worlds,
    TimeProvider time,
    ILogger<AddonExporter> log)
{
    private volatile string? _error;
    private long _writtenAt;

    public string? Error => _error;
    public long WrittenAt => Interlocked.Read(ref _writtenAt);

    /// <summary>Does nothing until there are both prices and mobs.</summary>
    public async Task WriteAsync(CancellationToken ct)
    {
        if (worlds.Current is not { } world || builds.Market is not { } market || market.Find(null) is not { } house) return;
        try
        {
            var addons = Path.Combine(options.Value.WowFolder, "Interface", "AddOns");
            if (!Directory.Exists(addons)) return;
            var folder = Path.Combine(addons, "AskBot_Data");
            Directory.CreateDirectory(folder);
            var now = time.GetUtcNow().ToUnixTimeSeconds();
            await ReplaceAsync(Path.Combine(folder, "Farms.lua"), FarmExport.Lua(world, market, house, now), ct);
            await ReplaceAsync(Path.Combine(folder, "AskBot_Data.toc"), $"""
                ## Interface: {await InterfaceAsync(ct)}
                ## Title: AskBot Data
                ## Notes: Farm data for AskBot, written on this PC by its planner service. Don't share it.

                Farms.lua

                """, ct);
            Interlocked.Exchange(ref _writtenAt, now);
            _error = null;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            log.LogWarning(e, "Couldn't write AskBot_Data");
            _error = e.Message;
        }
    }

    /// <summary>The game must never find half a file.</summary>
    private static async Task ReplaceAsync(string path, string text, CancellationToken ct)
    {
        await File.WriteAllTextAsync(path + ".new", text, new UTF8Encoding(false), ct);
        File.Move(path + ".new", path, overwrite: true);
    }

    /// <summary>The game version AskBot itself is marked for.</summary>
    private async Task<string> InterfaceAsync(CancellationToken ct)
    {
        const string key = "## Interface:";
        var toc = Path.Combine(options.Value.PlannerFolder, "..", "AskBot.toc");
        var line = File.Exists(toc) ? (await File.ReadAllLinesAsync(toc, ct)).FirstOrDefault(l => l.StartsWith(key, StringComparison.Ordinal)) : null;
        return line?[key.Length..].Trim() ?? "16001";
    }
}
