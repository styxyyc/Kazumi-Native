using System.Windows;
using System.Windows.Input;
using System.Windows.Controls;
using System.Windows.Automation;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;

internal static class TouchSmoke
{
    // Input stays on this WPF presentation source. No desktop-wide touch injection.
    private sealed class Finger(int id, FrameworkElement pad) : TouchDevice(id)
    {
        private Point point;
        private TouchAction phase;
        private readonly PresentationSource source = PresentationSource.FromVisual(pad);
        public override TouchPoint GetTouchPoint(IInputElement? relativeTo)
        {
            var p = pad.TranslatePoint(point, relativeTo as UIElement ?? (UIElement)source.RootVisual);
            return new(this, p, new Rect(p, new Size(1, 1)), phase);
        }

        public override TouchPointCollection GetIntermediateTouchPoints(IInputElement? relativeTo) => [GetTouchPoint(relativeTo)];
        private Point At(double x, double y) => new(pad.ActualWidth * x, pad.ActualHeight * y);
        internal void Down(double x)
        {
            point = At(x, .5);
            phase = TouchAction.Down;
            SetActiveSource(source);
            Activate();
            ReportDown();
        }
        internal void Move(double x, double y = .5)
        {
            point = At(x, y);
            phase = TouchAction.Move;
            ReportMove();
        }
        internal void Up()
        {
            phase = TouchAction.Up;
            ReportUp();
            if (IsActive) Deactivate();
        }
        internal void DoubleTap(double x)
        {
            Down(x); Up();
            Down(x); Up();
        }
    }

    internal static async Task Run(PlayerWindow w, Library library)
    {
        var pad = w.VideoPad;
        var one = new Finger(9001, pad);
        var two = new Finger(9002, pad);
        var media = w.CurrentPlayer!;
        double start = w.Timeline.Value;
        void ToggleLock() => w.Overlay.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice,
            PresentationSource.FromVisual(w.Overlay), 0, Key.L) { RoutedEvent = Keyboard.PreviewKeyDownEvent });
        ToggleLock();
        one.DoubleTap(.8);
        if (w.Timeline.Value != start || w.BottomBar.IsHitTestVisible) throw new Exception("Lock swallowed controls");
        ToggleLock();
        one.DoubleTap(.8);
        if (Math.Abs(w.Timeline.Value - start - library.SkipSeconds * 1000) > 5)
            throw new Exception($"Double tap forward {start} -> {w.Timeline.Value}");
        one.DoubleTap(.2);
        if (Math.Abs(w.Timeline.Value - start) > 5) throw new Exception("Double tap backward");
        one.Down(.4); two.Down(.6); two.Move(.75); two.Up(); one.Up();
        if (!library.FillVideo) throw new Exception("Pinch outward");
        one.Down(.35); two.Down(.7); two.Move(.5); one.Up(); two.Up();
        if (library.FillVideo) throw new Exception("Pinch inward");
        one.Down(.4); one.Move(.6);
        if (w.Timeline.Value != start) throw new Exception("Scrub moved the decoder before release");
        var preview = w.Overlay.Children.OfType<Border>().Select(b => b.Child).OfType<StackPanel>()
            .SelectMany(s => s.Children.OfType<Image>()).Single(i => AutomationProperties.GetName(i) == "进度预览画面");
        for (int i = 0; i < 70 && (!preview.IsVisible || preview.Source == null); ++i) await Task.Delay(50);
        if (!preview.IsVisible || preview.Source == null) throw new Exception("No decoded touch preview");
        one.Up();
        if (preview.IsVisible || preview.Source != null) throw new Exception("Touch preview not cleared");
        if (Math.Abs(w.Timeline.Value - start - .2 * w.Timeline.Maximum) > 50) throw new Exception("Touch scrub");
        var scrubbed = w.Timeline.Value;
        library.TouchSwipe = false;
        one.Down(.4); one.Move(.6); one.Up();
        library.TouchSwipe = true;
        one.Down(.45); one.Move(.47, .8); one.Up();
        one.Down(.4); one.Move(.6); one.Capture(null); one.Up();
        if (w.Timeline.Value != scrubbed) throw new Exception("Swipe off, vertical or cancelled seek");
        one.DoubleTap(.5);
        for (int i=0; i<50 && !media.IsPlaying; i++) await Task.Delay(50);
        if (!media.IsPlaying) throw new Exception("Center double tap");
        async Task ToggleBars(bool show)
        {
            int moves = 0, activations = 0;
            void Moved(object sender, MouseEventArgs e) => moves++;
            void Inactive(object? sender, EventArgs e) => activations++;
            w.Overlay.MouseMove += Moved;
            Application.Current.Deactivated += Inactive;
            try
            {
                one.Down(.5); one.Up();
                for (int i = 0; i < 60 && w.BottomBar.IsHitTestVisible != show; i++) await Task.Delay(20);
                if (w.BottomBar.IsHitTestVisible != show)
                    throw new Exception($"Tap to {(show ? "reveal" : "hide")} failed. Player {media.State}, pointer events {moves}, deactivations {activations}.");
                await Task.Delay(80);
                if (w.BottomBar.IsHitTestVisible != show)
                    throw new Exception($"Control visibility reverted. Player {media.State}, pointer events {moves}, deactivations {activations}.");
            }
            finally
            {
                w.Overlay.MouseMove -= Moved;
                Application.Current.Deactivated -= Inactive;
            }
        }
        await ToggleBars(false);
        await ToggleBars(true);
        one.Down(.4);
        await Task.Delay(650);
        if (Math.Abs(media.Rate - 2.5) > .05) throw new Exception("Hold speed " + media.Rate);
        one.Up();
        if (Math.Abs(media.Rate - 1.25) > .05) throw new Exception("Release speed");
        library.TouchHold = false;
        one.Down(.4);
        await Task.Delay(580);
        one.Up();
        if (Math.Abs(media.Rate - 1.25) > .05) throw new Exception("Hold disabled");
        library.TouchHold = true;
        one.DoubleTap(.5);
        for (int i=0; i<50 && media.State != VLCState.Paused; i++) await Task.Delay(50);
        if (media.State != VLCState.Paused) throw new Exception("Touch pause");
        Console.WriteLine("WPF touch events: lock, tap, zone taps, pinch, decoded scrub preview, release, capture loss, speed and settings passed.");
    }
}
