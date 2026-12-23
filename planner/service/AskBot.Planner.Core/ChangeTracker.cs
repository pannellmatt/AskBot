namespace AskBot.Planner.Core;

public enum ChangeAction
{
    /// <summary>Nothing new since the last build.</summary>
    None,

    /// <summary>Files changed, but the game may still be writing them: look again shortly.</summary>
    Wait,

    /// <summary>Files changed and have been quiet for long enough.</summary>
    Build,
}

/// <summary>
/// Decides when changed files are ready to build. WoW writes several saved files one after another, so a
/// change counts only once the whole set has stayed the same for the quiet period.
/// </summary>
public sealed class ChangeTracker(TimeSpan quiet)
{
    private string? _attempted;
    private string? _candidate;
    private DateTimeOffset _since;

    public ChangeAction Observe(string fingerprint, DateTimeOffset now)
    {
        if (fingerprint == _attempted)
        {
            _candidate = null;
            return ChangeAction.None;
        }

        if (fingerprint != _candidate)
        {
            _candidate = fingerprint;
            _since = now;
        }

        return now - _since >= quiet ? ChangeAction.Build : ChangeAction.Wait;
    }

    /// <summary>A build of this set of files was tried, whether or not it worked.</summary>
    public void Attempted(string fingerprint)
    {
        _attempted = fingerprint;
        _candidate = null;
    }

    /// <summary>Makes the current files count as new again, so a failed build is retried.</summary>
    public void Forget() => _attempted = null;
}
