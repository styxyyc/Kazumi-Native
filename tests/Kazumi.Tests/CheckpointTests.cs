using System.Text.Json.Nodes;
using Kazumi.Core;

internal static class CheckpointTests
{
    private static void Check(bool ok)
    {
        if (!ok) throw new Exception("Playback checkpoint assertion failed");
    }

    public static void Run()
    {
        var folder = Directory.CreateTempSubdirectory("KazumiCheckpoint-");
        try
        {
            string data = Path.Combine(folder.FullName,"library.json"), sidecar = data+".progress";
            var library = new Library { Online = false };
            var store = new LibraryStore(folder.FullName);
            var work = new Entry(new Show(-1,"本地",Summary:new string('a',280000))) { Status = WatchStatus.Wish };
            var first = new Episode(1,"第一集","private-name.mp4");
            var next = new Episode(2,"第二集","private-name-2.mp4");
            work.Items.AddRange([first,next]);
            library.Store(work);
            store.Save(library);
            var original = File.ReadAllBytes(data);
            Entry Recover() => new LibraryStore(folder.FullName).Load().Entries.Single(e => e.LibraryId == -1);

            work.Record(first,15000,100000,false);
            store.SavePlayback(library,work,first);
            Check(original.SequenceEqual(File.ReadAllBytes(data)));
            var line = File.ReadAllText(sidecar);
            Check(line.Length < 1024 && !line.Contains("private-name") && !line.Contains("mp4"));
            Check(Recover() is { Current.Resume:15000, Status:WatchStatus.Watching });
            work.Record(first,22000,100000,false);
            store.SavePlayback(library,work,first);
            Check(Recover().Current?.Resume == 22000);
            var valid = File.ReadAllText(sidecar);
            var invalid = JsonNode.Parse(valid)!.AsObject();
            invalid["Number"] = 999;
            foreach (var sample in new[] { "{",new string('x',1025),invalid.ToJsonString(),
                valid.Replace("\"Position\":22000","\"Position\":-1"),
                valid.Replace("\"Position\":22000","\"Position\":200000") })
            {
                File.WriteAllText(sidecar,sample);
                Check(Recover() is { Current.Resume:0, Status:WatchStatus.Wish });
                Check(original.SequenceEqual(File.ReadAllBytes(data)));
            }
            File.WriteAllText(sidecar,valid);
            if (OperatingSystem.IsWindows())
            {
                using var readLock = File.OpenRead(data);
                try { store.Save(library); throw new Exception("Replaced locked library"); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
                Check(Recover().Current?.Resume == 22000 && File.ReadAllText(sidecar) == valid);
            }
            work.Record(next,8000,100000,false);
            store.SavePlayback(library,work,next);
            Check(!File.Exists(sidecar) && Recover().Items[0].Resume == 22000 && Recover().Current?.Resume == 8000);
            work.Record(next,100000,100000,true);
            store.SavePlayback(library,work,next);
            Check(Recover().Current is { Finished:true, Resume:0 });
            var keep = new Entry(new Show(80,"保留片单")) { Favorite = true };
            var unchanged = keep.Modified;
            var removed = new Entry(new Show(81,"只保留了历史"));
            removed.Items.Add(new Episode(1,"已看",""));
            removed.Record(removed.Items[0],12000,40000,false);
            library.Entries.AddRange([removed,keep]);
            library.ClearPlaybackHistory();
            Check(library.Entries.SequenceEqual([work,keep]) && keep.Modified == unchanged && work.Items.Count == 2);
            Check(work.Current?.Resume == 0 && !library.History.Any());
            store.Save(library);
            File.WriteAllText(sidecar,valid);
            Check(Recover().Watched == null);
            File.WriteAllText(data,"{");
            Check(Recover().Current?.Resume == 8000);
            Check(!folder.EnumerateFiles("*.tmp").Any());
        }
        finally
        {
            foreach (var file in folder.GetFiles()) file.Delete();
            folder.Delete();
        }
        Console.WriteLine("Periodic progress, interrupted save, stale checkpoint, episode change and backup recovery passed.");
    }
}
