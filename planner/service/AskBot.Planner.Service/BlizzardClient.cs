using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using AskBot.Planner.Core;
using Microsoft.Extensions.Options;

namespace AskBot.Planner.Service;

/// <summary>Blizzard's Forever auction data. The client ID and secret are in blizzard.json in the data folder, and never logged.</summary>
public sealed class BlizzardClient(IOptions<PlannerOptions> options, HttpMessageHandler handler, TimeProvider time) : IDisposable
{
    private static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower };

    private readonly HttpClient _http = new(handler) { Timeout = TimeSpan.FromMinutes(3) };
    private string? _token;
    private DateTimeOffset _tokenEnds;

    public sealed record Snapshot(DateTimeOffset At, List<Auction> Auctions);

    /// <returns>Null if nothing is newer than <paramref name="since"/>.</returns>
    public async Task<Snapshot?> GetAsync(int house, DateTimeOffset? since, CancellationToken ct)
    {
        var path = $"data/wow/ruleset/1/auctions/{house}"; // Every ruleset has the same houses.
        if (await ReadAsync(path, since, ct) is not { } gear) return null;
        var goods = await ReadAsync(path + "/commodities", null, ct) ?? throw new IOException("Blizzard sent no commodities");
        if ((gear.At - goods.At).Duration() > TimeSpan.FromMinutes(10)) throw new IOException("Blizzard is still updating this auction house");
        gear.Auctions.AddRange(goods.Auctions);
        // An empty answer for a busy house would count everything as sold.
        return gear.Auctions.Count > 0 ? gear : throw new IOException("Blizzard sent an empty auction house");
    }

    private async Task<Snapshot?> ReadAsync(string path, DateTimeOffset? since, CancellationToken ct)
    {
        var region = options.Value.ApiRegion;
        using var response = await SendAsync(async () =>
        {
            var request = new HttpRequestMessage(HttpMethod.Get, $"https://{region}.api.blizzard.com/{path}");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", await TokenAsync(ct));
            request.Headers.Add("Battlenet-Namespace", $"dynamic-forever-{region}");
            request.Headers.IfModifiedSince = since;
            return request;
        }, ct);
        if (response.StatusCode == HttpStatusCode.NotModified) return null;
        var at = response.Content.Headers.LastModified ?? throw new IOException("Blizzard's answer has no time");
        if (at <= since) return null;
        await using var stream = await response.Content.ReadAsStreamAsync(ct);
        var file = await JsonSerializer.DeserializeAsync<HouseFile>(stream, Json, ct);
        var list = new List<Auction>(file?.Auctions?.Count ?? 0);
        foreach (var a in file?.Auctions ?? [])
        {
            var unit = a.UnitPrice ?? a.Buyout / Math.Max(1, a.Quantity) ?? 0;
            if (unit <= 0 || a.Quantity <= 0) continue; // Bids only: no price to buy it at.
            list.Add(new Auction(a.Id, a.Item.Id, a.Item.BonusLists is [var bonus, ..] ? bonus : 0, a.Quantity, unit, a.TimeLeft switch
            {
                "VERY_LONG" => TimeLeft.VeryLong, "LONG" => TimeLeft.Long, "MEDIUM" => TimeLeft.Medium, _ => TimeLeft.Short,
            }));
        }

        return new Snapshot(at, list);
    }

    /// <summary>Tries a busy or failing server 3 times, and a refused token once more with a new one.</summary>
    private async Task<HttpResponseMessage> SendAsync(Func<Task<HttpRequestMessage>> make, CancellationToken ct)
    {
        var renewed = false;
        for (var attempt = 1; ; attempt++)
        {
            using var request = await make();
            var response = await _http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct);
            if (response.IsSuccessStatusCode || response.StatusCode == HttpStatusCode.NotModified) return response;
            var code = response.StatusCode;
            response.Dispose();
            if (code == HttpStatusCode.Unauthorized && !renewed)
            {
                renewed = true;
                _token = null;
                continue;
            }

            if ((code != HttpStatusCode.TooManyRequests && (int)code < 500) || attempt >= 3) throw new IOException($"Blizzard answered {(int)code} {code}");
            await Task.Delay(TimeSpan.FromSeconds(5 * attempt + Random.Shared.NextDouble() * 5), time, ct);
        }
    }

    private async Task<string> TokenAsync(CancellationToken ct)
    {
        if (_token is not null && time.GetUtcNow() < _tokenEnds) return _token;
        var path = Path.Combine(options.Value.DataFolder, "blizzard.json");
        if (!File.Exists(path)) throw new IOException("No blizzard.json with the API key in the data folder");
        var key = JsonSerializer.Deserialize<Key>(await File.ReadAllTextAsync(path, ct), Json);
        if (key is not { ClientId.Length: > 0, ClientSecret.Length: > 0 }) throw new IOException("blizzard.json needs client_id and client_secret");
        using var request = new HttpRequestMessage(HttpMethod.Post, "https://oauth.battle.net/token");
        request.Headers.Authorization = new AuthenticationHeaderValue("Basic", Convert.ToBase64String(Encoding.UTF8.GetBytes($"{key.ClientId}:{key.ClientSecret}")));
        request.Content = new FormUrlEncodedContent([new("grant_type", "client_credentials")]);
        using var response = await _http.SendAsync(request, ct);
        if (!response.IsSuccessStatusCode) throw new IOException($"Blizzard refused the API key ({(int)response.StatusCode})");
        var token = JsonSerializer.Deserialize<Token>(await response.Content.ReadAsStringAsync(ct), Json);
        _token = token?.AccessToken ?? throw new IOException("Blizzard sent no token");
        _tokenEnds = time.GetUtcNow().AddSeconds(token.ExpiresIn - 300);
        return _token;
    }

    public void Dispose() => _http.Dispose();

    private sealed record Key(string ClientId, string ClientSecret);
    private sealed record Token(string AccessToken, int ExpiresIn);
    private sealed record HouseFile(List<Row>? Auctions);
    private sealed record Row(long Id, ItemRow Item, int Quantity, long? UnitPrice, long? Buyout, string TimeLeft);
    private sealed record ItemRow(int Id, int[]? BonusLists);
}
