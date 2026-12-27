using System.Net;
using System.Net.Http.Headers;
using Kazumi.Core;

namespace Kazumi.Tests;

internal static class SystemDownloadTests
{
    private sealed class Server(long size, bool ranges, bool redirect) : HttpMessageHandler
    {
        public int Calls;
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            if (request.Headers.Authorization != null || request.Headers.Contains("Cookie") ||
                request.RequestUri?.AbsoluteUri != "https://media.example.org/show.mp4") throw new Exception("Unexpected request");
            Calls++;
            var response = new HttpResponseMessage(HttpStatusCode.OK);
            if (request.Method == HttpMethod.Head)
            {
                response.Content = new ByteArrayContent([]);
                response.Content.Headers.ContentLength = size;
                if (redirect) response.StatusCode = HttpStatusCode.Redirect;
            }
            else if (request.Method == HttpMethod.Get && request.Headers.Range?.ToString() == "bytes=0-0")
            {
                response.Content = new ByteArrayContent([1]);
                if (ranges)
                {
                    response.StatusCode = HttpStatusCode.PartialContent;
                    response.Content.Headers.ContentRange = new ContentRangeHeaderValue(0, 0, size);
                }
            }
            else throw new Exception("Expected HEAD and one byte for preflight");
            return Task.FromResult(response);
        }
    }

    public static async Task Run()
    {
        var source = new PlaySource("https://media.example.org/show.mp4", "直链");
        foreach (var path in new[] { "http://media.example.org/show.mp4", "https://media.example.org/show.m3u8",
            "https://media.example.org/show.mp4?key=hidden", "https://127.0.0.1/show.mp4", "https://media.example.org/show.mp4#data",
            "https://u:p@media.example.org/show.mp4", "https://media.example.org:8443/show.mp4", @"D:\show.mp4" })
            if (SystemDownload.Eligible(new(path, "")) != null) throw new Exception("Not a public simple MP4");
        if (SystemDownload.Eligible(source with { Rule = new("rule", "media.example.org", "1", "1", 1, "", false) }) != null)
            throw new Exception("Unapproved source");
        foreach (var (bytes, range, redirect) in new[] { (401L, true, false), (OfflineTransfer.MaxEpisode, true, false),
            (OfflineTransfer.MaxEpisode + 1, true, false), (0L, true, false), (32L, false, false), (32L, true, true) })
        {
            var server = new Server(bytes, range, redirect);
            using var http = new HttpClient(server);
            bool good = bytes is > 0 and <= OfflineTransfer.MaxEpisode && range && !redirect;
            try
            {
                long result = await SystemDownload.MeasureAsync(http, source, default);
                if (!good || result != bytes || server.Calls != 2) throw new Exception("System download preflight");
            }
            catch (InvalidDataException) when (!good) { }
        }
        var directory = Directory.CreateTempSubdirectory("KazumiSystemQueue-");
        try
        {
            string root = directory.FullName;
            var db = new LibraryStore(root);
            var videos = new OfflineFiles(root);
            var entry = new Entry(new Show(47, "合成样本"));
            entry.Bind([new(1, "EP01", source.Address)], "直链");
            var job = OfflineJob.For(entry, 1, source);
            job.UseWindows = true;
            var state = new Library { Entries = [entry], Downloads = [job] };
            string path = videos.SystemTarget(job, 4);
            job.Transfer = new(Guid.NewGuid(), 4, SystemTransfer.Fingerprint(new Uri(source.Address)));
            db.Save(state);
            var restored = db.Load();
            var current = restored.Downloads.Single();
            if (restored.Schema != 4 || !current.UseWindows || current.Transfer != job.Transfer || videos.SystemTarget(current) != path)
                throw new Exception("System job not persisted");
            File.WriteAllBytes(path, [1, 2, 3]);
            try { videos.CompletedSystemFile(current); throw new Exception("Incomplete receipt"); }
            catch (InvalidDataException) { }
            File.WriteAllBytes(path, [1, 2, 3, 4]);
            string ready = videos.CompletedSystemFile(current);
            try { current.Attach(restored, ready, _ => throw new IOException()); }
            catch (IOException) { }
            if (current.State != OfflineState.Queued || current.Transfer == null) throw new Exception("Lost receipt");
            current.Attach(restored, ready, db.Save);
            if (current.State != OfflineState.Ready || current.Transfer != null || db.Load().Schema != 3 || db.Load().Entries.Single().Current!.Source != ready)
                throw new Exception("System transfer not committed");
            videos.Remove(restored, current, db.Save, (_, _) => false);
            if (File.Exists(path) || db.Load().Downloads.Count != 0) throw new Exception("System download still attached");
        }
        finally { directory.Delete(recursive: true); }
        Console.WriteLine("System transfer eligibility, size cap, range preflight, persistence and offline handoff passed.");
    }
}
