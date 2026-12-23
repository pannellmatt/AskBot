using System.ComponentModel;
using System.Diagnostics;
using System.Text;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <param name="SavedAt">When the game wrote the saved files this build read.</param>
public sealed record BuildResult(bool Ok, string? Error, long FinishedAt, double Seconds, long? SavedAt);

/// <summary>
/// Runs build.lua into a temporary folder, checks what it wrote, then swaps it in. A failed build leaves
/// the last good data in place. One build at a time.
/// </summary>
public sealed class BuildService(
    IOptions<PlannerOptions> options,
    SourceFiles sources,
    TimeProvider time,
    ILogger<BuildService> log) : IDisposable
{
    private readonly SemaphoreSlim _one = new(1, 1);
    private volatile PlannerData? _current;
    private volatile BuildResult? _last;
    private volatile BuildResult? _lastGood;
    private volatile bool _building;

    public PlannerData? Current => _current;
    public BuildResult? Last => _last;
    public BuildResult? LastGood => _lastGood;
    public bool Building => _building;

    private string OutputFolder => Path.Combine(options.Value.DataFolder, "data");

    /// <summary>Loads the data of the last good build, so the pages work before the first new one.</summary>
    public async Task LoadSavedAsync(CancellationToken ct)
    {
        try
        {
            if (!File.Exists(Path.Combine(OutputFolder, "data.js"))) return;
            var (data, error) = await ReadOutputAsync(OutputFolder, ct);
            _current = data;
            if (error is not null) log.LogWarning("Saved data not used: {Error}", error);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            log.LogWarning(e, "Couldn't read the saved data");
        }
    }

    /// <summary>Waits for a build in progress, then builds.</summary>
    public async Task<BuildResult> BuildAsync(CancellationToken ct)
    {
        await _one.WaitAsync(ct);
        return await BuildLockedAsync(ct);
    }

    /// <summary>Builds unless a build is in progress; null if one is.</summary>
    public async Task<BuildResult?> TryBuildAsync(CancellationToken ct) =>
        await _one.WaitAsync(0, ct) ? await BuildLockedAsync(ct) : null;

    private async Task<BuildResult> BuildLockedAsync(CancellationToken ct)
    {
        var start = time.GetTimestamp();
        var temp = Path.Combine(options.Value.DataFolder, "build-" + Guid.NewGuid().ToString("N"));
        string? error;
        long? savedAt = null;
        _building = true;
        try
        {
            savedAt = sources.Read().SavedAt;
            Directory.CreateDirectory(temp);
            error = await RunLuaAsync(temp, ct);
            if (error is null)
            {
                (var data, error) = await ReadOutputAsync(temp, ct);
                if (data is not null)
                {
                    Directory.CreateDirectory(OutputFolder);
                    foreach (var name in (string[])["data.js", "sales.js"])
                    {
                        File.Move(Path.Combine(temp, name), Path.Combine(OutputFolder, name), overwrite: true);
                    }

                    // The pages are served from memory, so they always get a matching pair.
                    _current = data;
                }
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or Win32Exception)
        {
            log.LogError(e, "Build failed");
            error = e.Message;
        }
        finally
        {
            DeleteTemp(temp);
            _building = false;
            _one.Release();
        }

        var result = new BuildResult(error is null, error, time.GetUtcNow().ToUnixTimeSeconds(),
            Math.Round(time.GetElapsedTime(start).TotalSeconds, 2), savedAt);
        _last = result;
        if (result.Ok)
        {
            _lastGood = result;
            log.LogInformation("Data rebuilt in {Seconds} s", result.Seconds);
        }
        else
        {
            log.LogError("Build failed, keeping the last good data: {Error}", error);
        }

        return result;
    }

    /// <returns>Null, or what went wrong.</returns>
    private async Task<string?> RunLuaAsync(string output, CancellationToken ct)
    {
        var o = options.Value;
        var info = new ProcessStartInfo(o.LuaJitPath)
        {
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
            WorkingDirectory = o.DataFolder,
        };
        info.ArgumentList.Add(Path.Combine(o.PlannerFolder, "build.lua"));
        info.ArgumentList.Add(o.WowFolder);
        info.ArgumentList.Add(output);
        if (o.Account.Length > 0) info.ArgumentList.Add(o.Account);

        using var process = Process.Start(info) ?? throw new IOException("LuaJIT didn't start");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(o.BuildTimeoutSeconds), time);
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct, timeout.Token);
        var stdout = process.StandardOutput.ReadToEndAsync(CancellationToken.None);
        var stderr = process.StandardError.ReadToEndAsync(CancellationToken.None);
        try
        {
            await process.WaitForExitAsync(linked.Token);
        }
        catch (OperationCanceledException)
        {
            process.Kill(entireProcessTree: true);
            await process.WaitForExitAsync(CancellationToken.None);
            ct.ThrowIfCancellationRequested();
            return $"build.lua took longer than {o.BuildTimeoutSeconds} s and was stopped";
        }

        log.LogDebug("build.lua: {Output}", await stdout);
        if (process.ExitCode == 0) return null;
        var text = await stderr;
        log.LogError("build.lua exit code {Code}: {Error}", process.ExitCode, text);
        var first = text.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
        // Without the "...\luajit.exe: " in front.
        first = first?.Split("luajit.exe: ", 2)[^1];
        return first ?? $"build.lua failed (exit code {process.ExitCode})";
    }

    private static async Task<(PlannerData? Data, string? Error)> ReadOutputAsync(string folder, CancellationToken ct)
    {
        var dataJs = await File.ReadAllBytesAsync(Path.Combine(folder, "data.js"), ct);
        var salesJs = await File.ReadAllBytesAsync(Path.Combine(folder, "sales.js"), ct);
        PlannerData.TryCreate(dataJs, salesJs, out var data, out var error);
        return (data, error);
    }

    private void DeleteTemp(string temp)
    {
        try
        {
            if (Directory.Exists(temp)) Directory.Delete(temp, recursive: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            log.LogWarning(e, "Couldn't delete {Folder}", temp);
        }
    }

    public void Dispose() => _one.Dispose();
}
