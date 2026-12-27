using System.Net;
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
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("false", "true")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("GET", "POST")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("Referer", "Authorization")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("@source", "constant")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("@source", "@source@source")));
        Throws<InvalidDataException>(() => new RuleClient(Rule.Replace("$.name", "$..*")));

        var transport = new InMemoryTransport();
        using var http = new HttpClient(transport);
        var client = new RuleClient(Rule, http);
        Check(client.Name == "离线测试");
        transport.Body = """
            {"data":{"list":[{"id":42,"name":" 示例 "},{"id":42,"name":"重复"},{"name":"缺少标识"},{"id":"X&Y","name":"结果"}]}}
            """;
        var matches = client.SearchAsync("甲 +&").GetAwaiter().GetResult();
        Check(matches is [{ Title: "示例", Key: "42" }, { Title: "结果", Key: "X&Y" }]);
        Check(transport.LastUrl == "https://api.example.test/search?wd=%22%E7%94%B2%20%2B%26%22&limit=5");
        Check(transport.LastReferer == "https://example.test/");

        transport.Body = """
            {"list":[{"titles":"首选$$$隐藏","urls":"一$https://media.example.test/a.m3u8?arg=$x#无效#二$https://media.example.test/b.mp4$$$三$https://127.0.0.1/x#四$file:///a.mp4#五$http://example.test/videos$$$$https://media.example.test/c.mkv"}]}
            """;
        var lines = client.EpisodesAsync(matches[1].Key).GetAwaiter().GetResult();
        Check(transport.LastUrl == "https://api.example.test/detail?view=full&ids=X%26Y");
        Check(lines is [{ Title: "首选", Episodes.Count: 2 }, { Title: "线路 3", Episodes.Count: 1 }]);
        Check(lines[0].Episodes[0] == new SourceEpisode("一", "https://media.example.test/a.m3u8?arg=$x"));
        Check(lines[1].Episodes[0].Title == "第 1 集");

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
        public HttpStatusCode Status { get; set; } = HttpStatusCode.OK;
        public string? LastUrl { get; private set; }
        public string? LastReferer { get; private set; }
        public int CallCount { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Check(request.Method == HttpMethod.Get);
            LastUrl = request.RequestUri?.AbsoluteUri;
            LastReferer = request.Headers.Referrer?.AbsoluteUri;
            CallCount++;
            if (TimeOut) throw new TaskCanceledException();
            return Task.FromResult(new HttpResponseMessage(Status) { Content = new StringContent(Body) });
        }
    }
}
