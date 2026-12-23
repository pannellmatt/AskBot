using System.ComponentModel;
using System.Text.Json;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>Keeps world.json (mobs, drops, spawns from forever-db) up to date with the installed addon.</summary>
public sealed class WorldService(IOptions<PlannerOptions> options, LuaRunner lua, ILogger<WorldService> log)
{
    private volatile World? _current;
    private volatile string? _error = "The world data hasn't been read yet";

    public World? Current => _current;
    public string? Error => _error;

    /// <summary>False until the first try is over: Error then only says so.</summary>
    public bool Tried { get; private set; }

    /// <param name="fingerprint">The state of the addon's files: a saved world.json made from the same ones is used as it is.</param>
    /// <returns>False if it failed; an older world stays in use.</returns>
    public async Task<bool> UpdateAsync(string fingerprint, CancellationToken ct)
    {
        var target = Path.Combine(options.Value.DataFolder, "world.json");
        var key = target + ".key";
        var temp = target + ".new";
        try
        {
            if (File.Exists(target) && File.Exists(key) && await File.ReadAllTextAsync(key, ct) == fingerprint)
            {
                _current = World.Parse(await File.ReadAllBytesAsync(target, ct));
                _error = null;
                Tried = true;
                return true;
            }

            _error = await lua.RunAsync("build_world.lua", [options.Value.WowFolder, temp], ct);
            if (_error is null)
            {
                _current = World.Parse(await File.ReadAllBytesAsync(temp, ct));
                File.Delete(key);
                File.Move(temp, target, overwrite: true);
                await File.WriteAllTextAsync(key, fingerprint, ct);
                log.LogInformation("World data built: {Mobs} mobs, forever-db {Build}", _current.Mobs.Count, _current.Build);
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or Win32Exception or JsonException)
        {
            log.LogError(e, "World data failed");
            _error = e.Message;
        }

        Tried = true;
        return _error is null;
    }
}
