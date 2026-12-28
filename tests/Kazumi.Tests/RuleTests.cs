using System.Net;
using System.Text.Json;
using Kazumi.Core;

public static class RuleTests
{
    private const string Rule = """
        {
          "api":"10","name":"离线测试","useWebview":false,"useNativePlayer":true,
          "searchMode":"api","chapterMode":"api",
          "searchApiConfig":{
            "request":{"method":"GET","url":"https://api.example.test/search",
              "query":{"wd":"\"@keyword\"","limit":"5"},
              "headers":{"Referer":"https://example.test/","Accept":"application/json"}},
            "listPath":"$.data.list[*]","namePath":"$.name","sourcePath":"$.id"
          },
          "chapterApiConfig":{
            "request":{"method":"GET","url":"https://api.example.test/detail?view=full","query":{"ids":"@source"}},
            "format":"delimited","roadNamesPath":"$.list[0].titles","roadEpisodesPath":"$.list[0].urls",
            "roadSeparator":"$$$","episodeSeparator":"#","fieldSeparator":"$"
          }
        }
        """;

    public static void Run()
    {
        foreach (var endpoint in new[]
        {
            "http://example.test", "https://127.1", "https://[::1]", "https://[::ffff:10.0.0.7]",
            "https://[fc00::5]", "https://169.254.169.254", "https://172.17.1.2", "https://192.168.1.2",
            "https://internal", "https://myserver.local", "https://name@example.test", "https://example.test:9999"
        })
        {
            Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("https://api.example.test", endpoint)));
        }
        Throws<InvalidDataException>(() => new RuleClient("{}"));
        Throws<InvalidDataException>(() => new RuleClient("invalid-json"));
        Check(new RuleClient(Rule.Replace("false", "true")).UseWebView);
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("GET", "TRACE")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("Referer", "Authorization")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("@source", "constant")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("@source", "@source@source")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("$.name", "$..*")));

        var transport = new InMemoryTransport();
        using var http = new HttpClient(transport);
        var client = new RuleClient(Rule, http);
        Check(client.Name == "离线测试" && !client.UseWebView && client.CanExecute);
        transport.Body = """
            {"data":{"list":[{"id":42,"name":" 示例 "},{"id":42,"name":"重复"},{"name":"缺少标识"},{"id":"X&Y","name":"结果"}]}}
            """;
        var matches = client.SearchAsync("甲 +&").GetAwaiter().GetResult();
        Check(matches is [{ Title: "示例", Key: "42" }, { Title: "结果", Key: "X&Y" }]);
        Check(transport.LastUrl == "https://api.example.test/search?wd=%22%E7%94%B2%20%2B%26%22&limit=5");
        Check(transport.LastMethod == HttpMethod.Get && transport.LastReferer == "https://example.test/");

        transport.Body = """
            {"list":[{"titles":"首选$$$隐藏","urls":"一$https://media.example.test/a.m3u8?arg=$x#无效#二$https://media.example.test/b.mp4$$$三$https://127.0.0.1/x#四$file:///a.mp4#五$http://example.test/videos$$$$https://media.example.test/c.mkv"}]}
            """;
        var lines = client.EpisodesAsync(matches[1].Key).GetAwaiter().GetResult();
        Check(transport.LastUrl == "https://api.example.test/detail?view=full&ids=X%26Y");
        Check(lines is [{ Title: "首选", Episodes.Count: 2 }, { Title: "线路 3", Episodes.Count: 1 }]);
        Check(lines[0].Episodes[0] == new SourceEpisode("一", "https://media.example.test/a.m3u8?arg=$x"));
        Check(lines[1].Episodes[0] is { Title: "第 1 集", Inferred: true });

        transport.Body = "not JSON";
        Throws<InvalidDataException>(() => client.SearchAsync("x").GetAwaiter().GetResult());
        transport.Body = """{"data":{"list":[{"id":"\uDEAD","name":"A"}]}}""";
        Throws<InvalidDataException>(() => client.SearchAsync("x").GetAwaiter().GetResult());
        transport.Body = """{"data":{"list":[]}}""";
        Check(client.SearchAsync("x").GetAwaiter().GetResult().Count == 0);
        transport.Status = HttpStatusCode.Redirect;
        Throws<HttpRequestException>(() => client.SearchAsync("x").GetAwaiter().GetResult());
        transport.TimeOut = true;
        Throws<TimeoutException>(() => client.SearchAsync("x").GetAwaiter().GetResult());
        Throws<OperationCanceledException>(() => client.SearchAsync("x", new CancellationToken(true)).GetAwaiter().GetResult());
        Check(transport.CallCount == 7);
        TestHtml();
        var legacy = new RuleClient(RuleBookSamples.Template.Replace(".invalid", ".test")
            .Replace("/search?", "/vodsearch/?").Replace("//article", "//div[2]/div").Replace("//ul", "//div[2]/ul"));
        var rows = legacy.ParseSearch("""
            <a href="/voddetail/42.html"><img alt="歌曲与风"></a>
            <a href="https://other.example.test/voddetail/88.html"><img alt="错站"></a>
            <a href="/elsewhere"><img alt="其他内容"></a>
            """);
        Check(rows is [{ Title: "歌曲与风", Key: "/voddetail/42.html" }]);
        var roads = legacy.ParseEpisodes("""
            <a href="/vodplay/42-1-1.html">第01集</a><a href="/vodplay/42-1-2.html">02</a>
            <a href="/vodplay/42-1-2.html">重复</a><a href="/vodplay/421-1-3.html">错片</a>
            <a href="https://other.example.test/vodplay/42-3-2.html">错站</a><a href="/vodplay/42-2-2.html">02</a>
            """, rows[0].Key);
        Check(roads is [{ Episodes.Count: 2 }, { Episodes.Count: 1 }]);
        Throws<RuleVerificationException>(() => legacy.ParseSearch("<title>搜索验证</title>"));
        transport.TimeOut = false;
        transport.Status = HttpStatusCode.Forbidden;
        Check(SourceDiscovery.SearchAsync(client, "x", default).Result is { VerificationRequired: false, Error: not null });
        transport.Challenge = true;
        Check(SourceDiscovery.SearchAsync(client, "x", default).Result is { VerificationRequired: true, Hits.Count: 0 });
        TestApiAndMixed();
        TestValidation();
    }

    private const string HtmlRule = """
        {
          "name":"旧版规则","version":"1.6","baseURL":"https://video.example.test/",
          "searchURL":"https://search.example.test/find?wd=@keyword&order=1","usePost":true,
          "searchList":"//div[@class*='item']","searchName":"//a/@title","searchResult":"//a",
          "chapterRoads":"//section","chapterResult":"//a | //b/a",
          "userAgent":"Example/1.0","referer":"https://static.example.test/home",
          "antiCrawlerConfig":{"enabled":true,"captchaDetectType":1,"captchaDetectValue":"//form[@id='gate']"}
        }
        """;

    private const string HtmlSearch = """
        <div class='my-item'><a href='/show/42?a=1&amp;b=2' title='风 &amp; 雨'>42</a></div>
        <div class='item'><a href='https://other.example.test/show/43' title='雪'>43</a></div>
        <div class='item'><a href='javascript:void(0)' title='无效'>无效</a></div>
        """;

    private const string HtmlEpisodes = """
        <section>
            <a href='/play/1'> 第 1 集 </a>
            <b><a href='//cdn.example.test/2'></a></b>
            <a href='/play/1'>重复</a>
            <a href='https://10.0.0.7/3'>无效</a>
        </section>
        <section><a href='http://video.example.test/4'>4</a></section>
        """;

    private static void TestHtml()
    {
        var transport = new InMemoryTransport { Body = HtmlSearch };
        using var http = new HttpClient(transport);
        var client = new RuleClient(HtmlRule, http);
        Check(client.UseWebView && client.CanExecute && client.Host == "video.example.test" && client.Version == "1.6");
        Check(client.Targets.Contains("search.example.test") && client.Targets.Contains(client.Host));
        var hits = client.SearchAsync("A +&").GetAwaiter().GetResult();
        Check(transport.LastMethod == HttpMethod.Post && transport.LastUrl == "https://search.example.test/find");
        Check(transport.LastType == "application/x-www-form-urlencoded" && transport.LastContent == "wd=A%20%2B%26&order=1");
        Check(transport.LastReferer == "https://static.example.test/home" && transport.LastUserAgent == "Example/1.0");
        Check(hits is [{ Title: "风 & 雨", Key: "/show/42?a=1&b=2" }, { Title: "雪" }]);
        Check(client.IsTrustedMatch(hits[0].Key) && !client.IsTrustedMatch(hits[1].Key));
        Check(!client.IsTrustedMatch("https://static.example.test/x") && !client.IsTrustedMatch("//192.168.1.2/x"));
        transport.Body = HtmlEpisodes;
        var lines = client.EpisodesAsync(hits[0].Key).GetAwaiter().GetResult();
        Check(transport.LastMethod == HttpMethod.Get && transport.LastUrl == "https://video.example.test/show/42?a=1&b=2");
        Check(lines is [
        { Episodes: [{ Title: "第1集", Inferred: false }, { Url: "https://cdn.example.test/2", Inferred: true }] },
        { Episodes: [{ Title: "4", Url: "https://video.example.test/4" }] }
        ]);
        Throws<RuleVerificationException>(() => client.ParseSearch("<form id='gate'></form>"));
        var shorthand = new RuleClient(HtmlRule.Replace("//section", "//").Replace("//div[@class*='item']", "//div/a")
            .Replace("//a/@title", "@title").Replace("\"//a\"", "\"\""), http);
        Check(shorthand.ParseSearch(HtmlSearch).SequenceEqual(hits));
        Check(shorthand.ParseEpisodes("<html><body>" + HtmlEpisodes + "</body></html>", "") is [{ Episodes.Count: 3 }]);
        Check(transport.CallCount == 2);
    }

    private const string NestedRule = """
        {
          "api":7, "name":"嵌套线路", "baseURL":"https://video.example.test",
          "searchMode":"api", "chapterMode":"api",
          "searchApiConfig":{
            "request":{"method":"POST","url":"https://api.example.test/search?p=1","query":{"limit":30},
              "headers":{"Accept":"application/json","Content-Type":"application/json"},
              "bodyType":"json","body":{"keyword":"@keyword","filter":{"type":[2],"flag":true}}},
            "listPath":"$['shows.list'][*]","namePath":"$.name","sourcePath":"$.ids[0]"
          },
          "chapterApiConfig":{
            "request":{"method":"POST","url":"https://api.example.test/details/@source",
              "bodyType":"form","body":{"id":"@source","a":1}},
            "format":"nested","variables":{"slug":"$.data.slug"},
            "episodePage":{"url":"/@slug/@source/@roadNumber-@episodeNumber",
              "query":{"r":"@roadIndex","e":"@episodeIndex","url":"@episodeUrl"}}
          },
          "searchURL":"https://video.example.test/?q=@keyword",
          "searchList":"//div/a","searchName":"@title","searchResult":".",
          "chapterRoads":"//section","chapterResult":"//a"
        }
        """;

    private static void TestApiAndMixed()
    {
        const string search = """
            {"shows.list":{"b":{"name":"B","ids":[42]},"a":{"name":"A","ids":["x +&"]}}}
            """;
        const string detail = """
            {"data":{"slug":"a/b","roads":[{"name":"线路 A","episodes":[{"name":"第一集","url":"/a?b=c"}]},
                                           {"episodes":[{"name":1,"url":1},{"url":2}]}]}}
            """;
        var transport = new InMemoryTransport { Body = search };
        using var http = new HttpClient(transport);
        var client = new RuleClient(NestedRule, http);
        var hits = client.SearchAsync("风\"雪@other").GetAwaiter().GetResult();
        Check(hits is [{ Title: "A", Key: "x +&" }, { Title: "B", Key: "42" }]);
        Check(transport.LastType == "application/json" && transport.LastMethod == HttpMethod.Post);
        Check(transport.LastUrl == "https://api.example.test/search?p=1&limit=30");
        using var json = JsonDocument.Parse(transport.LastContent!);
        Check(json.RootElement.GetProperty("keyword").GetString() == "风\"雪@other");
        Check(json.RootElement.GetProperty("filter").GetProperty("type")[0].GetInt32() == 2);
        Check(json.RootElement.GetProperty("filter").GetProperty("flag").GetBoolean());
        transport.Body = detail;
        var lines = client.EpisodesAsync(hits[0].Key).GetAwaiter().GetResult();
        Check(transport.LastUrl == "https://api.example.test/details/x%20%2B%26" && transport.LastMethod == HttpMethod.Post);
        Check(transport.LastType == "application/x-www-form-urlencoded" && transport.LastContent == "id=x%20%2B%26&a=1");
        Check(lines is [{ Title: "线路 A", Episodes.Count: 1 }, { Episodes.Count: 2 }]);
        Check(lines[0].Episodes[0].Url == "https://video.example.test/a%2Fb/x%20%2B%26/1-1?r=0&e=0&url=%2Fa%3Fb%3Dc");
        Check(lines[1].Episodes[1].Inferred && lines[1].Episodes[1].Url.EndsWith("/2-2?r=1&e=1&url=2"));
        Throws<InvalidDataException>(() => client.ParseEpisodes("{}", "42"));

        var mixed = new RuleClient(NestedRule.Replace("\"chapterMode\":\"api\"", "\"chapterMode\":\"xpath\"")
            .Replace("\"listPath\":", "\"sourceTemplate\":\"/details/@source\",\"listPath\":"), http);
        var key = mixed.ParseSearch(search).First().Key;
        Check(key == "/details/x%20%2B%26" && mixed.IsTrustedMatch(key));
        Check(mixed.ParseEpisodes(HtmlEpisodes, key).Count == 2);
        var reverse = new RuleClient(NestedRule.Replace("\"searchMode\":\"api\"", "\"searchMode\":\"xpath\""), http);
        var id = reverse.ParseSearch(HtmlSearch).First().Key;
        Check(reverse.IsTrustedMatch(id) && reverse.ParseEpisodes(detail, id).Count == 2);
        Check(transport.CallCount == 2);
    }

    private static void TestValidation()
    {
        for (int level = 1; level <= 10; level++)
            Check(new RuleClient(Rule.Replace("\"10\"", level.ToString())).CanExecute);
        foreach (var value in new[] { "0", "11", "-1", "2.4" })
            Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("\"10\"", value)));
        foreach (var field in new[] { "Authorization", "Cookie", "Proxy-Authorization", "Host", "X-Api-Key", "Connection" })
            Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("Referer", field)));
        Throws<InvalidDataException>(() => new RuleClient(HtmlRule.Replace("Example/1.0", "Example/1.0\\r\\n")));
        Throws<InvalidDataException>(() => new RuleClient(HtmlRule.Replace("//section", "//*[")));
        Throws<InvalidDataException>(() => new RuleClient(HtmlRule.Replace("search.example.test", "@keyword.example.test")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("application/json", "value\\r\\nInjected: 1")));
        Throws<InvalidDataException>(() => new RuleClient(NestedRule.Replace("https://video.example.test/?q", "https://user:secret@video.example.test/?q")));
        Throws<InvalidDataException>(() => new RuleClient(NestedRule.Replace("bodyType\":\"form", "bodyType\":\"file")));
        Throws<InvalidDataException>(() => new RuleClient(NestedRule.Replace("@roadNumber", "@unknown")));
        Throws<InvalidDataException>(() => new RuleClient(NestedRule.Replace("\"api\":7", "\"api\":7,\"api\":8")));
        var transport = new InMemoryTransport();
        using var http = new HttpClient(transport);
        foreach (var json in new[] { HtmlRule.Replace(".test", ".invalid"), HtmlRule.Replace("https://", "http://") })
        {
            var offline = new RuleClient(json, http);
            Check(!offline.CanExecute && !offline.IsTrustedMatch("/play/1"));
            Check(offline.ParseSearch(HtmlSearch).Count == 2 && offline.ParseEpisodes(HtmlEpisodes.Replace("http://video.example.test", "https://video.example.test"), "42").Count == 2);
            Throws<InvalidDataException>(() => offline.SearchAsync("x").GetAwaiter().GetResult());
            Throws<InvalidDataException>(() => offline.EpisodesAsync("/42").GetAwaiter().GetResult());
        }
        Check(transport.CallCount == 0);
        var client = new RuleClient(HtmlRule, http);
        Throws<InvalidDataException>(() => client.ParseSearch(new string('x', 2 * 1024 * 1024 + 1)));
        Throws<InvalidDataException>(() => client.ParseSearch(string.Concat(Enumerable.Repeat("<div>", 500))));
        Throws<InvalidDataException>(() => client.ParseSearch(string.Concat(Enumerable.Repeat("<br>", 60001))));
        Check(RuleClient.PublicAddress(IPAddress.Parse("8.8.8.8")));
        Check(!RuleClient.PublicAddress(IPAddress.Parse("::ffff:192.168.1.2")));
        Check(!RuleClient.PublicAddress(IPAddress.Parse("2001:db8::1")));
        Check(!RuleClient.PublicHttps("https://example.test:8443/player", out _));
        Check(RuleClient.PlaybackHttps("https://example.test:8443/player", out _));
        foreach (var url in new[] { "https://localhost:8443/", "https://10.1.1.1:8443/", "http://example.test:8443/",
            "https://example.test:9999/", "https://[::1]:8443/", "https://user@example.test:8443/" })
            Check(!RuleClient.PlaybackHttps(url, out _));
        Check(!RuleClient.PublicHttps("https://[fe80::1]/", out _));
        Check(!RuleClient.PublicHttps("https://site.local./", out _));
        Check(RuleClient.PublicHttps("https://example.test/path", out var address) && address.IdnHost == "example.test");
        using var safe = RuleClient.CreatePublicClient();
        Throws<HttpRequestException>(() => safe.GetAsync("http://127.0.0.1:443/").GetAwaiter().GetResult());
    }


    private static void Check(bool condition, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!condition) throw new InvalidOperationException($"RuleTests failed at line {line}.");
    }

    private static void Throws<T>(Action action) where T : Exception
    {
        try { action(); }
        catch (T) { return; }
        throw new InvalidOperationException($"Expected {typeof(T).Name}.");
    }

    private sealed class InMemoryTransport : HttpMessageHandler
    {
        public string Body { get; set; } = "";
        public bool TimeOut { get; set; }
        public bool Challenge { get; set; }
        public HttpStatusCode Status { get; set; } = HttpStatusCode.OK;
        public string? LastUrl { get; private set; }
        public string? LastReferer { get; private set; }
        public HttpMethod? LastMethod { get; private set; }
        public string? LastType { get; private set; }
        public string? LastContent { get; private set; }
        public string? LastUserAgent { get; private set; }
        public int CallCount { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            LastMethod = request.Method;
            LastType = request.Content?.Headers.ContentType?.MediaType;
            LastContent = request.Content?.ReadAsStringAsync(ct).GetAwaiter().GetResult();
            LastUserAgent = request.Headers.UserAgent.ToString();
            LastUrl = request.RequestUri?.AbsoluteUri;
            LastReferer = request.Headers.Referrer?.AbsoluteUri;
            CallCount++;
            if (TimeOut) throw new TaskCanceledException();
            var response = new HttpResponseMessage(Status) { Content = new StringContent(Body) };
            if (Challenge) response.Headers.Add("cf-mitigated", "challenge");
            return Task.FromResult(response);
        }
    }
}
