namespace AskBot.Planner.Service;

/// <summary>What the tray icon says.</summary>
public sealed record TrayStatus(string Text, string? Problem)
{
    /// <summary>Windows allows 127 characters.</summary>
    private const int MaxTooltip = 127;

    public string Tooltip
    {
        get
        {
            var text = "AskBot Planner\n" + (Problem ?? Text);
            return text.Length <= MaxTooltip ? text : text[..(MaxTooltip - 1)] + "…";
        }
    }

    public static TrayStatus Of(bool building, BuildResult? last, long? savedAt, string? worldError, string? addonError, TimeZoneInfo zone)
    {
        var text = building ? "Rebuilding the data…"
            : savedAt is { } t ? $"Data from {TimeZoneInfo.ConvertTime(DateTimeOffset.FromUnixTimeSeconds(t), zone):ddd d MMM, HH:mm}"
            : "No data yet";
        var problem = last is { Ok: false } ? $"Rebuild failed: {last.Error}"
            : worldError is not null ? $"No farm data: {worldError}"
            : addonError is not null ? $"Couldn't write AskBot_Data: {addonError}"
            : null;
        return new TrayStatus(text, problem);
    }
}
