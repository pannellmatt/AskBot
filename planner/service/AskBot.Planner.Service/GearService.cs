using System.Text.Json;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>gear.json from the planner folder, read when first asked for.</summary>
public sealed class GearService(IOptions<PlannerOptions> options, ILogger<GearService> log)
{
    private readonly SemaphoreSlim _one = new(1, 1);
    private volatile GearData? _data;

    /// <returns>Null if it can't be read; the next call tries again.</returns>
    public async Task<GearData?> GetAsync(CancellationToken ct)
    {
        if (_data is { } ready) return ready;
        await _one.WaitAsync(ct);
        try
        {
            return _data ??= GearData.Parse(await File.ReadAllBytesAsync(Path.Combine(options.Value.PlannerFolder, "gear.json"), ct));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException)
        {
            log.LogError(e, "Couldn't read gear.json");
            return null;
        }
        finally
        {
            _one.Release();
        }
    }
}
