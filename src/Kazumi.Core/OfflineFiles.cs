using System.Text.RegularExpressions;

namespace Kazumi.Core;

/// <summary>All paths are generated here. Never turn an imported library path into a delete target.</summary>
public sealed class OfflineFiles(string dataRoot)
{
    public const string Label = "离线副本";
    private const string Stamp = "owner.txt";
    private readonly string root = Path.Combine(Path.GetFullPath(dataRoot), "Offline");
    private static readonly Regex Part = new(@"\Apart[0-9]{5}\.(ts|m4s)\z", RegexOptions.CultureInvariant);

    private static bool Allowed(string name) => name is Stamp or "video.mp4" or "video.part" or "resume.txt" or
        "local.m3u8" or "index.sha256" or "segments.txt" or "init.mp4" or "segment.part" || Part.IsMatch(name);

    private static void CheckDirectory(string path)
    {
        if (File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint))
            throw new InvalidDataException("离线目录不能是链接。");
    }

    private static List<FileInfo> Inspect(string path)
    {
        CheckDirectory(path);
        var files = new List<FileInfo>();
        foreach (var item in new DirectoryInfo(path).EnumerateFileSystemInfos())
        {
            if (item is not FileInfo file || !Allowed(item.Name) || file.Attributes.HasFlag(FileAttributes.ReparsePoint) ||
                files.Count > OfflinePlaylist.MaxParts + 12)
                throw new InvalidDataException("离线目录中有未经管理的文件，已停止操作。");
            files.Add(file);
        }
        return files;
    }

    internal string Folder(OfflineJob job, bool create, bool pendingSystem = false)
    {
        if (!job.Valid()) throw new InvalidDataException("下载任务无效。");
        string path = Path.Combine(root, job.Id.ToString("N"));
        string parent = Path.GetDirectoryName(root)!;
        if (create) Directory.CreateDirectory(parent);
        CheckDirectory(parent);
        if (create) Directory.CreateDirectory(root);
        if (!Directory.Exists(root)) return path;
        CheckDirectory(root);
        string stamp = Path.Combine(path, Stamp);
        string identity = $"{job.Id:N}/{job.LibraryId}/{job.Number}/{job.SourceHash}";
        if (!Directory.Exists(path))
        {
            if (!create) return path;
            Directory.CreateDirectory(path);
            if (Inspect(path).Count != 0) throw new InvalidDataException("离线目录已占用。");
            using var writer = new StreamWriter(new FileStream(stamp, FileMode.CreateNew, FileAccess.Write, FileShare.None));
            writer.Write(identity);
        }
        else
        {
            CheckDirectory(path);
            // BITS keeps its own temporary file here while transferring. Only read the
            // ownership marker for control operations. Cleanup always uses full Inspect.
            var marker = pendingSystem ? new FileInfo(stamp) : Inspect(path).SingleOrDefault(f => f.Name == Stamp);
            if (marker is { Exists: false } || marker?.Attributes.HasFlag(FileAttributes.ReparsePoint) == true)
                throw new InvalidDataException("离线副本标记无效。");
            if (marker == null || marker.Length > 256 || File.ReadAllText(stamp) != identity)
                throw new InvalidDataException("找不到匹配的离线副本标记。");
        }
        return path;
    }

    public string SystemTarget(OfflineJob job, long? reserve = null)
    {
        if (!job.UseWindows) throw new InvalidDataException("本任务未授权 Windows 后台传输。");
        string folder = Folder(job, reserve.HasValue, pendingSystem: !reserve.HasValue && job.Transfer != null);
        if (!Directory.Exists(folder)) throw new InvalidDataException("系统下载目录不存在。");
        string path = Path.Combine(folder, "video.mp4");
        if (reserve is long size)
        {
            if (size is <= 0 or > OfflineTransfer.MaxEpisode || Inspect(folder).Any(f => f.Name != Stamp))
                throw new InvalidDataException("系统下载目录已占用或大小不正确。");
            Reserve(folder, size);
        }
        return path;
    }

    public string CompletedSystemFile(OfflineJob job)
    {
        string folder = Folder(job, false);
        var media = Inspect(folder).SingleOrDefault(f => f.Name == "video.mp4");
        if (media == null || media.Length != job.Transfer?.Bytes)
            throw new InvalidDataException("系统传输已失效或大小不符，请移除任务后重新下载。");
        return media.FullName;
    }

    internal void Reset(OfflineJob job)
    {
        string path = Folder(job, false);
        foreach (var file in Inspect(path).Where(f => f.Name != Stamp)) file.Delete();
    }

    internal static void Reserve(string folder, long bytes)
    {
        const long reserve = 256L * 1024 * 1024;
        var drive = new DriveInfo(Path.GetPathRoot(folder)!);
        if (drive.AvailableFreeSpace < bytes + reserve)
            throw new IOException("下载空间不足，请至少预留 256 MiB。");
    }

    public OfflineCopy? Inventory(Library library, OfflineJob job)
    {
        if (job.State != OfflineState.Ready || !library.Downloads.Contains(job)) return null;
        string path = Folder(job, false);
        if (!Directory.Exists(path)) return null;
        var files = Inspect(path);
        var videos = files.Where(f => f.Name is "video.mp4" or "local.m3u8").ToArray();
        if (videos.Length != 1) return null;
        var video = videos[0];
        var entry = job.Owner(library);
        return new(job, entry?.Show.Title ?? "已移除的作品", video.FullName, files.Sum(f => f.Length),
            entry?.Find(job.Number)?.Finished == true);
    }

    public void CheckDownloadTarget(Library library, OfflineJob job)
    {
        References(library, Path.Combine(root, job.Id.ToString("N")), null);
    }

    private static List<PlaySource> References(Library library, string folder, Episode? episode)
    {
        string prefix = folder + Path.DirectorySeparatorChar;
        bool Inside(string? source) => !string.IsNullOrEmpty(source) && Path.IsPathFullyQualified(source) &&
            Path.GetFullPath(source).StartsWith(prefix, StringComparison.OrdinalIgnoreCase);
        var attached = new List<PlaySource>();
        foreach (var current in library.Entries.SelectMany(e => e.Items))
        {
            if (Inside(current.Subtitle)) throw new InvalidDataException("其他文件正在使用此目录。");
            foreach (var source in current.Sources.Where(s => !s.Online && Inside(s.Address)))
            {
                if (current != episode || source.Label != Label || source.Rule != null ||
                    source.Address != Path.Combine(folder, "video.mp4") && source.Address != Path.Combine(folder, "local.m3u8"))
                    throw new InvalidDataException("该目录仍有其他本地引用，已保留文件。");
                attached.Add(source);
            }
        }
        return attached;
    }

    public void Remove(Library library, OfflineJob job, Action<Library> persist, Func<Entry, int, bool> playing)
    {
        int index = library.Downloads.IndexOf(job);
        if (index < 0) return;
        string folder = Folder(job, false);
        var entry = job.Owner(library);
        if (entry != null && playing(entry, job.Number)) throw new InvalidDataException("正在播放本集，请稍后再移除。");
        var episode = entry?.Find(job.Number);
        var attached = References(library, folder, episode);
        var originals = episode?.Sources.ToArray();
        var owned = Directory.Exists(folder) ? Inspect(folder) : [];
        library.Downloads.RemoveAt(index);
        try
        {
            foreach (var source in attached) episode!.Sources.Remove(source);
            entry?.Describe();
            persist(library);
        }
        catch
        {
            library.Downloads.Insert(index, job);
            if (episode != null)
            {
                episode.Sources.Clear();
                episode.Sources.AddRange(originals!);
                entry!.Describe();
            }
            throw;
        }
        if (owned.Count == 0) return;
        try
        {
            // Clear only the verified inventory. New or unknown files are never recursively removed.
            // Saving may take time. Check ownership and directory contents again before touching any file.
            var current = Inspect(Folder(job, false));
            if (owned.Count != current.Count || !owned.Select(f => (f.Name, f.Length, f.LastWriteTimeUtc))
                .ToHashSet().SetEquals(current.Select(f => (f.Name, f.Length, f.LastWriteTimeUtc))))
                throw new InvalidDataException("离线目录已变化，未移除文件。");
            foreach (var file in owned.OrderBy(f => f.Name == Stamp)) file.Delete();
            Directory.Delete(folder);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException)
        {
            // Keep a visible cleanup task if Windows still holds any of the files.
            job.State = OfflineState.Failed;
            job.Error = "文件仍被占用，请稍后再次移除。";
            library.Downloads.Insert(index, job);
            persist(library);
            throw;
        }
    }
}
