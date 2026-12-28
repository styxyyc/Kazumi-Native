using System.ComponentModel;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private sealed partial class PreferencesView
    {
        private const string WebDavKey = "WebDAV";

        private static string? ReadWebDavCredential()
        {
            try { return WindowsCredentialStore.Get(WebDavKey); }
            catch (Exception e) when (e is Win32Exception or IOException)
            { throw new InvalidDataException("无法读取 Windows 凭据管理器，请检查此用户的凭据权限。"); }
        }

        private void WebDavSettings()
        {
            string? saved = null;
            WebDavLogin? known = null;
            try
            {
                saved = ReadWebDavCredential();
                if (saved != null) known = WebDavLogin.FromCredential(saved);
            }
            catch (InvalidDataException e)
            {
                Group("连接", Para(e.Message).Gap(13, 10, 13, 10),
                    saved != null ? DisconnectButton(saved) : Link("重试", "", () => Render()));
                return;
            }

            var directory = new TextBox { MaxLength = 1280, Height = 34, Padding = new(10, 4, 10, 4) };
            var user = new TextBox { MaxLength = 512, Height = 34, Padding = new(10, 4, 10, 4) };
            var password = new PasswordBox
            {
                MaxLength = 1280, Height = 32, Padding = new(9, 4, 9, 4), BorderThickness = new(0),
                Background = Ink("#00000000"), Foreground = Ink(Pale), CaretBrush = Ink(Pale),
                FontSize = 15, VerticalContentAlignment = VerticalAlignment.Center
            };
            AutomationProperties.SetName(password, "应用专用密码");
            var secret = new Border
            {
                Background = Ink(Fill), BorderBrush = Ink(Hairline), BorderThickness = new(1),
                CornerRadius = new(9), Child = password
            };
            password.IsKeyboardFocusWithinChanged += (_, _) =>
                secret.BorderBrush = Ink(password.IsKeyboardFocusWithin ? Amber : Hairline);

            string label = known == null ? "连接并预览" : "读取并对照媒体库";
            var action = Pill(label, null, null, true);
            action.Height = 34;
            var status = Para("", 13);
            var bar = new DockPanel().Gap(13, 9, 13, 9);
            DockPanel.SetDock(action, Dock.Right);
            bar.Children.Add(action);
            bar.Children.Add(status.Gap(r: 8));

            Button? disconnect = null;
            if (known == null)
            {
                Group("连接", DavField("HTTPS 文件夹", directory), DavField("用户名", user),
                    DavField("应用专用密码", secret), bar);
                Note("两台设备填写同一已有文件夹，例如 https://nas.example.com/dav/。使用 Basic 验证，连接后凭据仅保存在本机 Windows 凭据管理器。");
            }
            else
            {
                disconnect = DisconnectButton(saved!);
                Group("已连接", DavField("服务器", Para(known.Folder.Authority)),
                    DavField("文件夹", Para(Uri.UnescapeDataString(known.Folder.AbsolutePath))), bar, disconnect);
                Note("每次同步都由你发起。断开后，本机媒体和远端文件都将保留。");
            }
            Group("同步范围", Setting("文件", Text(WebDavLogin.FileName, 14, Muted)),
                Para("同步公开番剧的追番状态、喜爱、片单名、片头片尾设置和观看记录。", 14, Pale).Gap(13, 9, 13, 9),
                Para("不上传个人视频条目、文件、播放地址、账号、规则或搜索记录。", 14).Gap(13, 9, 13, 9));
            Note("先读取并预览差异，确认后才创建或更新文件。同步内容以明文 JSON 保存，请使用可信的私人目录。");

            CancellationTokenSource? running = null;
            void UpdateAction()
            {
                using var secretValue = password.SecurePassword;
                action.IsEnabled = running != null || known != null || !string.IsNullOrWhiteSpace(directory.Text) &&
                    !string.IsNullOrWhiteSpace(user.Text) && secretValue.Length > 0;
                string title = running != null ? "取消" : label;
                action.Content = Text(title, 14, Opposite, true);
                AutomationProperties.SetName(action, title);
                directory.IsEnabled = user.IsEnabled = password.IsEnabled = running == null;
                if (disconnect != null) disconnect.IsEnabled = running == null;
            }
            directory.TextChanged += (_, _) => UpdateAction();
            user.TextChanged += (_, _) => UpdateAction();
            password.PasswordChanged += (_, _) => UpdateAction();
            UpdateAction();
            bar.Unloaded += (_, _) => { running?.Cancel(); password.Clear(); };
            action.Click += async (_, _) =>
            {
                if (running != null) { running.Cancel(); return; }
                using var work = new CancellationTokenSource();
                running = work;
                UpdateAction();
                status.Text = "正在读取媒体库…";
                try
                {
                    var login = known ?? new WebDavLogin(directory.Text, user.Text, password.Password);
                    if (login.ToCredential().Length > 1280)
                        throw new InvalidDataException("地址和凭据过长，无法存入 Windows 凭据管理器。");
                    CheckWebDavCredential(saved);
                    var client = new WebDavClient(login, ReadWebDavCredential);
                    var snapshot = await client.ReadAsync(work.Token);
                    work.Token.ThrowIfCancellationRequested();
                    if (!bar.IsLoaded || !IsVisible) return;
                    CheckWebDavCredential(saved);
                    if (saved == null) WindowsCredentialStore.Set(WebDavKey, login.ToCredential());
                    password.Clear();

                    var note = login.Folder.AbsoluteUri + WebDavLogin.FileName;
                    if (!snapshot.Exists) note += "  目录中尚无媒体库文件。";
                    else if (!snapshot.CanWrite) note += "  服务器未提供可靠版本号，只能合并到本机。";
                    if (saved == null) Render();
                    main.PreviewBackup(snapshot.Data, true, snapshot.CanWrite ?
                        (bytes, ct) => client.WriteAsync(bytes, snapshot, ct) : null, note);
                }
                catch (Exception e) when (e is InvalidDataException or IOException or Win32Exception or
                    TimeoutException or HttpRequestException or OperationCanceledException or UriFormatException)
                {
                    status.Text = e switch
                    {
                        InvalidDataException or TimeoutException => e.Message,
                        OperationCanceledException => "已取消读取。",
                        Win32Exception => "无法保存凭据，请检查 Windows 凭据管理器。",
                        _ => "连接失败，请检查 HTTPS 地址、证书与网络。"
                    };
                }
                finally
                {
                    running = null;
                    UpdateAction();
                }
            };
        }

        private static DockPanel DavField(string label, FrameworkElement field)
        {
            var row = new DockPanel { MinHeight = 34 }.Gap(13, 7, 13, 7);
            var caption = Text(label, 15);
            caption.Width = 120;
            row.Children.Add(caption);
            row.Children.Add(field);
            if (field is TextBox) AutomationProperties.SetName(field, label);
            return row;
        }

        private static void CheckWebDavCredential(string? expected)
        {
            if (ReadWebDavCredential() != expected)
                throw new InvalidDataException("WebDAV 连接已更改，请重新打开同步设置。");
        }

        private Button DisconnectButton(string saved) => Link("断开并移除本机凭据", "", () =>
        {
            if (MessageBox.Show(main, "只移除此设备的 WebDAV 连接和凭据。服务器文件和本机媒体不会删除。",
                "断开 WebDAV 连接？", MessageBoxButton.OKCancel, MessageBoxImage.Question,
                MessageBoxResult.Cancel) != MessageBoxResult.OK) return;
            try
            {
                CheckWebDavCredential(saved);
                WindowsCredentialStore.Delete(WebDavKey);
                Render();
            }
            catch (Exception e) when (e is InvalidDataException or Win32Exception or IOException)
            {
                MessageBox.Show(main, e is InvalidDataException ? e.Message : "无法移除 Windows 凭据。",
                    "断开 WebDAV 连接");
            }
        });
    }
}
