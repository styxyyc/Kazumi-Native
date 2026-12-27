using Kazumi.Core;
using System.Text.Json;

internal static class RecoveryTests
{
    private static void Check(bool value,string name)
    {
        if (!value) throw new Exception("Playback recovery: " + name);
    }

    public static void Run()
    {
        Check(!new Library().ProbeSources && !JsonSerializer.Deserialize<Library>("{}")!.ProbeSources, "additional traffic opt-in");
        Check(JsonSerializer.Deserialize<Library>("{\"ProbeSources\":true}")!.ProbeSources, "retain previous user setting");
        var gate = new RecoveryGate(5000,40000);
        Check(RecoveryGate.StartAt(5000) == 4150 && RecoveryGate.StartAt(700) == 0, "short pre-roll");
        Check(!gate.Observe(4200,40001,1,true,100), "first frame insufficient");
        Check(!gate.Observe(4400,40001,5,true,100), "still behind");
        Check(!gate.Observe(4850,40001,9,true,30), "buffer not ready");
        Check(!gate.Observe(4900,40001,13,true,100), "restart after starvation");
        Check(!gate.Observe(4900,40001,19,true,100), "clock stopped");
        Check(!gate.Observe(5130,40001,14,true,100), "frozen picture");
        Check(gate.Observe(5250,40001,23,true,100), "continuous pictures at target");
        Check(!gate.Observe(5380,40001,30,false,100), "paused");
        Check(!gate.Observe(6000,40001,90,true,100), "too late");
        Check(!gate.Observe(4850,52000,20,true,100) && !gate.Observe(5100,52000,40,true,100), "different cut");
        Check(!gate.Observe(4850,40000,20,true,float.NaN), "invalid cache estimate");
        var adaptive = new RecoveryGate(5042,39600);
        Check(!adaptive.Observe(2130,39600,8,true,100), "HLS preceding keyframe");
        Check(adaptive.Observe(4860,39600,20,true,100), "HLS coarse clock before 5859");
        Check(!adaptive.Observe(5859,39600,45,true,100), "do not skip too far");
        Check(!adaptive.Observe(2131,39600,7,true,100) && adaptive.Observe(5234,39600,24,true,100), "HLS timestamp jump");
        Check(!adaptive.Observe(4650,39600,30,true,100) && !adaptive.Observe(4651,39600,36,true,100), "seek resets prior evidence");
        Check(adaptive.Observe(5650,39600,46,true,100), "moving after seek");
        for (int phase = 0; phase < 1000; phase++)
        {
            var stepped = new RecoveryGate(5042,39600);
            bool accepted = false;
            for (int i = 0; i < 5; ++i)
            {
                long clock = 5042 - 3000 + phase + 1000 * i;
                if (!stepped.Observe(clock,39600,1 + 24*i,true,100)) continue;
                Check(clock is >= 4692 and <= 5792, "handoff stays near original time");
                accepted = true;
                break;
            }
            Check(accepted, "all whole-second reporting phases");
        }
        var rule = new RuleBinding("测试", "media.example", "a", "二", 7, "第 7 集", false);
        var link = new PlaySource("https://media.example/show/7.m3u8?ticket=a","",rule);
        Check(RecoveryGate.SameRoute(link,link with { Address="https://media.example/show/7.m3u8?ticket=b" }), "rotating URL");
        Check(!RecoveryGate.SameRoute(link,link with { Address="https://media.example/other.mp4", Rule=rule with { Line="三" } }), "different road");

        var work = new Entry(new Show(-1,"进度测试")) { Status=WatchStatus.Wish };
        work.Bind([new Episode(1,"第一集","a.mp4")],"");
        var ep = work.Items[0];
        work.Record(ep, 8110, 40000, false);
        var then = DateTimeOffset.UtcNow.AddDays(-1);
        ep.Updated = work.Watched = work.Modified = then;
        work.Record(ep, 8110, 40000, false);
        Check(work.Watched == then && ep.Updated == then && work.Modified == then, "unchanged pause did not refresh sync date");
        work.Record(ep, 8130, 40000, false);
        Check(ep.Updated > then && ep.Position == 8130, "changed point");
        work.Record(ep, 8130, 40000, true);
        Check(ep.Finished, "completion with same time");
        Console.WriteLine("Standby position, visible frames, buffer checks, route identity and pause checkpoints passed.");
    }
}
