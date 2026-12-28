using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private sealed partial class PreferencesView
    {
        private void General()
        {
            var modes = Row();
            foreach (var (mode, label) in new[] { ("System", "跟随系统"), ("Light", "浅色"), ("Dark", "深色") })
            {
                bool selected = Settings.Theme == mode;
                var tile = new StackPanel();
                tile.Children.Add(ModePreview(mode, selected));
                var caption = Text(label, 12, Muted).Gap(t: 6);
                caption.HorizontalAlignment = HorizontalAlignment.Center;
                tile.Children.Add(caption);
                var button = ButtonOf(tile, label, () =>
                {
                    if (Settings.Theme == mode) return;
                    Settings.Theme = mode;
                    main.Save();
                    main.ApplyAppearance();
                });
                if (selected) AutomationProperties.SetItemStatus(button, "已选择");
                modes.Children.Add(button.Gap(l: 12));
            }
            var swatches = Row();
            foreach (var (accent, label) in new[] { ("Teal", "蓝绿"), ("Pink", "粉色"), ("Indigo", "靛蓝"), ("Orange", "橙色") })
            {
                bool selected = Settings.Accent == accent;
                var circle = new Border
                {
                    Width = 26, Height = 26, CornerRadius = new(13),
                    Background = Ink(AccentHex(accent, Dark)),
                    Child = new Border
                    {
                        CornerRadius = new(13), Background = Fade(false, (0, "#38FFFFFF"), (1, "#08000000")),
                        Child = selected ? IconOf("check", 17, OnAccent) : null
                    }
                };
                var button = ButtonOf(circle, label, () =>
                {
                    if (Settings.Accent == accent) return;
                    Settings.Accent = accent;
                    main.Save();
                    main.ApplyAppearance();
                });
                button.ToolTip = label;
                button.Padding = new(6, 7, 6, 7);
                if (selected) AutomationProperties.SetItemStatus(button, "已选择");
                swatches.Children.Add(button);
            }
            Group("外观", Setting("显示模式", modes.Gap(t: 15, b: 15), alignTop: true),
                Setting("强调色", swatches.Gap(t: 6, b: 6)));
            if (DesktopFrame.SupportsMaterial)
            {
                Group("窗口", Switch("侧栏使用系统云母材质", Settings.SystemMaterial, enabled =>
                {
                    Settings.SystemMaterial = enabled;
                    main.ApplyWindowMaterial();
                    RefreshMaterial();
                }));
                Note("系统关闭透明效果、使用高对比度或远程桌面时，侧栏使用纯色背景。");
            }
            Group("首页", Switch("自动轮播精选推荐", Settings.RotateFeatured, v =>
            {
                Settings.RotateFeatured = v;
                main.Refresh();
            }), Link("自定义首页", "显示与排序", () => SelectPage(PreferencePage.Home)));
        }

        // The system thumbnail shows the two palettes side by side, independent of the current OS mode.
        private Border ModePreview(string theme, bool selected)
        {
            var scene = new Grid { Width = 90, Height = 58 };
            if (theme != "Dark") scene.Children.Add(Preview(false));
            if (theme != "Light")
            {
                var dark = Preview(true);
                if (theme == "System")
                    dark.Clip = new CombinedGeometry(GeometryCombineMode.Intersect, dark.Clip,
                        new RectangleGeometry(new Rect(45, 0, 45, 58)));
                scene.Children.Add(dark);
            }
            return new Border
            {
                Child = scene, Padding = new(2), CornerRadius = new(10),
                BorderThickness = new(2), BorderBrush = Ink(selected ? Amber : "#00000000")
            };

            Canvas Preview(bool dark)
            {
                var canvas = new Canvas { Width = 90, Height = 58 };
                string accent = AccentHex(Settings.Accent, dark);
                canvas.Clip = new RectangleGeometry(new Rect(0, 0, 90, 58), 8, 8);
                canvas.Background = Ink(dark ? "#222325" : "#FFFFFF");
                Block(4, 4, 21, 50, 4, Ink((dark ? "#38" : "#24") + accent[1..]));
                Block(8, 8, 13, 4, 2, Ink(accent));
                Block(29, 4, 57, 23, 3, Ink(accent));
                Block(29, 4, 57, 23, 3, Fade(false, (0, "#38FFFFFF"), (1, "#10000000")));
                for (int i = 0; i < 4; i++)
                    Block(29 + i * 15, 31, 12, 23, 2, Ink(dark ? "#474849" : "#DEDEDF"));
                return canvas;

                void Block(int left, int top, int width, int height, int radius, Brush brush)
                {
                    var block = new Border { Width = width, Height = height, CornerRadius = new(radius), Background = brush };
                    Canvas.SetLeft(block, left);
                    Canvas.SetTop(block, top);
                    canvas.Children.Add(block);
                }
            }
        }

        private void Playback()
        {
            Group("播放行为",
                Switch("退出后继续上次进度", Settings.Resume, v => Settings.Resume = v),
                Switch("自动播放下一集", Settings.AutoNext, v => Settings.AutoNext = v),
                Switch("最小化播放器后继续播放", Settings.BackgroundAudio, v =>
                {
                    Settings.BackgroundAudio = v;
                    main.activePlayer?.RefreshBackgroundPlayback();
                }));
            Note("关闭后最小化会暂停，还原窗口时手动继续。不支持暂停的直播会停止。");
            Group("播放控制",
                Setting("快进与快退", Stepper(new[] { 5, 10, 15, 30 }, Settings.SkipSeconds,
                    v => $"{v} 秒", v => Settings.SkipSeconds = v, "步长")),
                Setting("默认倍速", Stepper(PlaybackTiming.Speeds.ToArray(), Settings.DefaultSpeed,
                    v => $"{v:0.##}×", v => Settings.DefaultSpeed = v, "倍速")),
                Setting("自适应流画质", Stepper(PlaybackImage.Preferences.ToArray(), Settings.StreamPreference,
                    PlaybackImage.HeightLabel, v => Settings.StreamPreference = v, "画质", ordered: false)),
                Switch("画面铺满窗口", Settings.FillVideo, v => Settings.FillVideo = v));
            Note("按住右 Shift 临时加速。多档流可优先最高画质或限制分辨率。单档视频的清晰度由来源决定。");
            Group("触屏手势",
                Switch("横向滑动调整进度", Settings.TouchSwipe, v => Settings.TouchSwipe = v),
                Switch("长按画面临时加速", Settings.TouchHold, v => Settings.TouchHold = v));
            Note("轻点显示或隐藏控制栏。双击左侧快退、右侧快进、中间暂停或继续。双指张开铺满窗口，捏合显示完整画面。");
            Group("Windows 媒体控制",
                Switch("响应系统媒体键", Settings.SystemMediaControls, v => Settings.SystemMediaControls = v),
                Switch("向系统显示片名和封面", Settings.ShowSystemMediaInfo, v => Settings.ShowSystemMediaInfo = v));
            Note("隐私选项默认关闭。开启后系统媒体面板可能显示作品资料，个人作品仍使用通用标题。");
            Group("播放测试",
                Link("播放诊断", "自动检查三项", main.RunPlaybackCheck),
                Link("播放测试片", "暮色湖畔 · 40 秒", () => main.Play(main.demo)));
            Note("静音短片保存在本机，播放不会写入观看历史。");
        }

        private StackPanel Stepper<T>(T[] values, T current, Func<T, string> label, Action<T> apply, string name, bool ordered = true)
        {
            int index = Math.Max(0, Array.IndexOf(values, current));
            var value = Text(label(values[index]), 14, Pale, true);
            double width = 94;
            foreach (var option in values)
            {
                value.Text = label(option);
                value.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                width = Math.Max(width, Math.Ceiling(value.DesiredSize.Width) + 8);
            }
            value.Text = label(values[index]);
            value.Width = width;
            value.TextAlignment = TextAlignment.Center;
            var previous = Tool("left", ordered ? "降低" + name : "上一个" + name + "选项", null, 30, 14);
            var next = Tool("right", ordered ? "提高" + name : "下一个" + name + "选项", null, 30, 14);
            previous.Click += (_, _) => Change(-1);
            next.Click += (_, _) => Change(1);
            void Change(int step)
            {
                index = Math.Clamp(index + step, 0, values.Length - 1);
                value.Text = label(values[index]);
                apply(values[index]);
                main.Save();
                RefreshButtons();
            }
            void RefreshButtons()
            {
                previous.IsEnabled = index > 0;
                next.IsEnabled = index < values.Length - 1;
            }
            RefreshButtons();
            return Row(previous, value, next);
        }

        private void Rules()
        {
            string Summary() => $"已启用 {Settings.Rules.Items.Count(r => r.Enabled)} / {Settings.Rules.Items.Count} 条";
            var count = Text(Summary(), 14, Muted);
            var manage = Link("管理规则", count, () => main.ManageRules());
            // The sheet may finish through Done, Escape or a click outside it.
            manage.IsEnabledChanged += (_, e) => { if (e.NewValue is true) count.Text = Summary(); };
            Group("视频源",
                Link("直连规则", "安装并启用", () => main.QuickRules(main.Dismiss)),
                Link("规则仓库", "在线安装与更新", () => main.OpenRuleCatalog(main.Dismiss)), manage);
            Note("直连规则可离线安装。已安装的规则可在管理规则中停用、移除或调整优先顺序。");
            Group("自动匹配",
                Switch("播放公开条目时自动匹配来源", Settings.AutoMatch, v => { Settings.AutoMatch = v; main.activePlayer?.StopTrials(); }),
                Switch("优先播放最先出画的来源", Settings.FastStart, v => { Settings.FastStart = v; main.activePlayer?.StopTrials(); }),
                Switch("播放卡顿时尝试换源", Settings.ProbeSources, v => { Settings.ProbeSources = v; main.activePlayer?.StopTrials(); }));
            Note("只向已启用的来源发送公开片名。并行试播会额外使用流量，手动指定的来源优先。播放卡顿时仅对自动选择的线路尝试换源。");
        }

        private void Network()
        {
            Group("番剧资料", Switch("在线番剧资料与海报", Settings.Online, enabled =>
            {
                Settings.Online = enabled;
                if (enabled) main.FetchHome();
                else main.StopOnlineDiscovery();
                main.Refresh();
            }));
            Note("番剧资料和播出时间表来自 Bangumi，部分横幅来自 AniList。关闭后仍可查看本地视频和观看记录。");
            Group("连接与存储",
                Link("代理与图片加速", Settings.PublicProxy?.Label ?? (Settings.DirectPublicHttp ? "仅直连" : "默认连接"), () => SelectPage(PreferencePage.Route)),
                Link("管理缓存", "清理与重置", () => SelectPage(PreferencePage.Storage)));
            Group("剧集图片", Link("TMDB 分集剧照", "连接与设置", main.OpenTmdbSettings));
        }

        private void About()
        {
            var icon = new Image { Source = main.Icon, Width = 54, Height = 54 };
            RenderOptions.SetBitmapScalingMode(icon, BitmapScalingMode.HighQuality);
            var description = new StackPanel();
            description.Children.Add(Text("Kazumi", 21, Pale, true));
            description.Children.Add(Text($"Windows 预览版 {BuildInfo.Version}  ·  x64  ·  GPL v3", 13, Muted).Gap(t: 3));
            groups.Children.Add(Row(icon, description.Gap(l: 12)).Gap(12));
            Note("Kazumi Native 独立客户端，使用 LibVLC 播放。应用不提供番剧正片。");
            Group("项目",Link("检查更新","GitHub Releases",() =>
            {
                SelectPage(PreferencePage.Updates);
                main.CheckUpdates();
            }),Link("打开 GitHub","Windows 分支",() => main.OpenProject(WindowsBranch)));
            var system = $"Windows {(DesktopFrame.Modern ? 11 : 10)}  ·  {Environment.OSVersion.Version.Build}";
            mainScale = Text($"{VisualTreeHelper.GetDpi(main).DpiScaleX:P0}",14,Muted);
            backgroundStatus = Text(main.Desktop.MaterialStatus,14,Muted);
            Group("窗口与显示", Setting("系统版本",Text(system,14,Muted)),
                Setting("主窗口缩放",mainScale),Setting("侧栏背景",backgroundStatus));
            groups.Children.Add(TmdbCredit());
            Group("键盘快捷键", Setting("打开视频", Text("Ctrl + O", 14, Muted)),
                Setting("打开播放链接", Text("Ctrl + L", 14, Muted)),
                Setting("搜索", Text("Ctrl + K", 14, Muted)),
                Setting("观看历史", Text("Ctrl + H", 14, Muted)),
                Setting("收起或展开侧栏", Text("Ctrl + B", 14, Muted)),
                Setting("打开设置", Text("Ctrl + ,", 14, Muted)),
                Setting("切换页面", Text("Ctrl + 1 至 4", 14, Muted)),
                Setting("播放或暂停", Text("空格", 14, Muted)),
                Setting("后退或前进 10 秒", Text("←  /  →", 14, Muted)),
                Setting("切换全屏", Text("F", 14, Muted)),
                Setting("返回", Text("Esc", 14, Muted)));
        }
    }
}
