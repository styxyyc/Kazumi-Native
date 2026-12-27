using System.IO.Compression;
using System.Net;
using System.Security.Cryptography;
using System.Text.Json.Nodes;
using Kazumi.Core;

internal static class UpdateTests
{
    private const string Index = "https://api.github.com/repos/styxyyc/Kazumi-Native/releases?per_page=100";
    private const string Releases = "https://github.com/styxyyc/Kazumi-Native/releases";
    private const string FileName = "Kazumi-0.2.1-win-x64.zip";
    private const string Download = Releases + "/download/windows-v0.2.1/" + FileName;
    private const string Cdn = "https://release-assets.githubusercontent.com/releases/fixture?sig=temporary";
    private static readonly byte[] Zip = Package();
    private static readonly string Digest = Convert.ToHexString(SHA256.HashData(Zip));
    private static readonly string Manifest = $"{Digest}  {FileName}\r\n";

    public static async Task Run()
    {
        var handler = new Fixture();
        using var client = new HttpClient(handler);
        var updates = new GitHubUpdates(client);
        await Metadata(updates, handler);
        var folder = Directory.CreateTempSubdirectory("KazumiUpdate-");
        try { await Packages(updates, handler, folder.FullName); }
        finally { folder.Delete(recursive: true); }
        Console.WriteLine("GitHub release selection, download verification, redirects and cancellation passed.");
    }

    private static void Check(bool value)
    {
        if (!value) throw new Exception("Update fixture assertion failed.");
    }

    private static async Task<T> Reject<T>(Func<Task> action) where T : Exception
    {
        try { await action(); }
        catch (T error)
        {
            Check(!error.ToString().Contains("sig=temporary"));
            return error;
        }
        throw new Exception("Expected " + typeof(T).Name);
    }

    private static async Task Metadata(GitHubUpdates updates, Fixture handler)
    {
        var mobile = Release("9.0.0");
        mobile["tag_name"] = "ios-v9.0.0";
        var malformed = Release("8.0.0");
        malformed["tag_name"] = "windows-v8.0";
        var draft = Release("7.0.0");
        draft["draft"] = true;
        var duplicate = Release("6.0.0");
        duplicate["assets"]!.AsArray().Add(duplicate["assets"]![0]!.DeepClone());
        var huge = Release("5.0.0");
        huge["assets"]![0]!["size"] = 1_000_000_000;
        var spoof = Release("4.0.0");
        spoof["assets"]![0]!["browser_download_url"] = "https://github.com/another/project/releases/download/file.zip";
        var arm = Release("3.0.0");
        arm["assets"]![0]!["name"] = "Kazumi-3.0.0-win-arm64.zip";
        var incomplete = Release("2.0.0");
        incomplete["assets"]!.AsArray().RemoveAt(1);
        var records = new JsonArray(mobile, malformed, draft, duplicate, huge, spoof, arm, incomplete);
        handler.Reply = url => url == Index ? Body(records.ToJsonString()) : throw new Exception("Unexpected URL");
        Check(await updates.LatestAsync(false) == null);
        var preview = Release("1.0.0");
        preview["prerelease"] = true;
        records.Add(preview);
        records.Add(Release("0.10.0"));
        records.Add(Release("0.9.0"));
        var current = await updates.LatestAsync(false);
        Check(current?.Version == new Version(0, 10, 0) && !current.Prerelease && current.Sha256 == Digest.ToLowerInvariant());
        Check((await updates.LatestAsync(true))?.Tag == "windows-v1.0.0");
        handler.Reply = _ => Body("{");
        await Reject<InvalidDataException>(() => updates.LatestAsync(false));
        handler.Reply = _ => Redirect(Cdn);
        await Reject<InvalidDataException>(() => updates.LatestAsync(false));
        handler.Reply = _ => new HttpResponseMessage(HttpStatusCode.TooManyRequests);
        var error = await Reject<HttpRequestException>(() => updates.LatestAsync(false));
        Check(error.StatusCode == HttpStatusCode.TooManyRequests);
        handler.Reply = url => url switch
        {
            Index => new HttpResponseMessage(HttpStatusCode.Forbidden),
            "https://raw.githubusercontent.com/styxyyc/Kazumi-Native/windows/updates/windows.json" => Body(records.ToJsonString()),
            _ => throw new Exception("Unexpected feed URL")
        };
        Check((await updates.LatestAsync(true))?.Tag == "windows-v1.0.0");
    }

    private static async Task Packages(GitHubUpdates updates, Fixture handler, string root)
    {
        var record = Release("0.2.1");
        handler.Reply = url => url == Index ? Body($"[{record}]") : throw new Exception("Unexpected asset request");
        var release = await updates.LatestAsync(false) ?? throw new Exception("No Windows package");
        Check(release.Size == Zip.Length && release.Download.AbsoluteUri == Download && release.Notes == "Fixture");
        record["assets"]![0]!["digest"] = null;
        var manual = await updates.LatestAsync(false);
        Check(manual is { Sha256: null });
        await Reject<InvalidDataException>(() => updates.DownloadAsync(manual!, root));
        await Reject<InvalidDataException>(() => updates.DownloadAsync(release with { Download = new Uri(Cdn) }, root));
        await Reject<InvalidDataException>(() => updates.DownloadAsync(release with { Tag = "windows-v0.2.2" }, root));

        handler.Reply = _ => Body(Manifest.Replace(FileName, "other.zip"));
        await Reject<InvalidDataException>(() => updates.DownloadAsync(release, root));
        handler.Reply = _ => Body(new string('a', 2049));
        await Reject<InvalidDataException>(() => updates.DownloadAsync(release, root));
        foreach (string url in new[] { "http://release-assets.githubusercontent.com/file", "https://github.com.invalid/file",
            "https://release-assets.githubusercontent.com.invalid/test", "https://user@objects.githubusercontent.com/file", Cdn })
        {
            handler.Reply = _ => Redirect(url);
            await Reject<InvalidDataException>(() => updates.DownloadAsync(release, root));
        }
        handler.Reply = _ => throw new HttpRequestException(Cdn);
        await Reject<HttpRequestException>(() => updates.DownloadAsync(release, root));

        bool chunked = false;
        byte[] content = (byte[])Zip.Clone();
        handler.Reply = url => url switch
        {
            Download + ".sha256" => Body(Manifest),
            Download => Redirect(Cdn),
            Cdn => new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = chunked ? new StreamContent(new NonSeekable(content)) : new ByteArrayContent(content)
            },
            _ => throw new Exception("Unexpected asset URL")
        };
        content[0] ^= 0xff;
        await Reject<InvalidDataException>(() => updates.DownloadAsync(release, root));
        content = Zip[..^1];
        await Reject<InvalidDataException>(() => updates.DownloadAsync(release, root));
        chunked = true;
        await Reject<InvalidDataException>(() => updates.DownloadAsync(release, root));
        content = [.. Zip, 1];
        await Reject<InvalidDataException>(() => updates.DownloadAsync(release, root));
        content = Zip;
        using var cancel = new CancellationTokenSource();
        var stop = new ProgressSink(value => { if (value is > 0 and < 1) cancel.Cancel(); });
        await Reject<OperationCanceledException>(() => updates.DownloadAsync(release, root, stop, cancel.Token));
        Check(!Directory.EnumerateFileSystemEntries(root).Any());

        var progress = new List<double>();
        string result = await updates.DownloadAsync(release, root, new ProgressSink(progress.Add));
        Check(result == Path.Combine(root, FileName) && File.ReadAllBytes(result).SequenceEqual(Zip));
        Check(progress.Count >= 3 && progress.First() == 0 && progress.Last() == 1 && progress.SequenceEqual(progress.Order()));
        await Reject<IOException>(() => updates.DownloadAsync(release, root));
        Check(Directory.GetFiles(root).Single() == result && File.ReadAllBytes(result).SequenceEqual(Zip));
    }

    private static JsonObject Release(string version)
    {
        string tag = "windows-v" + version, file = $"Kazumi-{version}-win-x64.zip";
        JsonObject Asset(string name, int bytes) => new()
        {
            ["name"] = name, ["state"] = "uploaded", ["size"] = bytes,
            ["browser_download_url"] = $"{Releases}/download/{tag}/{name}", ["digest"] = "sha256:" + Digest
        };
        return new()
        {
            ["tag_name"] = tag, ["html_url"] = $"{Releases}/tag/{tag}", ["body"] = "Fixture",
            ["draft"] = false, ["prerelease"] = false, ["published_at"] = "2026-04-01T01:02:03Z",
            ["assets"] = new JsonArray(Asset(file, Zip.Length), Asset(file + ".sha256", Manifest.Length))
        };
    }

    private static byte[] Package()
    {
        using var data = new MemoryStream();
        using (var archive = new ZipArchive(data, ZipArchiveMode.Create, true))
        {
            using var stream = archive.CreateEntry("fixture.bin", CompressionLevel.NoCompression).Open();
            stream.Write(new byte[192000]);
        }
        return data.ToArray();
    }

    private static HttpResponseMessage Body(string value) => new(HttpStatusCode.OK) { Content = new StringContent(value) };
    private static HttpResponseMessage Redirect(string value) =>
        new(HttpStatusCode.Found) { Headers = { Location = new Uri(value) } };

    private sealed class NonSeekable(byte[] content) : MemoryStream(content)
    {
        public override bool CanSeek => false;
    }

    private sealed class ProgressSink(Action<double> report) : IProgress<double>
    {
        public void Report(double value) => report(value);
    }

    private sealed class Fixture : HttpMessageHandler
    {
        public Func<string, HttpResponseMessage> Reply { get; set; } = _ => throw new Exception("Missing response");
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            cancellationToken.ThrowIfCancellationRequested();
            Check(request.Method == HttpMethod.Get && request.Headers.UserAgent.Count != 0 && request.Headers.Authorization == null);
            if (request.RequestUri!.AbsoluteUri == Index)
                Check(request.Headers.GetValues("X-GitHub-Api-Version").Single() == "2026-03-10");
            return Task.FromResult(Reply(request.RequestUri.AbsoluteUri));
        }
    }
}
