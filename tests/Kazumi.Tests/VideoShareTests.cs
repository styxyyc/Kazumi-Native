using System.Net;
using System.Net.Http.Headers;
using Kazumi.Core;

namespace Kazumi.Tests;

internal static class VideoShareTests
{
    private static void Check(bool ok, string name)
    {
        if (!ok) throw new Exception("Local casting · " + name);
    }

    public static async Task Run()
    {
        var dir = Directory.CreateTempSubdirectory("KazumiCast-");
        try
        {
            string file = Path.Combine(dir.FullName, "夏夜 01.MP4");
            byte[] original = new byte[65789];
            new Random(713).NextBytes(original);
            File.WriteAllBytes(file, original);
            Check(LocalVideoShare.Supported(file) && !LocalVideoShare.Supported("relative.mp4") &&
                !LocalVideoShare.Supported("//example/video.mp4") && !LocalVideoShare.Supported(@"\\example\test\a.mp4") &&
                !LocalVideoShare.Supported(Path.ChangeExtension(file, "m3u8")), "local file guard");
            using var http = new HttpClient(new SocketsHttpHandler { UseCookies = false, UseProxy = false, AllowAutoRedirect = false })
                { Timeout = TimeSpan.FromSeconds(5) };
            using var share = LocalVideoShare.Loopback(file);
            var address = share.Address;
            Check(share.Active && address.IsLoopback && address.AbsolutePath.Length == 53 &&
                !address.AbsolutePath.Contains("夏夜") && address.Query.Length == 0, "one-time, opaque endpoint");
            using (var head = await http.SendAsync(new(HttpMethod.Head, address)))
                Check(head.StatusCode == HttpStatusCode.OK && head.Content.Headers.ContentLength == original.Length &&
                    head.Headers.AcceptRanges.Contains("bytes") && head.Content.Headers.ContentType?.MediaType == "video/mp4" &&
                    (await head.Content.ReadAsByteArrayAsync()).Length == 0, "head");
            Check((await http.GetByteArrayAsync(address)).SequenceEqual(original), "get");
            async Task Bytes(long? from, long? to, int start, int end)
            {
                using var request = new HttpRequestMessage(HttpMethod.Get, address);
                request.Headers.Range = new RangeHeaderValue(from, to);
                using var reply = await http.SendAsync(request);
                Check(reply.StatusCode == HttpStatusCode.PartialContent &&
                    reply.Content.Headers.ContentRange?.ToString() == $"bytes {start}-{end}/{original.Length}" &&
                    (await reply.Content.ReadAsByteArrayAsync()).SequenceEqual(original.Skip(start).Take(end - start + 1)), "range");
            }
            await Task.WhenAll(Bytes(0, 0, 0, 0), Bytes(45000, null, 45000, 65788), Bytes(null, 16, 65773, 65788),
                Bytes(65499, 90000, 65499, 65788));
            foreach (string range in new[] { "bytes=0-20,25-42", "bytes=99999999-", "bytes=-0", "bits=1-3" })
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, address);
                req.Headers.TryAddWithoutValidation("Range", range);
                using var reply = await http.SendAsync(req);
                Check(reply.StatusCode == HttpStatusCode.RequestedRangeNotSatisfiable &&
                    reply.Content.Headers.ContentRange?.Length == original.Length, "reject invalid range");
            }
            foreach (var path in new[] { "/", "/other.mp4", address.AbsolutePath + "?x=1", "/%2e%2e/other" })
            {
                using var reply = await http.GetAsync(new Uri(address, path));
                Check(reply.StatusCode == HttpStatusCode.NotFound && reply.Content.Headers.ContentLength == 0, "no directory access");
            }
            using (var req = new HttpRequestMessage(HttpMethod.Post, address))
            using (var reply = await http.SendAsync(req)) Check(reply.StatusCode == HttpStatusCode.NotFound, "read-only");
            using (var req = new HttpRequestMessage(HttpMethod.Get, address))
            {
                req.Headers.Host = "example.org";
                using var reply = await http.SendAsync(req);
                Check(reply.StatusCode == HttpStatusCode.NotFound, "unrelated host");
            }
            share.Dispose();
            Check(!share.Active, "close");
            try { using var _ = await http.GetAsync(address); throw new Exception("Server still accessible"); }
            catch (HttpRequestException) { }
            using var next = LocalVideoShare.Loopback(file);
            Check(next.Address.AbsolutePath != address.AbsolutePath, "renew URL");
            next.Dispose();
            Check(File.ReadAllBytes(file).SequenceEqual(original), "immutable media");
            Console.WriteLine("Local MP4: loopback HEAD/GET, seek, suffix, concurrent reads, invalid paths and shutdown passed.");
        }
        finally { dir.Delete(recursive: true); }
    }
}
