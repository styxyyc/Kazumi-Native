using System.Runtime.InteropServices;

namespace Kazumi;

// Only use these COM interfaces on the worker which acquired them.
// Method order follows the Windows SDK Bits.h through bits5_0.h.
// The reserved entries preserve inherited slots which the player never invokes.
internal static partial class WindowsTransfer
{
    private static readonly Guid ManagerId = new("4991D34B-80A1-4291-83B6-3328366B9097");

    private enum State : uint { Queued, Connecting, Transferring, Suspended, Error, TransientError, Transferred, Acknowledged, Cancelled }

    [StructLayout(LayoutKind.Sequential)]
    private struct JobProgress
    {
        public ulong Total, Received;
        public uint Files, Done;
    }

    // BITS_JOB_PROPERTY_VALUE is a union whose largest member is a GUID.
    [StructLayout(LayoutKind.Explicit, Size = 16)]
    private struct JobValue
    {
        [FieldOffset(0)] public ulong Bytes;
    }

    [ComImport, Guid("5CE34C0D-0DC9-4C1F-897C-DAA1B78CEE7C"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IManager
    {
        void CreateJob([MarshalAs(UnmanagedType.LPWStr)] string title, uint kind, out Guid id,
            [MarshalAs(UnmanagedType.IUnknown)] out object job);
        void GetJob(ref Guid id, [MarshalAs(UnmanagedType.IUnknown)] out object job);
    }

    [ComImport, Guid("37668D37-507E-4160-9316-26306D150B12"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface ICancellation
    {
        void Reserved0();
        void Reserved1();
        void Reserved2();
        void Reserved3();
        void Reserved4();
        void Cancel();
    }

    [ComImport, Guid("19C613A0-FCB8-4F28-81AE-897C3D078F81"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IError
    {
        void GetError(out uint context, out uint code);
    }

    [ComImport, Guid("E847030C-BBBA-4657-AF6D-484AA42BF1FE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IJob
    {
        // IBackgroundCopyJob
        void Reserved0();
        void AddFile([MarshalAs(UnmanagedType.LPWStr)] string source, [MarshalAs(UnmanagedType.LPWStr)] string path);
        void EnumFiles(out IFiles files);
        void Suspend();
        void Resume();
        void Cancel();
        void Complete();
        void GetId(out Guid id);
        void GetKind(out uint kind);
        void GetProgress(out JobProgress progress);
        void Reserved10();
        void GetState(out State state);
        void GetError(out IError error);
        void Reserved13();
        void Reserved14();
        void GetDisplayName([MarshalAs(UnmanagedType.LPWStr)] out string title);
        void Reserved16();
        void Reserved17();
        void Reserved18();
        void Reserved19();
        void Reserved20();
        void Reserved21();
        void Reserved22();
        void Reserved23();
        void Reserved24();
        void Reserved25();
        void SetNoProgressTimeout(uint seconds);
        void Reserved27();
        void Reserved28();
        void SetProxySettings(uint usage, nint proxy, nint bypass);
        void Reserved30();
        void Reserved31();
        // IBackgroundCopyJob2
        void Reserved32();
        void Reserved33();
        void Reserved34();
        void Reserved35();
        void Reserved36();
        void Reserved37();
        void Reserved38();
        void Reserved39();
        // IBackgroundCopyJob3
        void Reserved40();
        void Reserved41();
        void Reserved42();
        void Reserved43();
        // IBackgroundCopyJob4
        void Reserved44();
        void Reserved45();
        void Reserved46();
        void Reserved47();
        void Reserved48();
        void Reserved49();
        // IBackgroundCopyJob5
        void SetProperty(uint key, JobValue value);
        void GetProperty(uint key, out JobValue value);
    }

    [ComImport, Guid("CA51E165-C365-424C-8D41-24AAA4FF3C40"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFiles
    {
        void Next(uint count, out IFile file, out uint fetched);
        void Reserved1();
        void Reserved2();
        void Reserved3();
        void GetCount(out uint count);
    }

    [ComImport, Guid("01B7BD23-FB88-4A77-8490-5891D3E4653A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFile
    {
        void GetRemoteName([MarshalAs(UnmanagedType.LPWStr)] out string source);
        void GetLocalName([MarshalAs(UnmanagedType.LPWStr)] out string path);
    }

    [ComImport, Guid("F1BD1079-9F01-4BDC-8036-F09B70095066"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IHttpOptions
    {
        void Reserved0();
        void Reserved1();
        void Reserved2();
        void Reserved3();
        void Reserved4();
        void Reserved5();
        void SetSecurityFlags(uint options);
        void GetSecurityFlags(out uint options);
    }
}
