using Kazumi.Core;

namespace Kazumi.Tests;

internal static class PlayerMediaTests
{
    internal static void Run()
    {
        static void Check(bool ok) { if (!ok) throw new Exception("Player media assertion"); }
        var limits = new Library { MaxStreamHeight = 720 };
        Check(limits.MaxStreamHeight == 720 && PlaybackImage.HeightLabel(720) == "720p");
        limits.StreamPreference = PlaybackImage.Highest;
        Check(limits.MaxStreamHeight == 0 && limits.PreferHighest && limits.StreamPreference == PlaybackImage.Highest);
        limits.StreamPreference = 480;
        Check(limits.MaxStreamHeight == 480 && !limits.PreferHighest);
        Check(PlaybackImage.Scale(1920, 1080, 1080, 608, false) > 1.75 &&
            PlaybackImage.Scale(1280, 720, 1280, 720, true) == 1);
        var preview = new SourcePerformance(1, 0, 0) { MediaDuration = 8000 };
        Check(preview.IsPlaceholder(1420000) && !preview.IsPlaceholder(8000) && !preview.IsPlaceholder(0));
        limits.MaxStreamHeight = -160;
        Check(limits.MaxStreamHeight == 0);
        Check(PlaybackImage.Crop(true, 800.2, 600) == "800:600");
        Check(PlaybackImage.Crop(false, 800, 600) == null && PlaybackImage.Crop(true, 0, double.NaN) == null);
        var source = new PlaySource("https://example.org/1.mp4", "样例",
            new RuleBinding("样例", "example.org", "s1", "主线", 2, "第2集", false, -12));
        SourceLine[] lines = [
            new("主线", [new("第2集", source.Address)]),
            new("辅线", [new("第1集", "no"), new("第2集", "good")]),
            new("重号", [new("第2集", "no"), new("第2集", "no2")]),
            new("同名", [new("第2集", "first")]), new("同名", [new("第2集", "second")]),
            new("预告", [new("第2集预告", "preview")])
        ];
        Check(PlaybackImage.OtherLines(source, lines, 14).Single() is { Address: "good", Rule.Line: "辅线" });
        Check(!PlaybackImage.OtherLines(source, lines, 15).Any());
        var work = new Entry(new Show(-4, "本地"));
        work.Bind([new(1, "第一话", "a.mp4") { ManualSubtitle = "manual.srt" },
            new(2, "第二话", "b.mp4") { DanmakuCache = "cached.json" }], "视频");
        work.Unbind();
        work.ClearHistory();
        Check(work.Items.Count == 2 && work.Items.All(x => !x.HasSource));
        Console.WriteLine("Source line identity, adaptive height, crop and attachment retention passed.");
    }
}
