using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;
using System.IO;
using System.Net;
using System.Net.Http;

internal static class HlsSmoke
{
    private sealed class SegmentServer(byte[] part) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            HttpContent body = request.RequestUri!.AbsolutePath switch
            {
                "/index.m3u8" => new StringContent("#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:40,\ndusk.ts\n#EXT-X-ENDLIST\n"),
                "/dusk.ts" => new ByteArrayContent(part),
                _ => throw new InvalidOperationException("Unexpected HLS HTTP request.")
            };
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = body, RequestMessage = request });
        }
    }

    internal static async Task Run(string root, string sample)
    {
        var segment = Path.Combine(root, "smoke-" + Guid.NewGuid().ToString("N") + ".ts");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        var ct = timeout.Token;
        var library = new Library();
        var entry = library.Create("暮色湖畔 · 点播");
        entry.Bind([new Episode(1, "", "https://media.example.org/index.m3u8")], "视频");
        library.Store(entry);
        var source = entry.Current!.Primary!;
        var job = OfflineJob.For(entry, 1, source);
        var files = new OfflineFiles(root);
        library.Downloads.Add(job);
        try
        {
            // Remux our bundled, silent sample without contacting a server or requiring an external encoder.
            using (var lib = new LibVLC("--quiet", "--no-video-title-show"))
            using (var input = new Media(lib, new Uri(sample)))
            using (var mux = new MediaPlayer(lib))
            {
                if (segment.Contains('\'')) throw new InvalidOperationException("Quote in fixture output path.");
                input.AddOption($":sout=#standard{{access=file,mux=ts,dst='{segment.Replace('\\', '/')}'}}");
                if (!mux.Play(input)) throw new Exception("TS remux");
                while (mux.State is not (VLCState.Error or VLCState.Ended)) await Task.Delay(35, ct);
                if (mux.State == VLCState.Error) throw new Exception("TS remux did not finish");
                mux.Stop();
            }
            using var http = new HttpClient(new SegmentServer(await File.ReadAllBytesAsync(segment, ct)));
            var transfer = new OfflineTransfer(files, http);
            string path = await transfer.FetchAsync(job, source, 0, null, ct);
            if ((await File.ReadAllTextAsync(path, ct)).Contains("https:") || await StreamProbe.Measure(path, ct) == null)
                throw new Exception("Offline HLS first-frame check");
            Console.WriteLine("Offline HLS: bundled MP4 remuxed to MPEG-TS, saved locally and decoded from M3U8.");
        }
        finally
        {
            files.Remove(library, job, _ => { }, (_, _) => false);
            File.Delete(segment);
        }
    }
}
