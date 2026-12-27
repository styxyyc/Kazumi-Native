using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;

namespace Kazumi.Core;

/// <summary>Validates an already downloaded Windows release before opening any executable.</summary>
public static class PortableUpdate
{
    public const string Inventory = "Kazumi.portable";
    private const long MaxUnpacked = 2L * 1024 * 1024 * 1024;
    private static readonly string[] Mandatory = [
        "Kazumi.exe","Kazumi.dll","Kazumi.Core.dll","Kazumi.runtimeconfig.json","coreclr.dll","PresentationFramework.dll",
        "libvlc/win-x64/libvlc.dll","Assets/Dusk.mp4",Inventory];

    public static async Task<string> ExtractAsync(string archive, string digest, Version version, string parent,
        CancellationToken token = default)
    {
        string folder = $"Kazumi-{version.ToString(3)}-win-x64";
        await using var file = new FileStream(archive, FileMode.Open, FileAccess.Read, FileShare.Read, 128*1024,
            FileOptions.Asynchronous | FileOptions.SequentialScan);
        var hash = Convert.ToHexString(await SHA256.HashDataAsync(file, token));
        if (!hash.Equals(digest,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("下载文件已变化，无法安装。");
        file.Position = 0;
        using var zip = new ZipArchive(file, ZipArchiveMode.Read);
        var files = Inspect(zip,folder);
        var destination = Path.GetFullPath(Path.Combine(parent,folder));
        if (Directory.Exists(destination) || File.Exists(destination)) throw new IOException("目标目录已存在，请选择空目录。");
        Directory.CreateDirectory(destination);
        foreach (var (relative, entry) in files)
        {
            token.ThrowIfCancellationRequested();
            var target = Path.GetFullPath(Path.Combine(destination,relative));
            if (!IsChild(destination, target)) throw new InvalidDataException("文件目录越界。");
            var directory = Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            for (var info = directory; info != null && IsChild(parent, info.FullName); info = info.Parent)
                if ((info.Attributes & FileAttributes.ReparsePoint) != 0) throw new IOException("更新目录不可包含链接。");
            using var read = entry.Open();
            await using var write = new FileStream(target, FileMode.CreateNew, FileAccess.Write, FileShare.None, 81920,
                FileOptions.Asynchronous);
            await read.CopyToAsync(write,token);
            if (write.Length != entry.Length) throw new InvalidDataException("更新包内容不完整。");
        }
        ValidateDirectory(destination,version);
        return destination;
    }

    internal static Dictionary<string,ZipArchiveEntry> Inspect(ZipArchive zip,string folder)
    {
        if (zip.Entries.Count is 0 or > 8192) throw new InvalidDataException("更新包文件数异常。");
        long total = 0;
        var result = new Dictionary<string,ZipArchiveEntry>(StringComparer.OrdinalIgnoreCase);
        foreach (var entry in zip.Entries)
        {
            var key = entry.FullName.Replace('\\','/');
            if (!key.StartsWith(folder + "/",StringComparison.Ordinal) ||
                (entry.ExternalAttributes & 0x400) != 0 || ((entry.ExternalAttributes >> 16) & 0xF000) == 0xA000)
                throw new InvalidDataException("更新包包含无效目录或链接。");
            var relative = key[(folder.Length+1)..];
            if (relative == "") continue;
            bool directory = key.EndsWith('/');
            if (directory) relative = relative[..^1];
            if (!ValidName(relative) || entry.Length < 0 || entry.Length > MaxUnpacked - total ||
                (directory && entry.Length > 0) || (!directory && !result.TryAdd(relative,entry)))
                throw new InvalidDataException("更新包包含重复、过大或非法的路径。");
            total += entry.Length;
        }
        if (!Mandatory.All(result.ContainsKey)) throw new InvalidDataException("不完整的 Windows 发布包。");
        return result;
    }

    private static bool ValidName(string path) => path.Length is > 0 and <= 240 && path.Split('/').All(segment =>
        !string.IsNullOrWhiteSpace(segment) && !segment.EndsWith(' ') && !segment.EndsWith('.') &&
        segment.IndexOfAny(['\\',':','*','?','"','<','>','|']) < 0 && !segment.Any(char.IsControl) &&
        !System.Text.RegularExpressions.Regex.IsMatch(segment, @"^(?i:CON|AUX|PRN|NUL|COM[1-9]|LPT[1-9])(?:\.|$)"));

    public static bool IsChild(string folder, string path) =>
        Path.GetFullPath(path).StartsWith(Path.TrimEndingDirectorySeparator(Path.GetFullPath(folder)) + Path.DirectorySeparatorChar,
            StringComparison.OrdinalIgnoreCase);

    public static void ValidateDirectory(string path, Version version)
    {
        var folder = new DirectoryInfo(path);
        if (folder.Parent == null || (folder.Attributes & FileAttributes.ReparsePoint) != 0 ||
            !Mandatory.All(item => File.Exists(Path.Combine(folder.FullName,item))))
            throw new InvalidDataException("仅支持独立解压的 Windows 便携目录。");
        string index = Path.Combine(folder.FullName,Inventory);
        if (new FileInfo(index).Length > 2 * 1024 * 1024) throw new InvalidDataException("发行清单过大。");
        var lines = File.ReadAllLines(index);
        if (lines.Length < 2 || lines[0] != "Kazumi Native Windows " + version.ToString(3))
            throw new InvalidDataException("发行清单与版本不符。");
        var expected = new HashSet<string>(lines.Skip(1),StringComparer.OrdinalIgnoreCase) { Inventory };
        var actual = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var pending = new Stack<DirectoryInfo>();
        pending.Push(folder);
        while (pending.TryPop(out var current))
        {
            foreach (var item in current.EnumerateFileSystemInfos())
            {
                if ((item.Attributes & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidDataException("程序目录中存在链接，请改为手动更新。");
                if (item is DirectoryInfo sub) pending.Push(sub);
                else actual.Add(Path.GetRelativePath(folder.FullName,item.FullName).Replace('\\','/'));
            }
        }
        if (!expected.SetEquals(actual))
            throw new InvalidDataException("程序目录含额外文件或有文件缺失。请打开发布页，单独解压更新。");
        foreach (var dll in new[] {"Kazumi.dll","Kazumi.Core.dll"})
        {
            var assembly = AssemblyName.GetAssemblyName(Path.Combine(path,dll));
            if (assembly.Name != Path.GetFileNameWithoutExtension(dll) ||
                assembly.Version?.ToString(3) != version.ToString(3))
                throw new InvalidDataException("程序组件与版本不符。");
        }
    }

    // Windows may temporarily keep a handle open on a newly extracted executable. Only retry a
    // directory move for access/sharing violations, never overwrite an existing target or skip validation.
    public static void MoveVerified(string source, string destination, Version version)
    {
        FileMoves.RetryBusy(() =>
        {
            ValidateDirectory(source, version);
            if (Directory.Exists(destination) || File.Exists(destination))
                throw new InvalidDataException("更新目标已被占用，请重新选择空目录。");
            Directory.Move(source, destination);
        });
    }

    public static string Swap(string current, Version previous, string stage, Version next)
    {
        var live = new DirectoryInfo(current);
        var replacement = new DirectoryInfo(stage);
        if (next <= previous || live.Parent == null || live.FullName.Equals(replacement.FullName,StringComparison.OrdinalIgnoreCase)
            || !live.Parent.FullName.Equals(replacement.Parent?.FullName,StringComparison.OrdinalIgnoreCase)
            || !replacement.Name.StartsWith(".Kazumi-new-",StringComparison.Ordinal))
            throw new InvalidDataException("更新目标目录或版本无效。");
        ValidateDirectory(stage,next);
        string backup = Path.Combine(live.Parent.FullName,$"Kazumi-{previous.ToString(3)}-backup-{Guid.NewGuid():N}");
        MoveVerified(current, backup, previous);
        try { MoveVerified(stage, current, next); }
        catch
        {
            MoveVerified(backup, current, previous);
            throw;
        }
        return backup;
    }
}
