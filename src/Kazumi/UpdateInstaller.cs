using System.Diagnostics;
using System.Reflection;
using System.Windows;

namespace Kazumi;

// The verified, unpacked new version doubles as a short-lived helper. It obtains the installation
// path from the still-running parent process, never from an arbitrary command-line path.
internal static class UpdateInstaller
{
    public const string ApplyCommand = "--kazumi-apply";
    public const string CompletedCommand = "--kazumi-updated";
    internal static string JobFolder(string root, Guid id) => Path.Combine(root,"Updates",id.ToString("N"));
    private static string Signal(Guid id) => @"Local\Kazumi.Native.Upgrade." + id.ToString("N");
    private static Version Current => Version.Parse(BuildInfo.Version);

    internal static async Task PrepareAsync(AppRelease release,string archive,Guid id,string root,CancellationToken token)
    {
        if (release.Version <= Current || release.Sha256 == null) throw new InvalidDataException("更新版本或摘要无效。");
        string folder = JobFolder(root,id);
        if (!PortableUpdate.IsChild(folder,archive)) throw new InvalidDataException("下载目录无效。");
        if (!string.Equals(Path.GetFullPath(archive),Path.Combine(folder,release.FileName),StringComparison.OrdinalIgnoreCase)
            || WindowsInstallation.ValidateTarget(AppContext.BaseDirectory,Current) != release.Installer)
            throw new InvalidDataException("安装方式与下载的文件不一致。请重新检查更新。");
        if (release.Installer)
        {
            await WindowsInstallation.LaunchAsync(archive,release.Sha256,release.Version,token);
            return;
        }
        var extracted = await PortableUpdate.ExtractAsync(archive,release.Sha256,release.Version,folder,token);
        await File.WriteAllTextAsync(Path.Combine(folder,"verified.sha256"),release.Sha256,token);
        using var ready = new EventWaitHandle(false,EventResetMode.ManualReset,Signal(id),out bool created);
        if (!created) throw new IOException("已有更新正在运行。");
        var start = new ProcessStartInfo(Path.Combine(extracted,"Kazumi.exe"))
        {
            UseShellExecute = false, WorkingDirectory = extracted,
            ArgumentList = { ApplyCommand,Environment.ProcessId.ToString(),id.ToString("N") }
        };
        token.ThrowIfCancellationRequested();
        using var helper = Process.Start(start) ?? throw new IOException("无法准备切换版本。");
        for (int i = 0; i < 900; i++)
        {
            if (ready.WaitOne(0)) return;
            if (helper.HasExited) throw new IOException("更新准备失败，原版仍可使用。");
            await Task.Delay(100);
        }
        throw new TimeoutException("准备超时，已保留当前版本。");
    }

    internal static int Apply(string[] args,string root)
    {
        if (args.Length != 3 || !int.TryParse(args[1],out int pid) || pid == Environment.ProcessId ||
            !Guid.TryParseExact(args[2],"N",out var id)) return 2;
        string baseDir = Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
        string folder = JobFolder(root,id);
        string title = "Kazumi-" + BuildInfo.Version + "-win-x64";
        if (!string.Equals(baseDir,Path.Combine(folder,title),StringComparison.OrdinalIgnoreCase)) return 2;
        string? target = null;
        bool restarting = false;
        try
        {
            using var parent = Process.GetProcessById(pid);
            using var ready = EventWaitHandle.OpenExisting(Signal(id));
            var app = new FileInfo(parent.MainModule!.FileName);
            if (!app.Name.Equals("Kazumi.exe",StringComparison.OrdinalIgnoreCase) || app.Directory?.Parent == null) return 2;
            target = app.Directory.FullName;
            if (PortableUpdate.IsChild(target,folder) || PortableUpdate.IsChild(folder,target)) return 2;
            var previous = Version.Parse(AssemblyName.GetAssemblyName(Path.Combine(target,"Kazumi.dll")).Version!.ToString(3));
            if (previous >= Current) return 2;
            if (WindowsInstallation.ValidateTarget(target,previous)) return 2;
            string digest = File.ReadAllText(Path.Combine(folder,"verified.sha256")).Trim();
            string destinationParent = app.Directory.Parent.FullName;
            string stage = Path.Combine(destinationParent,".Kazumi-new-" + id.ToString("N"));
            string transfer = Path.Combine(destinationParent,".Kazumi-transfer-" + id.ToString("N"));
            if (Directory.Exists(stage) || Directory.Exists(transfer)) return 2;
            var incoming = Task.Run(() => PortableUpdate.ExtractAsync(Path.Combine(folder,title+".zip"),digest,Current,transfer)).GetAwaiter().GetResult();
            PortableUpdate.MoveVerified(incoming, stage, Current);
            Directory.Delete(transfer); // now empty
            ready.Set();
            if (!parent.WaitForExit(45000)) return 3;
            restarting = true;
            var backup = PortableUpdate.Swap(target,previous,stage,Current);
            try
            {
                Start(target,CompletedCommand,id.ToString("N"));
            }
            catch
            {
                PortableUpdate.MoveVerified(target, stage, Current);
                PortableUpdate.MoveVerified(backup, target, previous);
                throw;
            }
            return 0;
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or ArgumentException
            or InvalidDataException or InvalidOperationException or BadImageFormatException or System.ComponentModel.Win32Exception
            or WaitHandleCannotBeOpenedException or FormatException)
        {
            MessageBox.Show("未能切换版本。请关闭占用程序目录的其他应用，并检查剩余空间。原文件保留在安装目录或同级备份目录。",
                "Kazumi 更新", MessageBoxButton.OK, MessageBoxImage.Warning);
            if (restarting && target != null && File.Exists(Path.Combine(target,"Kazumi.exe")))
            {
                try { Start(target); } catch (Exception) { /* The previous directory is still usable manually. */ }
            }
            return 1;
        }
    }

    private static void Start(string directory,params string[] args)
    {
        var start = new ProcessStartInfo(Path.Combine(directory,"Kazumi.exe"))
            { UseShellExecute = false, WorkingDirectory = directory };
        foreach (var arg in args) start.ArgumentList.Add(arg);
        using var process = Process.Start(start) ?? throw new IOException("无法启动目标版本。");
    }

    // Only remove this job's known, validated package files. Keep the previous portable application.
    internal static async Task CleanAsync(string root,Guid id)
    {
        await Task.Delay(4000).ConfigureAwait(false);
        try
        {
            var job = JobFolder(root,id);
            string name = "Kazumi-" + BuildInfo.Version + "-win-x64";
            string temp = Path.Combine(job,name);
            if (!Directory.Exists(temp) || new DirectoryInfo(job).Attributes.HasFlag(FileAttributes.ReparsePoint)) return;
            PortableUpdate.ValidateDirectory(temp, Current);
            foreach (string path in Directory.EnumerateFiles(temp,"*",SearchOption.AllDirectories)) File.Delete(path);
            foreach (string path in Directory.EnumerateDirectories(temp,"*",SearchOption.AllDirectories).OrderByDescending(s => s.Length))
                Directory.Delete(path);
            Directory.Delete(temp);
            File.Delete(Path.Combine(job,name+".zip"));
            File.Delete(Path.Combine(job,"verified.sha256"));
            Directory.Delete(job);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException or BadImageFormatException) { }
    }
}
