using System.Net;
using System.Text.Json;
using Kazumi.Core;

namespace Kazumi.Tests;

public static class AccountTests
{
    private const string Secret = "fixture.bangumi-id";
    private const string Profile = """{"id":31,"username":"test id","nickname":"测试用户"}""";
    private const string Rating = """{"subject_type":2,"subject_id":17,"type":3,"rate":9,"private":true}""";

    private static void Check(bool condition, string reason)
    {
        if (!condition) throw new InvalidOperationException("Account: " + reason);
    }

    private static async Task Expect<T>(Func<Task> work) where T : Exception
    {
        try { await work(); } catch (T) { return; }
        throw new InvalidOperationException(typeof(T).Name + " expected");
    }

    public static async Task Run()
    {
        await Connection();
        await Collections();
        await Editing();
        Import();
        Console.WriteLine("Bangumi: isolated credentials, collection preview, conflicts and guarded writes passed.");
    }

    private sealed class Fake : HttpMessageHandler
    {
        public string? Saved;
        public string Who = Profile;
        public string? Current = Rating;
        public int MeCalls, Writes, Reads;
        public HttpStatusCode WriteStatus = HttpStatusCode.NoContent;
        public bool Timeout;
        public string Body = "";
        public HttpMethod? Method;
        public readonly Queue<string> Pages = [];
        public readonly List<string> Queries = [];

        public BangumiAccess Credentials(HttpClient http) =>
            new(() => Saved, value => Saved = value, () => Saved = null) { Transport = http };

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            var uri = request.RequestUri!;
            Check(uri.Scheme == "https" && uri.Host == "api.bgm.tv" && !uri.AbsoluteUri.Contains(Secret) &&
                request.Headers.Authorization?.ToString() == "Bearer " + Secret && !request.Headers.Contains("Cookie") &&
                request.Headers.CacheControl is { NoCache: true, NoStore: true }, "header-only secret for private API");
            if (request.Method == HttpMethod.Get)
            {
                Reads++;
                if (uri.AbsolutePath == "/v0/me")
                {
                    MeCalls++;
                    return Who.Length > 0 ? Json(Who) : new(HttpStatusCode.Unauthorized);
                }
                if (uri.AbsolutePath == "/v0/users/test%20id/collections")
                {
                    Queries.Add(uri.Query);
                    return Json(Pages.Dequeue());
                }
                Check(uri.AbsolutePath == "/v0/users/test%20id/collections/17", "read collection owner and ID");
                return Current == null ? new(HttpStatusCode.NotFound) : Json(Current);
            }
            Writes++;
            Check(uri.AbsolutePath == "/v0/users/-/collections/17" && uri.Query.Length == 0, "write endpoint");
            Body = await request.Content!.ReadAsStringAsync(ct);
            Method = request.Method;
            if (Timeout) throw new TaskCanceledException();
            return new(WriteStatus);
        }

        private static HttpResponseMessage Json(string value) => new(HttpStatusCode.OK) { Content = new StringContent(value) };
    }

    private static async Task Connection()
    {
        var fake = new Fake();
        using var http = new HttpClient(fake);
        var access = fake.Credentials(http);
        await Expect<InvalidDataException>(() => access.ConnectAsync("invalid\nheader"));
        await Expect<OperationCanceledException>(() => access.ConnectAsync(Secret, new CancellationToken(true)));
        Check(fake.MeCalls == 0 && !access.Connected, "no requests when cancelled or invalid");
        fake.Who = "";
        await Expect<HttpRequestException>(() => access.ConnectAsync(Secret));
        Check(!access.Connected, "401 never saved");
        fake.Who = Profile.Replace("test id", "..");
        await Expect<JsonException>(() => access.ConnectAsync(Secret));
        fake.Who = Profile;
        var owner = await access.ConnectAsync(Secret);
        Check(owner.Id == 31 && owner.Nickname == "测试用户" && access.Connected && fake.Saved == "31\n" + Secret,
            "verify ID before saving");
        var account = access.Open();
        fake.Who = Profile.Replace("31", "32");
        await Expect<BangumiConflict>(() => account.CollectionsAsync());
        access.Disconnect();
        Check(!access.Connected, "disconnect");
        int before = fake.Reads;
        await Expect<BangumiConflict>(() => account.ProfileAsync());
        Check(fake.Reads == before, "revoked sessions stay disconnected");
    }

    private static async Task Collections()
    {
        var fake = new Fake { Saved = "31\n" + Secret };
        using var http = new HttpClient(fake);
        var account = fake.Credentials(http).Open();
        fake.Pages.Enqueue("""
            {"total":5,"data":[{"subject_type":2,"subject_id":1,"type":3,"private":true,
              "subject":{"id":1,"type":2,"name":"A","score":8.1,"rank":24,"short_summary":"片段"}},
              {"subject_type":2,"subject_id":9,"type":1,"subject":{"id":8,"type":2,"name":"x"}}]}
            """);
        fake.Pages.Enqueue("""
            {"total":5,"data":[{"subject_type":2,"subject_id":1,"type":3,"subject":{"id":1,"type":2,"name":"A"}},
              {"subject_type":2,"subject_id":2,"type":2,"subject":{"id":2,"type":2,"name":"B"}},
              {"subject_type":1,"subject_id":3,"type":2,"subject":{"id":3,"type":1,"name":"C"}}]}
            """);
        var data = await account.CollectionsAsync();
        Check(data.Items.Count == 2 && data.Skipped == 2 &&
            data.Items[0].Show is { Rank: 24, Rating: 8.1, Summary: "片段" } &&
            data.Items[1].Status == WatchStatus.Finished, "deduplicate and filter animation, map SlimSubject");
        Check(fake.Queries.SequenceEqual(["?subject_type=2&limit=50&offset=0", "?subject_type=2&limit=50&offset=2"]),
            "page by received count");
        fake.Pages.Enqueue("""{"total":3,"data":[]}""");
        await Expect<BangumiConflict>(() => account.CollectionsAsync());
        fake.Pages.Enqueue("""{"total":50001,"data":[]}""");
        await Expect<InvalidDataException>(() => account.CollectionsAsync());
        Check(fake.Writes == 0, "collection import only reads");
    }

    private static async Task Editing()
    {
        var fake = new Fake { Saved = "31\n" + Secret };
        using var http = new HttpClient(fake);
        var account = fake.Credentials(http).Open();
        var (_, previous) = await account.RatingAsync(17);
        Check(previous == new BangumiRating(WatchStatus.Watching, 9), "existing status, rating and privacy");
        var clear = previous! with { Score = 0 };
        await Expect<InvalidDataException>(() => account.UpdateAsync(17, previous, previous!));
        await Expect<InvalidDataException>(() => account.UpdateAsync(17, previous, new(WatchStatus.Wish, 11)));
        fake.Current = Rating.Replace("\"rate\":9", "\"rate\":8");
        await Expect<BangumiConflict>(() => account.UpdateAsync(17, previous, clear));
        fake.Current = Rating.Replace("\"subject_id\":17", "\"subject_id\":18");
        await Expect<JsonException>(() => account.UpdateAsync(17, previous, clear));
        fake.Current = Rating;
        fake.Who = Profile.Replace("31", "32");
        await Expect<BangumiConflict>(() => account.UpdateAsync(17, previous, clear));
        fake.Who = Profile;
        Check(fake.Writes == 0, "reject stale user and rating before write");
        int verified = fake.MeCalls;
        await account.UpdateAsync(17, previous, clear);
        Check(fake.Writes == 1 && fake.MeCalls == verified + 1 &&
            fake.Method == HttpMethod.Patch && fake.Body == """{"rate":0}""", "PATCH just score, zero clears");
        await account.UpdateAsync(17, previous, previous! with { Private = false });
        Check(fake.Body == """{"private":false}""", "only visibility changes");
        fake.Current = null;
        await account.UpdateAsync(17, null, new(WatchStatus.Wish));
        using var payload = JsonDocument.Parse(fake.Body);
        Check(fake.Method == HttpMethod.Post && payload.RootElement.EnumerateObject().Count() == 2 &&
            payload.RootElement.GetProperty("private").GetBoolean() && payload.RootElement.GetProperty("type").GetInt32() == 1,
            "new collection is private, no rating or episode progress");
        int sent = fake.Writes;
        fake.WriteStatus = HttpStatusCode.Forbidden;
        await Expect<HttpRequestException>(() => account.UpdateAsync(17, null, new(WatchStatus.Paused)));
        fake.WriteStatus = HttpStatusCode.OK;
        await Expect<BangumiWriteUncertain>(() => account.UpdateAsync(17, null, new(WatchStatus.Paused)));
        fake.Timeout = true;
        await Expect<BangumiWriteUncertain>(() => account.UpdateAsync(17, null, new(WatchStatus.Paused)));
        Check(fake.Writes == sent + 3, "no retry after failed or indeterminate write");
    }

    private static void Import()
    {
        var episode = new Episode(2, "本机", "demo.mp4", "demo.srt") { Position = 10000 };
        var local = new Entry(new(1, "保留")) { Status = WatchStatus.Wish, Favorite = true, Groups = ["片单"], Items = [episode] };
        var privateEntry = new Entry(new(2, "匹配作品")) { Personal = new(-1, "本地作品"), Status = WatchStatus.Watching };
        var other = new Entry(new(3, "C")) { Status = WatchStatus.Paused };
        var library = new Library { Entries = [other, local, privateEntry] };
        var transient = new Entry(new(2, "打开中的详情"));
        CollectedShow[] rows = [new(new(1, "A"), WatchStatus.Finished), new(new(2, "B"), WatchStatus.Wish),
            new(new(3, "C"), WatchStatus.Paused)];
        var preview = new CollectionImport(library, rows);
        Check(preview.Additions.Single().Id == 2 && preview.Conflicts.Single().Id == 1 && preview.Unchanged == 1,
            "preview counts and separate private entries");
        var original = JsonSerializer.Serialize(library);
        try { preview.Apply(library, new HashSet<int>{1, 2}, _ => throw new IOException(), transient); throw new Exception(); }
        catch (IOException) { }
        Check(JsonSerializer.Serialize(library) == original && transient.Status == WatchStatus.None, "atomic rollback");
        local.Status = WatchStatus.Watching;
        try { preview.Apply(library, new HashSet<int>{1, 2}, _ => throw new Exception()); throw new Exception(); }
        catch (BangumiConflict) { }
        Check(library.Entries.Count == 3, "reject changed local before writing");
        local.Status = WatchStatus.Wish;
        preview.Apply(library, preview.Additions.Select(x => x.Id).ToHashSet(), _ => { }, transient);
        Check(library.Entries.Contains(transient) && transient.Status == WatchStatus.Wish &&
            local.Status == WatchStatus.Wish && privateEntry.Status == WatchStatus.Watching, "default keep local and use live detail");
        new CollectionImport(library, rows).Apply(library, new HashSet<int>{1}, _ => { });
        Check(local.Status == WatchStatus.Finished && local.Favorite && local.Groups.Single() == "片单" &&
            local.Items.Single() == episode && episode.Position == 10000 && episode.Subtitle == "demo.srt" &&
            local.Show.Title == "保留", "only selected status changes");
        try { CollectionImport.SyncLocal(library, local, WatchStatus.Wish, WatchStatus.Paused, _ => { }); throw new Exception(); }
        catch (BangumiConflict) { }
        CollectionImport.SyncLocal(library, local, WatchStatus.Finished, WatchStatus.Watching, _ => { });
        Check(local.Status == WatchStatus.Watching && !JsonSerializer.Serialize(library).Contains(Secret), "optional local update");
    }
}
