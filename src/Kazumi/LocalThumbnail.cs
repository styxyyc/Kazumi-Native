using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media.Imaging;

namespace Kazumi;

/// <summary>Request a still from the Windows thumbnail provider. Never send a local name to a media service.</summary>
internal static class LocalThumbnail
{
    private static readonly SemaphoreSlim Slots = new(2);
    private static readonly Dictionary<string,WeakReference<BitmapSource>> Frames = new(StringComparer.OrdinalIgnoreCase);

    public static async Task<BitmapSource?> LoadAsync(string path)
    {
        if (!Path.IsPathFullyQualified(path) || path.StartsWith(@"\\", StringComparison.Ordinal)) return null;
        if (Frames.TryGetValue(path, out var previous) && previous.TryGetTarget(out var bitmap)) return bitmap;
        await Slots.WaitAsync();
        try
        {
            var image = await Task.Run(() => Extract(path));
            if (Frames.Count >= 160) Frames.Clear();
            if (image != null) Frames[path] = new(image);
            return image;
        }
        finally { Slots.Release(); }
    }

    private static BitmapSource? Extract(string path)
    {
        if (!File.Exists(path)) return null;
        var iid = typeof(IShellItemImageFactory).GUID;
        IShellItemImageFactory? item = null;
        nint handle = 0;
        try
        {
            if (SHCreateItemFromParsingName(path,0,ref iid,out item) < 0) return null;
            const uint ThumbnailOnly = 8;
            if (item.GetImage(new SizeI(1024,576),ThumbnailOnly,out handle) < 0 || handle == 0) return null;
            var b = Imaging.CreateBitmapSourceFromHBitmap(handle,0,Int32Rect.Empty,BitmapSizeOptions.FromEmptyOptions());
            b.Freeze();
            return b;
        }
        catch (Exception e) when (e is COMException or ArgumentException or InvalidOperationException or NotSupportedException)
        { return null; }
        finally
        {
            if (handle != 0) DeleteObject(handle);
            if (item != null) Marshal.ReleaseComObject(item);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private readonly struct SizeI(int width,int height)
    {
        public readonly int Width = width, Height = height;
    }
    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IShellItemImageFactory
    {
        [PreserveSig] int GetImage(SizeI size, uint flags, out nint handle);
    }
    [DllImport("shell32.dll",CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHCreateItemFromParsingName(string path,nint bind,ref Guid iid,
        [MarshalAs(UnmanagedType.Interface)] out IShellItemImageFactory item);
    [DllImport("gdi32.dll")]
    private static extern bool DeleteObject(nint handle);
}
