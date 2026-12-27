using Kazumi.Core;
using Kazumi.Tests;

if (args is ["--stress"])
{
    LibraryStressTests.Run();
    return;
}
if (args is ["--verify-package" or "--verify-release", _, ..])
{
    await PortableTests.Run(args[1],args.ElementAtOrDefault(2),args[0] == "--verify-release");
    return;
}
PortableTests.RejectBadArchives();
CheckpointTests.Run();
await SourceTests.Run();
await EpisodeTests.Run();
await UpdateTests.Run();
await TransportTests.Run();
await SubtitleTests.Run();
await DanmakuTests.Run();
PlayerMediaTests.Run();
SpatialTests.Run();
ShelfPageTests.Run();
RecoveryTests.Run();
await FolderReviewTests.Run();
await MediaStoreTests.Run();
await DiscoveryTests.Run();
await DetailTests.Run();
await SearchTests.Run();
await RendererTests.Run();
await VideoShareTests.Run();
await SyncplayTests.Run();
await ExternalPlaybackTests.Run();
await NetworkTests.Run();
await OfflineTests.Run();
await SystemDownloadTests.Run();
await ExchangeTests.Run();
await WebDavTests.Run();
await AccountTests.Run();
ImportTests.Run();
RuleTests.Run();
RuleBookTests.Run();
Console.WriteLine("Import + rule fixtures passed.");
static void Check(bool ok) { if (!ok) throw new Exception("Library assertion failed"); }
var tmp = Path.Combine(Path.GetTempPath(), "KazumiTest-" + Guid.NewGuid().ToString("N"));
var store = new LibraryStore(tmp);
var library = store.Load();
var show = library.Create("第一季");
show.Bind([new(1, "一", "1.mp4"), new(3, "三", "3.mp4")], "本地");
library.Store(show);
show.Record(show.Items[0], 12500, 40000, false);
store.Save(library);
Check(store.Load().History.Single().Current!.Resume == 12500);
show.Record(show.Items[0], 40000, 40000, true);
Check(show.Next == null && show.Suggested!.Number == 3 && show.Current!.Resume == 0);
show.Bind([new(1, "", "a"), new(2, "", "b")], "换源");
Check(show.Suggested!.Number == 2);
show.Following = true;
store.Save(library);
Check(store.Load().Entries.Single().Following);
File.WriteAllText(Path.Combine(tmp, "library.json"), "{");
Check(store.Load().History.Single().Current!.Resume == 12500);
show.ClearHistory();
Check(!library.History.Any());
Check(library.Create("第二季").Show.Id != show.Show.Id);
var tracked = library.Resolve(new(65, "公开条目")) ;
tracked.Following = true;
library.Store(tracked);
show.Following = false;
Check(library.Match(show, tracked.Show) && !show.Following && tracked.Following && library.Entries.Count == 2 && library.Resolve(tracked.Show) == tracked);
var different = library.Create("另一条目");
different.Following = true;
library.Store(different);
Check(library.Match(different, tracked.Show) && library.Entries.Count == 3 && library.Resolve(tracked.Show) == tracked);
foreach (string file in Directory.GetFiles(tmp)) File.Delete(file);
Directory.Delete(tmp);
Console.WriteLine("Library, rebinding, gaps, recovery and playback progress passed.");
