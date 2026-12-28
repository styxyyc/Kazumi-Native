using System.Text;
using System.Text.Json;

namespace Kazumi.Core;

public sealed record RuleDirectory(List<RuleVersion> Items, int Skipped, string Host, DateTime? SavedUtc);

public sealed partial class RuleBookRepository
{
    // Only cache metadata for the default repository. Never use a cached list to install files.
    public async Task<RuleDirectory> BrowseAsync(string dataRoot, CancellationToken ct)
    {
        var folder = Path.Combine(dataRoot, "bangumi");
        var path = Path.Combine(folder, "rules-index.json");
        bool standard = Root.AbsoluteUri == Default;
        RuleDirectory live;
        try
        {
            live = await LiveIndexAsync(ct).ConfigureAwait(false);
        }
        catch (Exception e) when (standard && !ct.IsCancellationRequested &&
            e is HttpRequestException or OperationCanceledException or IOException or InvalidDataException)
        {
            if (await SnapshotAsync(path, ct).ConfigureAwait(false) is { } saved) return saved;
            throw;
        }
        if (standard && live.Skipped == 0)
        {
            string temp = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                var bytes = JsonSerializer.SerializeToUtf8Bytes(live.Items, JsonSerializerOptions.Web);
                if (bytes.Length > RuleDraft.MaxInputBytes) return live;
                Directory.CreateDirectory(folder);
                await File.WriteAllBytesAsync(temp, bytes, ct).ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();
                File.Move(temp, path, true);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            finally
            {
                try { File.Delete(temp); }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            }
        }
        return live;
    }

    private static async Task<RuleDirectory?> SnapshotAsync(string path, CancellationToken ct)
    {
        try
        {
            var file = new FileInfo(path);
            if (!file.Exists || file.Length > RuleDraft.MaxInputBytes ||
                file.Attributes.HasFlag(FileAttributes.ReparsePoint)) return null;
            var age = DateTime.UtcNow - file.LastWriteTimeUtc;
            if (age < TimeSpan.Zero || age > TimeSpan.FromDays(7)) return null;
            var bytes = await File.ReadAllBytesAsync(path, ct).ConfigureAwait(false);
            var items = ParseIndex(Utf8.GetString(bytes), out int skipped);
            return items.Count == 0 || skipped > 0 ? null : new(items, 0, "", file.LastWriteTimeUtc);
        }
        catch (Exception e) when (e is InvalidDataException or IOException or UnauthorizedAccessException or DecoderFallbackException)
        { return null; }
    }
}
