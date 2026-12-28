using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private const string Repository = "https://github.com/styxyyc/Kazumi-Native";
    private const string WindowsBranch = Repository + "/tree/windows";
    private readonly GitHubUpdates updates = new();
    private CancellationTokenSource? updateWork;
    private string updateMessage = "";
    private AppRelease? release;
    private (Guid Id, string File)? downloaded;
    private bool installing;
    private double receiveProgress;
    private static Version CurrentBuild => Version.Parse(BuildInfo.Version);

    private void OpenProject(string url)
    {
        if (url != Repository && !url.StartsWith(Repository + "/",StringComparison.Ordinal)) return;
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException)
        { MessageBox.Show(this,"无法打开浏览器。请检查默认浏览器设置。","Kazumi"); }
    }

    private async void CheckUpdates(bool background = false)
    {
        if (updateWork != null || installing) return;
        updateWork = new();
        updateMessage = "正在连接 GitHub…";
        receiveProgress = -1;
        release = null;
        RefreshPreferences(PreferencePage.Updates);
        var ct = updateWork.Token;
        try
        {
            release = await updates.LatestAsync(library.IncludePreviews,ct,WindowsInstallation.Current);
            ct.ThrowIfCancellationRequested();
            library.LastUpdateCheck = DateTimeOffset.Now;
            Save();
            updateMessage = release == null ? "暂无符合条件的 Windows 发行版。"
                : release.Version <= CurrentBuild ? $"当前已是最新版本 · {BuildInfo.Version}"
                : $"发现新版本 {release.Version}" + (release.Prerelease ? "  ·  预发行版" : "");
            if (release?.Version > CurrentBuild && background)
                Notify(updateMessage + "，前往「设置 → 软件更新」查看。");
            if (downloaded is { } download && (release == null ||
                Path.GetFileName(download.File) != release.FileName)) downloaded = null;
        }
        catch (Exception ex) when (UpdateException(ex)) { updateMessage = UpdateError(ex); }
        finally { FinishUpdateWork(); }
    }

    private static bool UpdateException(Exception e) => e is HttpRequestException or TimeoutException or IOException
        or InvalidDataException or OperationCanceledException or UnauthorizedAccessException or BadImageFormatException
        or System.ComponentModel.Win32Exception or InvalidOperationException or ArgumentException;

    private static string UpdateError(Exception e) => e switch
    {
        OperationCanceledException => "操作已取消，当前版本未改变。",
        TimeoutException => "与 GitHub 的连接超时，请稍后重试。",
        HttpRequestException { StatusCode: System.Net.HttpStatusCode.Forbidden or System.Net.HttpStatusCode.TooManyRequests }
            => "GitHub 暂时限制请求频率，请稍后再试。",
        HttpRequestException => "无法访问 GitHub，请检查网络或系统代理。",
        InvalidDataException => e.Message,
        _ => "无法写入更新，请检查剩余空间及程序目录权限。可在 GitHub 发布页手动下载。"
    };

    private async void DownloadUpdate(AppRelease next)
    {
        if (updateWork != null || installing || next.Version <= CurrentBuild || next.Sha256 == null) return;
        updateWork = new();
        var ct = updateWork.Token;
        var id = Guid.NewGuid();
        var folder = UpdateInstaller.JobFolder(dataRoot, id);
        updateMessage = "正在下载并核对 SHA-256…";
        receiveProgress = 0;
        RefreshPreferences(PreferencePage.Updates);
        bool reconnecting = false;
        var meter = new Progress<double>(value =>
        {
            if (ct.IsCancellationRequested || updateWork?.Token != ct) return;
            if (reconnecting)
            {
                reconnecting = false;
                updateMessage = "连接已恢复，正在下载并核对 SHA-256…";
                RefreshPreferences(PreferencePage.Updates);
            }
            receiveProgress = Math.Clamp(value,0,1);
            preferences?.ShowProgress(receiveProgress);
        });
        try
        {
            var reconnect = new Progress<int>(attempt =>
            {
                if (ct.IsCancellationRequested || updateWork?.Token != ct) return;
                reconnecting = true;
                updateMessage = $"网络中断，正在重新连接 GitHub（{attempt}/3）。服务器支持时将继续下载。";
                RefreshPreferences(PreferencePage.Updates);
            });
            var path = await updates.DownloadAsync(next,folder,meter,ct,reconnect);
            ct.ThrowIfCancellationRequested();
            downloaded = (id,path);
            updateMessage = "下载已完成，发布摘要和校验文件均匹配。";
        }
        catch (Exception e) when (UpdateException(e)) { updateMessage = UpdateError(e); }
        finally { FinishUpdateWork(); }
    }

    private void FinishUpdateWork()
    {
        updateWork?.Dispose();
        updateWork = null;
        receiveProgress = -1;
        if (IsVisible) RefreshPreferences(PreferencePage.Updates);
    }

    private async void ApplyDownloaded()
    {
        if (installing || updateWork != null || release == null || downloaded is not { } download) return;
        if (Application.Current.Windows.OfType<PlayerWindow>().Any())
        {
            updateMessage = "请先关闭播放窗口，保存进度后再更新。";
            RefreshPreferences(PreferencePage.Updates);
            return;
        }
        if (MessageBox.Show(this,
            WindowsInstallation.Current
                ? $"将退出并打开 {release.Version} 安装向导。将沿用当前安装位置，完成后可直接打开 Kazumi。媒体库保留在本机。继续？"
                : $"将退出并在当前程序目录安装 {release.Version}。上一个程序目录将保留为同级备份。媒体库保留在本机数据目录。确认重启？",
            "更新 Kazumi", MessageBoxButton.OKCancel, MessageBoxImage.Question, MessageBoxResult.Cancel) != MessageBoxResult.OK) return;
        installing = true;
        IsEnabled = false;
        updateMessage = "正在校验程序目录并准备切换，请稍候…";
        RefreshPreferences(PreferencePage.Updates);
        try
        {
            storage.Save(library);
            await UpdateInstaller.PrepareAsync(release,download.File,download.Id,dataRoot,CancellationToken.None);
            installing = false;
            Close();
        }
        catch (Exception e) when (UpdateException(e))
        {
            updateMessage = UpdateError(e);
            IsEnabled = true;
            installing = false;
            RefreshPreferences(PreferencePage.Updates);
        }
    }

    private sealed partial class PreferencesView
    {
        private ProgressBar? meter;
        private TextBlock? received;

        public void ShowProgress(double progress)
        {
            if (page != PreferencePage.Updates || meter == null || received == null) return;
            meter.Value = progress;
            received.Text = progress.ToString("P0");
        }

        private void ShowProgramFolder()
        {
            string path = System.IO.Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
            try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true })?.Dispose(); }
            catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException or IOException)
            { MessageBox.Show(main,"无法打开程序目录。请在资源管理器查看以下位置。\n" + path,"Kazumi"); }
        }

        private void Updates()
        {
            bool managed = WindowsInstallation.Current;
            var status = main.updateMessage;
            var busy = main.updateWork != null || main.installing;
            var info = main.release;
            var preview = Switch("包含 Windows 预发行版",Settings.IncludePreviews,enabled =>
            {
                Settings.IncludePreviews = enabled;
                main.release = null;
                main.downloaded = null;
                main.updateMessage = "更新渠道已更改，请重新检查。";
                Render();
            });
            preview.IsEnabled = !busy;
            var commands = new List<UIElement>
            {
                Setting("当前版本", Text("Windows  " + BuildInfo.Version + (managed ? "  ·  x64 安装版" : "  ·  x64 便携版"),14,Muted)),
                Switch("启动时检查更新",Settings.CheckUpdatesOnStartup,v => Settings.CheckUpdatesOnStartup = v),
                preview
            };
            var location = Link(managed ? "安装位置" : "程序位置","打开文件夹",ShowProgramFolder);
            location.ToolTip = System.IO.Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
            System.Windows.Automation.AutomationProperties.SetHelpText(location,(string)location.ToolTip);
            commands.Insert(1,location);
            if (main.updateWork != null)
                commands.Add(Link("取消",main.receiveProgress < 0 ? "正在检查" : "正在下载",() => main.updateWork?.Cancel()));
            else if (!main.installing)
                commands.Add(Link("检查更新",Settings.LastUpdateCheck?.LocalDateTime.ToString("MM-dd HH:mm") ?? "GitHub Releases",() => main.CheckUpdates()));
            Group("Windows 版本",commands.ToArray());
            Note(status.Length > 0 ? status : "仅查询本项目的 Windows x64 发布记录。启动检查默认关闭，开启后每 24 小时最多自动检查一次，不会自动安装。");
            if (main.updateWork != null && main.receiveProgress >= 0)
            {
                meter = new ProgressBar { Minimum = 0, Maximum = 1, Width = 240, Height = 6, Foreground = Ink(Amber) };
                received = Text("",13,Muted);
                groups.Children.Add(Row(meter,received.Gap(12)).Gap(12,9));
                ShowProgress(main.receiveProgress);
            }
            if (info != null && info.Version > CurrentBuild)
            {
                var buttons = new List<UIElement> { Link("查看发布说明",info.Tag,() => main.OpenProject(info.Page.AbsoluteUri)) };
                if (!busy && info.Sha256 != null)
                    buttons.Add(main.downloaded != null ? Link(managed ? "退出并安装" : "退出并更新",managed ? "Windows Installer" : "保留上一版本",main.ApplyDownloaded)
                        : Link("下载更新",$"{(managed ? "MSI" : "ZIP")} · {info.Size / 1048576.0:0.0} MiB",() => main.DownloadUpdate(info)));
                Group($"新版本 {info.Version} · {info.Published.LocalDateTime:yyyy-MM-dd}",buttons.ToArray());
                if (info.Notes.Length > 0) Note(info.Notes);
                if (info.Sha256 == null) Note("没有可核对的完整性信息，请查看发布页。");
            }
            Group("GitHub", Link("打开 GitHub","Windows 分支",() => main.OpenProject(WindowsBranch)),
                Link("浏览全部版本","Releases",() => main.OpenProject(Repository + "/releases")),
                Link("反馈问题","Issues",() => main.OpenProject(Repository + "/issues")));
            Note(managed
                ? "更新和修复会沿用原目录。更换位置时，请先卸载再运行 MSI。卸载应用会保留本机媒体库和视频。"
                : "便携版更新会在同级目录保留原版。如需安装到开始菜单，请从 GitHub 发布页下载独立 MSI。");
        }
    }
}
