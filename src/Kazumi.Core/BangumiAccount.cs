using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using System.Net.Http.Json;
using System.Text.Json;

namespace Kazumi.Core;

public sealed record BangumiProfile(int Id, string Username, string Nickname);
public sealed record BangumiRating(WatchStatus Status, int Score = 0, bool Private = true)
{
    internal Dictionary<string, object> Changes(BangumiRating? original)
    {
        if (Status is < WatchStatus.Wish or > WatchStatus.Dropped || Score is < 0 or > 10)
            throw new InvalidDataException("请核对追番状态和评分。");
        Dictionary<string, object> fields = [];
        if (Status != original?.Status) fields["type"] = (int)Status;
        if (Score != (original?.Score ?? 0)) fields["rate"] = Score;
        if (Private != original?.Private) fields["private"] = Private;
        if (fields.Count == 0) throw new InvalidDataException("线上收藏没有变化。");
        return fields;
    }
}

public sealed class BangumiConflict(string message) : Exception(message);
public sealed class BangumiWriteUncertain() : Exception("无法确认线上更新结果，请重新读取收藏核对。");

/// <summary>Store an expected account ID and its token together in one OS credential.</summary>
public sealed class BangumiAccess(Func<string?> read, Action<string> save, Action remove)
{
    internal HttpClient? Transport { get; init; }
    public bool Connected => read() != null;
    public void Disconnect() => remove();

    public async Task<BangumiProfile> ConnectAsync(string token, CancellationToken ct = default)
    {
        var original = read();
        var client = new BangumiAccount(token, 0, () => read() == original, Transport);
        var profile = await client.ProfileAsync(ct);
        ct.ThrowIfCancellationRequested();
        client.EnsureCurrent();
        save(profile.Id.ToString(CultureInfo.InvariantCulture) + "\n" + token);
        return profile;
    }

    public BangumiAccount Open()
    {
        var credential = read();
        if (credential?.Split('\n') is not [var id, var token] ||
            !int.TryParse(id, NumberStyles.None, CultureInfo.InvariantCulture, out int user) || user <= 0)
            throw new InvalidDataException("请先连接 Bangumi 账号。");
        return new(token, user, () => read() == credential, Transport);
    }
}

/// <summary>Authenticated traffic is isolated from public catalogue requests and their disk cache.</summary>
public sealed class BangumiAccount
{
    private static readonly HttpClient Client = new(new SocketsHttpHandler
    {
        UseCookies = false, AllowAutoRedirect = false, AutomaticDecompression = DecompressionMethods.All,
        PooledConnectionLifetime = TimeSpan.FromMinutes(5)
    }) { Timeout = TimeSpan.FromSeconds(12), MaxResponseContentBufferSize = 5 * 1024 * 1024 };
    private readonly string token;
    private readonly Func<bool> current;
    private readonly HttpClient http;
    public int UserId { get; }

    internal BangumiAccount(string token, int expectedId, Func<bool> current, HttpClient? transport)
    {
        if (string.IsNullOrEmpty(token) || token.Length > 1200 ||
            token.Any(c => !char.IsAsciiLetterOrDigit(c) && c is not ('-' or '_' or '.' or '~' or '+' or '/' or '=')))
            throw new InvalidDataException("请输入有效的 Bangumi 个人访问令牌。");
        this.token = token;
        this.current = current;
        UserId = expectedId;
        http = transport ?? Client;
    }

    public void EnsureCurrent()
    {
        if (!current()) throw new BangumiConflict("本机连接已变化，请重新打开。");
    }

    private HttpRequestMessage Request(HttpMethod method, string path)
    {
        var request = new HttpRequestMessage(method, "https://api.bgm.tv/v0/" + path);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Accept.ParseAdd("application/json");
        request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
        request.Headers.CacheControl = new CacheControlHeaderValue { NoStore = true, NoCache = true };
        return request;
    }

    private async Task<JsonElement> ReadAsync(string path, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        EnsureCurrent();
        using var request = Request(HttpMethod.Get, path);
        using var response = await http.SendAsync(request, ct).ConfigureAwait(false);
        response.EnsureSuccessStatusCode();
        var bytes = await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
        using var document = JsonDocument.Parse(bytes);
        if (document.RootElement.ValueKind != JsonValueKind.Object) throw new JsonException();
        ct.ThrowIfCancellationRequested();
        EnsureCurrent();
        return document.RootElement.Clone();
    }

    private static JsonElement Field(JsonElement item, string key) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(key, out var value) ? value : default;

    private static int Number(JsonElement item, string key) =>
        Field(item, key) is { ValueKind: JsonValueKind.Number } value && value.TryGetInt32(out int n) ? n : -1;

    private static string Text(JsonElement item, string key) =>
        Field(item, key) is { ValueKind: JsonValueKind.String } text ? text.GetString()!.Trim() : "";

    public async Task<BangumiProfile> ProfileAsync(CancellationToken ct = default)
    {
        var body = await ReadAsync("me", ct).ConfigureAwait(false);
        int id = Number(body, "id");
        var name = Text(body, "username");
        if (id <= 0 || name.Length is 0 or > 128 || name is "." or ".." or "-" ||
            name.Any(c => char.IsControl(c) || c is '/' or '\\' or '%')) throw new JsonException();
        if (UserId > 0 && UserId != id) throw new BangumiConflict("Bangumi 账号已变化，请重新连接。");
        var nickname = Text(body, "nickname");
        return new(id, name, nickname.Length == 0 ? name : nickname);
    }

    private static string CollectionsPath(BangumiProfile profile) =>
        $"users/{Uri.EscapeDataString(profile.Username)}/collections";

    public async Task<BangumiCollection> CollectionsAsync(IProgress<int>? progress = null, CancellationToken ct = default)
    {
        var profile = await ProfileAsync(ct).ConfigureAwait(false);
        var path = CollectionsPath(profile);
        var collected = new Dictionary<int, CollectedShow>();
        int offset = 0, total = -1, skipped = 0;
        while (true)
        {
            var body = await ReadAsync($"{path}?subject_type=2&limit=50&offset={offset}", ct).ConfigureAwait(false);
            int count = Number(body, "total");
            if (count < 0 || Field(body, "data") is not { ValueKind: JsonValueKind.Array } data) throw new JsonException();
            if (count > 50000) throw new InvalidDataException("收藏超过 5 万部，无法一次导入。");
            if ((total >= 0 && total != count) || data.GetArrayLength() > 50 ||
                offset + data.GetArrayLength() > count || (offset < count && data.GetArrayLength() == 0))
                throw new BangumiConflict("线上收藏有变化或未读完，请重新读取。");
            total = count;
            int added = 0, previousSkipped = skipped;
            foreach (var row in data.EnumerateArray())
            {
                ct.ThrowIfCancellationRequested();
                var status = Number(row, "type");
                if (status is < 1 or > 5 || Number(row, "subject_type") != 2 ||
                    Catalog.CollectionShow(Field(row, "subject")) is not { } show || show.Id != Number(row, "subject_id"))
                { skipped++; continue; }
                if (collected.TryAdd(show.Id, new(show, (WatchStatus)status))) added++;
                else if (collected[show.Id].Status != (WatchStatus)status)
                    throw new BangumiConflict("线上收藏有变化，请重新读取。");
            }
            offset += data.GetArrayLength();
            progress?.Report(offset);
            if (offset >= total) break;
            if (added == 0 && data.GetArrayLength() != 0 && collected.Count > 0 && skipped == previousSkipped)
                throw new BangumiConflict("服务返回重复页面，请重新读取。");
            await Task.Delay(250, ct).ConfigureAwait(false);
        }
        ct.ThrowIfCancellationRequested();
        EnsureCurrent();
        return new(profile, collected.Values.ToList(), skipped);
    }

    public async Task<(BangumiProfile Profile, BangumiRating? Rating)> RatingAsync(int id, CancellationToken ct = default)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(id);
        var profile = await ProfileAsync(ct).ConfigureAwait(false);
        JsonElement body;
        try { body = await ReadAsync($"{CollectionsPath(profile)}/{id}", ct).ConfigureAwait(false); }
        catch (HttpRequestException ex) when (ex.StatusCode == HttpStatusCode.NotFound)
        {
            ct.ThrowIfCancellationRequested();
            EnsureCurrent();
            return (profile, null);
        }
        int status = Number(body, "type"), score = Number(body, "rate");
        var hidden = Field(body, "private").ValueKind;
        if (Number(body, "subject_id") != id || Number(body, "subject_type") != 2 || status is < 1 or > 5 ||
            score is < 0 or > 10 || hidden is not (JsonValueKind.True or JsonValueKind.False)) throw new JsonException();
        return (profile, new((WatchStatus)status, score, hidden == JsonValueKind.True));
    }

    public async Task UpdateAsync(int id, BangumiRating? previous, BangumiRating next, CancellationToken ct = default)
    {
        var changes = next.Changes(previous);
        var (_, remote) = await RatingAsync(id, ct).ConfigureAwait(false);
        if (remote != previous) throw new BangumiConflict("线上收藏已发生变化，请重新读取后再编辑。");
        using var request = Request(previous == null ? HttpMethod.Post : HttpMethod.Patch, $"users/-/collections/{id}");
        request.Content = JsonContent.Create(changes);
        ct.ThrowIfCancellationRequested();
        EnsureCurrent();
        // Do not retry a write. Only an explicit 204 confirms it was accepted.
        try
        {
            using var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false);
            if (response.StatusCode == HttpStatusCode.NoContent) return;
            if ((int)response.StatusCode is >= 400 and < 500) response.EnsureSuccessStatusCode();
            throw new BangumiWriteUncertain();
        }
        catch (Exception e) when (e is HttpRequestException { StatusCode: null } or IOException or OperationCanceledException)
        { throw new BangumiWriteUncertain(); }
    }
}

public sealed partial class Catalog
{
    internal static Show? CollectionShow(JsonElement item)
    {
        if (ReadShow(item) is not { } show) return null;
        // The collection endpoint returns SlimSubject, which flattens rating and summary fields.
        var score = Field(item, "score");
        return show with
        {
            Image = CreditImage(show.Image),
            Summary = show.Summary.Length == 0 ? Text(item, "short_summary") : show.Summary,
            Rank = Math.Max(show.Rank, Number(item, "rank")),
            Rating = score.ValueKind == JsonValueKind.Number && score.TryGetDouble(out double value) && value is > 0 and <= 10
                ? value : show.Rating
        };
    }
}
