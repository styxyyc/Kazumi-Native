using System.Net;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Kazumi.Core;

namespace Kazumi.Tests;

internal static class OfflineTests
{
    private const string Site = "https://media.example.org/";
    private const string Video = Site + "a.mp4?token=private";
    private const string Manifest = Site + "b.m3u8?token=private";
    private const string List = "#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:5,\none.ts?sig=xyz\n#EXTINF:5,\ntwo.ts\n#EXT-X-ENDLIST\n";
    private static void Check(bool value)
    {
        if (!value) throw new Exception("Offline test assertion failed");
    }

    private sealed class Handler(Func<HttpRequestMessage, HttpResponseMessage> callback) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Check(request.RequestUri!.GetLeftPart(UriPartial.Authority) + "/" == Site && request.Method == HttpMethod.Get);
            Check(request.Headers.Authorization == null && !request.Headers.Contains("Cookie"));
            return Task.FromResult(callback(request));
        }
    }

    private sealed class Progress(Action<OfflineProgress> report) : IProgress<OfflineProgress>
    {
        public void Report(OfflineProgress p) => report(p);
    }

    private static HttpResponseMessage Reply(byte[] bytes, string? tag = null)
    {
        var response = new HttpResponseMessage(HttpStatusCode.OK) { Content = new ByteArrayContent(bytes) };
        if (tag != null) response.Headers.ETag = new EntityTagHeaderValue(tag);
        return response;
    }

    private static async Task Reject<T>(Func<Task> act) where T : Exception
    {
        try { await act(); }
        catch (T) { return; }
        throw new Exception($"Expected {typeof(T).Name}");
    }

    private static void Reject<T>(Action act) where T : Exception
    {
        try { act(); }
        catch (T) { return; }
        throw new Exception($"Expected {typeof(T).Name}");
    }

    public static async Task Run()
    {
        Check(OfflineJob.IsDirect(Video, out _) && OfflineJob.IsDirect(Manifest, out _));
        foreach (var u in new[] { "http://media.example.org/a.mp4", "https://127.0.0.1/a.mp4",
            "https://a:b@media.example.org/a.mp4", Site + "watch?file=.mp4", "https://a.invalid/a.mp4" })
            Check(!OfflineJob.IsDirect(u, out _));
        var library = new Library();
        var rule = library.Rules.Install(RuleDraft.Read(RuleBookSamples.Template.Replace("video.example.invalid", "media.example.org")));
        var binding = new RuleBinding(rule.Name, "media.example.org", "id", "线路", 1, "第1集", false);
        var ep = new Episode { Sources = [new(Video, rule.Name, binding)] };
        Check(OfflineJob.Candidates(library, ep).Count == 0);
        library.Rules.SetEnabled(rule, true);
        Check(OfflineJob.Candidates(library, ep).Count == 1);
        ep.Sources[0] = new(Video, rule.Name, binding with { WebPage = true });
        Check(OfflineJob.Candidates(library, ep).Count == 0);
        Parse();
        var temp = Directory.CreateTempSubdirectory("KazumiOffline-");
        try
        {
            var root = temp.FullName;
            var files = new OfflineFiles(root);
            var entry = library.Create("离线测试");
            entry.Bind([new(1, "MP4", Video), new(2, "HLS", Manifest)], "直链");
            library.Store(entry);
            var jobs = entry.Items.Select(e => OfflineJob.For(entry, e.Number, e.Primary!)).ToList();
            Reject<IOException>(() => OfflineJob.Enqueue(library, jobs, _ => throw new IOException()));
            Check(library.Downloads.Count == 0);
            var store = new LibraryStore(root);
            OfflineJob.Enqueue(library, jobs, store.Save);
            Reject<InvalidDataException>(() => OfflineJob.Enqueue(library, jobs, store.Save));
            jobs[0].State = OfflineState.Paused;
            store.Save(library);
            library = store.Load();
            OfflineJob.Recover(library);
            Check(library.Downloads[0].State == OfflineState.Paused && library.Downloads[1].State == OfflineState.Queued);
            library.Downloads[0].State = OfflineState.Queued;
            Check(library.Downloads.Count == 2 && !JsonSerializer.Serialize(library.Downloads).Contains("private"));
            library.Downloads.AddRange([new(), library.Downloads[0]]);
            OfflineJob.Recover(library);
            Check(library.Downloads.Count == 2);
            var first = library.Downloads[0];
            entry = first.Owner(library)!;
            var episode = entry.Find(1)!;
            var original = episode.Primary!;
            episode.Sources[0] = original with { Address = Site + "replacement.mp4" };
            Check(first.Resolve(library) == null);
            episode.Sources[0] = original;
            string path = await Mp4(files, first, original);
            var second = library.Downloads[1];
            var hls = entry.Find(2)!;
            string playlist = await Hls(files, second, hls.Primary!);
            var switched = new PlaySource(Site + "manual.mp4", "新选来源");
            hls.Add(switched, true);
            second.Attach(library, playlist, store.Save);
            Check(hls.Primary == switched && hls.Sources.Any(s => s.Address == playlist));
            files.CheckDownloadTarget(library, first);
            episode.Finished = true;
            episode.Position = 125;
            Reject<IOException>(() => first.Attach(library, path, _ => throw new IOException()));
            Check(first.State == OfflineState.Queued && episode.Primary == original);
            first.Attach(library, path, store.Save);
            Check(episode.Source == path && episode.Sources[1] == original && episode.Finished && episode.Position == 125);
            Check(files.Inventory(library, first) is { Watched: true, Bytes: >= 120000 });
            var folder = Path.GetDirectoryName(path)!;
            var other = Path.Combine(folder, "foreign.txt");
            File.WriteAllText(other, "keep");
            void Remove() => files.Remove(library, first, store.Save, (_, _) => false);
            Reject<InvalidDataException>(Remove);
            Check(File.Exists(other) && File.Exists(path));
            File.Delete(other);
            string stamp = Path.Combine(folder, "owner.txt");
            var text = File.ReadAllText(stamp);
            File.WriteAllText(stamp, "mismatch");
            Reject<InvalidDataException>(Remove);
            File.WriteAllText(stamp, text);
            Reject<InvalidDataException>(() => files.Remove(library, first, store.Save, (_, _) => true));
            episode.Subtitle = path;
            Reject<InvalidDataException>(() => files.CheckDownloadTarget(library, first));
            Reject<InvalidDataException>(Remove);
            episode.Subtitle = null;
            var external = Path.Combine(root, "original.mp4");
            File.WriteAllText(external, "untouched");
            episode.Add(new PlaySource(external, "本地文件"), false);
            Reject<IOException>(() => files.Remove(library, first, _ => throw new IOException(), (_, _) => false));
            Check(File.Exists(path) && episode.Source == path && library.Downloads.Contains(first));
            Remove();
            Check(!Directory.Exists(folder) && episode.Primary == original && episode.Position == 125 &&
                episode.Finished && File.ReadAllText(external) == "untouched" && library.Downloads.Count == 1);
            files.Remove(library, library.Downloads[0], store.Save, (_, _) => false);
            Check(store.Load().Downloads.Count == 0);
        }
        finally { temp.Delete(true); }
        Console.WriteLine("Offline queue, resume, playlists and safe removal passed.");
    }

    private static async Task<string> Mp4(OfflineFiles files, OfflineJob job, PlaySource source)
    {
        var bytes = new byte[120000];
        new Random(42).NextBytes(bytes);
        "ftyp"u8.CopyTo(bytes.AsSpan(4));
        string folder = files.Folder(job, true);
        string partial = Path.Combine(folder, "video.part");
        string tag = Path.Combine(folder, "resume.txt");
        File.WriteAllText(tag, "W/\"weak\"");
        File.WriteAllText(partial, "old");
        using var cancel = new CancellationTokenSource();
        using var client = new HttpClient(new Handler(request =>
        {
            Check(request.Headers.Range == null);
            return Reply(bytes, "\"good\"");
        }));
        var download = new OfflineTransfer(files, client);
        await Reject<OperationCanceledException>(() => download.FetchAsync(job, source, 0, new Progress(_ => cancel.Cancel()), cancel.Token));
        long offset = new FileInfo(partial).Length;
        Check(offset > 0 && offset < bytes.Length);
        var currentTag = "\"bad\"";
        using var next = new HttpClient(new Handler(request =>
        {
            Check(request.Headers.Range!.Ranges.Single().From == offset && request.Headers.IfRange!.EntityTag!.Tag == "\"good\"");
            var msg = Reply(bytes[(int)offset..], currentTag);
            msg.StatusCode = HttpStatusCode.PartialContent;
            msg.Content.Headers.ContentRange = new ContentRangeHeaderValue(offset, bytes.Length - 1, bytes.Length);
            return msg;
        }));
        download = new(files, next);
        await Reject<InvalidDataException>(() => download.FetchAsync(job, source, 0, null, default));
        Check(!File.Exists(tag));
        currentTag = "\"good\"";
        File.WriteAllText(tag, currentTag);
        string path = await download.FetchAsync(job, source, 0, null, default);
        Check(!File.Exists(partial) && File.ReadAllBytes(path).SequenceEqual(bytes));
        using var oversized = new HttpClient(new Handler(_ =>
        {
            var msg = Reply([]);
            msg.Content.Headers.ContentLength = OfflineTransfer.MaxEpisode + 1;
            return msg;
        }));
        await Reject<InvalidDataException>(() => new OfflineTransfer(files, oversized).FetchAsync(job, source, 0, null, default));
        return path;
    }

    private static async Task<string> Hls(OfflineFiles files, OfflineJob job, PlaySource source)
    {
        var ts = new byte[376];
        ts[0] = ts[188] = 0x47;
        int first = 0, second = 0;
        using var client = new HttpClient(new Handler(request =>
        {
            switch (request.RequestUri!.AbsolutePath)
            {
                case "/b.m3u8": return Reply(Encoding.UTF8.GetBytes(List));
                case "/one.ts": first++; return Reply(ts);
                case "/two.ts" when ++second == 1:
                    var msg = Reply([]);
                    msg.Content.Headers.ContentLength = 64 * 1024 * 1024 + 1;
                    return msg;
                case "/two.ts": return Reply(ts);
                default: throw new Exception("Unexpected HLS request");
            }
        }));
        var download = new OfflineTransfer(files, client);
        await Reject<InvalidDataException>(() => download.FetchAsync(job, source, 0, null, default));
        var path = await download.FetchAsync(job, source, 0, null, default);
        Check(first == 1 && second == 2);
        var body = File.ReadAllText(path);
        Check(body.Contains("part00001.ts") && !body.Contains("https") && !body.Contains("sig="));
        File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(path)!, "part00001.ts"), new byte[ts.Length]);
        await download.FetchAsync(job, source, 0, null, default);
        Check(first == 2 && second == 2);
        using var oversized = new HttpClient(new Handler(_ => Reply(new byte[1024 * 1024 + 1])));
        await Reject<InvalidDataException>(() => new OfflineTransfer(files, oversized).FetchAsync(job, source, 0, null, default));
        var fragmented = List.Replace("VOD", "VOD\n#EXT-X-MAP:URI=\"start.mp4\"").Replace(".ts", ".mp4");
        using var fmp4 = new HttpClient(new Handler(request => request.RequestUri!.AbsolutePath switch
        {
            "/b.m3u8" => Reply(Encoding.UTF8.GetBytes(fragmented)),
            "/start.mp4" => Reply("0000ftyp0000"u8.ToArray()),
            "/one.mp4" or "/two.mp4" => Reply("0000moof0000"u8.ToArray()),
            _ => throw new Exception("Unexpected fMP4 request")
        }));
        path = await new OfflineTransfer(files, fmp4).FetchAsync(job, source, 0, null, default);
        var local = File.ReadAllText(path);
        Check(local.Contains("init.mp4") && local.Contains("part00001.m4s") && !local.Contains("sig="));
        Check(!File.Exists(Path.Combine(Path.GetDirectoryName(path)!, "part00001.ts")));
        return path;
    }

    private static void Parse()
    {
        Uri url = new(Manifest);
        foreach (var bad in new[] { List.Replace("#EXT-X-ENDLIST", ""), List.Replace("one.ts", "https://other.example.org/one.ts"),
            List.Replace("one.ts", "file:///one.ts"), List.Replace("one.ts", "#EXT-X-KEY:METHOD=AES-128\none.ts"),
            List.Replace("one.ts", "#EXT-X-BYTERANGE:500\none.ts"), List.Replace("VOD", "EVENT"),
            List.Replace("one.ts", "#EXT-X-SESSION-KEY:METHOD=SAMPLE-AES\none.ts"), List.Replace("two.ts", "two.m4s") })
            Reject<InvalidDataException>(() => OfflinePlaylist.Parse(url, bad));
        var fmp4 = OfflinePlaylist.Parse(url, List.Replace("VOD", "VOD\n#EXT-X-MAP:URI=\"init.mp4\"").Replace(".ts", ".m4s"));
        Check(fmp4.Parts.Count == 3 && fmp4.LocalText().Contains("init.mp4"));
        const string master = "#EXTM3U\n#EXT-X-STREAM-INF:RESOLUTION=1280x720\nhd.m3u8\n#EXT-X-STREAM-INF:RESOLUTION=1920x1080\nfull.m3u8\n";
        Check(OfflinePlaylist.Variant(url, master, 720)!.AbsolutePath == "/hd.m3u8");
        Reject<InvalidDataException>(() => OfflinePlaylist.Variant(url, master.Replace("RESOLUTION", "AUDIO=\"other\",RESOLUTION"), 720));
    }
}
