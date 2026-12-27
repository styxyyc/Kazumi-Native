using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;

namespace Kazumi;

public partial class PlayerWindow
{
    private string syncName = SyncplayRoom.RandomName(), syncNick = SyncplayRoom.RandomNickname();
    private string syncHost = SyncplayRoom.DefaultHost, syncPort = SyncplayRoom.DefaultPort.ToString(CultureInfo.InvariantCulture);
    private bool syncAdvanced;
    private TextBlock? syncSummary, syncRecent, syncNames;
    private Button? syncToggle;
    private bool ShowingSyncplayMenu => openMenu == MoreButton && syncSummary != null && Options.Children.Contains(syncSummary);

    private void AddSyncplayOption() =>
        Option(syncPeer == null ? "一起看…" : syncPeer.Username == null ? "一起看 · 正在连接" :
            $"一起看 · {syncPeer.Members.Count} 人同步中", SyncplayActive, SyncplayMenu);

    private TextBlock SyncplayText(string text, bool bright = false)
    {
        var block = TransportText(text, bright ? 14 : 12);
        block.TextWrapping = TextWrapping.Wrap;
        block.Foreground = bright ? Brushes.White : Brushes.LightGray;
        block.LineHeight = bright ? 22 : 19;
        block.Margin = new Thickness(9, 4, 9, 6);
        Options.Children.Add(block);
        return block;
    }

    private void SyncplayMenu() => MediaMenu("一起看 · Syncplay", () =>
    {
        syncRecent = syncNames = null;
        syncToggle = null;
        if (syncPeer is { } peer)
        {
            syncSummary = SyncplayText("", true);
            SyncplayText(peer.Room.Endpoint + "  ·  TLS");
            if (peer.Username == null)
            {
                Option("取消连接", false, LeaveSyncplay);
                SyncplayText("正在验证服务器证书并等待房间确认…");
            }
            else
            {
                Option("复制房间资料", false, () =>
                {
                    try { Clipboard.SetText(peer.Room.Invitation); Notify("已复制服务器与房间名"); }
                    catch (Exception e) when (e is ExternalException or InvalidOperationException)
                    { Notify("剪贴板暂不可用"); }
                });
                syncToggle = Option("开始播放", false, () => { TogglePlay(); SyncplayMenu(); });
                Option("退出房间", false, () => { LeaveSyncplay(); Notify("已退出一起看"); });
                syncRecent = SyncplayText("");
                Heading("房间成员");
                syncNames = SyncplayText("");
                SyncplayText("同步期间固定 1 倍速，不自动连播。切集或更换来源会退出房间。");
            }
            UpdateSyncplayMenu();
            return;
        }

        if (!CanJoinSyncplay)
        {
            syncSummary = SyncplayText("当前无法同步", true);
            SyncplayText("请等待视频载入。直播、时长未知或无法暂停和跳转的影片不能一起看。");
            return;
        }

        syncSummary = SyncplayText("打开同一集，填相同的房间名。");
        if (syncError != null) SyncplayText(syncError, true);
        Heading("房间名");
        var room = TransportInput("房间名", syncName);
        room.MaxLength = 320;
        room.TextChanged += (_, _) => syncName = room.Text;
        var random = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(2, 0, 2, 3) };
        random.Children.Add(TransportButton("随机房间", () => room.Text = SyncplayRoom.RandomName()));
        var nickname = TransportButton(syncNick + "  ⟳", () =>
        {
            syncNick = SyncplayRoom.RandomNickname();
            SyncplayMenu();
        });
        nickname.ToolTip = "换昵称";
        AutomationProperties.SetName(nickname, "换昵称");
        random.Children.Add(nickname);
        Options.Children.Add(random);

        Option(syncAdvanced ? "收起服务器设置" : $"服务器  ·  {syncHost}  {syncPort}", false, () =>
        {
            syncAdvanced = !syncAdvanced;
            SyncplayMenu();
        });
        if (syncAdvanced)
        {
            Heading("主机名或 IP 地址");
            var host = TransportInput("Syncplay 主机", syncHost);
            host.MaxLength = 253;
            host.TextChanged += (_, _) => syncHost = host.Text;
            Heading("端口");
            var port = TransportInput("Syncplay 端口", syncPort);
            port.MaxLength = 5;
            port.TextChanged += (_, _) => syncPort = port.Text;
            Option("恢复默认服务器", false, () =>
            {
                syncHost = SyncplayRoom.DefaultHost;
                syncPort = SyncplayRoom.DefaultPort.ToString(CultureInfo.InvariantCulture);
                syncAdvanced = false;
                SyncplayMenu();
            });
        }
        SyncplayText("房间可能公开，成员均可控制播放。共享昵称、房间名、时长和进度，不传片名、文件或地址。");
        var join = Option(syncError == null ? "加入房间" : "重新加入", false, () =>
        {
            try
            {
                _ = int.TryParse(syncPort, NumberStyles.None, CultureInfo.InvariantCulture, out int number);
                JoinSyncplay(new SyncplayRoom(syncHost, number, syncName, syncNick));
            }
            catch (InvalidDataException e) { syncError = e.Message; SyncplayMenu(); }
        });
        join.Background = MenuSelection;
        join.HorizontalContentAlignment = HorizontalAlignment.Center;
        SyncplayText("仅限免密码 TLS 服务器。加入时暂停并切换至 1 倍速。");
    });

    private void UpdateSyncplayMenu()
    {
        if (!ShowingSyncplayMenu || syncPeer is not { } peer) return;
        var latency = peer.LatencyMs is int ms ? $"  ·  {ms} 毫秒" : "";
        var label = peer.Username == null ? "正在连接" : $"{peer.Members.Count} 人同步中{latency}";
        syncSummary!.Text = $"{peer.Room.Name}\n{label}";
        if (syncRecent != null)
        {
            syncRecent.Visibility = syncEvent == null ? Visibility.Collapsed : Visibility.Visible;
            syncRecent.Text = syncEvent ?? "";
        }
        if (syncToggle != null)
        {
            string action = pausedIntent ? "开始播放" : "暂停播放";
            ((TextBlock)syncToggle.Content).Text = action;
            syncToggle.ToolTip = action;
            AutomationProperties.SetName(syncToggle, action);
        }
        if (syncNames != null)
            syncNames.Text = string.Join("\n", peer.Members.OrderBy(n => n != peer.Username)
                .ThenBy(n => n, StringComparer.Ordinal).Select(n => n == peer.Username ? $"{n}（我）" : n));
    }
}
