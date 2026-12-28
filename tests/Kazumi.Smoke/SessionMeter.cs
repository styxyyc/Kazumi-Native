using System.Runtime.InteropServices;
using Kazumi;

// Read the smoke process's output level without recording any audio.
internal static class SessionMeter
{
    internal static (float Peak, bool Muted, float Gain) Read()
    {
        float peak = 0, gain = -1;
        bool muted = false;
        foreach (var session in WindowsAudioSession.Active())
        {
            session.GetMute(out bool silent);
            session.GetMasterVolume(out float scale);
            ((IMeter)session).GetPeakValue(out float level);
            peak = Math.Max(peak, level);
            gain = Math.Max(gain, scale);
            muted |= silent;
        }
        return (peak, muted, gain);
    }

    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IMeter
    {
        void GetPeakValue(out float peak);
    }
}
