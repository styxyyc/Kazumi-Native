using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;

namespace Kazumi;

public partial class PlayerWindow
{
    private enum TouchMode { Idle, Tap, Seeking, Holding, Pinching, Ignore }

    private readonly Dictionary<int, Point> contacts = [];
    private readonly DispatcherTimer holdTimer = new() { Interval = TimeSpan.FromMilliseconds(480) };
    private readonly DispatcherTimer tapTimer = new() { Interval = TimeSpan.FromMilliseconds(305) };
    private TouchMode touchMode;
    private Point touchStart, lastTap;
    private long touchAt, touchPosition, touchTarget, lastTapAt;
    private bool secondTap;
    private double pinchStart;
    private bool TouchSeeking => touchMode == TouchMode.Seeking;
    private bool CanTouch => !transportLocked && !AwayFromPlayer && !closing && !dragging &&
        openMenu == null && WindowState != WindowState.Minimized;

    private void InitializeTouch()
    {
        VideoPad.TouchDown += (_, e) =>
        {
            e.Handled = true;
            if (openMenu != null) { HideMenu(); Reveal(); return; }
            if (!CanTouch || !VideoPad.CaptureTouch(e.TouchDevice)) return;
            BeginTouch(e.TouchDevice.Id, e.GetTouchPoint(VideoPad).Position);
        };
        VideoPad.TouchMove += (_, e) =>
        {
            e.Handled = true;
            MoveTouch(e.TouchDevice.Id, e.GetTouchPoint(VideoPad).Position);
        };
        VideoPad.TouchUp += (_, e) =>
        {
            e.Handled = true;
            FinishTouch(e.TouchDevice.Id, e.GetTouchPoint(VideoPad).Position);
            VideoPad.ReleaseTouchCapture(e.TouchDevice);
        };
        VideoPad.LostTouchCapture += (_, e) =>
        {
            if (contacts.ContainsKey(e.TouchDevice.Id)) CancelTouch();
        };
        holdTimer.Tick += (_, _) =>
        {
            holdTimer.Stop();
            if (touchMode != TouchMode.Tap || !CanTouch || !library.TouchHold) return;
            touchMode = TryBoost() ? TouchMode.Holding : TouchMode.Ignore;
        };
        tapTimer.Tick += (_, _) =>
        {
            tapTimer.Stop();
            if (!CanTouch || contacts.Count > 0) return;
            if (controlsShown && player?.IsPlaying == true) ShowControls(false);
            else Reveal();
        };
        if (Application.Current != null) Application.Current.Deactivated += CancelTouch;
    }

    private void CancelTouch(object? sender = null, EventArgs? e = null)
    {
        holdTimer.Stop();
        tapTimer.Stop();
        if (TouchSeeking) EndTransportPreview();
        if (touchMode == TouchMode.Holding) EndBoost();
        touchMode = TouchMode.Idle;
        secondTap = false;
        contacts.Clear();
        VideoPad.ReleaseAllTouchCaptures();
    }

    private double Separation() => (contacts.Values.First() - contacts.Values.Last()).Length;

    private void BeginTouch(int id, Point at)
    {
        if (!contacts.TryAdd(id, at)) return;
        lastInput = Now;
        if (contacts.Count == 1)
        {
            Overlay.Focus();
            touchMode = TouchMode.Tap;
            touchStart = at;
            touchAt = Now;
            touchPosition = position;
            secondTap = tapTimer.IsEnabled && touchAt - lastTapAt <= 320 && (at - lastTap).Length <= 52;
            tapTimer.Stop();
            if (library.TouchHold) holdTimer.Start();
            return;
        }
        holdTimer.Stop();
        if (TouchSeeking) EndTransportPreview();
        if (touchMode == TouchMode.Holding) EndBoost();
        touchMode = contacts.Count == 2 && touchMode is not TouchMode.Ignore ? TouchMode.Pinching : TouchMode.Ignore;
        pinchStart = Math.Max(18, Separation());
    }

    private void MoveTouch(int id, Point at)
    {
        if (!contacts.ContainsKey(id)) return;
        if (!CanTouch) { CancelTouch(); return; }
        contacts[id] = at;
        lastInput = Now;
        if (touchMode == TouchMode.Pinching)
        {
            var delta = Separation() - pinchStart;
            if (Math.Abs(delta) < Math.Max(18, pinchStart * .16)) return;
            touchMode = TouchMode.Ignore;
            if (library.FillVideo == (delta > 0)) return;
            library.FillVideo = delta > 0;
            UpdateCrop();
            save();
            Notify(library.FillVideo ? "铺满窗口" : "保留完整画面");
            return;
        }
        var offset = at - touchStart;
        if (touchMode == TouchMode.Tap)
        {
            if (offset.Length < 12) return;
            holdTimer.Stop();
            if (!library.TouchSwipe || !Timeline.IsEnabled || duration <= 0 ||
                Math.Abs(offset.X) <= Math.Abs(offset.Y) * 1.3)
            {
                touchMode = TouchMode.Ignore;
                return;
            }
            CancelRecovery();
            touchMode = TouchMode.Seeking;
        }
        if (!TouchSeeking) return;
        double fraction = Math.Clamp(offset.X / Math.Max(1, VideoPad.ActualWidth), -1, 1);
        touchTarget = Math.Clamp(touchPosition + (long)(Math.Min(duration, 180_000) * fraction), 0, duration);
        PreviewTransportSeek(touchTarget);
    }

    private void FinishTouch(int id, Point at)
    {
        MoveTouch(id, at);
        if (!contacts.Remove(id)) return;
        holdTimer.Stop();
        var action = touchMode;
        touchMode = contacts.Count == 0 ? TouchMode.Idle : TouchMode.Ignore;
        if (action == TouchMode.Holding) { EndBoost(); return; }
        if (action == TouchMode.Seeking)
        {
            EndTransportPreview();
            if (library.TouchSwipe) Seek(touchTarget);
            Reveal();
            return;
        }
        if (action != TouchMode.Tap || Now - touchAt > 430) return;
        if (!secondTap)
        {
            lastTap = at;
            lastTapAt = Now;
            tapTimer.Start();
            return;
        }
        secondTap = false;
        var zone = at.X / Math.Max(1, VideoPad.ActualWidth);
        if (zone < 1d/3) Skip(-library.SkipSeconds);
        else if (zone > 2d/3) Skip(library.SkipSeconds);
        else TogglePlay();
        Reveal();
    }
}
