using Microsoft.Win32;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private static Button SearchImageButton(Action pick)
    {
        var camera = new System.Windows.Shapes.Path
        {
            Width = 20, Height = 17, Stretch = Stretch.Uniform, StrokeThickness = 1.6,
            Stroke = Ink(Amber), StrokeLineJoin = PenLineJoin.Round,
            Data = Geometry.Parse("M2 7 Q2 5 4 5 H8 L10 2.5 H14 L16 5 H20 Q22 5 22 7 V18 Q22 20 20 20 H4 Q2 20 2 18 Z M16.2 12.5 A4.2 4.2 0 1 1 7.8 12.5 A4.2 4.2 0 1 1 16.2 12.5")
        };
        var button = ButtonOf(camera, "以图搜番", pick, Fill);
        button.ToolTip = "以图搜番";
        button.Width = button.Height = 40;
        return button;
    }

    private async void SearchImage(bool local, Action<string> search)
    {
        var picker = new OpenFileDialog
        {
            Title = "选择截图", Filter = "截图 (*.png, *.jpg, *.jpeg, *.bmp)|*.png;*.jpg;*.jpeg;*.bmp",
            Multiselect = false, CheckFileExists = true
        };
        if (picker.ShowDialog(this) != true) return;
        var ct = ShowSheet("以图搜番");
        Dialog.Children.Add(Para("正在本机读取截图…"));
        SearchPreview preview;
        try
        {
            preview = await Task.Run(() => SearchRecognition.Preview(picker.FileName, ct), ct);
            if (ct.IsCancellationRequested) return;
        }
        catch (OperationCanceledException) { return; }
        catch (Exception ex) when (ex is IOException or InvalidDataException or ArgumentException or
            UnauthorizedAccessException or FormatException or System.Runtime.InteropServices.COMException or
            NotSupportedException or InvalidOperationException)
        {
            if (ct.IsCancellationRequested) return;
            Dialog.Children.Clear();
            Dialog.Children.Add(Para(ex is InvalidDataException ? ex.Message : "无法读取截图，请换用 PNG 或 JPEG 文件。"));
            Dialog.Children.Add(Pill("重新选择", "file", () => SearchImage(local, search)).Gap(t: 14));
            return;
        }

        Dialog.Children.Clear();
        Dialog.Children.Add(new Image { Source = preview.Image, Stretch = Stretch.Uniform, MaxHeight = 180 }.Gap(b: 14));
        var caption = Para("正在本机识别中文、日文和英文…", 13);
        Dialog.Children.Add(caption.Gap(b: 9));
        var field = Field("确认或编辑片名");
        field.MaxLength = 180;
        var candidates = new WrapPanel();
        var submit = Pill(local ? "搜索本机媒体" : "用片名搜索", "search", Submit, true);
        submit.IsEnabled = false;
        bool edited = false;
        field.TextChanged += (_, _) => { edited = true; submit.IsEnabled = !string.IsNullOrWhiteSpace(field.Text); };
        field.KeyDown += (_, e) =>
        {
            if (e.Key == System.Windows.Input.Key.Enter && submit.IsEnabled) { e.Handled = true; Submit(); }
        };
        Dialog.Children.Add(candidates);
        Dialog.Children.Add(Row(submit, Pill("重新选图", "file", () => SearchImage(local, search)).Gap(l: 10)));
        if (!local && library.Online)
        {
            Dialog.Children.Add(Para("文字识别在本机完成。搜索片名只提交确认后的文字。", 12).Gap(t: 9));
            SceneOptions(preview, field, ct);
        }

        void Submit()
        {
            string title = field.Text.Trim();
            if (title.Length == 0 || ct.IsCancellationRequested) return;
            Dismiss();
            search(title);
        }

        try
        {
            var suggestions = await SearchRecognition.ReadAsync(preview, ct);
            if (ct.IsCancellationRequested) return;
            caption.Text = suggestions.Count > 0 ? "本机识别候选，可在搜索前修改。" : "未识别到片名，可手动输入。";
            if (!edited && suggestions.Count != 0) field.Text = suggestions[0];
            foreach (var title in suggestions)
            {
                var option = Tab(title, false, () => { field.Text = title; field.Focus(); field.SelectAll(); });
                option.MaxWidth = 200;
                option.ToolTip = title;
                candidates.Children.Add(option.Gap(r: 6, b: 8));
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception)
        {
            // Native OCR and its runtime libraries are optional for manual and online matching.
            if (!ct.IsCancellationRequested) caption.Text = "本机文字识别暂不可用，可手动输入片名或更换截图。";
        }
    }

    private void SceneOptions(SearchPreview preview, TextBox field, CancellationToken ct)
    {
        Dialog.Children.Add(Line().Gap(t: 18, b: 10));
        var section = new StackPanel();
        Dialog.Children.Add(section);
        Invite();

        void Invite()
        {
            section.Children.Clear();
            section.Children.Add(Choice("search", "用 trace.moe 识别画面", "另行确认后发送上方预览图", Ask));
        }

        void Ask()
        {
            section.Children.Clear();
            section.Children.Add(Para("将预览图发送给 trace.moe？图中可见的字幕、通知和个人信息也会一同发送。", 14, Pale));
            section.Children.Add(Row(Pill("确认发送预览图", null, Send, true), Pill("取消", null, Invite).Gap(l: 10)).Gap(t: 12));
        }

        async void Send()
        {
            if (!library.Online || ct.IsCancellationRequested) return;
            section.Children.Clear();
            section.Children.Add(Para("正在识别画面…"));
            try
            {
                var matches = await SearchScene.IdentifyAsync(preview.Jpeg, ct);
                if (ct.IsCancellationRequested) return;
                section.Children.Clear();
                if (matches.Count == 0) section.Children.Add(Para("暂时没有找到候选作品。"));
                foreach (var item in matches)
                {
                    var info = new[] { item.Episode, item.Seconds is int seconds ? Clock(seconds * 1000L) : "",
                        $"相似度 {item.Score:P1}" }.Where(x => x.Length != 0);
                    var button = Choice("search", item.Title, string.Join("  ·  ", info), () =>
                    {
                        field.Text = item.Title;
                        field.Focus();
                        field.SelectAll();
                        field.BringIntoView();
                    });
                    if (item.Alternative.Length > 0) button.ToolTip = item.Alternative;
                    section.Children.Add(button);
                }
            }
            catch (Exception ex) when (ex is HttpRequestException or InvalidDataException or OperationCanceledException
                or System.Text.Json.JsonException or InvalidOperationException)
            {
                if (ct.IsCancellationRequested) return;
                section.Children.Clear();
                section.Children.Add(Para(ex is InvalidDataException ? ex.Message : "识别服务暂不可用，请稍后再试。"));
                section.Children.Add(Pill("重试", "repeat", Ask).Gap(t: 10));
            }
        }
    }
}
