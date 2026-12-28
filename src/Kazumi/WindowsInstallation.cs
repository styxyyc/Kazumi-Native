using Microsoft.Win32;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;

namespace Kazumi;

// Portable installs use a directory swap. Never swap the contents of a directory
// registered with Windows Installer, even when its registry marker is damaged.
internal static class WindowsInstallation
{
    private const string Registration = @"Software\styxyyc\KazumiNative\Installer";
    private const string UpgradeCode = "8213cbbd-ea76-4579-b377-fdfc77a8323f";
    private static readonly string DefaultDirectory = Path.Combine(Environment.GetFolderPath(
        Environment.SpecialFolder.LocalApplicationData),"Programs","Kazumi Native");

    internal static bool Current => Registered(AppContext.BaseDirectory,Version.Parse(BuildInfo.Version));

    private static bool SameDirectory(string path, string? other)
    {
        if (string.IsNullOrWhiteSpace(other) || !Path.IsPathFullyQualified(other) || !Path.IsPathFullyQualified(path))
            return false;
        return string.Equals(Path.TrimEndingDirectorySeparator(Path.GetFullPath(path)),
            Path.TrimEndingDirectorySeparator(Path.GetFullPath(other)),StringComparison.OrdinalIgnoreCase);
    }

    private static Guid ProductId(Version version,string family = UpgradeCode) =>
        new(SHA256.HashData(Encoding.UTF8.GetBytes(family + "/product/" + version.ToString(3))).AsSpan(0,16));

    private static string? Location(string product)
    {
        var value = new StringBuilder(512);
        uint length = (uint)value.Capacity;
        return MsiGetProductInfo(product,"InstallLocation",value,ref length) == 0 ? value.ToString() : null;
    }

    internal static bool Registered(string path,Version version) =>
        MatchesInstallation(path,version,Registration,Guid.Parse(UpgradeCode));

    // Require agreement between this directory, the app's per-user marker and
    // Windows Installer. Moving or copying an installed folder is not an update.
    internal static bool MatchesInstallation(string path,Version version,string registration,Guid family)
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(registration);
            if (!SameDirectory(path,key?.GetValue("Location") as string) || key == null
                || key.GetValue("Version") as string != version.ToString(3)
                || !Guid.TryParse(key.GetValue("Product") as string,out var product)
                || product != ProductId(version,family.ToString("D"))) return false;
            string id = product.ToString("B").ToUpperInvariant();
            return MsiQueryProductState(id) == 5
                && (version == new Version(1,0,0) && SameDirectory(path,DefaultDirectory) || SameDirectory(path,Location(id)))
                && !File.Exists(Path.Combine(path,PortableUpdate.Inventory))
                && (File.GetAttributes(path) & FileAttributes.ReparsePoint) == 0;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException or System.Security.SecurityException)
        { return false; }
    }

    internal static bool ValidateTarget(string directory,Version version)
    {
        if (Registered(directory,version)) return true;
        // A stale app marker or a missing portable inventory must never allow
        // directory replacement of an installed or partly repaired copy.
        using var key = Registry.CurrentUser.OpenSubKey(Registration);
        if (SameDirectory(directory,DefaultDirectory) || SameDirectory(directory,key?.GetValue("Location") as string)
            || SameDirectory(directory,Location(ProductId(version).ToString("B").ToUpperInvariant()))
            || !File.Exists(Path.Combine(directory,PortableUpdate.Inventory)))
            throw new InvalidDataException("无法确认当前安装位置。安装版请使用同版本 MSI 修复，便携版请重新完整解压。");
        PortableUpdate.ValidateDirectory(directory,version);
        return false;
    }

    internal static void CheckPackage(string package,Version version)
    {
        if (!File.Exists(package) || (File.GetAttributes(package) & FileAttributes.ReparsePoint) != 0
            || MsiOpenDatabase(package,IntPtr.Zero,out uint database) != 0)
            throw new InvalidDataException("没有可用的 Windows 安装程序，请重新下载 MSI。");
        try
        {
            if (!Guid.TryParse(Property(database,"UpgradeCode"),out var upgrade) || upgrade != Guid.Parse(UpgradeCode)
                || !Guid.TryParse(Property(database,"ProductCode"),out var product) || product != ProductId(version)
                || Property(database,"ProductVersion") != version.ToString(3)
                || Property(database,"ProductName") != "Kazumi Native")
                throw new InvalidDataException("Windows 安装程序与预期版本不符。");
        }
        finally { MsiCloseHandle(database); }
    }

    private static string Property(uint database, string name)
    {
        const string error = "无法核实 Windows 安装程序信息。";
        if (MsiDatabaseOpenView(database,$"SELECT Value FROM Property WHERE Property='{name}'",out var view) != 0)
            throw new InvalidDataException(error);
        try
        {
            if (MsiViewExecute(view,0) != 0 || MsiViewFetch(view,out var record) != 0)
                throw new InvalidDataException(error);
            try
            {
                uint length = 128;
                var value = new StringBuilder((int)length);
                if (MsiRecordGetString(record,1,value,ref length) != 0) throw new InvalidDataException(error);
                return value.ToString();
            }
            finally { MsiCloseHandle(record); }
        }
        finally { MsiCloseHandle(view); }
    }

    internal static async Task<FileStream> VerifyAsync(string package,string digest,Version version,CancellationToken token)
    {
        var file = new FileStream(package,FileMode.Open,FileAccess.Read,FileShare.Read,131072,
            FileOptions.Asynchronous | FileOptions.SequentialScan);
        try
        {
            var actual = await SHA256.HashDataAsync(file,token).ConfigureAwait(false);
            if (!Convert.ToHexString(actual).Equals(digest,StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("安装程序已变化，请重新下载。");
            CheckPackage(package,version);
            return file;
        }
        catch
        {
            file.Dispose();
            throw;
        }
    }

    // Keep the most recent installer available for repair. Never delete other
    // downloads, an incomplete job, a portable backup or a directory with extra files.
    internal static async Task RemoveOlderInstallersAsync(string root,Version current)
    {
        var updates = new DirectoryInfo(Path.Combine(root,"Updates"));
        try
        {
            if (!updates.Exists || updates.Attributes.HasFlag(FileAttributes.ReparsePoint)) return;
            foreach (var job in updates.EnumerateDirectories())
            {
                if (!Guid.TryParseExact(job.Name,"N",out _) || job.Attributes.HasFlag(FileAttributes.ReparsePoint)) continue;
                try
                {
                    var proof = new FileInfo(Path.Combine(job.FullName,"installed.sha256"));
                    if (!proof.Exists || proof.Attributes.HasFlag(FileAttributes.ReparsePoint) ||
                        proof.Length > 128 || job.EnumerateFileSystemInfos().Take(3).Count() != 2) continue;
                    var fields = (await File.ReadAllTextAsync(proof.FullName)).Split(' ');
                    if (fields.Length != 2 || !Version.TryParse(fields[0],out var version) ||
                        version.Build < 0 || version.Revision != -1 || version >= current ||
                        fields[1].Length != 64 || !fields[1].All(char.IsAsciiHexDigit)) continue;
                    var package = Path.Combine(job.FullName,$"Kazumi-{version}-win-x64.msi");
                    if (!File.Exists(package) || File.GetAttributes(package).HasFlag(FileAttributes.ReparsePoint)) continue;
                    await using (await VerifyAsync(package,fields[1],version,CancellationToken.None)) { }
                    File.Delete(package);
                    proof.Delete();
                    job.Delete();
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidDataException) { }
            }
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
    }

    internal static async Task LaunchAsync(string package,string digest,Version version,CancellationToken token)
    {
        await using var locked = await VerifyAsync(package,digest,version,token);
        token.ThrowIfCancellationRequested();
        await File.WriteAllTextAsync(Path.Combine(Path.GetDirectoryName(package)!,"installed.sha256"),$"{version} {digest}",token);
        // The MSI wizard confirms the registered destination before copying files.
        using var setup = Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"msiexec.exe"))
        {
            UseShellExecute = false, WorkingDirectory = Environment.SystemDirectory,
            ArgumentList = { "/i", package, "/norestart" }
        }) ?? throw new IOException("无法启动 Windows Installer。");
    }

    [DllImport("msi.dll",CharSet=CharSet.Unicode)]
    private static extern int MsiQueryProductState(string product);
    [DllImport("msi.dll",CharSet=CharSet.Unicode)]
    private static extern uint MsiGetProductInfo(string product,string property,StringBuilder value,ref uint length);
    [DllImport("msi.dll",CharSet=CharSet.Unicode)]
    private static extern uint MsiOpenDatabase(string file, IntPtr readOnly, out uint database);
    [DllImport("msi.dll",CharSet=CharSet.Unicode)]
    private static extern uint MsiDatabaseOpenView(uint database, string query, out uint view);
    [DllImport("msi.dll")]
    private static extern uint MsiViewExecute(uint view,uint parameters);
    [DllImport("msi.dll")]
    private static extern uint MsiViewFetch(uint view,out uint record);
    [DllImport("msi.dll",CharSet=CharSet.Unicode)]
    private static extern uint MsiRecordGetString(uint record,uint field,StringBuilder result,ref uint length);
    [DllImport("msi.dll")]
    private static extern uint MsiCloseHandle(uint handle);
}
