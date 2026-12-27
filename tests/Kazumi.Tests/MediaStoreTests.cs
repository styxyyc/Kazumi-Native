using Kazumi.Core;

internal static class MediaStoreTests
{
    private static void Check(bool ok, string name)
    {
        if (!ok) throw new Exception("Media store · " + name);
    }
    private static async Task Reject<T>(Func<Task> work) where T : Exception
    {
        try { await work(); }
        catch (T) { return; }
        throw new Exception("Expected " + typeof(T).Name);
    }
    private sealed class ProgressHook(Action<FileCopyProgress> action) : IProgress<FileCopyProgress>
    {
        public void Report(FileCopyProgress value) => action(value);
    }

    internal static async Task Run()
    {
        var folder = Directory.CreateTempSubdirectory("KazumiCopies-");
        try
        {
            string root = Path.Combine(folder.FullName, "Data");
            string video = Path.Combine(folder.FullName, "夜航 01.MP4");
            string moved = Path.Combine(folder.FullName, "小夜曲.mp4");
            string subtitle = Path.ChangeExtension(video, ".srt");
            byte[] original = new byte[645123];
            new Random(31).NextBytes(original);
            File.WriteAllBytes(video, original);
            File.WriteAllBytes(subtitle, "原始字幕"u8.ToArray());
            var files = new MediaStore(root);
            CopyRequest[] wanted = [new(video, subtitle)];
            var estimate = files.Estimate(wanted);
            Check(estimate.Required == original.Length + new FileInfo(subtitle).Length && estimate.Available > estimate.Required, "preflight");
            var db = new LibraryStore(root);
            var library = db.Load();
            var review = new FolderReview([new(video, 1, "首集", subtitle)], null, null, true);
            using (var token = new CancellationTokenSource())
            {
                await Reject<OperationCanceledException>(() => files.StageAsync(wanted, new ProgressHook(_ => token.Cancel()), token.Token));
                Check(!Directory.EnumerateFileSystemEntries(Path.Combine(root, "Media")).Any(), "cancel staged files");
            }
            using (var failed = await files.StageAsync(wanted, null, default))
            {
                await Reject<IOException>(() => Task.FromResult(review.Commit(library, _ => throw new IOException(), failed)));
                Check(library.MediaCopies.Count == 0 && library.Entries.Count == 0, "rollback");
            }
            Check(!Directory.EnumerateFileSystemEntries(Path.Combine(root, "Media")).Any(), "clean rollback");
            long copied = 0;
            using var batch = await files.StageAsync(wanted, new ProgressHook(p => copied = p.Done), default);
            var item = batch.Copies.Single();
            string clone = files.Video(item), caption = files.Subtitle(item)!;
            Check(copied == item.Size && copied == estimate.Required, "progress");
            review.Commit(library, db.Save, batch);
            batch.Dispose();
            library = db.Load();
            Check(library.Schema == 4, "older clients must not rewrite active receipts");
            var entry = library.Entries.Single();
            var ep = entry.Find(1)!;
            entry.Record(ep, 21090, 33760, false);
            db.Save(library);
            Check(library.MediaCopies.Single() == item && ep.Source == clone && ep.Subtitle == caption &&
                ep.Sources.Count == 2 && ep.Sources[1].Address == video && File.ReadAllBytes(clone).SequenceEqual(original), "attached");
            await Reject<InvalidDataException>(() => files.StageAsync([new(clone, null)], null, default));
            static bool Idle(Entry _, int n) => false;
            await Reject<InvalidDataException>(() => files.RemoveAsync(library, item, db.Save, (_, _) => true, default));
            await Reject<IOException>(() => files.RemoveAsync(library, item, _ => throw new IOException(), Idle, default));
            Check(File.Exists(clone) && ep.Source == clone && ep.Subtitle == caption && library.MediaCopies.Count == 1, "persist guard");
            File.WriteAllBytes(clone, new byte[original.Length]);
            await Reject<InvalidDataException>(() => files.RemoveAsync(library, item, db.Save, Idle, default));
            Check(File.Exists(clone), "foreign replacement");
            File.WriteAllBytes(clone, original);
            string extra = Path.Combine(Path.GetDirectoryName(clone)!, "other.txt");
            File.WriteAllText(extra, "keep");
            await Reject<InvalidDataException>(() => files.RemoveAsync(library, item, db.Save, Idle, default));
            Check(File.Exists(extra) && File.Exists(clone), "unknown contents");
            File.Delete(extra);
            using (var cancel = new CancellationTokenSource())
            {
                cancel.Cancel();
                await Reject<OperationCanceledException>(() => files.RemoveAsync(library, item, db.Save, Idle, cancel.Token));
            }
            File.Move(video, moved);
            var source = ep.Sources[1];
            Check(files.CanRelink(source) && !files.CanRelink(ep.Primary!), "relink eligibility");
            void Link(Action<Library> save) => files.Relink(library, entry, ep, source, moved, save, Idle);
            try { Link(_ => throw new IOException()); }
            catch (IOException) { }
            Check(ep.Sources[1] == source && File.Exists(moved), "failed rebind");
            Link(db.Save);
            Check(ep.Source == clone && ep.Sources[1].Address == moved && ep.Position == 21090, "relink");
            await files.RemoveAsync(library, item, db.Save, Idle, default);
            var restored = db.Load();
            Check(restored.Schema == 3, "reference-only compatibility");
            var final = restored.Entries.Single().Find(1)!;
            Check(restored.MediaCopies.Count == 0 && final.Sources.Single().Address == moved && final.Position == 21090 &&
                final.Subtitle == subtitle && File.ReadAllBytes(moved).SequenceEqual(original) && File.ReadAllText(subtitle) == "原始字幕" &&
                !File.Exists(clone) && !File.Exists(caption), "remove only owned files");
            Console.WriteLine("Media copies, sidecars, cancellation, ownership, rebinding and save rollback passed.");
        }
        finally { folder.Delete(recursive: true); }
    }
}
