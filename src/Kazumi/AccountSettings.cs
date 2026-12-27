using System.ComponentModel;
using System.Diagnostics;
using System.Net;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private const string BangumiKey = "Bangumi";
    internal BangumiAccess AccountAccess { get; set; } = new(
        () => WindowsCredentialStore.Get(BangumiKey),
        value => WindowsCredentialStore.Set(BangumiKey, value),
        () => WindowsCredentialStore.Delete(BangumiKey));
    private bool sendingRating;

    partial void AddDetailActions(Entry entry, WrapPanel actions)
    {
        if (!entry.Private && entry.Show.Id > 0)
            actions.Children.Add(DetailLink("star", "收藏与评分", () => EditBangumiRating(entry)).Gap(r: 22));
    }

    private static bool AccountError(Exception e) => e is HttpRequestException or OperationCanceledException
        or JsonException or Win32Exception or IOException or InvalidDataException or UnauthorizedAccessException
        or BangumiConflict or BangumiWriteUncertain;

    private static string AccountMessage(Exception e) => e switch
    {
        BangumiConflict or BangumiWriteUncertain or InvalidDataException => e.Message,
        HttpRequestException { StatusCode: HttpStatusCode.Unauthorized } => "令牌无效或已过期，请断开后重新连接。",
        HttpRequestException { StatusCode: HttpStatusCode.Forbidden } => "账号或令牌没有此操作的权限。",
        HttpRequestException { StatusCode: HttpStatusCode.TooManyRequests } => "请求过于频繁，请稍后再试。",
        HttpRequestException { StatusCode: HttpStatusCode.BadRequest } => "Bangumi 未接受本次请求，请核对后重试。",
        Win32Exception or UnauthorizedAccessException => "无法操作本机凭据，请检查 Windows 账户权限。",
        IOException => "无法读写本机数据，请检查磁盘和目录权限。",
        OperationCanceledException => "请求已取消或超时，请稍后重试。",
        JsonException => "Bangumi 返回的资料不完整，请重新读取。",
        _ => "暂时无法连接 Bangumi，请稍后重试。"
    };

    private static void ManageBangumiTokens()
    {
        try { Process.Start(new ProcessStartInfo("https://next.bgm.tv/demo/access-token") { UseShellExecute = true })?.Dispose(); }
        catch (Exception e) when (e is Win32Exception or InvalidOperationException)
        { MessageBox.Show("无法打开浏览器，请检查系统默认浏览器。", "Kazumi"); }
    }

    private void OpenBangumiSettings() => AccountPanel(null);

    private void AccountPanel(BangumiProfile? profile)
    {
        if (sendingRating) { Notify("正在提交收藏，请稍候。"); return; }
        var sheet = ShowSheet("Bangumi 账号");
        bool connected;
        try { connected = AccountAccess.Connected; }
        catch (Exception ex) when (AccountError(ex))
        {
            Dialog.Children.Add(Para(AccountMessage(ex)));
            Dialog.Children.Add(Pill("重试", "repeat", OpenBangumiSettings).Gap(t: 14));
            return;
        }
        if (!library.Online)
            Dialog.Children.Add(Para("在线资料已关闭。请在网络与资料设置中开启后再连接或读取收藏。", 13, Amber).Gap(b: 13));

        if (connected)
        {
            var title = Text("已连接", 16, Pale, true);
            try
            {
                int id = AccountAccess.Open().UserId;
                title.Text = profile != null && profile.Id == id
                    ? $"{profile.Nickname}   ·   UID {id}" : $"已连接   ·   UID {id}";
            }
            catch (Exception ex) when (AccountError(ex)) { title.Text = "本机凭据不可用，请断开后重新连接。"; }
            Dialog.Children.Add(title.Gap(b: 12));
            var import = Choice("library", "导入动画收藏", "先核对追番状态，逐条处理冲突", ImportBangumi);
            import.IsEnabled = library.Online;
            Dialog.Children.Add(import);
            Dialog.Children.Add(Para("在公开番剧详情的「收藏与评分」中可单独更新线上状态、评分和私密选项。", 13).Gap(t: 6, b: 12));
            Dialog.Children.Add(Pill("断开连接", null, () => Confirm("断开 Bangumi 连接",
                "将删除本机的个人访问令牌。已导入的作品和追番记录会保留。若要撤销令牌，请前往 Bangumi 管理。", () =>
                {
                    try
                    {
                        AccountAccess.Disconnect();
                        OpenBangumiSettings();
                        Notify("已断开 Bangumi 连接");
                    }
                    catch (Exception ex) when (AccountError(ex)) { Notify(AccountMessage(ex)); }
                })));
        }
        else
        {
            Dialog.Children.Add(Para("使用 Bangumi 个人访问令牌连接，按需导入追番或提交收藏与评分。", 14, Pale).Gap(b: 16));
            const string label = "个人访问令牌";
            Dialog.Children.Add(Text(label, 13, Muted).Gap(b: 7));
            var secret = new PasswordBox
            {
                MaxLength = 1200, Height = 38, Padding = new(10, 6, 10, 6), BorderThickness = new(1),
                Background = Ink(Fill), Foreground = Ink(Pale), BorderBrush = Ink(Hairline), CaretBrush = Ink(Pale)
            };
            secret.Unloaded += (_, _) => secret.Clear();
            AutomationProperties.SetName(secret, label);
            Dialog.Children.Add(secret);
            Dialog.Children.Add(Para("令牌只存入本机 Windows 凭据管理器。请勿输入账号密码。", 12).Gap(t: 7));
            var status = Para("", 13, Amber);
            Dialog.Children.Add(status.Gap(t: 7));
            var connect = Pill("验证并连接", "link", null, true);
            connect.IsEnabled = library.Online;
            connect.Click += async (_, _) =>
            {
                if (!library.Online || sheet.IsCancellationRequested || !connect.IsEnabled) return;
                using var work = CancellationTokenSource.CreateLinkedTokenSource(sheet, network.Token);
                connect.IsEnabled = secret.IsEnabled = false;
                status.Text = "正在核对账号…";
                try
                {
                    var owner = await AccountAccess.ConnectAsync(secret.Password.Trim(), work.Token);
                    if (!work.IsCancellationRequested) AccountPanel(owner);
                }
                catch (Exception ex) when (AccountError(ex))
                { if (!sheet.IsCancellationRequested) status.Text = AccountMessage(ex); }
                finally { secret.IsEnabled = true; connect.IsEnabled = library.Online; }
            };
            Dialog.Children.Add(connect.Gap(t: 10));
        }
        Dialog.Children.Add(DetailLink("link", "在 Bangumi 管理个人令牌", ManageBangumiTokens).Gap(t: 15));
    }

    private void AccountProblem(Exception error, Action reload)
    {
        ShowSheet("Bangumi 账号");
        Dialog.Children.Add(Para(AccountMessage(error), 14, Pale));
        Dialog.Children.Add(Row(Pill("重新读取", "repeat", reload, true), Pill("账号设置", "setup", OpenBangumiSettings).Gap(l: 10)).Gap(t: 18));
    }
}
