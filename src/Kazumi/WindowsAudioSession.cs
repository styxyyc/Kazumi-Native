using System.Runtime.InteropServices;

namespace Kazumi;

// A pre-1.0.4 online decoder could leave the Windows *application* session muted
// after exiting. Never clear it automatically: the user may have muted it in Mixer.
internal static class WindowsAudioSession
{
    internal static bool? ReadMute() => Query(false);
    internal static bool RestoreAfterClick() => Query(true) == false;

    private static bool? Query(bool restore)
    {
        try
        {
            bool? result = null;
            foreach (var volume in Active(includePaused: restore))
            {
                volume.GetMute(out bool muted);
                if (restore && muted)
                {
                    volume.SetMute(false, 0);
                    volume.GetMute(out muted);
                }
                result = (result ?? false) || muted;
            }
            return result;
        }
        catch (Exception ex) when (ex is COMException or InvalidCastException or UnauthorizedAccessException or
            TypeLoadException or ArgumentException or System.Reflection.TargetInvocationException)
        {
            // An audio endpoint may disappear mid-query. Playback remains independent.
            return null;
        }
    }

    internal static IEnumerable<IVolume> Active(bool includePaused = false)
    {
        var devices = (IDevices)Activator.CreateInstance(Type.GetTypeFromCLSID(
            new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E"), true)!)!;
        devices.DefaultEndpoint(0, 1, out var output);
        var id = typeof(IManager).GUID;
        output.Activate(ref id, 23, 0, out var manager);
        manager.Sessions(out var sessions);
        sessions.Count(out int count);
        for (int index = 0; index < count; index++)
        {
            sessions.Get(index, out var control);
            var session = (ISession)control;
            // S_OK only. AUDCLNT_S_NO_SINGLE_PROCESS can return our PID for a
            // session shared with another process. Leave such sessions untouched.
            if (session.GetProcessId(out int pid) != 0 || pid != Environment.ProcessId) continue;
            session.State(out int state);
            if (state == 1 || includePaused && state == 0) yield return (IVolume)session;
        }
    }

    // Unused COM slots are declared without callable signatures.
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevices
    {
        void Skip1();
        void DefaultEndpoint(int flow, int role, out IDevice device);
    }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDevice
    {
        void Activate(ref Guid id, int context, nint parameters, out IManager manager);
    }
    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IManager
    {
        void Skip1();
        void Skip2();
        void Sessions(out ISessions sessions);
    }
    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISessions
    {
        void Count(out int count);
        void Get(int index, [MarshalAs(UnmanagedType.IUnknown)] out object session);
    }
    [ComImport, Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ISession
    {
        void State(out int state);
        void Skip2();
        void Skip3();
        void Skip4();
        void Skip5();
        void Skip6();
        void Skip7();
        void Skip8();
        void Skip9();
        void Skip10();
        void Skip11();
        [PreserveSig] int GetProcessId(out int pid);
    }
    [ComImport, Guid("87CE5498-68D6-44E5-9215-6DA47EF883D8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    internal interface IVolume
    {
        void Skip1();
        void GetMasterVolume(out float gain);
        void SetMute([MarshalAs(UnmanagedType.Bool)] bool muted, nint context);
        void GetMute([MarshalAs(UnmanagedType.Bool)] out bool muted);
    }
}
