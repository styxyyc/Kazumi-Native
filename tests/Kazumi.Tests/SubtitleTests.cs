using System.Net;
using System.Text;
using Kazumi.Core;

internal static class SubtitleTests
{
    private const string Srt = "1\r\n00:00:00,000 --> 00:00:03,000\r\n山与海\r\n";
    private const string Vtt = "WEBVTT\n\n00:01.000 --> 00:02.000\nSecond";
    private const string Ass = "[Script Info]\n[Events]\nDialogue: 0,0:00:01.00,0:00:02.00,Default,,0,0,0,,English";

    public static async Task Run()
    {
        var root = Directory.CreateTempSubdirectory("KazumiSubtitle-");
        try
        {
            Import(root.FullName);
            EncodingCases();
            TrackChoices();
            await Store(root.FullName);
        }
        finally { root.Delete(recursive: true); }
        Console.WriteLine("Sidecar review, subtitle transcoding, managed files, HTTPS and track preferences passed.");
    }

    private static void Check(bool ok) { if (!ok) throw new Exception("Subtitle fixture assertion failed"); }

    private static async Task Reject(Func<Task> action)
    {
        try { await action(); }
        catch (InvalidDataException) { return; }
        throw new Exception("Expected invalid subtitle data");
    }

    private static void Import(string root)
    {
        string FileAt(string suffix, string value = Srt)
        {
            string path = Path.Combine(root, "Episode E02" + suffix);
            File.WriteAllText(path, value);
            return path;
        }
        string movie = FileAt(".mkv", "");
        string ja = FileAt(".ja.srt");
        string chinese = FileAt(".zh-Hans.ass", Ass);
        string sibling = FileAt(".srt");
        string tagged = FileAt(".ja.en.vtt", Vtt);
        FileAt(".02.srt");
        var imported = MediaImport.Scan([movie]).Single();
        Check(imported.Subtitle == sibling && imported.SubtitleOptions.Count == 4);
        Check(imported.SubtitleOptions[0] == sibling && imported.SubtitleOptions[1] == chinese);
        Check(imported.SubtitleOptions.Contains(ja) && imported.SubtitleOptions.Contains(tagged));
        Check(MediaImport.Scan([FileAt(".ja.mp4", "")]).Single().SubtitleOptions.Contains(tagged));
        Check((imported with { Subtitle = null }).SubtitleOptions.SequenceEqual(imported.SubtitleOptions));
    }

    private static void EncodingCases()
    {
        foreach (var (name, code, value) in new[]
        {
            ("GB18030",54936,"晴朗的天空"), ("Big5",950,"語言測試"), ("Shift_JIS",932,"日本語の字幕"),
            ("EUC-KR",51949,"한국어"), ("Windows-1252",1252,"déjà vu")
        })
        {
            byte[] bytes = CodePagesEncodingProvider.Instance.GetEncoding(code)!.GetBytes(value);
            Check(SubtitleStore.Decode(bytes, name) == value);
            if (name == "GB18030") Check(SubtitleStore.Decode(bytes, "Auto") == value);
        }
        Check(SubtitleStore.Decode([.. Encoding.Unicode.GetPreamble(), .. Encoding.Unicode.GetBytes(Srt)], "Auto") == Srt);
        Check(SubtitleStore.Decode(Encoding.UTF8.GetBytes(Srt), "Auto") == Srt);
    }

    private static void TrackChoices()
    {
        SubtitleTrackInfo[] tracks =
        [
            new(-1, "", "Disabled"), new(0, "ja", "Commentary"), new(4, "jpn", "Original"),
            new(5, "eng", "Forced only"), new(8, "zh", "中文"), new(9, "zh-Hant", "繁中"),
            new(10, "chi", "简体中文"), new(11, "zho", "CHS")
        ];
        Check(SubtitlePreferences.Choose(tracks, "Original", 0) == 4);
        Check(SubtitlePreferences.Choose(tracks, "ja", 0) == 4);
        Check(SubtitlePreferences.Choose(tracks, "en", 4) == null);
        Check(SubtitlePreferences.Choose(tracks, "zh-Hans", 11) == 11);
        Check(SubtitlePreferences.Choose(tracks, "zh-Hans", 9) == 10);
        Check(SubtitlePreferences.Choose(tracks, "zh-Hant", 10) == 9);
        Check(SubtitlePreferences.Choose(tracks, "Auto", 9) == null);
        Check(SubtitlePreferences.Choose(tracks, "Off", 4) == -1);
    }

    private static async Task Store(string root)
    {
        const string address = "https://sub.example.org/captions?signature=private";
        var handler = new LocalTransport();
        using var http = new HttpClient(handler);
        var files = new SubtitleStore(root, http);
        string original = Path.Combine(root, "Episode E02.srt");
        string key = await files.AddLocalAsync(original, "Auto");
        Check(files.Resolve(key) is { } copy && copy != original && File.ReadAllText(copy) == Srt);
        files.Remove(original);
        files.Remove("../" + Path.GetFileName(original));
        Check(File.Exists(original));
        files.Remove(key);
        Check(files.Resolve(key) == null && File.ReadAllText(original) == Srt);
        foreach (var url in new[] { "http://sub.example.org/sub.srt", "https://127.0.0.1/a", "https://user@sub.example.org/c" })
            await Reject(() => files.AddRemoteAsync(url, "Auto"));
        Check(handler.Count == 0);
        handler.Reply = () => new(HttpStatusCode.Found) { Headers = { Location = new Uri("https://example.org/sub") } };
        await Reject(() => files.AddRemoteAsync(address, "Auto"));
        handler.Reply = () => new(HttpStatusCode.OK) { Content = new StringContent("<html>Sign in</html>") };
        await Reject(() => files.AddRemoteAsync(address, "Auto"));
        handler.Reply = () => new(HttpStatusCode.OK) { Content = new StringContent(Srt) { Headers = { ContentLength = 9000000 } } };
        await Reject(() => files.AddRemoteAsync(address, "Auto"));
        handler.Reply = () => new(HttpStatusCode.OK) { Content = new StringContent(Vtt) };
        key = await files.AddRemoteAsync(address, "UTF-8");
        Check(key.EndsWith(".vtt") && File.ReadAllText(files.Resolve(key)!) == Vtt);
        string ass = await files.AddLocalAsync(Path.Combine(root, "Episode E02.zh-Hans.ass"), "Auto");
        Check(ass.EndsWith(".ass"));
        files.Remove(ass);
        var store = new LibraryStore(root);
        var library = new Library { AudioLanguage = "ja", SubtitleLanguage = "Off", ImportSubtitles = false };
        var entry = library.Create("试映");
        entry.Bind([new(2, "片段", "movie.mkv", original) { ManualSubtitle = key, SubtitleDelayMs = -350 }], "本地");
        library.Store(entry);
        store.Save(library);
        Check(!File.ReadAllText(Path.Combine(root, "library.json")).Contains("signature=private"));
        var loaded = store.Load();
        var episode = loaded.Entries.Single().Items.Single();
        Check(episode.ManualSubtitle == key && episode.Subtitle == original && episode.SubtitleDelayMs == -350);
        Check(loaded.AudioLanguage == "ja" && loaded.SubtitleLanguage == "Off" && !loaded.ImportSubtitles);
        files.Remove(key);
        Check(!Directory.EnumerateFiles(Path.Combine(root, "Subtitles")).Any());
    }

    private sealed class LocalTransport : HttpMessageHandler
    {
        public int Count { get; private set; }
        public Func<HttpResponseMessage> Reply { get; set; } = () => throw new Exception("Unexpected subtitle request");
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Count++;
            cancellationToken.ThrowIfCancellationRequested();
            Check(request.RequestUri!.Host == "sub.example.org");
            return Task.FromResult(Reply());
        }
    }
}
