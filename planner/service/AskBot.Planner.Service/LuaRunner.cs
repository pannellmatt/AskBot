using System.Diagnostics;
using System.Text;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>Runs one of the planner folder's Lua scripts with LuaJIT.</summary>
public sealed class LuaRunner(IOptions<PlannerOptions> options, TimeProvider time, ILogger<LuaRunner> log)
{
    /// <returns>Null, or what went wrong.</returns>
    public async Task<string?> RunAsync(string script, IEnumerable<string> args, CancellationToken ct)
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
        info.ArgumentList.Add(Path.Combine(o.PlannerFolder, script));
        foreach (var arg in args) info.ArgumentList.Add(arg);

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
            return $"{script} took longer than {o.BuildTimeoutSeconds} s and was stopped";
        }

        log.LogDebug("{Script}: {Output}", script, await stdout);
        if (process.ExitCode == 0) return null;
        var text = await stderr;
        log.LogError("{Script} exit code {Code}: {Error}", script, process.ExitCode, text);
        var first = text.Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries).FirstOrDefault();
        // Without the "...\luajit.exe: " in front.
        return first?.Split("luajit.exe: ", 2)[^1] ?? $"{script} failed (exit code {process.ExitCode})";
    }
}
