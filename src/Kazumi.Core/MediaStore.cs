using System.Security.Cryptography;

namespace Kazumi.Core;

public sealed partial class Library
{
    public List<MediaCopy> MediaCopies { get; set; } = [];
}

public sealed record CopyPart(string Extension, long Bytes, string Hash)
{
    internal bool Valid(bool video) => Extension is { Length: > 1 and <= 5 } && Extension[0] == '.' &&
        Extension.Skip(1).All(char.IsAsciiLetterOrDigit) &&
        (video ? MediaImport.IsVideo("video" + Extension) : Extension is ".srt" or ".vtt" or ".ass" or ".ssa") &&
        Bytes is >= 0 and <= (long.MaxValue / 4) && Hash is { Length: 64 } && Hash.All(char.IsAsciiHexDigit);
}

public sealed record MediaCopy(Guid Id, string Original, CopyPart Video, string? OriginalSubtitle, CopyPart? Subtitle)
{
    [System.Text.Json.Serialization.JsonIgnore] public long Size => Video.Bytes + (Subtitle?.Bytes ?? 0);
    internal bool Valid => Id != Guid.Empty && !string.IsNullOrWhiteSpace(Original) &&
        Path.IsPathFullyQualified(Original) && Video?.Valid(true) == true &&
        (Subtitle == null ? OriginalSubtitle == null : Subtitle.Valid(false) &&
            OriginalSubtitle != null && Path.IsPathFullyQualified(OriginalSubtitle));
}

public sealed record CopyRequest(string Video, string? Subtitle);
public sealed record CopyEstimate(long Required, long Available);
public sealed record FileCopyProgress(string Name, long Done, long Total);

/// <summary>Only files created inside Media/{id} may be released. Imported paths are read-only.</summary>
public sealed class MediaStore(string dataRoot)
{
    public const string Label = "媒体库副本";
    private const string Owner = "owner.txt";
    private const long Reserve = 256L * 1024 * 1024;
    private readonly string data = Path.GetFullPath(dataRoot);
    private string Root => Path.Combine(data, "Media");
    private static readonly StringComparer Paths = StringComparer.OrdinalIgnoreCase;
    private string Folder(Guid id) => Path.Combine(Root, id.ToString("N"));
    private static string Stamp(MediaCopy item) => $"{item.Id:N}/{item.Video.Hash}/{item.Subtitle?.Hash}";
    public string Video(MediaCopy item)
    {
        if (!item.Valid) throw new InvalidDataException("副本记录不完整。");
        return Path.Combine(Folder(item.Id), "video" + item.Video.Extension);
    }
    public string? Subtitle(MediaCopy item) => item.Valid && item.Subtitle != null ?
        Path.Combine(Folder(item.Id), "caption" + item.Subtitle.Extension) : null;

    private static void Plain(string folder)
    {
        if ((File.GetAttributes(folder) & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("副本目录中有链接，已停止操作。");
    }

    private void RootReady()
    {
        Directory.CreateDirectory(data);
        Plain(data);
        Directory.CreateDirectory(Root);
        Plain(Root);
    }

    public bool ManagedPath(string path)
    {
        if (!Path.IsPathFullyQualified(path)) return false;
        string full = Path.GetFullPath(path);
        return full.StartsWith(Root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) ||
            full.StartsWith(Path.Combine(data, "Offline") + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
    }

    private FileInfo Input(string path, bool video)
    {
        string ext = Path.GetExtension(path).ToLowerInvariant();
        if (!Path.IsPathFullyQualified(path) || ManagedPath(path) ||
            !(video ? MediaImport.IsVideo(path) : ext is ".srt" or ".ass" or ".ssa" or ".vtt"))
            throw new InvalidDataException("请选择原始视频或字幕，不能重复复制应用内文件。");
        var file = new FileInfo(path);
        if (!file.Exists || (file.Attributes & FileAttributes.ReparsePoint) != 0)
            throw new InvalidDataException("文件不存在或是链接，请重新选择。");
        return file;
    }

    public CopyEstimate Estimate(IReadOnlyList<CopyRequest> requests)
    {
        long bytes = 0;
        foreach (var request in requests)
        {
            bytes = checked(bytes + Input(request.Video, true).Length);
            if (request.Subtitle != null) bytes = checked(bytes + Input(request.Subtitle, false).Length);
        }
        long free = new DriveInfo(Path.GetPathRoot(data)!).AvailableFreeSpace;
        return new(bytes, Math.Max(0, free - Reserve));
    }

    private sealed record Receipt(string File, long Bytes, DateTime Modified)
    {
        internal static Receipt From(FileInfo info) => new(info.FullName, info.Length, info.LastWriteTimeUtc);
    }

    private List<Receipt> Inventory(MediaCopy item)
    {
        var video = Video(item);
        var subtitle = Subtitle(item);
        string folder = Folder(item.Id);
        Plain(data);
        if (!Directory.Exists(Root)) return [];
        Plain(Root);
        if (!Directory.Exists(folder)) return [];
        Plain(folder);
        var verified = new List<Receipt>();
        string marker = Path.Combine(folder, Owner);
        foreach (var entry in new DirectoryInfo(folder).EnumerateFileSystemInfos())
        {
            if (entry is not FileInfo file || (file.Attributes & FileAttributes.ReparsePoint) != 0 ||
                !(file.FullName == video || file.FullName == subtitle || file.FullName == marker))
                throw new InvalidDataException("副本目录含有其他文件或链接，未执行清理。");
            verified.Add(Receipt.From(file));
        }
        if (!verified.Any(f => f.File == marker && f.Bytes < 256) || File.ReadAllText(marker) != Stamp(item))
            throw new InvalidDataException("无法确认副本归属，未执行清理。");
        return verified.OrderBy(r => r.File == marker).ThenBy(r => r.File, Paths).ToList();
    }

    private void DeleteOwned(MediaCopy item, List<Receipt> snapshot)
    {
        if (!Inventory(item).SequenceEqual(snapshot)) throw new InvalidDataException("副本已变化，未执行清理。");
        if (snapshot.Count == 0) return;
        foreach (var file in snapshot) File.Delete(file.File);
        Directory.Delete(Folder(item.Id));
    }

    public sealed class Batch : IDisposable
    {
        private readonly MediaStore files;
        private readonly Dictionary<string, (MediaCopy Item, List<Receipt> Inventory)> staged = new(Paths);
        private bool done;
        internal Batch(MediaStore files) => this.files = files;
        internal void Track(MediaCopy copy) => staged.Add(copy.Original, (copy, files.Inventory(copy)));
        public IEnumerable<MediaCopy> Copies => staged.Values.Select(x => x.Item);

        internal Episode Bind(Episode row)
        {
            if (done || !staged.TryGetValue(row.Source, out var result) ||
                !Paths.Equals(row.Subtitle, result.Item.OriginalSubtitle) ||
                !files.Inventory(result.Item).SequenceEqual(result.Inventory))
                throw new InvalidDataException("导入清单或副本已变化，请重新核对。");
            row.Add(new(files.Video(result.Item), Label), true);
            row.Subtitle = files.Subtitle(result.Item);
            return row;
        }

        internal void Committed() => done = true;
        public void Dispose()
        {
            if (done) return;
            done = true;
            foreach (var pair in staged.Values)
            {
                try { files.DeleteOwned(pair.Item, pair.Inventory); }
                catch (Exception e) when (e is IOException or InvalidDataException or UnauthorizedAccessException) { }
            }
        }
    }

    public async Task<Batch> StageAsync(IReadOnlyList<CopyRequest> requests, IProgress<FileCopyProgress>? progress, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        requests = requests.ToArray();
        if (requests.Count == 0 || requests.DistinctBy(r => r.Video, Paths).Count() != requests.Count)
            throw new InvalidDataException("请核对导入文件。");
        var estimate = Estimate(requests);
        if (estimate.Required > estimate.Available) throw new InvalidDataException("空间不足，请至少预留 256 MiB。");
        RootReady();
        long copied = 0;
        byte[] block = new byte[256 * 1024];
        var batch = new Batch(this);
        try
        {
            foreach (var request in requests)
            {
                ct.ThrowIfCancellationRequested();
                Guid id = Guid.NewGuid();
                string folder = Folder(id);
                if (Directory.Exists(folder)) throw new IOException("副本目录冲突。");
                Directory.CreateDirectory(folder);
                Plain(folder);
                var created = new List<string>();
                try
                {
                    async Task<CopyPart> Copy(string path, bool video)
                    {
                        var input = Input(path, video);
                        var ext = input.Extension.ToLowerInvariant();
                        string target = Path.Combine(folder, (video ? "video" : "caption") + ext);
                        await using var reader = new FileStream(input.FullName, FileMode.Open, FileAccess.Read,
                            FileShare.Read, block.Length, FileOptions.Asynchronous | FileOptions.SequentialScan);
                        if (reader.Length != input.Length || reader.Length > estimate.Required - copied)
                            throw new InvalidDataException("导入文件已变化，请重新核对。");
                        await using var writer = new FileStream(target, FileMode.CreateNew, FileAccess.Write,
                            FileShare.None, block.Length, FileOptions.Asynchronous | FileOptions.SequentialScan);
                        created.Add(target);
                        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
                        int count;
                        while ((count = await reader.ReadAsync(block, ct).ConfigureAwait(false)) > 0)
                        {
                            ct.ThrowIfCancellationRequested();
                            hash.AppendData(block, 0, count);
                            await writer.WriteAsync(block.AsMemory(0, count), ct).ConfigureAwait(false);
                            copied += count;
                            if (writer.Position == reader.Length || writer.Position % (4 * 1024 * 1024) == 0)
                                progress?.Report(new(input.Name, copied, estimate.Required));
                        }
                        writer.Flush(true);
                        if (writer.Length != input.Length) throw new IOException("未能完整复制。");
                        return new(ext, writer.Length, Convert.ToHexString(hash.GetHashAndReset()));
                    }
                    var video = await Copy(request.Video, true).ConfigureAwait(false);
                    var subtitle = request.Subtitle == null ? null : await Copy(request.Subtitle, false).ConfigureAwait(false);
                    var item = new MediaCopy(id, request.Video, video, request.Subtitle, subtitle);
                    string marker = Path.Combine(folder, Owner);
                    using (var writer = new StreamWriter(new FileStream(marker, FileMode.CreateNew, FileAccess.Write, FileShare.None)))
                    {
                        created.Add(marker);
                        writer.Write(Stamp(item));
                    }
                    ct.ThrowIfCancellationRequested();
                    batch.Track(item);
                }
                catch
                {
                    try
                    {
                        Plain(data); Plain(Root); Plain(folder);
                        foreach (string file in created)
                            if (File.Exists(file) && (File.GetAttributes(file) & FileAttributes.ReparsePoint) == 0) File.Delete(file);
                        Directory.Delete(folder);
                    }
                    catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException) { }
                    throw;
                }
            }
            if (copied != estimate.Required) throw new InvalidDataException("复制时源文件大小已变化，请重试。");
            ct.ThrowIfCancellationRequested();
            return batch;
        }
        catch { batch.Dispose(); throw; }
    }

    // Read potentially large files on a worker. Once the check finishes we re-resolve all
    // live references and the last-write receipts on the owning dispatcher.
    private async Task<List<Receipt>> VerifyOwnedAsync(MediaCopy item, CancellationToken ct)
    {
        var files = Inventory(item);
        foreach (var file in files)
        {
            if (Path.GetFileName(file.File) == Owner) continue;
            var part = file.File == Video(item) ? item.Video : item.Subtitle!;
            await using var reader = new FileStream(file.File, FileMode.Open, FileAccess.Read, FileShare.Read,
                256 * 1024, FileOptions.Asynchronous | FileOptions.SequentialScan);
            if (file.Bytes != part.Bytes ||
                Convert.ToHexString(await SHA256.HashDataAsync(reader, ct).ConfigureAwait(false)) != part.Hash)
                throw new InvalidDataException("副本已被其他文件替换，已停止移除。");
        }
        return files;
    }

    private static bool Refers(string? path, string? file) => file != null && !string.IsNullOrWhiteSpace(path) &&
        Path.IsPathFullyQualified(path) && Paths.Equals(Path.GetFullPath(path), file);

    public async Task RemoveAsync(Library library, MediaCopy item, Action<Library> persist,
        Func<Entry, int, bool> playing, CancellationToken ct)
    {
        if (!library.MediaCopies.Contains(item)) throw new InvalidDataException("副本记录已更新。");
        var inventory = await Task.Run(() => VerifyOwnedAsync(item, ct), ct);
        ct.ThrowIfCancellationRequested();
        int index = library.MediaCopies.IndexOf(item);
        if (index < 0 || !inventory.SequenceEqual(Inventory(item))) throw new InvalidDataException("副本已变化，请重试。");
        var video = Video(item);
        var caption = Subtitle(item);
        var edits = (from entry in library.Entries
                     from ep in entry.Items
                     where ep.Sources.Any(s => !s.Online && Refers(s.Address, video)) || Refers(ep.Subtitle, caption)
                     select (entry, ep, sources: ep.Sources.ToArray(), ep.Subtitle, entry.SourceName)).ToArray();
        if (edits.Any(e => playing(e.entry, e.ep.Number))) throw new InvalidDataException("请先关闭正在播放这一集的播放器。");
        if (edits.Any(e => e.sources.Any(s => !s.Online && Refers(s.Address, video) && s.Label != Label)) ||
            edits.Count(e => e.sources.Any(s => !s.Online && Refers(s.Address, video))) > 1 ||
            edits.Count(e => Refers(e.Subtitle, caption)) > 1)
            throw new InvalidDataException("副本仍被其他来源引用。请先解除对应绑定。");
        try
        {
            foreach (var edit in edits)
            {
                edit.ep.Sources.RemoveAll(s => !s.Online && Refers(s.Address, video) && s.Label == Label);
                if (Refers(edit.Subtitle, caption)) edit.ep.Subtitle = item.OriginalSubtitle;
                edit.entry.Describe();
            }
            library.MediaCopies.RemoveAt(index);
            persist(library);
        }
        catch
        {
            foreach (var edit in edits)
            {
                edit.ep.Sources.Clear();
                edit.ep.Sources.AddRange(edit.sources);
                edit.ep.Subtitle = edit.Subtitle;
                edit.entry.SourceName = edit.SourceName;
            }
            if (!library.MediaCopies.Contains(item)) library.MediaCopies.Insert(index, item);
            throw;
        }
        try { DeleteOwned(item, inventory); }
        catch
        {
            // A file may have become busy. Keep an entry so the user can retry, even
            // if a partial delete already made one of the files unavailable.
            library.MediaCopies.Insert(index, item);
            persist(library);
            throw;
        }
    }

    public bool CanRelink(PlaySource source) => !source.Online && source.Rule == null &&
        source.Label != Label && source.Label != OfflineFiles.Label && !ManagedPath(source.Address);

    public void Relink(Library library, Entry entry, Episode episode, PlaySource source, string path,
        Action<Library> persist, Func<Entry, int, bool> playing)
    {
        int index = episode.Sources.IndexOf(source);
        if (index < 0 || !library.Entries.Contains(entry) || !entry.Items.Contains(episode) || !CanRelink(source))
            throw new InvalidDataException("此来源已经变化，请重新选择。");
        if (playing(entry, episode.Number)) throw new InvalidDataException("请先关闭正在播放这一集的播放器。");
        string target = Input(path, true).FullName;
        if (episode.Sources.Any(s => !s.Online && Refers(s.Address, target)))
            throw new InvalidDataException("此文件已经绑定到当前剧集。");
        episode.Sources[index] = source with { Address = target };
        try { persist(library); }
        catch { episode.Sources[index] = source; throw; }
    }
}
