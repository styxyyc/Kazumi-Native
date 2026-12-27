using System.Windows;

namespace Kazumi;

public partial class App : Application
{
    private Mutex? single;
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        // An embedded host may have already supplied its own window and data root.
        if (MainWindow != null) return;
        var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Kazumi.Native");
        if (e.Args.FirstOrDefault() == UpdateInstaller.ApplyCommand)
        {
            Shutdown(UpdateInstaller.Apply(e.Args,root));
            return;
        }
        single = new Mutex(true, @"Local\Kazumi.Native.Windows.0.1", out bool created);
        if (!created)
        {
            MessageBox.Show("Kazumi 已运行。请把视频拖放到已打开的窗口。", "Kazumi");
            Shutdown();
            return;
        }
        try
        {
            var files = e.Args;
            if (files.Length == 2 && files[0] == UpdateInstaller.CompletedCommand && Guid.TryParseExact(files[1],"N",out var id))
            {
                files = [];
                _ = UpdateInstaller.CleanAsync(root,id);
            }
            MainWindow = new MainWindow(root, files);
            MainWindow.Show();
            if (WindowsInstallation.Current)
                _ = Task.Run(() => WindowsInstallation.RemoveOlderInstallersAsync(root,Version.Parse(BuildInfo.Version)));
        }
        catch (Exception ex)
        {
            MessageBox.Show("启动失败，请检查媒体库和数据目录。\n" + ex.Message, "Kazumi");
            Shutdown(1);
        }
    }
    protected override void OnExit(ExitEventArgs e)
    {
        single?.Dispose();
        base.OnExit(e);
    }
}
