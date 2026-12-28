using System.Security.Cryptography;
using System.Text;
using System.Windows.Media.Imaging;

namespace Kazumi;

/// <summary>Size-specific frozen bitmaps in memory, original HTTPS artwork on disk.</summary>
public sealed class ArtworkCache(string cacheRoot)
{
    private const int MiB = 1024 * 1024;
    private const int MaxFile = 12 * MiB, MaxMemory = 96 * MiB, MaxDisk = 192 * MiB;
    private static readonly HttpClient Client = new(new SocketsHttpHandler
    {
        UseCookies = false,
        PooledConnectionLifetime = TimeSpan.FromMinutes(10)
    })
    {
        Timeout = TimeSpan.FromSeconds(15),
        MaxResponseContentBufferSize = MaxFile
    };

    static ArtworkCache() =>
        Client.DefaultRequestHeaders.UserAgent.ParseAdd(BuildInfo.UserAgent);

    private readonly record struct Key(string Url, int Width);
    private sealed record Entry(Key Key, BitmapSource Image, long Bytes);
    private readonly Dictionary<Key, LinkedListNode<Entry>> _images = [];
    private readonly LinkedList<Entry> _lru = [];
    private readonly Dictionary<string, (int Width, Task<BitmapSource?> Work)> _pending = [];
    private readonly SemaphoreSlim _workers = new(5);
    private readonly SemaphoreSlim _backdrops = new(1);
    private readonly Lock _disk = new();
    private readonly Lock _memory = new();
    private readonly string _directory = Path.Combine(cacheRoot, "artwork");
    private long _used;
    private long _nextTrim;

    public void ClearMemory()
    {
        lock (_memory)
        {
            _images.Clear();
            _lru.Clear();
            _used = 0;
        }
    }

    public Task<BitmapSource?> GetAsync(string url, int width, bool backdrop = false)
    {
        if (width <= 0 || string.IsNullOrWhiteSpace(url)) return Task.FromResult<BitmapSource?>(null);
        var key = new Key(url, Math.Min(width, 2560));
        lock (_memory)
        {
            if (_images.TryGetValue(key, out var hit))
            {
                _lru.Remove(hit);
                _lru.AddFirst(hit);
                return Task.FromResult<BitmapSource?>(hit.Value.Image);
            }
            // Serialize different sizes of the same cover so the original is only downloaded once.
            if (_pending.TryGetValue(url, out var current))
                return current.Width >= key.Width ? current.Work : ResizeAfterAsync(key, current.Work, backdrop);

            var work = Task.Run(() => LoadAsync(key, backdrop));
            _pending[url] = (key.Width, work);
            return work;
        }
    }

    private async Task<BitmapSource?> ResizeAfterAsync(Key key, Task<BitmapSource?> current, bool backdrop)
    {
        if (await current.ConfigureAwait(false) is null && !backdrop) return null;
        return await GetAsync(key.Url, key.Width, backdrop).ConfigureAwait(false);
    }

    private async Task<BitmapSource?> LoadAsync(Key key, bool backdrop)
    {
        var workers = backdrop ? _backdrops : _workers;
        await workers.WaitAsync().ConfigureAwait(false);
        try
        {
            if (!Uri.TryCreate(key.Url, UriKind.Absolute, out var uri)) return null;
            if (uri.IsFile && !uri.IsUnc) return ReadFile(uri.LocalPath, key, cached: false);
            if (uri.Scheme != Uri.UriSchemeHttps || uri.UserInfo.Length != 0) return null;

            string CacheFile(string url) => Path.Combine(_directory,
                Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(url))) + ".img");
            string path = CacheFile(key.Url);
            if (ReadFile(path, key, cached: true) is { } cached) return cached;

            // Keep the full-size disk cache authoritative across upgrades. A small
            // tile has its own URL so it can never replace a later, larger artwork.
            if (key.Width <= 400 && CatalogNetwork.CoverThumbnail(uri) is { } thumb)
            {
                string small = CacheFile(thumb.AbsoluteUri);
                if (ReadFile(small, key, cached:true) is { } bitmap) return bitmap;
                if (await DownloadAsync(thumb, key, small, false).ConfigureAwait(false) is { } tile) return tile;
            }
            return await DownloadAsync(uri,key,path,backdrop).ConfigureAwait(false);
        }
        catch (Exception)
        {
            // Codec failures, network errors and inaccessible files all use the caller's placeholder.
            return null;
        }
        finally
        {
            lock (_memory) _pending.Remove(key.Url);
            workers.Release();
        }
    }

    private async Task<BitmapSource?> DownloadAsync(Uri uri, Key key, string path, bool backdrop)
    {
        var mode = CatalogNetwork.Images;
        var choices = CatalogNetwork.ArtCandidates(uri, mode);
        foreach (var address in choices)
        {
            bool first = choices.Length == 2 && address == choices[0];
            try
            {
                double seconds = choices.Length == 1 ? (backdrop ? 4 : 15) : address != uri ? 9 : first ? 2.5 : 5;
                using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(seconds));
                using var request = new HttpRequestMessage(HttpMethod.Get, address);
                using var response = await CatalogNetwork.SendAsync(Client, request, PublicRequest.Artwork, deadline.Token).ConfigureAwait(false);
                response.EnsureSuccessStatusCode();
                if (response.Content.Headers.ContentType?.MediaType is "text/html" or "application/json" or "text/plain") continue;
                var bytes = await response.Content.ReadAsByteArrayAsync(deadline.Token).ConfigureAwait(false);
                using var source = new MemoryStream(bytes, writable: false);
                if (Decode(source, key, bytes.Length) is not { } image) continue;
                if (mode == ImageRoute.Automatic && choices.Length == 2 && !first)
                    CatalogNetwork.ArtworkSucceeded(address != uri);
                Save(path, bytes);
                return image;
            }
            catch (Exception ex) when (ex is HttpRequestException or OperationCanceledException or IOException or NotSupportedException or
                FormatException or InvalidOperationException or ArgumentException or System.Runtime.InteropServices.COMException)
            {
                // The first returning valid bitmap wins. Never cache an error page.
            }
        }
        return null;
    }

    private BitmapSource? ReadFile(string path, Key key, bool cached)
    {
        try
        {
            if (!File.Exists(path)) return null;
            using var file = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var image = Decode(file, key, 0);
            if (cached && image is not null)
            {
                try { File.SetLastWriteTimeUtc(path, DateTime.UtcNow); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
            }
            return image;
        }
        catch (Exception)
        {
            // A damaged disk entry can be refreshed from the network.
            return null;
        }
    }

    private BitmapSource? Decode(Stream source, Key key, int retained)
    {
        if (source.Length is <= 0 or > MaxFile) return null;
        var frame = BitmapFrame.Create(source, BitmapCreateOptions.DelayCreation, BitmapCacheOption.None);
        int w = frame.PixelWidth, h = frame.PixelHeight;
        if (w is <= 0 or > 12000 || h is <= 0 or > 12000 || (long)w * h > 32_000_000) return null;
        source.Position = 0;
        var image = new BitmapImage();
        image.BeginInit();
        image.CacheOption = BitmapCacheOption.OnLoad;
        image.StreamSource = source;
        if ((long)Math.Min(key.Width, w) * h > 3200L * w)
            image.DecodePixelHeight = 3200;
        else
            image.DecodePixelWidth = Math.Min(key.Width, w);
        image.EndInit();
        image.Freeze();

        long weight = retained + (long)image.PixelWidth * image.PixelHeight * Math.Max(4, (image.Format.BitsPerPixel + 7) / 8);
        lock (_memory)
        {
            _images[key] = _lru.AddFirst(new Entry(key, image, weight));
            _used += weight;
            while ((_used > MaxMemory || _images.Count > 256) && _lru.Last is { } last)
            {
                _used -= last.Value.Bytes;
                _images.Remove(last.Value.Key);
                _lru.RemoveLast();
            }
        }
        return image;
    }

    private void Save(string path, byte[] bytes)
    {
        lock (_disk)
        {
            try
            {
                var dir = Directory.CreateDirectory(_directory);
                var temp = $"{path}.{Guid.NewGuid():N}.tmp";
                try
                {
                    File.WriteAllBytes(temp, bytes);
                    File.Move(temp, path, overwrite: true);
                }
                finally { File.Delete(temp); }

                // Avoid enumerating and sorting a large directory for every cover on the same shelf.
                if (Environment.TickCount64 < _nextTrim) return;
                _nextTrim = Environment.TickCount64 + 15_000;
                long size = 0;
                foreach (var file in dir.EnumerateFiles("*.img").OrderByDescending(f => f.LastWriteTimeUtc))
                    if (CacheInventory.Managed(CacheArea.Artwork, file) && (size += file.Length) > MaxDisk) file.Delete();
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                // Persistence is optional, including on a read-only volume.
            }
        }
    }
}
