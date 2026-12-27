using System.Globalization;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

public sealed record DanmakuSeries(int Id, string Title, string Format);
public sealed record DanmakuEpisode(int Id, string Title, string Number)
{
    public static DanmakuEpisode? Suggest(IEnumerable<DanmakuEpisode> items, int number)
    {
        var hits = items.Where(e => int.TryParse(e.Number, NumberStyles.None, CultureInfo.InvariantCulture,
            out var n) && n == number).Take(2).ToArray();
        return hits.Length == 1 ? hits[0] : null;
    }
}

/// <summary>Only calls the selected dandanplay endpoints. No default key, automatic title lookup or posting.</summary>
public sealed class DanmakuClient
{
    private static readonly HttpClient Shared = RuleClient.CreatePublicClient();
    private readonly HttpClient http;
    private readonly string id, secret;
    public DanmakuClient(string appId, string appSecret) : this(appId, appSecret, Shared) { }

    internal DanmakuClient(string appId, string appSecret, HttpClient http)
    {
        id = appId.Trim();
        secret = appSecret.Trim();
        this.http = http;
        static bool Valid(string s) => s.Length is > 0 and <= 256 && s.All(c => c is >= '!' and <= '~');
        if (!Valid(id) || !Valid(secret)) throw new InvalidDataException("请检查 AppId 和 AppSecret，不能包含空格或换行。");
    }

    private async Task<byte[]> Get(string path, string query, CancellationToken ct, int limit = 4 << 20)
    {
        ct.ThrowIfCancellationRequested();
        var route = "/api/v2/" + path;
        var timestamp = DateTimeOffset.UtcNow.ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture);
        var signature = SHA256.HashData(Encoding.UTF8.GetBytes(id + timestamp + route + secret));
        using var request = new HttpRequestMessage(HttpMethod.Get, "https://api.dandanplay.net" + route + query);
        request.Headers.Accept.ParseAdd("application/json");
        request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
        request.Headers.Add("X-AppId", id);
        request.Headers.Add("X-Timestamp", timestamp);
        request.Headers.Add("X-Signature", Convert.ToBase64String(signature));
        try { return await DanmakuFiles.FetchAsync(http, request, limit, ct).ConfigureAwait(false); }
        catch (HttpRequestException ex) when (ex.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden)
        { throw new InvalidDataException("弹弹play 未通过验证，请检查凭据、授权或系统时间。"); }
    }

    private static JsonElement Response(byte[] data)
    {
        using var json = JsonDocument.Parse(data, new JsonDocumentOptions { MaxDepth = 16 });
        var root = json.RootElement;
        if (root.ValueKind != JsonValueKind.Object || Value(root, "success").ValueKind == JsonValueKind.False ||
            Value(root, "errorCode") is { ValueKind: not (JsonValueKind.Null or JsonValueKind.Undefined) } error &&
            error.ToString() != "0")
            throw new InvalidDataException("弹弹play 未完成请求，请检查应用权限或稍后再试。");
        return root.Clone();
    }

    private static JsonElement Value(JsonElement item, string key) =>
        item.ValueKind == JsonValueKind.Object && item.TryGetProperty(key, out var field) ? field : default;
    private static int Number(JsonElement item, string key) =>
        int.TryParse(Value(item, key).ToString(), out int n) ? n : 0;
    private static string Text(JsonElement item, string key, int length = 220)
    {
        var value = Value(item, key);
        if (value.ValueKind is not (JsonValueKind.String or JsonValueKind.Number)) return "";
        string result = value.ToString().Trim();
        return string.Concat(result.Take(length).Where(c => !char.IsControl(c)));
    }

    private static JsonElement.ArrayEnumerator Rows(JsonElement item, string key) =>
        Value(item, key) is { ValueKind: JsonValueKind.Array } rows ? rows.EnumerateArray()
            : throw new InvalidDataException("弹弹play 返回的数据格式不正确。");

    public async Task VerifyAsync(CancellationToken ct)
    {
        var response = Response(await Get("bangumi/season/anime", "", ct).ConfigureAwait(false));
        _ = Rows(response, "seasons");
    }

    public async Task<List<DanmakuSeries>> SearchAsync(string keyword, CancellationToken ct)
    {
        keyword = keyword.Trim();
        if (keyword.Length is < 2 or > 200 || keyword.Any(char.IsControl))
            throw new InvalidDataException("请输入 2 至 200 个字符的作品名。");
        var data = await Get("search/episodes", "?anime=" + Uri.EscapeDataString(keyword) + "&v2=true", ct)
            .ConfigureAwait(false);
        return Rows(Response(data), "animes").Take(200)
            .Select(row => new DanmakuSeries(Number(row, "animeId"), Text(row, "animeTitle"), Text(row, "typeDescription", 90)))
            .Where(s => s.Id > 0 && s.Title.Length > 0).DistinctBy(s => s.Id).ToList();
    }

    public async Task<List<DanmakuEpisode>> EpisodesAsync(int series, CancellationToken ct)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(series);
        var data = await Get("bangumi/" + series, "", ct).ConfigureAwait(false);
        var show = Value(Response(data), "bangumi");
        if (Value(show, "animeId").ValueKind != JsonValueKind.Undefined && Number(show, "animeId") != series)
            throw new InvalidDataException("返回的作品与选择不符。");
        return Rows(show, "episodes").Take(10000)
            .Select(row => new DanmakuEpisode(Number(row, "episodeId"), Text(row, "episodeTitle", 260), Text(row, "episodeNumber", 60)))
            .Where(ep => ep.Id > 0 && (ep.Title.Length > 0 || ep.Number.Length > 0)).DistinctBy(ep => ep.Id).ToList();
    }

    public async Task<List<DanmakuComment>> CommentsAsync(int serverEpisodeId, CancellationToken ct)
    {
        ArgumentOutOfRangeException.ThrowIfNegativeOrZero(serverEpisodeId);
        var data = await Get("comment/" + serverEpisodeId, "?withRelated=true&chConvert=0", ct, DanmakuFiles.MaxBytes)
            .ConfigureAwait(false);
        return await Task.Run(() =>
        {
            _ = Rows(Response(data), "comments");
            return DanmakuFiles.Parse(data, ct);
        }, ct).ConfigureAwait(false);
    }
}
