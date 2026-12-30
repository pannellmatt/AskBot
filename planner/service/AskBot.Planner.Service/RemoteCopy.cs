using System.ComponentModel;
using System.Diagnostics;
using System.Formats.Tar;
using System.IO.Compression;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>
/// With SendTo set, sends the game's saved files to a planner on another computer (planner/pi) over SSH whenever the game
/// writes them. Its key may only run pi/receive.sh there. Tries again while the other computer is away.
/// </summary>
public sealed class RemoteCopy(IOptions<PlannerOptions> options, SourceFiles sources, TimeProvider time, ILogger<RemoteCopy> log)
    : BackgroundService
{
    private static readonly TimeSpan Look = TimeSpan.FromSeconds(5), Retry = TimeSpan.FromMinutes(1), Limit = TimeSpan.FromMinutes(3);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        var o = options.Value;
        if (o.SendTo.Length == 0) return;
        var tracker = new ChangeTracker(TimeSpan.FromSeconds(o.SettleSeconds));
        string? lastError = null;
        while (!stoppingToken.IsCancellationRequested)
        {
            var wait = Look;
            try
            {
                IReadOnlyList<FileInfo> files = [.. sources.SavedFiles(), .. sources.CharacterFiles()];
                var state = SourceFiles.Fingerprint(files);
                if (files.Any(f => f.Exists) && tracker.Observe(state, time.GetUtcNow()) == ChangeAction.Build)
                {
                    await SendAsync(o, files, stoppingToken);
                    tracker.Attempted(state);
                    lastError = null;
                    log.LogInformation("Saved files sent to {Target}", o.SendTo);
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or Win32Exception)
            {
                if (e.Message != lastError) log.LogWarning("Couldn't send the saved files to {Target}, trying again every minute: {Error}", o.SendTo, e.Message);
                lastError = e.Message;
                wait = Retry;
            }

            await Task.Delay(wait, time, stoppingToken);
        }
    }

    private async Task SendAsync(PlannerOptions o, IReadOnlyList<FileInfo> files, CancellationToken ct)
    {
        var windows = Path.Combine(Environment.SystemDirectory, "OpenSSH", "ssh.exe");
        var info = new ProcessStartInfo(File.Exists(windows) ? windows : "ssh")
        {
            CreateNoWindow = true,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
        };
        // Not the user's own SSH settings or keys, and never a question nobody would see.
        foreach (var arg in (string[])["-F", "none", "-T", "-i", o.SendKey, "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes",
            "-o", "StrictHostKeyChecking=yes", "-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15", "--", o.SendTo]) info.ArgumentList.Add(arg);

        using var process = Process.Start(info) ?? throw new IOException("ssh didn't start");
        using var timeout = new CancellationTokenSource(Limit, time);
        using var linked = CancellationTokenSource.CreateLinkedTokenSource(ct, timeout.Token);
        var stdout = process.StandardOutput.ReadToEndAsync(CancellationToken.None);
        var stderr = process.StandardError.ReadToEndAsync(CancellationToken.None);
        try
        {
            IOException? cut = null;
            try
            {
                await WriteArchiveAsync(process.StandardInput.BaseStream, o.WowFolder, files, linked.Token);
                process.StandardInput.Close();
            }
            catch (IOException e)
            {
                // Either ssh gave up, and says why below, or a file couldn't be read: don't let half an archive count.
                cut = e;
                if (!process.WaitForExit(TimeSpan.FromSeconds(2))) process.Kill();
            }

            await process.WaitForExitAsync(linked.Token);
            if (process.ExitCode == 0 && cut is null) return;
            var said = (await stderr).Split('\n', StringSplitOptions.TrimEntries | StringSplitOptions.RemoveEmptyEntries)
                .LastOrDefault(l => !l.StartsWith("**", StringComparison.Ordinal));
            throw new IOException(said ?? cut?.Message ?? $"ssh exit code {process.ExitCode}: {(await stdout).Trim()}");
        }
        catch (OperationCanceledException)
        {
            if (!process.HasExited) process.Kill();
            ct.ThrowIfCancellationRequested();
            throw new IOException("It took too long");
        }
    }

    /// <summary>A .tar.gz with the files' paths inside the game folder, and their times.</summary>
    public static async Task WriteArchiveAsync(Stream target, string wowFolder, IEnumerable<FileInfo> files, CancellationToken ct)
    {
        await using var zip = new GZipStream(target, CompressionLevel.Fastest, leaveOpen: true);
        await using var tar = new TarWriter(zip, TarEntryFormat.Pax);
        foreach (var file in files.Where(f => f.Exists))
        {
            await tar.WriteEntryAsync(file.FullName, Path.GetRelativePath(wowFolder, file.FullName).Replace('\\', '/'), ct);
        }
    }
}
