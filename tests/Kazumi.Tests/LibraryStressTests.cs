using System.Diagnostics;
using Kazumi.Core;

internal static class LibraryStressTests
{
    public static void Run()
    {
        var dir = Directory.CreateTempSubdirectory("KazumiStress-");
        try
        {
            var store = new LibraryStore(dir.FullName);
            var state = new Library { Online = false, RotateFeatured = false };
            foreach (var count in new[] { 10, 1_000, 10_000 })
            {
                for (int i = state.Entries.Count + 1; i <= count; i++)
                {
                    var entry = new Entry(new Show(-i,$"媒体库测试作品 {i}",Episodes:12))
                        { Favorite = i%2 == 0, Status = WatchStatus.Wish };
                    for (int number = 1; number <= 12; number++)
                        entry.Items.Add(new Episode(number,$"本地分集 {number}",$"sample/{i}/{number}.mp4"));
                    state.Entries.Add(entry);
                }
                var target = state.Entries[^1];
                var episode = target.Items[^1];
                var watch = Stopwatch.StartNew();
                store.Save(state);
                watch.Stop();
                long full = watch.ElapsedMilliseconds;
                var bytes = new FileInfo(Path.Combine(dir.FullName,"library.json")).Length;
                var measurements = new List<double>();
                for (int j = 0; j < 5; j++)
                {
                    target.Record(episode,15000 + j*5000,1200000,false);
                    watch.Restart();
                    store.SavePlayback(state,target,episode);
                    watch.Stop();
                    measurements.Add(watch.Elapsed.TotalMilliseconds);
                }
                watch.Restart();
                var restored = new LibraryStore(dir.FullName).Load();
                watch.Stop();
                if (restored.Entries.Count != count || restored.Entries.Sum(x => x.Items.Count) != count*12 ||
                    restored.Entries[^1].Current is not { Resume:35000, Number:12 } ||
                    restored.Entries[^1].Status != WatchStatus.Watching || restored.Entries.Any(x => x.PortableId == null))
                    throw new Exception("Large library round trip failed");
                Console.WriteLine($"Stress {count} shows, {count*12} episodes, {bytes} bytes, full save {full} ms, " +
                    $"progress median {measurements.Order().ElementAt(2):F2} ms, max {measurements.Max():F2} ms, load {watch.ElapsedMilliseconds} ms.");
            }
        }
        finally
        {
            foreach (var file in dir.GetFiles()) file.Delete();
            dir.Delete();
        }
    }
}
