using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private void MatchMetadata(Entry local)
    {
        var ct = ShowSheet("匹配番剧资料");
        var keyword = Field("公开番名",focus:true);
        keyword.MaxLength = 120;
        Dialog.Children.Add(Para("只向 Bangumi 发送在这里输入的番名，保留原视频和播放进度。").Gap(b:12));
        var matches = new StackPanel();
        var run = Pill("查找","search",null,true);
        run.Click += (_,_) => Search();
        Dialog.Children.Add(run.Gap(b:12));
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
                    var poster = new Border { Width = 47, Height = 66, CornerRadius = new(5), Background = Ink("#303138") };
                    LoadCover(poster,s,false);
                    var line = new DockPanel();
                    line.Children.Add(poster.Gap(r:14));
                    var texts = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
                    texts.Children.Add(Text(s.Title,15,bold:true));
                    texts.Children.Add(Text(CaptionFor(s),13,Muted).Gap(t:5));
                    line.Children.Add(texts);
                    var b = ButtonOf(line,s.Title,() =>
                    {
                        if (!library.Match(local,s)) { Notify("这部番剧已绑定其他视频，请选择不同条目。"); return; }
                        Dismiss();
                        Save();
                        Refresh();
                        Enrich(local);
                    });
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
