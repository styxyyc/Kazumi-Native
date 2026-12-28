using System.Runtime.InteropServices;
using LibVLCSharp.Shared;

namespace Kazumi;

/// <summary>
/// Place each online decoder under its own native child window. A hidden decoder can be
/// promoted without reopening the URL and a stalled input can close off the UI thread.
/// </summary>
internal sealed class NativeVideoSlot
{
    private const uint Child = 0x40000000, ClipChildren = 0x02000000, ClipSiblings = 0x04000000;
    private const uint NoActivate = 0x0010, NoZOrder = 0x0004, ShowWindow = 0x0040, HideWindow = 0x0080;
    private const uint NoSize = 0x0001, NoMove = 0x0002;
    private readonly nint handle;
    private int width, height;
    private bool retired;
    internal nint Parent { get; }

    private NativeVideoSlot(nint parent, nint hwnd, Rect bounds)
    {
        Parent = parent;
        handle = hwnd;
        width = bounds.Right;
        height = bounds.Bottom;
    }

    internal static NativeVideoSlot? Create(nint parent, MediaPlayer player)
    {
        if (parent == 0 || !GetClientRect(parent, out var area) || area.Right < 1 || area.Bottom < 1) return null;
        // SS_BLACKRECT, WS_EX_NOPARENTNOTIFY. The HWND stays hidden until explicitly shown.
        nint child = CreateWindowExW(4, "STATIC", "", Child | ClipChildren | ClipSiblings | 4,
            0, 0, area.Right, area.Bottom, parent, 0, 0, 0);
        if (child == 0) return null;
        try
        {
            player.Hwnd = child;
            return new(parent, child, area);
        }
        catch { DestroyWindow(child); throw; }
    }

    internal bool Fit(bool show = false)
    {
        if (retired || !GetClientRect(Parent, out var area) || area.Right < 1 || area.Bottom < 1) return false;
        if (!show && width == area.Right && height == area.Bottom) return true;
        if (!SetWindowPos(handle, 0, 0, 0, area.Right, area.Bottom, NoActivate | (show ? ShowWindow : NoZOrder))) return false;
        width = area.Right;
        height = area.Bottom;
        return true;
    }

    internal async Task RetireAsync(LibVLC engine, MediaPlayer player, Media media)
    {
        if (retired) return;
        retired = true;
        // Never mute the Windows session shared by the replacement decoder.
        if (player.IsPlaying && player.CanPause) player.SetPause(true);
        SetWindowPos(handle, 0, 0, 0, 0, 0, NoActivate | NoMove | NoSize | NoZOrder | HideWindow);
        // Keep the render child alive beyond its WPF owner until libVLC finishes Stop().
        nint messages = new(-3);
        SetParent(handle, messages);
        try
        {
            await Task.Run(() =>
            {
                using (engine)
                using (media)
                using (player)
                    player.Stop();
            });
        }
        catch (Exception e) when (e is VLCException or InvalidOperationException) { }
        finally
        {
            // Back on the creating dispatcher. If the parent was already destroyed, do nothing.
            var parent = GetParent(handle);
            if (parent == messages || parent == Parent) DestroyWindow(handle);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern nint CreateWindowExW(uint exStyle, string className, string title, uint style,
        int x, int y, int width, int height, nint parent, nint menu, nint instance, nint param);
    [DllImport("user32.dll")]
    private static extern bool GetClientRect(nint hwnd, out Rect area);
    [DllImport("user32.dll")]
    private static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int width, int height, uint flags);
    [DllImport("user32.dll")]
    private static extern nint SetParent(nint hwnd, nint parent);
    [DllImport("user32.dll")]
    private static extern nint GetParent(nint hwnd);
    [DllImport("user32.dll")]
    private static extern bool DestroyWindow(nint hwnd);
}
