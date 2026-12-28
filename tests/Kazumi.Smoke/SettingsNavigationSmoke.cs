using Kazumi;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

internal static class SettingsNavigationSmoke
{
    internal static async Task Run(MainWindow w, Action<string> click, Func<string, Button?> find,
        Func<string, TextBox> field, Func<string,int,Task> shot)
    {
        static IEnumerable<DependencyObject> Tree(DependencyObject root)
        {
            yield return root;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); ++i)
                foreach (var child in Tree(VisualTreeHelper.GetChild(root, i))) yield return child;
        }
        void Page(string name)
        {
            w.UpdateLayout();
            var selected = Tree(Scroller("设置分类")).OfType<Button>().Where(b =>
                AutomationProperties.GetItemStatus(b) == "已选择").ToArray();
            if (!w.SettingsHost.IsVisible || !w.SettingsHost.IsEnabled || w.Shell.IsVisible ||
                w.OwnedWindows.Count != 0 || w.Shade.IsVisible || selected.Length != 1 ||
                AutomationProperties.GetName(selected[0]) != name)
                throw new Exception("Expected inline settings at " + name);
        }
        void Escape()
        {
            w.RaiseEvent(new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(w), 0, Key.Escape)
                { RoutedEvent = Keyboard.PreviewKeyDownEvent });
            w.UpdateLayout();
        }
        void SameOffset(ScrollViewer viewer, double expected)
        {
            w.UpdateLayout();
            if (Math.Abs(viewer.VerticalOffset - expected) > 1)
                throw new Exception($"{AutomationProperties.GetName(viewer)} moved from {expected} to {viewer.VerticalOffset}");
        }
        ScrollViewer Scroller(string name) => Tree(w.SettingsHost).OfType<ScrollViewer>()
            .Single(s => AutomationProperties.GetName(s) == name);
        void Sheet(string action, string page, bool escape = true)
        {
            var source = find(action) ?? throw new Exception("Missing settings command " + action);
            bool focused = source.Focus();
            w.UpdateLayout();
            var offset = Scroller("设置内容").VerticalOffset;
            click(action);
            if (!w.Shade.IsVisible || w.SettingsHost.IsEnabled || !w.SettingsHost.IsVisible || w.Shell.IsVisible)
                throw new Exception("Settings lost behind " + action);
            if (escape) Escape();
            else click("关闭弹窗");
            Page(page);
            SameOffset(Scroller("设置内容"), offset);
            if (focused && w.IsActive && Keyboard.FocusedElement != source)
                throw new Exception("Did not restore focus to " + action);
        }

        w.Width = 760;
        w.Height = 520;
        await Task.Delay(460);
        w.UpdateLayout();
        w.Scroll.ScrollToVerticalOffset(340);
        w.UpdateLayout();
        var home = w.Scroll.VerticalOffset;
        if (home < 100) throw new Exception("Missing home scroll fixture");
        var first = w.Page.Children[0];
        click("设置");
        Page("通用");
        await shot("settings-compact", 120);
        var nav = Scroller("设置分类");
        var content = Scroller("设置内容");
        nav.ScrollToBottom();
        w.UpdateLayout();
        var sidebar = nav.VerticalOffset;
        if (sidebar < 10) throw new Exception("Expected a scrollable settings sidebar");
        click("关于 Kazumi");
        await Task.Delay(80);
        Page("关于 Kazumi");
        SameOffset(nav, sidebar);
        content.ScrollToBottom();
        w.UpdateLayout();
        var about = content.VerticalOffset;
        if (about < 20) throw new Exception("Expected scrollable About");
        click("关于 Kazumi");
        SameOffset(content, about);
        click("软件更新");
        SameOffset(content, 0);
        click("关于 Kazumi");
        SameOffset(content, about);
        SameOffset(nav, sidebar);
        click("网络与资料");
        click("管理缓存");
        Page("缓存管理");
        Sheet("重置临时网页会话", "缓存管理");
        Sheet("视频空间管理", "缓存管理", false);
        Escape();
        Page("网络与资料");
        Sheet("TMDB 分集剧照", "网络与资料");
        click("代理与图片加速");
        var draft = field("代理主机");
        draft.Text = "unsaved.local";
        click("收起侧栏");
        click("展开侧栏");
        click("代理与图片");
        if (draft != field("代理主机") || draft.Text != "unsaved.local")
            throw new Exception("Lost pending proxy edit on sidebar interaction");
        click("返回网络与资料");
        Page("网络与资料");
        click("账号与数据");
        Sheet("账号与收藏", "账号与数据");
        Sheet("导出备份", "账号与数据", false);
        Sheet("下载管理", "账号与数据");
        Tree(content).OfType<Button>().Single(b => AutomationProperties.GetName(b) == "WebDAV 同步")
            .RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        Page("WebDAV 同步");
        var folder = field("HTTPS 文件夹");
        folder.Text = "https://example.invalid/test/";
        click("收起侧栏");
        if (field("HTTPS 文件夹") != folder) throw new Exception("Lost WebDAV field");
        await shot("settings-webdav-compact", 100);
        click("展开侧栏");
        Escape();
        Page("账号与数据");
        click("视频源规则");
        Sheet("管理规则", "视频源规则", false);
        var rules = find("管理规则")!;
        click("管理规则");
        click("粘贴规则");
        field("规则 JSON 或分享链接").Text = Kazumi.Core.RuleBookSamples.Template;
        click("检查规则");
        click("保存 1 条");
        Escape();
        Page("视频源规则");
        if (find("管理规则") != rules || !Tree(rules).OfType<TextBlock>().Any(t => t.Text == "已启用 0 / 1 条"))
            throw new Exception("Stale rules summary after closing a nested sheet");
        click("管理规则");
        click("完成");
        if (find("管理规则") != rules) throw new Exception("Finishing rule management reset settings");
        click("字幕与音轨");
        var subtitlePicker = find("字号")!;
        click("优先音轨");
        click("字号");
        content.ScrollToVerticalOffset(115);
        w.UpdateLayout();
        var beforeSelection = content.VerticalOffset;
        click("115%");
        if (subtitlePicker != find("字号") || find("115%") != null ||
            find(Kazumi.Core.SubtitlePreferences.Audio[0].Name) == null)
            throw new Exception("Changing one subtitle option rebuilt the other open picker");
        SameOffset(content, beforeSelection);
        click("字号");
        if (AutomationProperties.GetItemStatus(find("115%")!) != "已选择")
            throw new Exception("Subtitle size selection lost");
        click("播放");
        content.ScrollToBottom();
        w.UpdateLayout();
        var playback = content.VerticalOffset;
        Sheet("播放诊断", "播放");
        SameOffset(content, playback);
        click("返回");
        if (w.SettingsHost.IsVisible || !w.Shell.IsVisible || first != w.Page.Children[0] ||
            w.Desktop.Title != w.Bar || w.Desktop.RailTitle != w.RailHeader)
            throw new Exception("Original home view was replaced by settings");
        SameOffset(w.Scroll, home);
        click("设置");
        Page("播放");
        click("通用");
        click("自定义首页");
        Page("首页布局");
        await shot("settings-home-link", 120);
        content = Scroller("设置内容");
        content.ScrollToBottom();
        w.UpdateLayout();
        var layout = content.VerticalOffset;
        click("下移精选推荐");
        SameOffset(content, layout);
        click("恢复默认布局");
        SameOffset(content, layout);
        Escape();
        Page("通用");
        click("深色");
        Page("通用");
        await shot("settings-compact-dark", 150);
        w.Width = 1180;
        w.Height = 780;
        await shot("settings-dark", 420);
        Page("通用");
        click("浅色");
        await shot("settings-light", 170);
        Escape();
        if (!w.Shell.IsVisible || w.SettingsHost.IsVisible || w.Shade.IsVisible || find("设置") == null)
            throw new Exception("Settings stranded after theme changes");
        Console.WriteLine($"Inline settings: original view and offset {home}, sidebar {sidebar}, About {about}, " +
            $"playback {playback}, layout {layout}, 8 modal actions, nested rule import, deep links, subtitle selection, edits and theme changes passed.");
    }
}
