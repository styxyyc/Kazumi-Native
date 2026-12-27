using System.ComponentModel;
using System.Runtime.InteropServices;

namespace Kazumi;

// User-scoped generic credentials. Persist on this machine only; never serialize secrets into Library.
internal static class WindowsCredentialStore
{
    private const uint Generic = 1, LocalMachine = 2;
    private const int NotFound = 1168, MaxBytes = 2560;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct Credential
    {
        internal uint Flags, Type;
        internal string? TargetName, Comment;
        internal System.Runtime.InteropServices.ComTypes.FILETIME Written;
        internal uint BlobSize;
        internal IntPtr Blob;
        internal uint Persist, AttributeCount;
        internal IntPtr Attributes;
        internal string? Alias, UserName;
    }

    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredWriteW(ref Credential value, uint flags);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredReadW(string name, uint type, uint flags, out IntPtr result);
    [DllImport("advapi32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CredDeleteW(string name, uint type, uint flags);
    [DllImport("advapi32.dll")]
    private static extern void CredFree(IntPtr pointer);

    private static string credentialPrefix = "Kazumi.Native/";
    internal static void UseTemporaryNamespace() => credentialPrefix = $"Kazumi.Native/Test-{Guid.NewGuid():N}/";

    private static string Target(string name)
    {
        if (string.IsNullOrWhiteSpace(name) || name.Length > 200 || name.Any(char.IsControl))
            throw new ArgumentException("凭据名称无效。", nameof(name));
        return credentialPrefix + name;
    }

    internal static string? Get(string name)
    {
        if (!CredReadW(Target(name), Generic, 0, out var pointer))
        {
            int error = Marshal.GetLastWin32Error();
            if (error == NotFound) return null;
            throw new Win32Exception(error);
        }
        try
        {
            var credential = Marshal.PtrToStructure<Credential>(pointer);
            if (credential.BlobSize == 0) return null;
            if (credential.Blob == IntPtr.Zero || credential.BlobSize > MaxBytes || (credential.BlobSize & 1) != 0)
                throw new IOException("无法读取本机凭据。");
            return Marshal.PtrToStringUni(credential.Blob, (int)credential.BlobSize / 2);
        }
        finally { CredFree(pointer); }
    }

    internal static void Set(string name, string value)
    {
        if (string.IsNullOrEmpty(value) || value.Length > MaxBytes / 2 || value.Contains('\0'))
            throw new IOException("凭据为空、过长或包含无效字符。");
        var credential = new Credential
        {
            Type = Generic, TargetName = Target(name), UserName = "Kazumi", Persist = LocalMachine,
            BlobSize = (uint)(value.Length * 2), Blob = Marshal.StringToCoTaskMemUni(value)
        };
        try
        {
            if (!CredWriteW(ref credential, 0)) throw new Win32Exception(Marshal.GetLastWin32Error());
        }
        finally { Marshal.ZeroFreeCoTaskMemUnicode(credential.Blob); }
    }

    internal static void Delete(string name)
    {
        if (CredDeleteW(Target(name), Generic, 0)) return;
        int error = Marshal.GetLastWin32Error();
        if (error != NotFound) throw new Win32Exception(error);
    }
}
