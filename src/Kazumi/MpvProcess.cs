using System.ComponentModel;
using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32.SafeHandles;

namespace Kazumi;

/// <summary>Give mpv a single already connected pipe. No listening IPC server or media in the command line.</summary>
internal static class MpvProcess
{
    internal static bool LocalFile(string? file)
    {
        if (!ExternalPlayback.DrivePath(file) || !File.Exists(file)) return false;
        try
        {
            return new DriveInfo(file![..3]).DriveType is DriveType.Fixed or DriveType.Removable or DriveType.CDRom &&
                !File.GetAttributes(file).HasFlag(FileAttributes.ReparsePoint);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException) { return false; }
    }

    internal static bool IsExecutable(string file) => LocalFile(file) &&
        string.Equals(Path.GetFileName(file), "mpv.exe", StringComparison.OrdinalIgnoreCase);

    internal static async Task<NamedPipeClientStream> StartAsync(string executable, CancellationToken ct)
    {
        if (!IsExecutable(executable)) throw new InvalidDataException("请选择本机的 mpv.exe。");
        string name = "Kazumi-" + Guid.NewGuid().ToString("N");
        const PipeOptions options = PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly;
        // A managed async server binds its handle to this process's completion port. Create the
        // server end natively so that only the child owns its overlapped I/O completions.
        const uint Duplex = 3, FirstInstance = 0x80000, Overlapped = 0x40000000, RejectRemoteClients = 8;
        using var server = CreateNamedPipeW(@"\\.\pipe\" + name, Duplex | FirstInstance | Overlapped,
            RejectRemoteClients, 1, 65536, 65536, 3000, 0);
        if (server.IsInvalid) throw new Win32Exception(Marshal.GetLastWin32Error());
        var client = new NamedPipeClientStream(".", name, PipeDirection.InOut, options);
        try
        {
            await client.ConnectAsync(3000, ct).ConfigureAwait(false);
            ct.ThrowIfCancellationRequested();
            if (!GetNamedPipeClientProcessId(server, out uint pid) || pid != Environment.ProcessId)
                throw new IOException("无法建立独立的本机通讯。");
            Launch(executable, server);
            return client;
        }
        catch
        {
            client.Dispose();
            throw;
        }
    }

    private static void Launch(string executable, SafePipeHandle pipe)
    {
        const uint DuplicateSameAccess = 2, ExtendedStartupInfo = 0x80000, UnicodeEnvironment = 0x400, NoConsole = 0x08000000;
        const int HandleList = 0x20002;
        nint self = GetCurrentProcess();
        if (!DuplicateHandle(self, pipe, self, out var inherited, 0, true, DuplicateSameAccess))
            throw new Win32Exception(Marshal.GetLastWin32Error());
        using (inherited)
        {
            nint bytes = 0, attributes = 0, handle = 0, environment = 0;
            bool initialized = false;
            try
            {
                InitializeProcThreadAttributeList(0, 1, 0, ref bytes);
                if (bytes is <= 0 or > 65536) throw new Win32Exception(Marshal.GetLastWin32Error());
                attributes = Marshal.AllocHGlobal(bytes);
                if (!InitializeProcThreadAttributeList(attributes, 1, 0, ref bytes)) throw new Win32Exception(Marshal.GetLastWin32Error());
                initialized = true;
                handle = Marshal.AllocHGlobal(IntPtr.Size);
                Marshal.WriteIntPtr(handle, inherited.DangerousGetHandle());
                if (!UpdateProcThreadAttribute(attributes, 0, HandleList, handle, IntPtr.Size, 0, 0))
                    throw new Win32Exception(Marshal.GetLastWin32Error());

                // Do not forward the host application's environment, proxy secrets or other inherited handles.
                string windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
                string temp = Path.GetTempPath();
                environment = Marshal.StringToHGlobalUni(
                    $"PATH={windows}\\System32;{windows}\0SystemRoot={windows}\0TEMP={temp}\0TMP={temp}\0windir={windows}\0\0");
                var command = new StringBuilder($"\"{executable}\" --no-config --load-scripts=no --ytdl=no " +
                    "--terminal=no --idle=once --pause=yes --autoload-files=no --access-references=no " +
                    "--sub-auto=no --audio-file-auto=no --resume-playback=no --save-position-on-quit=no " +
                    $"--title=Kazumi --input-ipc-client=handle://{inherited.DangerousGetHandle().ToInt64()}");
                var startup = new StartupInfo { Size = Marshal.SizeOf<StartupInfo>(), Attributes = attributes };
                if (!CreateProcessW(executable, command, 0, 0, true, ExtendedStartupInfo | UnicodeEnvironment | NoConsole,
                    environment, Path.GetDirectoryName(executable)!, ref startup, out var child))
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                CloseHandle(child.Thread);
                CloseHandle(child.Process);
                GC.KeepAlive(inherited);
            }
            finally
            {
                if (initialized) DeleteProcThreadAttributeList(attributes);
                Marshal.FreeHGlobal(environment);
                Marshal.FreeHGlobal(handle);
                Marshal.FreeHGlobal(attributes);
            }
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct StartupInfo
    {
        internal int Size;
        internal nint Reserved, Desktop, Title;
        internal int X, Y, Width, Height, Columns, Rows, Fill, Flags;
        internal ushort Show, ReservedBytes;
        internal nint Data, Input, Output, Error, Attributes;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessInfo
    {
        internal nint Process, Thread;
        internal uint ProcessId, ThreadId;
    }

    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern SafePipeHandle CreateNamedPipeW(string name, uint mode, uint options, int instances,
        int outSize, int inSize, int timeout, nint security);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetNamedPipeClientProcessId(SafePipeHandle pipe, out uint id);
    [DllImport("kernel32.dll")]
    private static extern nint GetCurrentProcess();
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool DuplicateHandle(nint process, SafePipeHandle original, nint target, out SafePipeHandle copy,
        int access, bool inherit, uint options);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool InitializeProcThreadAttributeList(nint list, int count, int flags, ref nint bytes);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool UpdateProcThreadAttribute(nint list, int flags, nint attribute, nint value, int size,
        nint previous, nint returned);
    [DllImport("kernel32.dll")]
    private static extern void DeleteProcThreadAttributeList(nint list);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern bool CreateProcessW(string app, StringBuilder command, nint processAttributes,
        nint threadAttributes, bool inherit, uint flags, nint environment, string folder, ref StartupInfo startup,
        out ProcessInfo child);
    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(nint handle);
}
