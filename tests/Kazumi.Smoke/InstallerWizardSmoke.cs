using System.Diagnostics;
using Kazumi;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media.Imaging;

internal static class InstallerWizardSmoke
{
    private const uint Click = 0x00f5, Close = 0x0010;
    private const int PathId = 101, BrowseId = 102, ResetId = 103, StartId = 104, CancelId = 105;
    private const int InfoId = 108, HeadingId = 110, DetailId = 111;
    private static string Label(IntPtr child)
    {
        var text = new StringBuilder(1024);
        GetText(child,0x000d,(IntPtr)text.Capacity,text);
        return text.ToString();
    }
    private static void Press(IntPtr control)
    {
        if (control == IntPtr.Zero || !IsWindowVisible(control) ||
            !PostMessage(control,Click,IntPtr.Zero,IntPtr.Zero))
            throw new Exception("Missing wizard control.");
    }
    private static void SetPath(IntPtr control,string value)
    {
        if (SetText(control,0x000c,IntPtr.Zero,value) == IntPtr.Zero || Label(control) != value)
            throw new Exception("Could not edit installation path.");
    }
    private static void Wait(Func<bool> condition,string name)
    {
        for (int i = 0; i < 300; i++) { if (condition()) return; Thread.Sleep(60); }
        throw new TimeoutException("Wizard timed out waiting for " + name);
    }
    private static string Custom(string root) => Path.Combine(root,"我的 应用","Kazumi Native");

    // Only target a wizard with both our unique product name and native window
    // class. Windows Installer can run embedded UIs in a separate msiexec host.
    internal static void Run(string token,string mode)
    {
        if (!Guid.TryParseExact(token,"N",out _)) throw new ArgumentException(nameof(token));
        bool legacy = mode == "--wizard-legacy", interrupt = mode == "--wizard-interrupt";
        bool upgrade = mode == "--wizard-upgrade" || legacy, repair = mode == "--wizard-repair";
        bool dark = mode == "--wizard-dark", install = mode == "--wizard-install" || upgrade || repair;
        string root = Path.GetFullPath(Path.Combine(".builds","msi","test-"+token));
        string package = Path.Combine(root,upgrade ? "new.msi" : "old.msi");
        if (!File.Exists(package)) throw new FileNotFoundException("Missing wizard fixture");
        string testName = "Kazumi Test "+token;
        var start = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory,"msiexec.exe"))
        {
            UseShellExecute = false, WindowStyle = ProcessWindowStyle.Hidden,
            ArgumentList = { "/i",package,"/norestart","KAZUMITESTTHEME="+(dark ? "Dark" : "Light"),
                "/L*v",Path.Combine(root,mode[2..]+".log") }
        };
        using var process = Process.Start(start)!;
        IntPtr dialog = IntPtr.Zero;
        IntPtr Control(int id) => GetDlgItem(dialog,id);
        try
        {
            Wait(() => process.HasExited ||
                ((dialog = FindWindow("Kazumi.Native.Setup",testName)) != IntPtr.Zero &&
                IsWindowVisible(Control(StartId)) && IsWindowVisible(Control(PathId))),"Kazumi interface");
            if (process.HasExited) throw new Exception("Wizard exited early " + process.ExitCode);
            GetWindowThreadProcessId(dialog,out uint pid);
            if (Process.GetProcessById((int)pid).ProcessName != "msiexec") throw new Exception("Unexpected wizard host.");
            if (!Label(Control(InfoId)).Contains("x64")) throw new Exception("Missing build description.");
            var path = Control(PathId);
            var expected = legacy ? Path.Combine(root,"app") : Custom(root);
            if (upgrade || repair)
            {
                if (Label(path) != expected || IsWindowVisible(Control(BrowseId)) || IsWindowVisible(Control(ResetId)) ||
                    (GetWindowLong(path,-16) & 0x800) == 0 || Label(Control(StartId)) != (upgrade ? "更新" : "修复"))
                    throw new Exception("Registered folder must be preserved during upgrade/repair. Found " + Label(path));
                Capture(dialog,upgrade ? "upgrade" : "repair");
            }
            else
            {
                if (Label(path) != Path.Combine(root,"app") || !IsWindowVisible(Control(BrowseId)) ||
                    Label(Control(StartId)) != "安装") throw new Exception("Install path and controls");
                if (!install && !interrupt)
                {
                    var drive = Path.GetPathRoot(root)!;
                    string example = new[] { "Apps","Programs","Applications","Video" }
                        .Select(x => Path.Combine(drive,x,"Kazumi Native"))
                        .First(x => !Directory.Exists(x) && !File.Exists(x));
                    SetPath(path,example);
                    Wait(() => IsWindowVisible(Control(ResetId)) && Label(Control(DetailId)).Contains(drive[0]+" 盘"),"space and reset");
                    Thread.Sleep(180);
                    Capture(dialog,dark ? "dark" : "light");
                    Press(Control(ResetId));
                    Wait(() => Label(path) == Path.Combine(root,"app"),"restore default");
                    if (!dark)
                    {
                        Capture(dialog,"long");
                        Press(Control(BrowseId));
                        IntPtr picker = IntPtr.Zero;
                        Wait(() => (picker = GetLastActivePopup(dialog)) != dialog && picker != IntPtr.Zero &&
                            IsWindowVisible(picker) && Label(picker).Contains("选择 Kazumi 安装位置"),"system folder picker");
                        PostMessage(picker,Close,IntPtr.Zero,IntPtr.Zero);
                        Wait(() => GetLastActivePopup(dialog) == dialog && IsWindowEnabled(dialog),"return from picker");
                        if (Label(path) != Path.Combine(root,"app")) throw new Exception("Picker cancellation changed path.");
                        Press(Control(BrowseId));
                        Wait(() => (picker = GetLastActivePopup(dialog)) != dialog && picker != IntPtr.Zero &&
                            IsWindowVisible(GetDlgItem(picker,1)) && IsWindowEnabled(GetDlgItem(picker,1)) &&
                            Label(picker).Contains("选择 Kazumi 安装位置"),"folder selection");
                        Thread.Sleep(300);
                        Press(GetDlgItem(picker,1));
                        Wait(() => GetLastActivePopup(dialog) == dialog && IsWindowEnabled(dialog),"apply selected folder");
                        Wait(() => Label(path) != Path.Combine(root,"app"),"folder picker result");
                        if (Label(path) != Path.Combine(root,"Kazumi Native"))
                            throw new Exception("Unexpected picker result " + Label(path));
                        foreach (var (input,warning) in new[] {
                            (@"D:\","完整目录"), (@"..\Apps","完整目录"), (Path.Combine(root,"bad?path"),"无效字符"),
                            (Path.Combine(root,"CON"),"名称无效"), (root,"已有内容"),
                            (Path.Combine(root,new string('x',253)),"过长") })
                        {
                            SetPath(path,input);
                            Wait(() => Label(Control(DetailId)).Contains(warning),"inline warning for "+input);
                            Send(Control(StartId),Click,IntPtr.Zero,IntPtr.Zero);
                            Wait(() => Label(Control(DetailId)).Contains(warning) && IsWindowVisible(Control(StartId)),"directory check for "+input);
                            if (Directory.Exists(Path.Combine(root,"app"))) throw new Exception("Unexpected installation.");
                        }
                    }
                }
                else SetPath(path,expected);
            }
            if (interrupt)
            {
                Press(Control(StartId));
                Wait(() => Label(Control(DetailId)).Contains('%') && !IsWindowVisible(Control(StartId)),"installer progress");
                Capture(dialog,"progress");
                Press(Control(CancelId));
                Wait(() => Label(Control(HeadingId)) == "安装已取消","confirmed cancellation");
                Thread.Sleep(150);
                Capture(dialog,"stopped");
                Press(Control(StartId));
            }
            else if (install)
            {
                Press(Control(StartId));
                Wait(() => process.HasExited || Label(Control(CancelId)) == "完成" || Label(Control(StartId)) == "关闭",
                    "installation completion, current hint " + Label(Control(DetailId)));
                if (process.HasExited || Label(Control(StartId)) != "打开 Kazumi" ||
                    !Label(Control(HeadingId)).EndsWith("完成") || !File.Exists(Path.Combine(expected,"Kazumi.exe")))
                    throw new Exception("Failed to install " + Label(Control(DetailId)));
                Thread.Sleep(160);
                Capture(dialog,"finish");
            }
            if (!interrupt) Press(Control(CancelId));
            if (!process.WaitForExit(30000) || process.ExitCode != (install ? 0 : 1602))
                throw new Exception("Windows Installer status " + (process.HasExited ? process.ExitCode : "busy") + " at " + root);
        }
        finally
        {
            if (!process.HasExited && dialog != IntPtr.Zero && FindWindow("Kazumi.Native.Setup",testName) == dialog)
            {
                var popup = GetLastActivePopup(dialog);
                if (popup != IntPtr.Zero && popup != dialog) PostMessage(popup,Close,IntPtr.Zero,IntPtr.Zero);
                PostMessage(dialog,Close,IntPtr.Zero,IntPtr.Zero);
                if (!process.WaitForExit(5000) && FindWindow("Kazumi.Native.Setup",testName) == dialog)
                {
                    PostMessage(dialog,Close,IntPtr.Zero,IntPtr.Zero);
                    process.WaitForExit(10000);
                }
            }
        }
        if (!install && (Directory.Exists(Path.Combine(root,"app")) || File.Exists(Path.Combine(Custom(root),"Kazumi.exe")) || (!interrupt && Directory.Exists(Custom(root)))))
            throw new Exception("Cancelled wizard modified the target.");
        Console.WriteLine("Kazumi MSI " + mode + " passed, " +
            (install ? "confirmed location and completion." : interrupt ? "stopped before completion." : "checked theme, path input and cancellation."));
    }

    internal static void Registration(string token,string number)
    {
        if (!Guid.TryParseExact(token,"N",out var family)) throw new ArgumentException(nameof(token));
        var version = Version.Parse(number);
        string root = Path.GetFullPath(Path.Combine(".builds","msi","test-"+token));
        string location = Custom(root), key = @"Software\KazumiTest" + token;
        if (!WindowsInstallation.MatchesInstallation(location,version,key,family) ||
            !WindowsInstallation.MatchesInstallation(location+@"\",version,key,family) ||
            WindowsInstallation.MatchesInstallation(root,version,key,family) ||
            WindowsInstallation.MatchesInstallation(location,version,key,Guid.Empty) ||
            WindowsInstallation.MatchesInstallation(location,new Version(1,2,3),key,family))
            throw new Exception("Updater verification of Windows Installer product and selected folder failed.");
        Console.WriteLine("Verified app recognition of the registered custom location and original product identity.");
    }

    internal static async Task CheckCacheAsync(string installer,string digest,Version version)
    {
        var temp = Directory.CreateTempSubdirectory("KazumiInstallerTest-");
        var root = temp.FullName;
        var folder = UpdateInstaller.JobFolder(root,Guid.NewGuid());
        Directory.CreateDirectory(folder);
        var package = Path.Combine(folder,$"Kazumi-{version}-win-x64.msi");
        var receipt = Path.Combine(folder,"installed.sha256");
        string unrelated = Path.Combine(folder,"other.txt");
        try
        {
            File.Copy(installer,package);
            await File.WriteAllTextAsync(receipt,$"{version} {digest}");
            await WindowsInstallation.RemoveOlderInstallersAsync(root,version);
            if (!File.Exists(package)) throw new Exception("Current repair source removed.");
            var newer = new Version(version.Major,version.Minor,version.Build+1);
            await File.WriteAllTextAsync(unrelated,"unrelated");
            await WindowsInstallation.RemoveOlderInstallersAsync(root,newer);
            if (!File.Exists(unrelated) || !File.Exists(package)) throw new Exception("Changed update job removed.");
            File.Delete(unrelated);
            await File.WriteAllTextAsync(receipt,$"{version} {new string('0',64)}");
            await WindowsInstallation.RemoveOlderInstallersAsync(root,newer);
            if (!File.Exists(package)) throw new Exception("Unknown payload removed.");
            await File.WriteAllTextAsync(receipt,$"{version} {digest}");
            await WindowsInstallation.RemoveOlderInstallersAsync(root,newer);
            if (Directory.Exists(folder)) throw new Exception("Obsolete installer retained.");
        }
        finally
        {
            foreach (var file in new[]{package,receipt,unrelated}) if (File.Exists(file)) File.Delete(file);
            if (Directory.Exists(folder)) Directory.Delete(folder);
            Directory.Delete(Path.Combine(root,"Updates"));
            temp.Delete();
        }
        Console.WriteLine("Verified prior MSI cleanup, current repair source and unrelated file protection.");
    }

    // Check rendered rows too. A stale copy underneath a moved STATIC can
    // leave a second, clipped line even when WM_GETTEXT is exactly right.
    private static void CheckCancelLine(BitmapSource frame)
    {
        var gray = new FormatConvertedBitmap(frame,System.Windows.Media.PixelFormats.Gray8,null,0);
        int width = frame.PixelWidth, height = frame.PixelHeight;
        double scale = height/322.0;
        var pixels = new byte[width*height];
        gray.CopyPixels(pixels,width,0);
        int first = height, last = -1;
        for (int y=(int)(150*scale);y<(int)(231*scale);y++)
        {
            int row = y*width, background = pixels[row+width/64], ink = 0;
            for (int x=width/20; x<width*19/20; x++)
                if (Math.Abs(pixels[row+x]-background)>38) ++ink;
            if (ink < 8) continue;
            first = Math.Min(first,y);
            last = y;
        }
        double lines = (last-first+1)/scale;
        if (lines < 8 || lines > 17) throw new Exception($"Cancellation message missing or duplicated ({lines:F1} DIP).");
        Console.WriteLine($"One visible cancellation line ({lines:F1} DIP).");
    }

    private static void CheckEdge(BitmapSource frame, bool dark)
    {
        // Match the green channel of the native theme's line and background.
        // A missing alpha byte lets DWM blend the edge with whatever is behind it.
        var rgb = new FormatConvertedBitmap(frame, System.Windows.Media.PixelFormats.Bgr32, null, 0);
        int Green(int x, int y)
        {
            var pixel = new byte[4];
            rgb.CopyPixels(new Int32Rect(x, y, 1, 1), pixel, 4, 0);
            return pixel[1];
        }
        int width = rgb.PixelWidth, height = rgb.PixelHeight;
        int line = dark ? 78 : 224, fill = dark ? 37 : 255;
        foreach (var (x, y) in new[] { (0, height/2), (width-1, height/2), (width/2, 0), (width/2, height-1) })
        {
            int inside = Green(Math.Clamp(x, 1, width-2), Math.Clamp(y, 1, height-2));
            if (Math.Abs(Green(x, y) - line) > 4 || Math.Abs(inside - fill) > 4)
                throw new Exception($"Unexpected installer outline at {x},{y}: edge={Green(x, y)}, inset={inside}");
        }
        Console.WriteLine($"Verified all four installer edges at one pixel ({(dark ? "dark" : "light")}).");
    }

    private static void Capture(IntPtr dialog,string name)
    {
        if (!GetWindowRect(dialog,out var bounds)) throw new Exception("Missing wizard bounds.");
        int width = bounds.Right-bounds.Left, height = bounds.Bottom-bounds.Top;
        var source = GetWindowDC(dialog);
        var target = CreateCompatibleDC(source);
        var bitmap = CreateCompatibleBitmap(source,width,height);
        var previous = SelectObject(target,bitmap);
        try
        {
            if (!PrintWindow(dialog,target,2)) throw new Exception("Unable to capture the wizard.");
            var frame = Imaging.CreateBitmapSourceFromHBitmap(bitmap,IntPtr.Zero,Int32Rect.Empty,BitmapSizeOptions.FromEmptyOptions());
            var encoder = new PngBitmapEncoder();
            encoder.Frames.Add(BitmapFrame.Create(frame));
            Directory.CreateDirectory(".builds/screens");
            using var output = File.Create(".builds/screens/installer-"+name+".png");
            encoder.Save(output);
            if (name == "stopped") CheckCancelLine(frame);
            if (name is "light" or "dark" && !DesktopFrame.Modern && !SystemParameters.HighContrast)
                CheckEdge(frame, name == "dark");
        }
        finally
        {
            SelectObject(target,previous);
            DeleteObject(bitmap);
            DeleteDC(target);
            ReleaseDC(dialog,source);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct Bounds { internal int Left,Top,Right,Bottom; }
    [DllImport("user32",EntryPoint="SendMessageW")] private static extern IntPtr Send(IntPtr hwnd,uint msg,IntPtr wparam,IntPtr lparam);
    [DllImport("user32")] private static extern IntPtr GetDlgItem(IntPtr hwnd,int id);
    [DllImport("user32")] private static extern IntPtr GetLastActivePopup(IntPtr hwnd);
    [DllImport("user32")] private static extern bool IsWindowVisible(IntPtr hwnd);
    [DllImport("user32")] private static extern bool IsWindowEnabled(IntPtr hwnd);
    [DllImport("user32",EntryPoint="GetWindowLongW")] private static extern int GetWindowLong(IntPtr hwnd,int index);
    [DllImport("user32",EntryPoint="SendMessageW",CharSet=CharSet.Unicode)] private static extern IntPtr SetText(IntPtr hwnd,uint msg,IntPtr arg,string text);
    [DllImport("user32",CharSet=CharSet.Unicode)] private static extern IntPtr FindWindow(string? className,string title);
    [DllImport("user32")] private static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
    [DllImport("user32",EntryPoint="SendMessageW",CharSet=CharSet.Unicode)] private static extern IntPtr GetText(IntPtr hwnd,uint msg,IntPtr size,StringBuilder result);
    [DllImport("user32")] private static extern bool PostMessage(IntPtr hwnd,uint msg,IntPtr w,IntPtr l);
    [DllImport("user32")] private static extern bool GetWindowRect(IntPtr hwnd,out Bounds rect);
    [DllImport("user32")] private static extern IntPtr GetWindowDC(IntPtr hwnd);
    [DllImport("user32")] private static extern bool PrintWindow(IntPtr hwnd,IntPtr dc,uint options);
    [DllImport("user32")] private static extern int ReleaseDC(IntPtr hwnd,IntPtr dc);
    [DllImport("gdi32")] private static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32")] private static extern IntPtr CreateCompatibleBitmap(IntPtr dc,int width,int height);
    [DllImport("gdi32")] private static extern IntPtr SelectObject(IntPtr dc,IntPtr obj);
    [DllImport("gdi32")] private static extern bool DeleteObject(IntPtr obj);
    [DllImport("gdi32")] private static extern bool DeleteDC(IntPtr dc);
}
