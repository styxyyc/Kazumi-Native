using System.Net;
using System.Text.Json;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private sealed partial class PreferencesView
    {
        private void NetworkRoute()
        {
            var old = Settings.PublicProxy;
            var mode = old?.Kind is { } saved && Enum.IsDefined(saved) ? saved : ProxyKind.Http;
            var host = new TextBox { Text = old?.Host ?? "", MaxLength = 253, MinWidth = 180, Height = 34, Padding = new(9, 4, 9, 4) };
            var port = new TextBox { Text = old?.Port.ToString() ?? "7890", MaxLength = 5, Width = 104, Height = 34, Padding = new(9, 4, 9, 4) };
            AutomationProperties.SetName(host, "代理主机");
            AutomationProperties.SetName(port, "代理端口");
            var choices = new WrapPanel();
            var status = Para(old == null ? Settings.DirectPublicHttp ? "公开资料仅直连" : "正在使用默认连接" : "下次公开请求会使用已保存的代理", 13);
            var test = Pill("测试连接", null, null);
            var save = Pill("保存代理", null, null, true);
            var direct = Pill("仅直连", null, null);
            var reset = Pill("恢复默认连接", null, null);
            CancellationTokenSource? probe = null;
            void Draw()
            {
                choices.Children.Clear();
                foreach (var kind in Enum.GetValues<ProxyKind>())
                {
                    string caption = new CatalogProxy(kind, "", 0).Label;
                    choices.Children.Add(Pill(caption, null, () => { mode = kind; Draw(); }, active: mode == kind).Gap(r: 6, b: 4));
                }
            }
            Draw();
            var hostRow = new Grid().Gap(13, 7, 13, 7);
            hostRow.ColumnDefinitions.Add(new() { Width = new(102) });
            hostRow.ColumnDefinitions.Add(new());
            hostRow.Children.Add(Text("主机或 IP", 15));
            Grid.SetColumn(host, 1);
            hostRow.Children.Add(host);
            var buttons = new WrapPanel();
            foreach (var action in new[] { test, save, direct, reset }) buttons.Children.Add(action.Gap(r: 8, b: 6));
            Group("公开资料代理", choices.Gap(13, 12, 13, 8), hostRow,
                Setting("端口", port), buttons.Gap(13, 12, 6, 5), status.Gap(13, 10, 13, 10));
            Note("仅直连让资料和海报不使用系统 HTTP 代理，仍可访问已允许的镜像。只访问原站时，请同时关闭自动切换并将图片设为原站。系统 VPN 不受影响。");
            Note("支持免认证代理。测试会请求 Bangumi 公开时间表，保存后用于目录、海报和规则查询。代理可见目标主机或地址，连接失败时不自动改走直连。");
            Note("账号、WebDAV、视频播放、网页解析、下载、字幕、弹幕和检查更新维持各自的网络设置。");
            Group("在线播放",
                Switch("规则播放跟随本机 HTTP 代理", Settings.FollowLocalPlaybackProxy, enabled =>
                {
                    Settings.FollowLocalPlaybackProxy = enabled;
                    Settings.ApplyNetwork();
                }));
            Note("启用后，规则搜索、播放解析和播放器使用系统检测到的本机回环 HTTP 代理。未检测到时直连。切换后请重新打开播放器。此项独立于公开资料代理，无法关闭系统 VPN。");
            Group("公开资料",
                Switch("自动切换公开线路", Settings.PublicFallback == true, enabled =>
                {
                    Settings.PublicFallback = enabled;
                    Settings.ApplyNetwork();
                    if (Settings.Online) main.FetchHome();
                }));
            Note("默认连接不畅时，可改用 api.kazumi.fyi 读取公开条目、日历和热门榜，从 GitHub、jsDelivr 或 GitCode 获取默认仓库规则。片名索引通过 jsDelivr 或 GitHub 获取。备用搜索在本机匹配，镜像不接收搜索词、账号或播放链接。已保存代理时不切换这些线路。");
            Group("公开图片",
                Setting("图片加速", Stepper(Enum.GetValues<ImageRoute>(), Settings.Images,
                    v => v switch { ImageRoute.Automatic => "自动", ImageRoute.RelayFirst => "优先加速", _ => "原站" },
                    v => { Settings.Images = v; Settings.ApplyNetwork(); if (Settings.Online) main.FetchHome(); }, "图片加速")));
            Note("自动模式在原站较慢或失败时尝试 wsrv.nl，短时优先使用成功线路。只转交 Bangumi 公开封面或人物图路径和标准尺寸。选「原站」可关闭图片加速。");
            buttons.Unloaded += (_, _) => probe?.Cancel();
            CatalogProxy Read()
            {
                var proxy = new CatalogProxy(mode, host.Text.Trim(), int.TryParse(port.Text, out var p) ? p : 0);
                proxy.Endpoint();
                return proxy;
            }
            test.Click += async (_, _) =>
            {
                if (probe != null) { probe.Cancel(); return; }
                using var stop = new CancellationTokenSource();
                probe = stop;
                host.IsEnabled = port.IsEnabled = direct.IsEnabled = reset.IsEnabled = save.IsEnabled = choices.IsEnabled = false;
                test.Content = Text("取消测试", 14, Pale, true);
                status.Text = "正在请求公开时间表…";
                try
                {
                    var proxy = Read();
                    await CatalogNetwork.ProbeAsync(proxy, stop.Token);
                    status.Text = "时间表读取成功 · " + proxy.Label;
                }
                catch (InvalidDataException ex) { status.Text = ex.Message; }
                catch (Exception ex) when (ex is OperationCanceledException or HttpRequestException or ArgumentException or JsonException or IOException or FormatException)
                { status.Text = stop.IsCancellationRequested ? "已取消" : "连接未成功，请检查协议、地址和端口。"; }
                finally
                {
                    host.IsEnabled = port.IsEnabled = save.IsEnabled = choices.IsEnabled = direct.IsEnabled = reset.IsEnabled = true;
                    test.Content = Text("测试连接", 14, Pale, true);
                    probe = null;
                }
            };
            save.Click += (_, _) =>
            {
                try { Apply(Read()); }
                catch (Exception ex) when (ex is InvalidDataException or ArgumentException or FormatException)
                { status.Text = ex is InvalidDataException ? ex.Message : "请检查代理地址。"; }
            };
            direct.Click += (_, _) => Apply(null, true);
            reset.Click += (_, _) => Apply(null);
            void Apply(CatalogProxy? proxy, bool onlyDirect = false)
            {
                var last = Settings.PublicProxy;
                bool wasDirect = Settings.DirectPublicHttp;
                Settings.DirectPublicHttp = onlyDirect;
                Settings.PublicProxy = proxy;
                try { main.storage.Save(Settings); }
                catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
                {
                    Settings.PublicProxy = last;
                    Settings.DirectPublicHttp = wasDirect;
                    status.Text = "无法保存更改，请检查磁盘空间和目录权限。";
                    return;
                }
                Settings.ApplyNetwork();
                if (proxy == null) { host.Clear(); port.Text = "7890"; }
                status.Text = proxy != null ? "已保存 · " + proxy.Label : onlyDirect ? "公开资料仅直连" : "已恢复默认连接";
                if (Settings.Online) main.FetchHome();
            }
        }

        private void StorageSettings()
        {
            var caption = Text("正在统计…", 14, Muted);
            var rows = new StackPanel().Gap(0, 6, 0, 6);
            Group("可重新获取的内容", Setting("本机缓存", caption), rows);
            Note("仅清理已登记的公开资料与图片。不会移除观看记录、片单、最近搜索词、账号、离线视频、字幕或弹幕。浏览时可能再次生成缓存。");
            var session = Link("重置临时网页会话", "WebView2", () =>
            {
                main.Confirm("重置临时网页会话", "清除 Kazumi 隔离网页配置中的临时浏览数据。系统浏览器的个人资料不受影响。", main.ResetWebSession);
            });
            Group("隔离会话", session);
            Group("本机媒体", Link("视频空间管理", "下载副本", main.ManageVideoStorage));
            rows.Loaded += async (_, _) =>
            {
                try
                {
                    var inventory = await Task.Run(() => CacheInventory.Read(main.dataRoot));
                    if (!rows.IsLoaded || page != PreferencePage.Storage) return;
                    caption.Text = BytesLabel(inventory.Size().Bytes);
                    rows.Children.Clear();
                    foreach (var (area, name) in new (CacheArea?, string)[] { (CacheArea.Artwork, "海报与剧照"),
                        (CacheArea.Catalog, "番剧与时间表"), (CacheArea.Search, "搜索结果"), (null, "清理全部缓存") })
                    {
                        var size = inventory.Size(area);
                        var row = Link(name, $"{size.Count} 项  ·  {BytesLabel(size.Bytes)}", () =>
                        {
                            main.Confirm("清理缓存", $"将清理「{name}」中的 {size.Count} 项，预计释放 {BytesLabel(size.Bytes)}。刚更新或正在使用的文件将跳过。", () => main.PurgeCache(inventory, area));
                        });
                        row.IsEnabled = size.Count > 0;
                        rows.Children.Add(row);
                    }
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { caption.Text = "无法统计，请检查目录权限"; }
            };
        }
    }

    private async void PurgeCache(CacheInventory inventory, CacheArea? area)
    {
        if (area == null || area == CacheArea.Artwork) art.ClearMemory();
        var result = await Task.Run(() => inventory.Clear(area));
        if (!IsLoaded) return;
        RefreshPreferences(PreferencePage.Storage);
        Notify($"已清理 {result.Removed} 项 · 释放 {BytesLabel(result.Bytes)}" +
            (result.Skipped > 0 ? $" · 跳过 {result.Skipped} 项" : ""));
    }

    private async void ResetWebSession()
    {
        try
        {
            await WebMediaResolver.ClearSessionAsync(dataRoot);
            if (IsLoaded) Notify("已重置 Kazumi 临时网页会话");
        }
        catch (Exception ex) when (ex is not OutOfMemoryException)
        { if (IsLoaded) Notify("清理未完成，请关闭正在解析的网页后重试。"); }
    }
}
