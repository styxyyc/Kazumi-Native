using System.Net;
using System.Text;
using Kazumi.Core;

internal static class WebDavTests
{
    private static void Check(bool result, [System.Runtime.CompilerServices.CallerLineNumber] int line = 0)
    {
        if (!result) throw new Exception($"WebDAV test failed on line {line}.");
    }

    private static async Task Reject(Func<Task> operation, string reason = "")
    {
        try { await operation(); }
        catch (InvalidDataException e)
        {
            Check(e.Message.Contains(reason) && !e.Message.Contains("test-secret") && !e.Message.Contains("Basic "));
            return;
        }
        throw new Exception("Expected WebDAV rejection: " + reason);
    }

    private sealed class Stub : HttpMessageHandler
    {
        public int Calls { get; private set; }
        public Func<HttpRequestMessage, HttpResponseMessage> Reply = _ => throw new Exception("Unexpected request.");

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            Calls++;
            var response = Reply(request);
            response.RequestMessage ??= request;
            return Task.FromResult(response);
        }
    }

    private static HttpResponseMessage Response(int code, string? tag = null)
    {
        var response = new HttpResponseMessage((HttpStatusCode)code) { Content = new StringContent("{}") };
        if (tag != null) response.Headers.TryAddWithoutValidation("ETag", tag);
        return response;
    }

    public static async Task Run()
    {
        const string directory = "https://nas.local:5006/动漫 资料";
        var login = new WebDavLogin(directory, "  青 ", "test-secret:口令 ");
        string? current = login.ToCredential();
        Check(WebDavLogin.FromCredential(current).ToCredential() == current);
        Check(login.Endpoint == new Uri(directory + "/Kazumi-Library-v1.json"));
        Check(new WebDavLogin("https://[fd00::1]:8888/", "a", "b").Endpoint.Port == 8888);
        Check(!login.ToString()!.Contains("test-secret"));

        foreach (string url in new[]
        {
            "http://nas/dav", "/relative", "https://example.com:0", "https://a:b@nas/dav", "https://@nas/dav",
            "https://nas/dir/file.JSON/", "https://nas/dav#x", "https://nas/?query", "https://nas/dir?",
            "https://nas/a\\b", "https://nas/a/../b", "https://nas/a/.%2e/b", "https://nas/%2F",
            "https://nas/%5Ctest", "https://nas/a%0Db", "https://nas/\nfolder"
        })
            await Reject(() => Task.FromResult(new WebDavLogin(url, "a", "b")), "HTTPS");
        await Reject(() => Task.FromResult(WebDavLogin.FromCredential("not-a-login")));
        foreach (var pair in new[] { (" ", "b"), ("a", ""), ("name:password", "c"), ("d", "e\nf"),
            (new string('日', 180), "a"), ("a", new string('a', 4097)) })
            await Reject(() => Task.FromResult(new WebDavLogin(directory, pair.Item1, pair.Item2)), "用户名");

        var stub = new Stub();
        using var http = new HttpClient(stub);
        var client = new WebDavClient(login, http, () => current);
        void Verify(HttpRequestMessage request, HttpMethod method)
        {
            Check(request.Method == method && request.RequestUri == login.Endpoint);
            Check(request.Headers.CacheControl?.NoStore == true && !request.Headers.Contains("Cookie"));
            Check(request.Headers.Accept.Single().MediaType == "application/json");
            Check(request.Headers.Authorization?.Scheme == "Basic");
            Check(Encoding.UTF8.GetString(Convert.FromBase64String(request.Headers.Authorization!.Parameter!)) ==
                "青:test-secret:口令 ");
        }

        stub.Reply = req =>
        {
            Verify(req, HttpMethod.Get);
            Check(req.Content == null);
            return Response(200, "\"v1\"");
        };
        var snapshot = await client.ReadAsync();
        Check(snapshot.CanWrite && snapshot.Exists && snapshot.Data!.SequenceEqual("{}"u8.ToArray()));
        var library = new Library { Groups = ["private-list", "favorites"] };
        library.RememberSearch("private-query");
        var local = library.Create("private-video");
        local.Favorite = true;
        local.Groups.Add("private-list");
        library.Store(local);
        var show = new Entry(new Show(123, "公开作品")) { Favorite = true, Groups = ["favorites"] };
        show.Bind([new Episode(1, "1", "https://example.invalid/private-stream")], "private-source");
        show.Record(show.Items[0], 12345, 100000, false);
        library.Store(show);
        byte[] data = LibraryExchange.Export(library, catalogOnly: true);
        Check(!Encoding.UTF8.GetString(data).Contains("private-"));
        await Reject(() => Task.FromResult(LibraryExchange.Import(LibraryExchange.Export(library), true)), "个人");
        stub.Reply = req =>
        {
            Verify(req, HttpMethod.Put);
            Check(req.Headers.IfMatch.Single().Tag == "\"v1\"" && req.Headers.IfNoneMatch.Count == 0);
            Check(req.Content?.Headers.ContentType?.ToString() == "application/json; charset=utf-8");
            Check(req.Content!.ReadAsByteArrayAsync().Result.SequenceEqual(data));
            return Response(204);
        };
        await client.WriteAsync(data, snapshot);

        stub.Reply = _ => new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(data) };
        var imported = LibraryExchange.Import((await client.ReadAsync()).Data!, catalogOnly: true);
        var sync = imported.Entries.Single();
        Check(sync.LibraryId == 123 && sync.Favorite && sync.Items.Single().Position == 12345);
        Check(!sync.HasSources && imported.Groups.SequenceEqual(["favorites"]));

        stub.Reply = _ => Response(404, "\"ignored\"");
        var absent = await client.ReadAsync();
        Check(absent.CanWrite && !absent.Exists && absent.Data == null);
        stub.Reply = req =>
        {
            Verify(req, HttpMethod.Put);
            Check(req.Headers.IfMatch.Count == 0 && req.Headers.IfNoneMatch.Single().Tag == "*");
            return Response(201);
        };
        await client.WriteAsync(data, absent);

        int before = stub.Calls;
        await Reject(() => new WebDavClient(login, http).WriteAsync(data, snapshot));
        await Reject(() => client.WriteAsync([], absent));
        foreach (var replacement in new[] { null, current.Replace("nas.local", "other.invalid"),
            current.Replace("test-secret", "new-password"), current.Replace("青", "白") })
        {
            current = replacement;
            await Reject(() => client.WriteAsync(data, snapshot), "连接");
        }
        current = login.ToCredential();
        using var cancel = new CancellationTokenSource();
        cancel.Cancel();
        try { await client.ReadAsync(cancel.Token); Check(false); } catch (OperationCanceledException) { }
        try { await client.WriteAsync(data, absent, cancel.Token); Check(false); } catch (OperationCanceledException) { }
        Check(before == stub.Calls);

        foreach (var tag in new[] { null, "*", "v1", "W/\"a\"", "\"a b\"", "\"a\"\"b\"", "\"标签\"",
            "\"a\", \"b\"", "\"" + new string('x', 1023) + "\"" })
        {
            stub.Reply = _ => Response(200, tag);
            var readOnly = await client.ReadAsync();
            Check(!readOnly.CanWrite && readOnly.Exists);
            before = stub.Calls;
            await Reject(() => client.WriteAsync(data, readOnly));
            Check(before == stub.Calls);
        }
        stub.Reply = _ =>
        {
            var twoTags = Response(200, "\"a\"");
            twoTags.Headers.TryAddWithoutValidation("ETag", "\"b\"");
            return twoTags;
        };
        Check(!(await client.ReadAsync()).CanWrite);

        foreach (var (code, message) in new[] { (307, "跳转"), (401, "验证失败"), (403, "权限"),
            (409, "文件夹"), (412, "重新对照"), (423, "锁定"), (507, "空间"), (202, "202") })
        {
            stub.Reply = _ => Response(code);
            await Reject(() => client.ReadAsync(), message);
            await Reject(() => client.WriteAsync(data, snapshot), message);
        }
        stub.Reply = _ => new HttpResponseMessage(HttpStatusCode.OK)
        { RequestMessage = new HttpRequestMessage(HttpMethod.Get, "https://other.invalid/") };
        await Reject(() => client.ReadAsync(), "地址");

        stub.Reply = _ => new(HttpStatusCode.OK);
        await Reject(() => client.ReadAsync(), "空");
        stub.Reply = _ =>
        {
            var truncated = Response(200);
            truncated.Content.Headers.ContentLength = 12;
            return truncated;
        };
        await Reject(() => client.ReadAsync(), "不完整");
        var tooLarge = new byte[WebDavClient.Limit + 1];
        await Reject(() => client.WriteAsync(tooLarge, snapshot), "32");
        foreach (var length in new long?[] { tooLarge.Length, null, 1 })
        {
            stub.Reply = _ =>
            {
                var body = new ByteArrayContent(tooLarge);
                body.Headers.ContentLength = length;
                return new(HttpStatusCode.OK) { Content = body };
            };
            await Reject(() => client.ReadAsync(), "32");
        }
        Console.WriteLine("WebDAV: credential guards, preview, create, conditional PUT, ETag, size and cancellation passed.");
    }
}
