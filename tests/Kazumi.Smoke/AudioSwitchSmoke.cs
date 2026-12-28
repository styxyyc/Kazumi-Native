using System.IO;
using System.Windows;
using System.Windows.Controls;
using Kazumi;
using Kazumi.Core;
using LibVLCSharp.Shared;
using Windows.Media.Editing;
using Windows.Media.MediaProperties;
using Windows.Media.Transcoding;
using Windows.Storage;

internal static class AudioSwitchSmoke
{
    private const string Source = "https://fixture.invalid/audio/playlist.m3u8";
    private sealed class Routes(Library library, Entry entry, string root, Uri uri)
        : SourcePlayback(library, entry, root)
    {
        internal override Task<ResolvedMedia?> Address(PlaySource source, CancellationToken ct)
        {
            ct.ThrowIfCancellationRequested();
            if (source.Address != Source || !uri.IsLoopback) throw new Exception("Unexpected audio fixture source");
            return Task.FromResult<ResolvedMedia?>(new(uri.AbsoluteUri));
        }
    }

    // A quiet, non-musical test signal. Encode it alongside the shipped silent sample at two sizes.
    private static async Task Generate(string root, string sample)
    {
        const int rate = 48000, seconds = 24, length = rate * seconds * 2;
        string wav = Path.Combine(root, "signal.wav");
        using (var w = new BinaryWriter(File.Create(wav)))
        {
            w.Write("RIFF"u8);
            w.Write(length + 36);
            w.Write("WAVEfmt "u8);
            w.Write(16);
            w.Write((short)1);
            w.Write((short)1);
            w.Write(rate);
            w.Write(rate * 2);
            w.Write((short)2);
            w.Write((short)16);
            w.Write("data"u8);
            w.Write(length);
            for (int i = 0; i < length / 2; i++)
                w.Write((short)(32 * Math.Sin(2 * Math.PI * 600 * i / rate)));
        }
        var composition = new MediaComposition();
        var clip = await MediaClip.CreateFromFileAsync(await StorageFile.GetFileFromPathAsync(sample));
        if (clip.OriginalDuration > TimeSpan.FromSeconds(seconds))
            clip.TrimTimeFromEnd = clip.OriginalDuration - TimeSpan.FromSeconds(seconds);
        composition.Clips.Add(clip);
        composition.BackgroundAudioTracks.Add(await BackgroundAudioTrack.CreateFromFileAsync(
            await StorageFile.GetFileFromPathAsync(wav)));
        foreach (int height in new[] { 360, 720 })
        {
            string folder = Directory.CreateDirectory(Path.Combine(root, height.ToString())).FullName;
            var profile = MediaEncodingProfile.CreateMp4(VideoEncodingQuality.HD720p);
            profile.Video.Width = (uint)(height * 16 / 9);
            profile.Video.Height = (uint)height;
            profile.Video.Bitrate = height == 360 ? 340000u : 1150000u;
            var file = await (await StorageFolder.GetFolderFromPathAsync(folder)).CreateFileAsync("signal.mp4");
            var result = await composition.RenderToFileAsync(file, MediaTrimmingPreference.Precise, profile);
            if (result != TranscodeFailureReason.None) throw new Exception($"Audio fixture encoding: {result}");
            await Task.Run(() => HlsFixture.Generate(folder, file.Path));
        }
    }

    internal static async Task Run(Window owner, string sample, bool legacyMute)
    {
        var folder = Directory.CreateTempSubdirectory("Kazumi-Audio-");
        try
        {
            await Generate(folder.FullName, sample);
            await using var server = new HlsFixture(folder.FullName, holdBackup: false, adaptive: true);
            await Exercise(owner, folder.FullName, server.Primary, legacyMute);
            await HlsRecoverySmoke.AudioTakeover(Path.Combine(folder.FullName, "360"));
        }
        finally { folder.Delete(true); }
    }

    private static async Task Exercise(Window owner, string root, Uri uri, bool legacyMute)
    {
        const int volume = 62;
        var library = new Library { Online = false, AutoMatch = false, AutoNext = false, Resume = false,
            SystemMediaControls = false, Volume = volume, MaxStreamHeight = 720 };
        var entry = new Entry(new Show(0, "画质和声音"));
        var episode = new Episode { Number = 1, Name = "1", Sources = [new PlaySource(Source, "HLS")] };
        entry.Bind([episode], "HLS");
        var window = new PlayerWindow(entry, episode, library, () => { })
        {
            Owner = owner, DataRoot = root, ShowActivated = false, ShowInTaskbar = false,
            Sources = new Routes(library, entry, root, uri), Width = 900, Height = 510
        };
        void Click(Button b)
        {
            if (!b.IsEnabled) throw new Exception("Disabled player control " + b.Name);
            b.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            window.UpdateLayout();
        }
        void Choose(string label) => Click(window.Options.Children.OfType<Button>()
            .FirstOrDefault(b => (b.ToolTip as string)?.StartsWith(label) == true)
            ?? throw new Exception("Missing " + label));
        async Task Until(Func<bool> done, string label)
        {
            for (int i = 0; i < 150; i++)
            {
                if (done()) return;
                await Task.Delay(80);
            }
            throw new Exception($"Audio timeout {label}, {window.CurrentPlayer?.State} {window.Message.Text}");
        }
        float? gain = null;
        async Task Check(string label, bool silent = false)
        {
            var player = window.CurrentPlayer!;
            using var media = player.Media!;
            int start = media.Statistics.PlayedAudioBuffers;
            var expected = library.PreferHighest ? 720 : library.MaxStreamHeight;
            uint Height() => media.Tracks.Where(t => t.TrackType == TrackType.Video)
                .Select(t => t.Data.Video.Height).DefaultIfEmpty().Max();
            if (expected != 0) await Until(() => Height() == expected, $"actual {expected}p stream");
            await Task.Delay(800);
            float peak = 0;
            var mixer = SessionMeter.Read();
            for (int i = 0; i < 8; i++)
            {
                await Task.Delay(60);
                mixer = SessionMeter.Read();
                peak = Math.Max(peak, mixer.Peak);
            }
            int delta = media.Statistics.PlayedAudioBuffers - start;
            gain ??= mixer.Gain;
            Console.WriteLine($"Audio {label}: observed {Height()}p, time {player.Time}/{player.Length}, track {player.AudioTrack}, " +
                $"buffers +{delta}, volume {player.Volume}, mute {player.Mute}, Windows gain {mixer.Gain:F2} mute {mixer.Muted}, peak {peak:F7}.");
            if (player.AudioTrack < 0 || delta <= 0 || library.Volume != (silent ? 0 : volume) ||
                Math.Abs(player.Volume - library.Volume) > 1 || Math.Abs(gain.Value - mixer.Gain) > .001 ||
                expected != 0 && Height() != expected ||
                (silent ? peak > 0.000001f : player.Mute || mixer.Muted || mixer.Gain <= 0 || peak <= 0.000001f))
                throw new Exception("Bad render after " + label);
        }
        async Task Switch(int height, bool paused = false)
        {
            var previous = window.CurrentPlayer!;
            long time = previous.Time;
            Click(window.MoreButton);
            Choose("画面与画质");
            string caption = window.Options.Children.OfType<TextBlock>().First().Text;
            Console.WriteLine($"Audio menu: {caption}");
            if (caption.Contains("640 × 360") && !legacyMute)
                SwitchRoutesSmoke.CapturePanel(window.MenuPanel, "source-quality");
            if (library.MaxStreamHeight == 720 && caption.Contains("640 × 360"))
                throw new Exception("Stale HLS first-segment resolution");
            Choose(PlaybackImage.HeightLabel(height));
            await Until(() => !ReferenceEquals(previous, window.CurrentPlayer) && window.PlayButton.IsEnabled &&
                window.CurrentPlayer?.State == (paused ? VLCState.Paused : VLCState.Playing) &&
                window.CurrentPlayer.Time >= time - 1200, $"switch {height}");
            if (library.StreamPreference != height) throw new Exception("Quality setting not committed");
        }
        try
        {
            window.Show();
            await Until(() => window.PlayButton.IsEnabled && window.CurrentPlayer is { IsPlaying: true, Time: > 800 }, "start");
            if (legacyMute)
            {
                // Opt-in only, using a separate test host previously muted by the old player.
                await Until(() => window.SoundOff.IsVisible && window.SoundButton.ToolTip is string action &&
                    action.Contains("Windows"), "legacy session notice");
                Console.WriteLine($"Audio Windows mute prompt at {window.CurrentPlayer!.Time} ms.");
                // A variant change may briefly retire the first Windows session.
                await Until(() => SessionMeter.Read().Gain >= 0, "legacy render session");
                var before = SessionMeter.Read();
                if (!before.Muted || library.Volume != volume)
                    throw new Exception($"Windows mute changed without a click: {before}, slider {library.Volume}");
                Click(window.SoundButton);
                await Until(() => window.SoundWave.IsVisible && !SessionMeter.Read().Muted, "restore application session");
                gain = before.Gain;
                Console.WriteLine("Audio legacy mute preserved until explicit click.");
            }
            await Check("initial");
            await Switch(360);
            await Check("360p");
            await Switch(720);
            await Check("720p");
            Click(window.SoundButton);
            await Switch(360);
            await Check("muted 360p", silent: true);
            Click(window.SoundButton);
            await Check("unmuted");
            Click(window.PlayButton);
            await Until(() => window.CurrentPlayer?.State == VLCState.Paused, "pause");
            await Switch(0, paused: true);
            Click(window.PlayButton);
            await Until(() => window.CurrentPlayer?.IsPlaying == true, "resume");
            await Check("auto after pause");
            await Switch(PlaybackImage.Highest);
            await Check("highest variant");
        }
        finally { window.Close(); }
    }
}
