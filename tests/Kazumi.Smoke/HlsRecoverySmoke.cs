using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;

internal static class HlsRecoverySmoke
{
    private const string Primary = "https://fixture-a.invalid/dusk/playlist.m3u8";
    private const string Backup = "https://fixture-b.invalid/dusk/playlist.m3u8";
    private enum Scenario { Takeover, Resume, Pause, Wait, Close, Seek }
    private sealed class Failure(string message) : Exception(message);

    [DllImport("user32.dll")]
    private static extern bool IsWindowVisible(nint handle);
    [DllImport("user32.dll")]
    private static extern nint GetParent(nint handle);

    // Run on the existing STA entry thread, before the normal application or its data directory is opened.
    internal static int Run()
    {
        DirectoryInfo? temp = null;
        int result = 1;
        try
        {
            WindowsCredentialStore.UseTemporaryNamespace();
            temp = Directory.CreateTempSubdirectory("Kazumi-HLS-");
            HlsFixture.Generate(temp.FullName);
            var app = new App();
            app.InitializeComponent();
            app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            var first = new Trial(Scenario.Takeover, temp.FullName);
            app.MainWindow = first.Window;
            app.Dispatcher.InvokeAsync(async () =>
            {
                int failed = 0;
                foreach (var scenario in Enum.GetValues<Scenario>())
                {
                    try
                    {
                        var trial = scenario == Scenario.Takeover ? first : new Trial(scenario, temp.FullName);
                        app.MainWindow = trial.Window;
                        await trial.RunAsync();
                    }
                    catch (Exception e)
                    {
                        failed++;
                        Console.Error.WriteLine($"HLS {scenario} failed: {Reason(e)}");
                    }
                }
                app.Shutdown(failed == 0 ? 0 : 1);
            });
            result = app.Run();
        }
        catch (Exception e)
        {
            Console.Error.WriteLine($"HLS smoke setup failed: {Reason(e)}");
        }
        finally
        {
            if (temp != null)
            {
                try
                {
                    string parent = Path.TrimEndingDirectorySeparator(Path.GetFullPath(Path.GetTempPath()));
                    if (!string.Equals(temp.Parent?.FullName, parent, StringComparison.OrdinalIgnoreCase) ||
                        !temp.Name.StartsWith("Kazumi-HLS-", StringComparison.Ordinal) ||
                        (temp.Attributes & FileAttributes.ReparsePoint) != 0) throw new IOException();
                    temp.Delete(recursive: true);
                }
                catch (Exception e)
                {
                    Console.Error.WriteLine($"HLS test cleanup failed: {Reason(e)}");
                    result = 1;
                }
            }
        }
        return result;
    }

    private static string Reason(Exception e) => e is Failure ? e.Message : e.GetType().Name;

    // Map only the two fixture identities. No public URL checks are disabled in the application.
    private sealed class TestSources(Library library, Entry entry, string root, HlsFixture fixture)
        : SourcePlayback(library, entry, root)
    {
        internal int BackupAttempts { get; private set; }

        internal override Task<string?> Address(PlaySource source, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            if (source.Address == Backup) BackupAttempts++;
            var target = source.Address switch
            {
                Primary => fixture.Primary,
                Backup => fixture.Backup,
                _ => throw new Failure("Unexpected media source.")
            };
            if (!target.IsLoopback) throw new Failure("Fixture must stay on loopback.");
            return Task.FromResult<string?>(target.AbsoluteUri);
        }
    }

    private sealed class Trial
    {
        internal PlayerWindow Window { get; }
        private readonly HlsFixture fixture;
        private readonly Scenario scenario;
        private readonly Entry item;
        private readonly Episode episode;
        private readonly TestSources sources;
        private readonly LibraryStore store;
        private readonly Stopwatch timer = new();
        private long beat, worstGap, anchor;
        private int forcedRelease;
        private bool closed;
        private MediaPlayer? original;
        private nint primaryHandle, hostHandle;

        internal Trial(Scenario scenario, string root)
        {
            this.scenario = scenario;
            string data = Directory.CreateDirectory(Path.Combine(root, scenario.ToString())).FullName;
            store = new(data);
            var library = new Library
            {
                Online = false, ProbeSources = true, AutoMatch = false, AutoNext = false,
                DefaultSpeed = 1, Volume = 0, Resume = false, SystemMediaControls = false
            };
            item = new Entry(new Show(-71, "Dusk"));
            episode = new Episode { Number = 1, Name = "1", Sources = [new(Primary, "A"), new(Backup, "B")] };
            item.Bind([episode], "HLS");
            library.Store(item);
            store.Save(library);
            Window = new PlayerWindow(item, episode, library, () => store.Save(library))
            {
                DataRoot = data, ShowActivated = false, ShowInTaskbar = false, Width = 960, Height = 540,
                WindowStartupLocation = WindowStartupLocation.Manual,
                Left = SystemParameters.VirtualScreenLeft - 1600, Top = SystemParameters.VirtualScreenTop - 900
            };
            Window.Closed += (_, _) => closed = true;
            fixture = new HlsFixture(root, holdBackup: scenario != Scenario.Takeover);
            Window.Sources = sources = new TestSources(library, item, data, fixture);
        }

        private void Require(bool condition, string reason)
        {
            if (!condition) throw new Failure($"{reason} (elapsed {timer.ElapsedMilliseconds} ms, " +
                $"stall {anchor} ms, attempts {sources.BackupAttempts}, UI gap {worstGap} ms, verdict {sources.Trials.LastOrDefault()?.Result}).");
        }

        private async Task Until(Func<bool> condition, string reason, int timeout = 6500)
        {
            long start = timer.ElapsedMilliseconds;
            while (true)
            {
                Require(Volatile.Read(ref forcedRelease) == 0, "Native playback blocked the dispatcher");
                Require(!closed, "Player closed early");
                if (condition()) return;
                Require(timer.ElapsedMilliseconds - start < timeout, reason);
                await Task.Delay(50);
            }
        }

        private void CheckPrimary()
        {
            Require(ReferenceEquals(original, Window.CurrentPlayer) && ReferenceEquals(original, Window.Video.MediaPlayer),
                "Original decoder detached");
            Require(Window.CurrentPlayer!.Hwnd == primaryHandle && IsWindowVisible(primaryHandle), "Original surface hidden");
            Require(episode.Source == Primary && episode.Sources.Count == 2, "Unconfirmed source committed");
        }

        private void Click(Button button)
        {
            Require(button.IsEnabled && button.IsVisible, "Control unavailable: " + button.Name);
            button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        }

        private void Beat(object? sender, EventArgs e)
        {
            long now = timer.ElapsedMilliseconds;
            worstGap = Math.Max(worstGap, now - Interlocked.Exchange(ref beat, now));
        }

        // A synchronous VLC Stop() on a blocked segment can stall the dispatcher indefinitely.
        // Release both network gates from a worker so a regression fails without hanging the suite.
        private void Watch(object? state)
        {
            if (timer.ElapsedMilliseconds - Interlocked.Read(ref beat) < 2400) return;
            Interlocked.Exchange(ref forcedRelease, 1);
            fixture.ReleasePrimary();
            fixture.ReleaseBackup();
        }

        internal async Task RunAsync()
        {
            timer.Start();
            var pulse = new DispatcherTimer(DispatcherPriority.Input) { Interval = TimeSpan.FromMilliseconds(75) };
            pulse.Tick += Beat;
            using var watchdog = new System.Threading.Timer(Watch, null, Timeout.Infinite, Timeout.Infinite);
            try
            {
                Window.Show();
                await Until(() => Window.PlayButton.IsEnabled && Window.CurrentPlayer is { IsPlaying: true, Time: > 500 },
                    "Main stream did not start", 12000);
                Require(Application.Current.Windows.OfType<PlayerWindow>().Count() == 1 &&
                    !Application.Current.Windows.OfType<MainWindow>().Any(), "Unexpected application window");
                original = Window.CurrentPlayer!;
                primaryHandle = original.Hwnd;
                hostHandle = GetParent(primaryHandle);
                CheckPrimary();
                beat = timer.ElapsedMilliseconds;
                pulse.Start();
                watchdog.Change(100, 100);
                await Until(() => Window.IsRecovering, "Standby did not start", 22000);
                CheckPrimary();
                anchor = original.Time;
                Require(fixture.PrimaryBlocked && anchor > 1500, "No mid-stream stall");
                await Until(() => fixture.BackupStarted, "Standby media was not requested");
                if (scenario == Scenario.Takeover) await Takeover();
                else await Cancel();
                Require(Volatile.Read(ref forcedRelease) == 0, "UI thread blocked during native Stop");
                Require(ReferenceEquals(item.Current, episode) && episode.Sources.Count == 2, "Episode or sources lost");
            }
            finally
            {
                watchdog.Change(Timeout.Infinite, Timeout.Infinite);
                pulse.Stop();
                pulse.Tick -= Beat;
                fixture.ReleasePrimary();
                fixture.ReleaseBackup();
                try
                {
                    if (!closed) Window.Close();
                    await Task.Delay(350);
                }
                finally { await fixture.DisposeAsync(); }
            }

            var saved = store.Load().Entries.Single().Current;
            string expected = scenario == Scenario.Takeover ? Backup : Primary;
            Require(saved != null && saved.Source == expected && saved.Position >= anchor - 1200 &&
                saved.Sources.Count == 2 && saved.Sources.All(s => s.Address is Primary or Backup), "Saved source or position mismatch");
            Console.WriteLine($"HLS {scenario} passed, stalled at {anchor} ms, saved at {saved!.Position} ms, " +
                $"UI gap {worstGap} ms.");
        }

        private async Task Takeover()
        {
            await Until(() =>
            {
                if (Window.IsRecovering && episode.Source == Primary) CheckPrimary();
                return !Window.IsRecovering && episode.Source == Backup &&
                    Window.CurrentPlayer is { IsPlaying: true } next && next.Time >= anchor - 1150;
            }, "Standby did not assume playback near the original position", 14500);
            // The promoted native child is attached directly, independently of Video.MediaPlayer.
            var selected = Window.CurrentPlayer!;
            Require(!ReferenceEquals(selected, original) && selected.Hwnd != primaryHandle &&
                IsWindowVisible(selected.Hwnd) && GetParent(selected.Hwnd) == hostHandle &&
                !IsWindowVisible(primaryHandle), "Native surface was not promoted");
            Require(selected.Time <= anchor + 3500, "Standby advanced too far");
            Require(sources.Trials.LastOrDefault() is { Sample: not null, Result: "已接管" },
                "Standby measurement not recorded");
            Console.WriteLine($"HLS handoff: {anchor} ms to {selected.Time} ms.");
            await Until(() => selected.Time >= anchor + 850, "Standby clock stayed frozen");
            fixture.ReleasePrimary();
            await Task.Delay(550);
            Require(ReferenceEquals(Window.CurrentPlayer, selected) && episode.Source == Backup && selected.IsPlaying,
                "Late original data reverted committed source");
        }

        private async Task Cancel()
        {
            CheckPrimary();
            Require(Window.IsRecovering, "Trial stopped before cancellation");
            switch (scenario)
            {
                case Scenario.Close:
                    Window.Close();
                    Require(closed && !Window.IsRecovering, "Close did not cancel");
                    return;
                case Scenario.Pause: Click(Window.PlayButton); break;
                case Scenario.Wait: Click(Window.WaitLonger); break;
                case Scenario.Seek: Click(Window.ForwardButton); break;
                case Scenario.Resume:
                    fixture.ReleasePrimary();
                    await Until(() => !Window.IsRecovering && original!.Time > anchor + 380,
                        "Original stream resumed without cancelling standby");
                    break;
            }
            Require(!Window.IsRecovering, "Control did not cancel immediately");
            CheckPrimary();
            int attempts = sources.BackupAttempts;
            fixture.ReleaseBackup();
            if (scenario == Scenario.Wait)
            {
                Require(Window.WaitLonger.Visibility == Visibility.Collapsed, "Wait button still visible");
                // Stay blocked longer than the normal cancellation cooldown to exercise the wait extension.
                await Task.Delay(7600);
                Require(!Window.IsRecovering && attempts == sources.BackupAttempts, "Restarted during wait extension");
            }
            fixture.ReleasePrimary();
            if (scenario == Scenario.Pause)
            {
                await Until(() => original!.State == VLCState.Paused, "Pause did not take effect");
                await Task.Delay(800);
                Require(original!.State == VLCState.Paused, "A late standby restarted playback");
                Click(Window.PlayButton);
            }
            long target = anchor + (scenario == Scenario.Seek ? 3000 : 550);
            await Until(() => original!.IsPlaying && original.Time > target, "Original stream no longer usable");
            await Task.Delay(850);
            Require(!Window.IsRecovering && attempts == sources.BackupAttempts, "Stale recovery continued");
            Require(!sources.Trials.Any(t => t.Result == "未能稳定出画"), "Cancellation reported as decode failure");
            CheckPrimary();
        }
    }
}
