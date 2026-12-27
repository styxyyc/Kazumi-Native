using System.Windows;
using System.Windows.Threading;

namespace Kazumi;

public partial class MainWindow
{
    // The sidebar owns the path. A shelf opened from Home can show the same list as a
    // sidebar item without taking over that item's filters, detail stack or scroll position.
    private readonly record struct Section(Place Root, string? Group = null);
    private sealed record Visit(Place Page, double Offset = 0, string Query = "", WatchStatus Status = WatchStatus.None,
        int Sort = -1, bool Descending = true, int Weekday = 0, DateOnly? Quarter = null, bool Tracking = false,
        int ListPage = 0, ViewedTitle? Title = null);
    private sealed record ViewedTitle(int Id, long? Portable, WeakReference<Entry>? Temporary, Show? Catalog,
        bool FromList, int Subject, int Preferred, int Page, bool Reversed, bool Expanded, bool Grid);

    private Section section = new(Place.Home);
    private List<Visit> parents = [];
    private readonly Dictionary<Section, List<Visit>> parked = [];
    private readonly Dictionary<Place, Visit> offsets = [];
    private int listPage;
    private bool openedFromList;
    private bool wasStored;
    private double? restoringOffset;
    private long scrollRevision;
    private double VisibleOffset => restoringOffset ?? Scroll.VerticalOffset;

    private bool Listed(Entry entry, Place page) => page switch
    {
        Place.Group => currentGroup != null && entry.Groups.Contains(currentGroup),
        Place.History => entry.Watched != null,
        Place.Local => entry.HasLocal,
        Place.Following => entry.Following,
        Place.Favorites => entry.Favorite,
        Place.Library => library.Entries.Contains(entry),
        _ => false
    };

    private Visit CaptureVisit()
    {
        ViewedTitle? title = null;
        if (details is { } item)
        {
            // Never retain a detached Entry and its private sources. Only an unsaved public
            // catalogue result needs presentation data to reopen its detail page.
            bool unsaved = !item.Private && item.LibraryId > 0 && !wasStored && !library.Entries.Contains(item);
            title = new(item.LibraryId, item.PortableId, item.Private && item.PortableId == null ? new(item) : null,
                unsaved ? item.Show : null, openedFromList, item.Show.Id,
                detailPreferred, detailPageIndex, detailReversed, detailExpanded, detailGrid);
        }
        return new(place, VisibleOffset, libraryQuery, filterStatus, sortColumn, sortDescending,
            day, selectedQuarter, trackingOnly, listPage, title);
    }

    private Entry? ResolveVisit(ViewedTitle title, Place page)
    {
        if (title.Id == 0) return demo;
        Entry? item;
        if (title.Id < 0)
        {
            // Compact negative IDs can be reused after deletion. A backup merge can also
            // replace an object or move it to another compact ID without changing its identity.
            item = title.Portable is < 0
                ? library.Entries.FirstOrDefault(e => e.Private && e.PortableId == title.Portable)
                : title.Temporary?.TryGetTarget(out var old) == true && library.Entries.Contains(old) ? old : null;
        }
        else item = library.Entries.FirstOrDefault(e => e.LibraryId == title.Id) ??
            (title.Catalog == null ? null : new Entry(title.Catalog));
        return item != null && (!title.FromList || Listed(item, page)) ? item : null;
    }

    private void SelectSection(Section target)
    {
        if (Shade.IsVisible) Dismiss();
        if (target == section)
        {
            var root = parents.FirstOrDefault() ?? CaptureVisit();
            parents.Clear();
            if (target.Root == Place.Home) offsets.Clear();
            RestoreVisit(root with { Offset = 0, ListPage = 0, Title = null });
            return;
        }
        if (section.Group == null || library.Groups.Contains(section.Group))
        {
            parents.Add(CaptureVisit());
            parked[section] = parents;
        }
        section = target;
        parents = parked.Remove(target, out var history) ? history : [];
        RestoreParent();
    }

    private void OpenShelf(Place target)
    {
        if (Shade.IsVisible) Dismiss();
        parents.Add(CaptureVisit());
        var child = offsets.GetValueOrDefault(target) ?? new Visit(target);
        if (target == Place.Calendar)
            child = new Visit(target, Weekday: Today);
        RestoreVisit(child);
    }

    private void RestoreParent()
    {
        // If a private title, group member or history record disappeared, discard the
        // entire branch beyond that point, including any related titles opened from it.
        for (int i = 0; i < parents.Count; ++i)
        {
            if (parents[i].Title is not { } title || ResolveVisit(title, parents[i].Page) != null) continue;
            parents.RemoveRange(i, parents.Count - i);
            break;
        }
        if (parents.Count == 0) { RestoreVisit(new(section.Root)); return; }
        var next = parents[^1];
        parents.RemoveAt(parents.Count - 1);
        RestoreVisit(next);
    }

    private void RestoreVisit(Visit visit)
    {
        place = visit.Page;
        libraryQuery = visit.Query;
        filterStatus = visit.Status;
        sortColumn = visit.Sort;
        sortDescending = visit.Descending;
        listPage = visit.ListPage;
        if (place == Place.Calendar)
        {
            day = visit.Weekday == 0 ? Today : visit.Weekday;
            selectedQuarter = visit.Quarter;
            trackingOnly = visit.Tracking;
        }
        if (place == Place.Highlights) RefreshShelf();
        details = visit.Title is { } title ? ResolveVisit(title, place) : null;
        openedFromList = visit.Title?.FromList == true;
        wasStored = details != null && library.Entries.Contains(details);
        ResetDetail();
        if (details != null && visit.Title is { } saved && saved.Subject == details.Show.Id)
        {
            detailOwner = details;
            detailSubject = saved.Subject;
            detailWasOnline = library.Online;
            detailPreferred = saved.Preferred;
            detailPageIndex = saved.Page;
            detailReversed = saved.Reversed;
            detailExpanded = saved.Expanded;
            detailGrid = saved.Grid;
        }
        BuildRail();
        Render(visit.Offset);
        if (details != null) Enrich(details);
    }

    private void RefreshShelf()
    {
        if (!library.Online) { fullShelf = []; return; }
        if (fullShelfTitle == ShelfTitle(ShelfKind.Season)) fullShelf = season;
        else if (fullShelfTitle == ShelfTitle(ShelfKind.Ranking)) fullShelf = ranking;
        else if (fullShelfTitle == ShelfTitle(ShelfKind.Recent))
            fullShelf = library.RecentBroadcasts(recentDirectories, DateOnly.FromDateTime(DateTime.Now)).Select(h => h.Show).ToList();
        else if (fullShelfTitle == ShelfTitle(ShelfKind.Recommended))
            fullShelf = library.SuggestedShows(popular.Concat(season).Concat(ranking)).Select(h => h.Show).ToList();
    }

    private void Refresh()
    {
        foreach (var key in parked.Keys.Where(k => k.Group != null && !library.Groups.Contains(k.Group)).ToList())
            parked.Remove(key);
        if (section.Group != null && !library.Groups.Contains(section.Group))
        {
            SelectSection(new(Place.Library));
            return;
        }
        // A merge may already have swapped 'details' by its old compact ID. Validate
        // against the identity actually shown, even if that compact ID has been reused.
        if (details != null && detailOwner is { Private: true } visible && visible != details &&
            !library.Entries.Contains(visible)) details = visible;
        if (details is { } item && item != demo)
        {
            if (library.Entries.Contains(item)) wasStored = true;
            else if (item.Private || wasStored || library.Entries.Any(e => e.LibraryId == item.LibraryId))
            {
                var visit = CaptureVisit();
                if (visit.Title is { } title && ResolveVisit(title, place) != null)
                {
                    RestoreVisit(visit);
                    return;
                }
                // A public title that has just been unfavorited can remain on screen.
                // Do not retain vanished private items or detached copies of user data.
                if (item.Private || item.KeepInLibrary) { RestoreParent(); return; }
            }
        }
        Render(VisibleOffset);
    }

    private void ForgetPendingScroll()
    {
        restoringOffset = null;
        ++scrollRevision;
    }

    private void PositionPage(double offset)
    {
        long revision = ++scrollRevision;
        restoringOffset = Math.Max(0, offset);
        Scroll.ScrollToVerticalOffset(offset);
        UpdateBar(offset);
        // Search focuses its field on Loaded. Restore after that automatic bring-into-view,
        // and retain the target through short loading placeholders until content arrives.
        Dispatcher.InvokeAsync(() =>
        {
            if (revision != scrollRevision || !IsLoaded) return;
            Scroll.ScrollToVerticalOffset(offset);
            bool loading = library.Online && (details != null ? detailWork != null || creditWork != null :
                place switch
                {
                    Place.Home or Place.Popular => busy,
                    Place.Calendar => busy || selectedQuarter != null,
                    Place.Search => !localSearch && resultKey.Length == 0 && (submitted.Length > 0 || catalogFilters.HasFilters),
                    _ => false
                });
            if (!loading || Scroll.ScrollableHeight + .5 >= offset) restoringOffset = null;
        }, DispatcherPriority.ContextIdle);
    }
}
