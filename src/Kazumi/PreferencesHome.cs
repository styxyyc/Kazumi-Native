using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private sealed partial class PreferencesWindow
    {
        private void HomeSettings()
        {
            var layout = Settings.Layout;
            var rows = new List<UIElement>();
            foreach (var kind in layout.Order)
            {
                int index = layout.Order.IndexOf(kind);
                string title = ShelfTitle(kind);
                bool shown = !layout.Hidden.Contains(kind);
                var handle = IconOf("grip",18,Quiet);
                handle.Cursor = Cursors.SizeNS;
                handle.ToolTip = "拖动排序";
                var visible = Switch(title, shown, value =>
                {
                    if (value) layout.Hidden.Remove(kind);
                    else layout.Hidden.Add(kind);
                    main.Refresh();
                    if (Settings.Online) main.FetchHome();
                });
                var actions = Row();
                foreach (var (label, delta) in new[] { ("上移", -1), ("下移", 1) })
                {
                    var move = Tool(delta < 0 ? "up" : "down", label + title, () => Move(kind,index + delta), 28, 14, Muted);
                    move.IsEnabled = index + delta >= 0 && index + delta < layout.Order.Count;
                    actions.Children.Add(move);
                }
                var line = new DockPanel { AllowDrop = true, Background = Ink("#00000000") };
                line.Children.Add(handle.Gap(11));
                DockPanel.SetDock(actions,Dock.Right);
                line.Children.Add(actions.Gap(r:9));
                line.Children.Add(visible);
                Point? origin = null;
                handle.PreviewMouseLeftButtonDown += (_, e) => origin = e.GetPosition(line);
                handle.MouseMove += (_, e) =>
                {
                    if (e.LeftButton != MouseButtonState.Pressed) { origin = null; return; }
                    if (origin is not { } start || (start - e.GetPosition(line)).Length < SystemParameters.MinimumVerticalDragDistance) return;
                    origin = null;
                    DragDrop.DoDragDrop(handle, new DataObject("Kazumi.HomeShelf", kind.ToString()), DragDropEffects.Move);
                };
                line.DragOver += (_, e) =>
                {
                    e.Effects = e.Data.GetDataPresent("Kazumi.HomeShelf") ? DragDropEffects.Move : DragDropEffects.None;
                    if (e.Effects == DragDropEffects.Move) line.Background = Ink(AccentFill);
                    e.Handled = true;
                };
                line.DragLeave += (_, _) => line.Background = Ink("#00000000");
                line.Drop += (_, e) =>
                {
                    e.Handled = true;
                    line.Background = Ink("#00000000");
                    if (e.Data.GetData("Kazumi.HomeShelf") is string data && Enum.TryParse<ShelfKind>(data, out var other) && layout.Order.Contains(other))
                        Move(other, index);
                };
                rows.Add(line);
            }
            Group("栏目顺序", rows.ToArray());
            Note("拖动左侧把手或用箭头排序。没有可显示内容的栏目会暂时隐藏。追番新集会读取最近 16 部在看作品的公开分集，推荐只在本机计算。");
            Group("布局", Link("恢复默认布局", "", () =>
            {
                Settings.Layout = new HomeLayout { Batch = layout.Batch };
                main.Save();
                main.Refresh();
                if (Settings.Online) main.FetchHome();
                Render(true);
            }));
            void Move(ShelfKind shelf, int target)
            {
                layout.Move(shelf, target);
                main.Save();
                Render();
                main.Refresh();
            }
        }

        private void ReminderSettings()
        {
            var rows = Settings.Reminders.OrderBy(r => r.Weekday).ThenBy(r => r.Hour).ThenBy(r => r.Minute)
                .Select(r => Link(r.Title, r.Label, () =>
                {
                    Close();
                    main.ReminderEditor(new Show(r.Subject, r.Title), r.Weekday);
                })).ToArray();
            if (rows.Length > 0) Group("每周放送", rows);
            Group("添加提醒", Link("从时间表选择作品", "", () => { Close(); main.Go(Place.Calendar); }));
            Note("按电脑本地时间提醒。应用运行时会显示系统通知，若错过会在当天再次打开时补发。放送日期来自公开资料，不代表播放源已更新。");
        }
    }
}
