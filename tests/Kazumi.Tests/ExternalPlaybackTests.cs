using System.Text.Json;
using Kazumi.Core;

namespace Kazumi.Tests;

public static class ExternalPlaybackTests
{
    public static Task Run()
    {
        static void Check(bool ok, string name)
        {
            if (!ok) throw new InvalidOperationException("External playback: " + name);
        }
        var library = new Library();
        var show = new Entry(new(318, "公开条目"));
        Check(library.SystemMediaControls && !library.ShowSystemMediaInfo, "private by default");
        Check(ExternalPlayback.SystemLabel(show, 3, false) == ("Kazumi", "", false), "hide title and episode");
        Check(ExternalPlayback.SystemLabel(show, 3, true) == ("公开条目", "第 3 集", true), "allow public catalogue metadata");
        show.Personal = new(-7, "个人作品");
        Check(ExternalPlayback.SystemLabel(show, 3, true) == ("Kazumi", "", false), "hide matched private media");
        library.ShowSystemMediaInfo = true;
        library.SystemMediaControls = false;
        var saved = JsonSerializer.Deserialize<Library>(JsonSerializer.Serialize(library))!;
        Check(!saved.SystemMediaControls && saved.ShowSystemMediaInfo, "save controls separately from disclosure");

        static bool Video(string s) => ExternalPlayback.CanPassVideo(new(s, ""), s);
        const string direct = "https://media.example.org/foo-bar/s1e01.mp4";
        Check(Video(@"C:\作品 库\第 1 集.mkv") && Video(direct), "plain media");
        Check(!Video(direct + "?token=not-real") && !Video("https://user:pwd@media.example.org/e.mp4") &&
            !Video("https://127.0.0.1/ep.mp4") && !Video("https://media.example.org/ep.m3u8") &&
            !Video("https://media.example.org/Token/ep.mp4") && !Video("https://media.example.org/x%3Fx.mp4") &&
            !Video(@"\\host\video.mp4") && !Video(@"C:\x\..\video.mp4") && !Video(@"C:\x.txt:stream.mp4") &&
            !Video("video.mp4") && !Video("file:///C:/x.mp4"), "disallow credentials, playlists, device and relative paths");
        Check(!ExternalPlayback.CanPassVideo(new(direct, "规则", new("名称", "foo.invalid", "id", "1", 1, "1", false)), direct) &&
            !ExternalPlayback.CanPassVideo(new(direct, ""), "https://media.example.org/other.mp4"), "no resolved rule or alternate URLs");
        Check(ExternalPlayback.CanPassSubtitle(@"D:\字幕\test.ass") && !ExternalPlayback.CanPassSubtitle(null) &&
            !ExternalPlayback.CanPassSubtitle("https://media.example.org/x.vtt") &&
            !ExternalPlayback.CanPassSubtitle(@"C:\unsafe\video.m3u8"), "local sidecar only");

        var mpv = new ExternalProgress(12000, 48000);
        Check(mpv.Read("""{"event":"start-file"}""") == ExternalEvent.Ignore &&
            mpv.Read("""{"event":"file-loaded"}""") == ExternalEvent.Loaded, "mpv starts one media");
        Check(mpv.Read("""{"event":"property-change","name":"time-pos","data":0}""") == ExternalEvent.Ignore &&
            mpv.Position == 12000, "preserve resume point during setup");
        Check(mpv.Read("""{"request_id":6,"error":"cannot open file"}""") == ExternalEvent.SubtitleUnavailable,
            "subtitle failure does not interrupt video");
        Check(mpv.Read("""{"request_id":8,"error":"success"}""") == ExternalEvent.Started, "playback acknowledged");
        Check(mpv.Read("""{"event":"property-change","name":"time-pos","data":22.115}""") == ExternalEvent.Progress &&
            mpv.Position == 22115, "track current position");
        mpv.Read("""{"event":"property-change","name":"time-pos","data":1e90}""");
        mpv.Read("""{"event":"property-change","name":"time-pos","data":-1}""");
        Check(mpv.Position == 22115 && mpv.Read("""{"event":"end-file","reason":"quit"}""") == ExternalEvent.Ended &&
            !mpv.Completed, "guard bad sample and close without completion");
        mpv.Read("""{"event":"property-change","name":"time-pos","data":24}""");
        Check(mpv.Position == 22115, "ignore late samples");

        static ExternalProgress Started()
        {
            var progress = new ExternalProgress(0, 40000);
            progress.Read("""{"event":"file-loaded"}""");
            progress.Read("""{"request_id":8,"error":"success"}""");
            return progress;
        }
        var end = Started();
        Check(end.Read("""{"event":"end-file","reason":"eof"}""") == ExternalEvent.Ended &&
            end.Completed && end.Position == 40000, "natural completion");
        Check(Started().Read("""{"event":"property-change","name":"duration","data":80}""") == ExternalEvent.Error &&
            Started().Read("""{"event":"start-file"}""") == ExternalEvent.Error &&
            Started().Read("""{"event":"end-file","reason":"error"}""") == ExternalEvent.Error &&
            Started().Read("{broken") == ExternalEvent.Error &&
            Started().Read(new string('a', 65537)) == ExternalEvent.Error, "reject replacements and malformed frames");
        Console.WriteLine("SMTC privacy, local and direct media gates, mpv seek, completion and fallback passed.");
        return Task.CompletedTask;
    }
}
