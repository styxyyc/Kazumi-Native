using System.Text.Json;
using System.Text.Json.Serialization;

namespace Kazumi.Core;

public sealed partial class Library
{
    // Local snapshot ID only. This property is not part of the Apple v1 exchange format.
    [JsonInclude] internal Guid SavedRevision { get; set; }
}

public sealed partial class LibraryStore
{
    private const long CheckpointThreshold = 256 * 1024;
    private Guid checkpointRevision;
    private (int Id,int Number)? savedEpisode;
    private string ProgressPath => path + ".progress";

    private sealed record Checkpoint(Guid Revision, int Id, int Number, long Position,
        long Duration, bool Finished, DateTimeOffset Time);

    // One small record for the active player. The first decoded frame, a new
    // episode, changed settings and a normal close still write the full library.
    public void SavePlayback(Library state, Entry entry, Episode episode)
    {
        var identity = (entry.LibraryId,episode.Number);
        if (checkpointRevision == Guid.Empty || checkpointRevision != state.SavedRevision ||
            (savedEpisode != null && identity != savedEpisode.Value) || !state.Entries.Contains(entry) ||
            entry.Current != episode || episode.Updated is not { } time || entry.Watched != time ||
            !File.Exists(path))
        {
            Save(state);
            return;
        }
        var mark = new Checkpoint(checkpointRevision,identity.LibraryId,identity.Number,
            episode.Position,episode.Duration,episode.Finished,time);
        var temporary = ProgressPath + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new FileStream(temporary,FileMode.CreateNew,FileAccess.Write,FileShare.None))
            {
                JsonSerializer.Serialize(stream,mark);
                stream.Flush(true);
            }
            File.Move(temporary,ProgressPath,true);
            savedEpisode = identity;
        }
        finally { DeleteIfPresent(temporary); }
    }

    private static void DeleteIfPresent(string file)
    {
        try { if (File.Exists(file)) File.Delete(file); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }

    private Library RestorePlayback(Library state)
    {
        checkpointRevision = new FileInfo(path).Length >= CheckpointThreshold ? state.SavedRevision : Guid.Empty;
        savedEpisode = null;
        if (checkpointRevision == Guid.Empty || !File.Exists(ProgressPath)) return state;
        try
        {
            using var stream = File.OpenRead(ProgressPath);
            if (stream.Length is < 1 or > 1024) return state;
            var mark = JsonSerializer.Deserialize<Checkpoint>(stream);
            if (mark == null || mark.Revision != checkpointRevision || mark.Time == default ||
                mark.Position < 0 || mark.Duration < 0 || mark.Duration > 0 && mark.Position > mark.Duration) return state;
            var entry = state.Entries.FirstOrDefault(e => e.LibraryId == mark.Id);
            if (entry?.Find(mark.Number) is not { } episode || entry.Watched > mark.Time || episode.Updated > mark.Time) return state;
            episode.Position = mark.Position;
            episode.Duration = mark.Duration;
            episode.Finished = mark.Finished;
            entry.Watched = episode.Updated = entry.Modified = mark.Time;
            entry.LastNumber = mark.Number;
            if (entry.Status == WatchStatus.Wish && (mark.Position > 0 || mark.Finished)) entry.Status = WatchStatus.Watching;
            savedEpisode = (mark.Id,mark.Number);
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
        {
            // The primary document remains valid even if a checkpoint cannot be read.
        }
        return state;
    }
}
