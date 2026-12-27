using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void ManageLocal(Entry local)
    {
        if (!local.Private) return;
        ShowSheet("整理本地作品");
        var name = Field("作品名称", local.Show.Title);
        name.MaxLength = 180;
        Dialog.Children.Add(Row(Pill("保存名称", "check", () =>
        {
            if (string.IsNullOrWhiteSpace(name.Text)) { Notify("请填写作品名称。"); return; }
            SaveLocal(local, () => library.RenamePersonal(local, name.Text));
        }, true), Pill("返回", null, Dismiss).Gap(10)).Gap(b: 17));
        int next = local.Items.Select(e => e.Number).DefaultIfEmpty().Max() + 1;
        Dialog.Children.Add(Choice("folder", "追加或补齐剧集", $"连续编号从第 {next} 集开始，也可以保留文件集号", () => PickFolder(local)));
        if (local.Personal is { } original)
        {
            Dialog.Children.Add(Choice("list", "调整对应集", $"本地第 1 集对应目录第 {local.CatalogStart} 集",
                () => ReviewMatch(local, local.Show, true)));
            Dialog.Children.Add(Choice("link", "移除匹配", $"恢复名称「{original.Title}」", () =>
                Confirm("移除匹配", $"还原为「{original.Title}」。文件、播放进度、片单和独立的在线条目均会保留。",
                    () => SaveLocal(local, () => library.Unmatch(local)))));
        }
        if (library.Online)
            Dialog.Children.Add(Choice("search", local.Personal == null ? "匹配番剧资料" : "重新匹配番剧资料",
                "从 Bangumi 获取海报与分集目录", () => MatchMetadata(local)));
        else Dialog.Children.Add(Para("开启在线番剧资料与海报后，可搜索并匹配公开资料。").Gap(t: 12));
    }

    private void SaveLocal(Entry local, Func<bool> change, bool enrich = false)
    {
        try
        {
            library.SavePersonalEdit(local, change, storage.Save);
            writeFailed = false;
        }
        catch (Exception e) when (e is InvalidDataException or IOException or UnauthorizedAccessException)
        {
            Notify(e is InvalidDataException ? e.Message : "无法保存作品，本次修改已撤销。请检查磁盘空间和权限。");
            return;
        }
        Dismiss();
        ResetDetail();
        Refresh();
        if (enrich && details == local) Enrich(local);
    }

    private void ReviewMatch(Entry local, Show subject, bool adjust)
    {
        ShowSheet(adjust ? "调整对应集" : "确认匹配");
        Dialog.Children.Add(Para(subject.Title, 17, Pale).Gap(b: 4));
        Dialog.Children.Add(Para($"Bangumi #{subject.Id}  ·  {CaptionFor(subject)}").Gap(b: 14));
        var field = Field("本地第 1 集对应的目录集号", adjust ? local.CatalogStart.ToString() : "1", focus: true);
        field.MaxLength = 5;
        var preview = Para("", 14, Amber);
        Dialog.Children.Add(preview.Gap(b: 12));
        Dialog.Children.Add(Para("只更新本地作品的资料。超出目录的集数继续显示本机标题，原有来源、播放进度和在线条目保持不变。").Gap(b: 17));
        var submit = Pill(adjust ? "保存对应集" : "确认匹配", "check", () =>
        {
            if (!int.TryParse(field.Text, out int first) || first is < 1 or > 99999) return;
            SaveLocal(local, () => adjust ? library.AdjustMatch(local, first) : library.Match(local, subject, first), !adjust);
        }, true);
        Dialog.Children.Add(Row(submit, Pill("返回", null, () => ManageLocal(local)).Gap(10)));
        field.TextChanged += (_, _) => Preview();
        Preview();

        void Preview()
        {
            submit.IsEnabled = int.TryParse(field.Text, out int first) && first is >= 1 and <= 99999;
            int sample = local.Items.FirstOrDefault()?.Number ?? 1;
            preview.Text = submit.IsEnabled ? $"本地第 {sample} 集 → 目录第 {first + sample - 1} 集" : "请填写 1 至 99999 的集号。";
        }
    }

    private void MatchMetadata(Entry local)
    {
        var ct = ShowSheet("匹配番剧资料");
        var keyword = Field("公开番名",focus:true);
        keyword.MaxLength = 120;
        Dialog.Children.Add(Para("只向 Bangumi 发送在这里输入的番名，保留原视频和播放进度。").Gap(b:12));
        var matches = new StackPanel();
        var run = Pill("查找","search",null,true);
        run.Click += (_,_) => Search();
        Dialog.Children.Add(Row(run, Pill("返回", null, () => ManageLocal(local)).Gap(10)).Gap(b:12));
        Dialog.Children.Add(matches);
        keyword.KeyDown += (_,e) => { if (e.Key == Key.Enter && run.IsEnabled) Search(); };

        async void Search()
        {
            var term = keyword.Text.Trim();
            if (term.Length == 0) return;
            run.IsEnabled = false;
            matches.Children.Clear();
            matches.Children.Add(Para("正在查找…"));
            try
            {
                var shows = await catalog.SearchAsync(term,ct);
                if (ct.IsCancellationRequested) return;
                matches.Children.Clear();
                if (shows.Count == 0) matches.Children.Add(Para("没有找到符合条件的动画。"));
                foreach (var s in shows)
                {
                    var poster = new Border { Width = 47, Height = 66, CornerRadius = new(5), Background = Ink(Fill) };
                    LoadCover(poster,s,false);
                    var line = new DockPanel();
                    line.Children.Add(poster.Gap(r:14));
                    var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                    texts.Children.Add(Text(s.Title,15,bold:true));
                    texts.Children.Add(Text(CaptionFor(s),13,Muted).Gap(t:5));
                    line.Children.Add(texts);
                    var b = ButtonOf(line,s.Title,() => ReviewMatch(local,s,false));
                    b.HorizontalContentAlignment = HorizontalAlignment.Stretch;
                    b.Padding = new(7);
                    matches.Children.Add(b);
                }
            }
            catch (OperationCanceledException) { }
            catch (HttpRequestException)
            {
                matches.Children.Clear();
                matches.Children.Add(Para("暂时无法访问 Bangumi，请重试。"));
            }
            finally { run.IsEnabled = true; }
        }
    }
}
