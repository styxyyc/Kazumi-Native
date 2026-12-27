using System.Security.Cryptography;
using System.Text;

namespace Kazumi.Core;

public sealed partial class Library
{
    public List<OfflineJob> Downloads { get; set; } = [];
}

public enum OfflineState { Queued, Paused, Failed, Ready }

public sealed class OfflineJob
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public int LibraryId { get; init; }
    public int Number { get; init; }
    public string SourceHash { get; init; } = "";
    public OfflineState State { get; set; }
    public string? Error { get; set; }
    public bool UseWindows { get; set; }
    public SystemTransfer? Transfer { get; set; }

    public bool Valid() => Id != Guid.Empty && LibraryId != 0 && Number is >= 1 and <= 100000 &&
        SourceHash is { Length: 64 } && SourceHash.All(char.IsAsciiHexDigit) && Enum.IsDefined(State) &&
        (Transfer == null || UseWindows && Transfer.Valid());

    public Entry? Owner(Library library) => library.Entries.FirstOrDefault(e => e.LibraryId == LibraryId);

    public PlaySource? Resolve(Library library)
    {
        var item = Owner(library)?.Find(Number);
        return item == null ? null : Candidates(library, item).FirstOrDefault(s => Fingerprint(s) == SourceHash);
    }

    private static HashSet<(string, string)> EligibleRules(Library library) =>
        SourceDiscovery.Enabled(library).Where(c => !c.UseWebView).Select(c => (c.Name, c.Host)).ToHashSet();

    private static IReadOnlyList<PlaySource> Candidates(Episode episode, HashSet<(string, string)>? rules) =>
        episode.Sources.Where(s => IsDirect(s.Address, out _) && (s.Rule == null ||
            !s.Rule.WebPage && rules?.Contains((s.Rule.Name, s.Rule.Host)) == true))
            .DistinctBy(s => s.Address).ToList();

    public static IReadOnlyList<PlaySource> Candidates(Library library, Episode episode) =>
        Candidates(episode, episode.Sources.Any(s => s.Rule != null) ? EligibleRules(library) : null);

    public static Dictionary<int, IReadOnlyList<PlaySource>> Choices(Library library, Entry entry)
    {
        var rules = EligibleRules(library);
        return entry.Items.ToDictionary(e => e.Number, e => Candidates(e, rules));
    }

    public static bool IsDirect(string value, out Uri? uri) =>
        RuleClient.PublicHttps(value, out uri) && !uri.IdnHost.TrimEnd('.').EndsWith(".invalid", StringComparison.OrdinalIgnoreCase)
        && Path.GetExtension(uri.AbsolutePath).ToLowerInvariant() is ".mp4" or ".m3u8";

    // The media library already owns the source. A queued job never needs a second copy of its URL or headers.
    internal bool Matches(PlaySource source) => Fingerprint(source) == SourceHash;

    private static string Fingerprint(PlaySource source) => Convert.ToHexString(SHA256.HashData(
        Encoding.UTF8.GetBytes($"{source.Rule?.Name}\n{source.Rule?.Host}\n{source.Address}")));

    public static OfflineJob For(Entry entry, int number, PlaySource source) => new()
    {
        LibraryId = entry.LibraryId, Number = number, SourceHash = Fingerprint(source)
    };

    public static void Recover(Library library)
    {
        var ids = new HashSet<Guid>();
        var numbers = new HashSet<(int, int)>();
        library.Downloads = (library.Downloads ?? []).Where(j => j != null && j.Valid() && ids.Add(j.Id)
            && numbers.Add((j.LibraryId, j.Number))).ToList();
    }

    public static void Enqueue(Library library, IReadOnlyList<OfflineJob> jobs, Action<Library> persist)
    {
        if (jobs.Count == 0) throw new InvalidDataException("请先选择要下载的集数。");
        var ids = library.Downloads.Select(j => j.Id).ToHashSet();
        var numbers = library.Downloads.Select(j => (j.LibraryId, j.Number)).ToHashSet();
        var rules = EligibleRules(library);
        var requested = jobs.Select(j => j.LibraryId).ToHashSet();
        var episodes = library.Entries.Where(e => requested.Contains(e.LibraryId))
            .SelectMany(e => e.Items.Select(ep => (Key: (e.LibraryId, ep.Number), Episode: ep)))
            .ToDictionary(x => x.Key, x => x.Episode);
        foreach (var job in jobs)
        {
            if (!job.Valid() || job.State != OfflineState.Queued || !ids.Add(job.Id) ||
                !numbers.Add((job.LibraryId, job.Number)) || !episodes.TryGetValue((job.LibraryId, job.Number), out var episode) ||
                !Candidates(episode, rules).Any(job.Matches))
                throw new InvalidDataException("来源或队列已变化，请重新选择。");
        }
        int start = library.Downloads.Count;
        library.Downloads.AddRange(jobs);
        try { persist(library); }
        catch { library.Downloads.RemoveRange(start, jobs.Count); throw; }
    }

    public void Attach(Library library, string path, Action<Library> persist) => AttachIfCurrent(library, path, persist, true);

    public void AttachIfCurrent(Library library, string path, Action<Library> persist, bool allowPreference)
    {
        var entry = Owner(library);
        var episode = entry?.Find(Number);
        if (entry == null || episode == null || !library.Downloads.Contains(this) ||
            State != OfflineState.Queued || Resolve(library) == null || !File.Exists(path) ||
            !Path.IsPathFullyQualified(path) || Path.GetFileName(path) is not ("video.mp4" or "local.m3u8") ||
            Directory.GetParent(path)?.Name != Id.ToString("N") ||
            episode.Sources.Any(s => !s.Online && string.Equals(s.Address, path, StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException("原来源已变化，未添加离线副本。");
        var sources = episode.Sources.ToArray();
        var previous = (entry.SourceName, entry.Modified, State, Error, Transfer);
        try
        {
            // A user may have selected another source while the transfer was in progress.
            bool prefer = allowPreference && episode.Primary is { } current && Matches(current);
            episode.Add(new(path, OfflineFiles.Label), prefer);
            entry.Describe();
            entry.Modified = DateTimeOffset.UtcNow;
            State = OfflineState.Ready;
            Transfer = null;
            Error = null;
            persist(library);
        }
        catch
        {
            episode.Sources.Clear();
            episode.Sources.AddRange(sources);
            (entry.SourceName, entry.Modified, State, Error, Transfer) = previous;
            throw;
        }
    }
}

public sealed record OfflineProgress(long Bytes, long? Total, int Parts = 0, int PartCount = 0);
public sealed record OfflineCopy(OfflineJob Job, string Title, string Path, long Bytes, bool Watched);
