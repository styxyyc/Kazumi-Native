using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

public sealed record RuleVersion(string Name, string Version)
{
    public bool IsNewerThan(string installed) =>
        string.Compare(Version, installed, System.Globalization.CultureInfo.InvariantCulture,
            System.Globalization.CompareOptions.NumericOrdering | System.Globalization.CompareOptions.IgnoreCase) > 0;
}

public sealed record RuleDownload(RuleVersion Item, RuleDraft? Draft, string? Error);

/// <summary>Reads index.json and individual sibling JSON files only. Loading the index never installs a rule.</summary>
public sealed partial class RuleBookRepository
{
    public const string Default = "https://raw.githubusercontent.com/Predidit/KazumiRules/main/";
    public const string GitCode = "https://raw.gitcode.com/gh_mirrors/ka/KazumiRules/raw/main/";
    public const string JsDelivr = "https://cdn.jsdelivr.net/gh/Predidit/KazumiRules@main/";
    private static readonly Lazy<HttpClient> Transport = new(RuleClient.CreatePublicClient);
    private static readonly UTF8Encoding Utf8 = new(false, true);
    private readonly HttpClient client;
    public Uri Root { get; }

    public RuleBookRepository(string address) : this(address, Transport.Value) { }

    internal RuleBookRepository(string address, HttpClient client)
    {
        this.client = client;
        address = string.IsNullOrWhiteSpace(address) ? Default : address.Trim();
        if (!RuleClient.PublicHttps(address, out var uri) || uri == null || uri.Query.Length > 0 ||
            uri.Fragment.Length > 0 || address.Length > 2048 || uri.IdnHost.TrimEnd('.').EndsWith(".invalid", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("请输入提供 index.json 的公网 HTTPS 目录，不含参数或密码。");
        Root = uri.AbsolutePath.EndsWith("/index.json", StringComparison.OrdinalIgnoreCase)
            ? new Uri(uri, ".") : new Uri(uri.AbsoluteUri.TrimEnd('/') + "/");
    }

    private static bool SafeName(string name) =>
        name.Length is >= 1 and <= 80 && name != "." && name != ".." && name.Trim() == name &&
        !name.Any(c => c is '/' or '\\' or '?' or '#' or '%' or ':' || char.IsControl(c));

    public static List<RuleVersion> ParseIndex(string text, out int skipped)
    {
        skipped = 0;
        if (Encoding.UTF8.GetByteCount(text) > RuleDraft.MaxInputBytes)
            throw new InvalidDataException("规则索引过大。");
        try
        {
            using var doc = JsonDocument.Parse(text, new JsonDocumentOptions { MaxDepth = 24, AllowDuplicateProperties = false });
            if (doc.RootElement.ValueKind != JsonValueKind.Array || doc.RootElement.GetArrayLength() > 2000)
                throw new InvalidDataException("规则索引应为不超过 2000 项的数组。");
            var found = new Dictionary<string, RuleVersion>(StringComparer.OrdinalIgnoreCase);
            var conflicts = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (var item in doc.RootElement.EnumerateArray())
            {
                if (item.ValueKind != JsonValueKind.Object ||
                    !item.TryGetProperty("name", out var n) || n.ValueKind != JsonValueKind.String ||
                    !item.TryGetProperty("version", out var v) || v.ValueKind is not (JsonValueKind.Number or JsonValueKind.String))
                { skipped++; continue; }
                string name = n.GetString()!, version = v.ToString().Trim();
                if (!SafeName(name) || conflicts.Contains(name) || version.Length is 0 or > 48 || version.Any(char.IsControl))
                { skipped++; continue; }
                var row = new RuleVersion(name,version);
                if (!found.TryAdd(name, row) && found[name] != row)
                {
                    skipped += 2;
                    conflicts.Add(name);
                    found.Remove(name);
                }
            }
            return [.. found.Values];
        }
        catch (Exception ex) when (ex is InvalidOperationException or JsonException or FormatException)
        { throw new InvalidDataException("无法读取规则索引 JSON。", ex); }
    }

    public async Task<(List<RuleVersion> Items, int Skipped)> IndexAsync(CancellationToken token)
    {
        var index = await LiveIndexAsync(token).ConfigureAwait(false);
        return (index.Items, index.Skipped);
    }

    private async Task<RuleDirectory> LiveIndexAsync(CancellationToken token)
    {
        return await ReadAsync("index.json", (text, host) =>
        {
            var items = ParseIndex(text, out int skipped);
            if (items.Count == 0 && Root.AbsoluteUri == Default)
                throw new InvalidDataException("默认仓库没有有效规则，请重试或切换线路。");
            return new RuleDirectory(items, skipped, host, null);
        }, token).ConfigureAwait(false);
    }

    private async Task<T> ReadAsync<T>(string file, Func<string,string,T> validate, CancellationToken token)
    {
        bool fallback = Root.AbsoluteUri == Default && CatalogNetwork.Automatic;
        var routes = CatalogNetwork.RuleRoutes;
        Uri[] roots = fallback ? [Root, new Uri(JsDelivr), new Uri(GitCode)] : [Root];
        int preferred = fallback ? routes.Preferred : 0;
        int[] order = fallback ? [preferred, .. Enumerable.Range(0, 3).Where(i => i != preferred)] : [0];
        var result = await PublicRead.FirstValidAsync(order.Length, 1000, fallback ? 10000 : 15000, Fetch, token)
            .ConfigureAwait(false);
        if (fallback && result.Index != 0 && CatalogNetwork.Automatic) routes.Remember(order[result.Index]);
        return result.Value;

        async Task<T> Fetch(int index, CancellationToken ct)
        {
            int route = order[index];
            if (route != 0 && !CatalogNetwork.Automatic) throw new OperationCanceledException(ct);
            using var request = new HttpRequestMessage(HttpMethod.Get, new Uri(roots[route], file));
            request.Headers.UserAgent.ParseAdd(BuildInfo.UserAgent);
            using var response = ReferenceEquals(client, Transport.Value)
                ? await CatalogNetwork.SendAsync(client, request, PublicRequest.Rule, ct).ConfigureAwait(false)
                : await client.SendAsync(request, ct).ConfigureAwait(false);
            response.EnsureSuccessStatusCode();
            var data = await response.Content.ReadAsByteArrayAsync(ct).ConfigureAwait(false);
            ct.ThrowIfCancellationRequested();
            if (data.Length > RuleDraft.MaxInputBytes) throw new InvalidDataException("仓库文件超过 2 MiB。");
            try { return validate(Utf8.GetString(data).TrimStart('\uFEFF'), roots[route].IdnHost); }
            catch (DecoderFallbackException e) { throw new InvalidDataException("仓库文件须为 UTF-8 文本。", e); }
        }
    }

    public async Task<RuleDraft> DownloadAsync(RuleVersion expected, CancellationToken token)
    {
        if (!SafeName(expected.Name)) throw new InvalidDataException("索引中的规则名无效。");
        return await ReadAsync(Uri.EscapeDataString(expected.Name) + ".json", (body, _) =>
        {
            var rule = RuleDraft.Read(body);
            if (rule.Name != expected.Name || rule.Version != expected.Version)
                throw new InvalidDataException("规则名称或版本与索引不符，请刷新索引。");
            return rule;
        }, token).ConfigureAwait(false);
    }

    // Each group is delivered in repository order. Completed groups stay saved after cancellation.
    public async Task FetchAsync(IEnumerable<RuleVersion> items, Action<RuleDownload[]> accept, CancellationToken token)
    {
        foreach (var batch in items.Chunk(3))
        {
            token.ThrowIfCancellationRequested();
            var group = await Task.WhenAll(batch.Select(Load));
            token.ThrowIfCancellationRequested();
            accept(group);
        }

        async Task<RuleDownload> Load(RuleVersion entry)
        {
            try { return new(entry, await DownloadAsync(entry,token).ConfigureAwait(false),null); }
            catch (InvalidDataException ex) { return new(entry,null,ex.Message); }
            catch (Exception ex) when (ex is HttpRequestException or IOException or OperationCanceledException or TimeoutException)
            {
                token.ThrowIfCancellationRequested();
                return new(entry,null,"网络请求失败或超时。");
            }
        }
    }
}
