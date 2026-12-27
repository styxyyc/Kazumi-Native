using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private async void EditBangumiRating(Entry entry)
    {
        if (entry.Private || entry.Show.Id <= 0) return;
        if (sendingRating) { Notify("正在提交收藏，请稍候。"); return; }
        int id = entry.Show.Id;
        var before = entry.Status;
        var sheet = ShowSheet("收藏与评分");
        using var work = CancellationTokenSource.CreateLinkedTokenSource(sheet, network.Token);
        Dialog.Children.Add(Para("正在读取线上收藏…"));
        Dialog.Children.Add(Pill("取消", null, Dismiss).Gap(t: 12));
        try
        {
            if (!library.Online || !AccountAccess.Connected) { OpenBangumiSettings(); return; }
            var account = AccountAccess.Open();
            var (profile, original) = await account.RatingAsync(id, work.Token);
            work.Token.ThrowIfCancellationRequested();
            account.EnsureCurrent();
            if (entry.Private || entry.Show.Id != id) { Dismiss(); return; }
            var initial = original ?? new BangumiRating(before == WatchStatus.None ? WatchStatus.Wish : before);
            RatingForm(entry, id, before, account, profile, original, initial, false);
        }
        catch (Exception error) when (AccountError(error))
        { if (!sheet.IsCancellationRequested) AccountProblem(error, () => EditBangumiRating(entry)); }
    }

    private void RatingForm(Entry entry, int id, WatchStatus before, BangumiAccount account,
        BangumiProfile profile, BangumiRating? original, BangumiRating rating, bool sync)
    {
        var sheet = ShowSheet("收藏与评分");
        bool compact = ActualHeight < 610;
        if (compact)
            Dialog.Children.Add(Text($"{entry.Show.Title}   ·   {profile.Nickname}   ·   UID {profile.Id}", 14, Pale, true));
        else
        {
            Dialog.Children.Add(Para(entry.Show.Title, 17, Pale));
            Dialog.Children.Add(Text($"{profile.Nickname}   ·   UID {profile.Id}", 13, Muted).Gap(t: 6));
        }
        Dialog.Children.Add(Text("追番状态", 14, Pale, true).Gap(t: compact ? 10 : 19, b: compact ? 5 : 9));
        var states = new WrapPanel();
        Dialog.Children.Add(states);
        var scores = new DockPanel();
        var clear = ButtonOf(Text("撤销评分", 13, Amber), "撤销评分", null);
        DockPanel.SetDock(clear, Dock.Right);
        scores.Children.Add(clear);
        var label = Text("", 14, Pale, true);
        scores.Children.Add(label);
        Dialog.Children.Add(scores.Gap(t: compact ? 10 : 19, b: compact ? 2 : 7));
        var stars = Row();
        Dialog.Children.Add(stars);
        var options = new StackPanel();
        Dialog.Children.Add(options.Gap(t: compact ? 3 : 11));
        Dialog.Children.Add(Para("仅提交已改动的状态、评分与可见性。评论、标签和分集进度会保留。", 12).Gap(t: 8));
        var submit = Pill("更新 Bangumi 收藏", "check", null, true);
        clear.Click += (_, _) => { rating = rating with { Score = 0 }; Draw(); };
        submit.Click += (_, _) =>
        {
            if (sheet.IsCancellationRequested || !submit.IsEnabled) return;
            string visibility = rating.Private ? "仅自己可见" : "公开";
            string value = rating.Score == 0 ? "未评分" : $"{rating.Score} 分";
            var confirm = ShowSheet("确认更新线上收藏");
            Dialog.Children.Add(Para(entry.Show.Title, 17, Pale));
            Dialog.Children.Add(Text($"{profile.Nickname}   ·   UID {profile.Id}", 13, Muted).Gap(t: 6));
            Dialog.Children.Add(Para($"{StatusName(rating.Status)}   ·   {value}   ·   {visibility}", 15, Pale).Gap(t: 17));
            Dialog.Children.Add(Para(sync ? $"同时将本机追番状态更新为「{StatusName(rating.Status)}」。" :
                "本机追番状态保持不变。", 13).Gap(t: 8));
            var accept = Pill("确认更新线上收藏", "check", null, true);
            var cancel = Pill("返回编辑", null, () =>
                RatingForm(entry, id, before, account, profile, original, rating, sync));
            var state = Para("", 13, Amber);
            Dialog.Children.Add(state.Gap(t: 8));
            Dialog.Children.Add(Row(accept, cancel.Gap(l: 10)).Gap(t: 14));
            accept.Click += async (_, _) =>
            {
                if (confirm.IsCancellationRequested || sendingRating || !accept.IsEnabled) return;
                if (!library.Online || entry.Private || entry.Show.Id != id || sync && entry.Status != before)
                {
                    AccountProblem(new BangumiConflict("联网设置或本机资料已变化，请重新读取。"), () => EditBangumiRating(entry));
                    return;
                }
                using var work = CancellationTokenSource.CreateLinkedTokenSource(confirm, network.Token);
                accept.IsEnabled = cancel.IsEnabled = false;
                sendingRating = true;
                state.Text = "正在重新核对账号和收藏…";
                try
                {
                    await account.UpdateAsync(id, original, rating, work.Token);
                    if (work.IsCancellationRequested || entry.Show.Id != id)
                    {
                        if (!confirm.IsCancellationRequested) Dismiss();
                        if (!shuttingDown) Notify("线上收藏已更新，本机记录未更改。");
                        return;
                    }
                    string message = "已更新 Bangumi 收藏";
                    if (sync)
                    {
                        try
                        {
                            account.EnsureCurrent();
                            CollectionImport.SyncLocal(library, entry, before, rating.Status, storage.Save);
                            writeFailed = false;
                            message = "已更新线上收藏和本机追番状态";
                        }
                        catch (Exception error) when (AccountError(error))
                        { message = "线上已更新，本机未更改。" + AccountMessage(error); }
                    }
                    Dismiss();
                    Refresh();
                    Notify(message);
                }
                catch (Exception error) when (AccountError(error))
                {
                    if (!confirm.IsCancellationRequested)
                        AccountProblem(error, () => EditBangumiRating(entry));
                    else if (!shuttingDown && error is BangumiWriteUncertain)
                        Notify(error.Message);
                }
                finally { sendingRating = false; }
            };
        };
        Dialog.Children.Add(submit.Gap(t: compact ? 8 : 17));
        Draw();

        void Draw()
        {
            states.Children.Clear();
            foreach (var status in States)
                states.Children.Add(Tab(StatusName(status), rating.Status == status, () =>
                {
                    rating = rating with { Status = status };
                    Draw();
                }));
            label.Text = rating.Score == 0 ? "我的评分   ·   未评分" : $"我的评分   ·   {rating.Score} 分";
            clear.Visibility = rating.Score == 0 ? Visibility.Collapsed : Visibility.Visible;
            stars.Children.Clear();
            for (int i = 1; i <= 10; i++)
            {
                int value = i;
                var button = Tool("star", $"{i} 分", () =>
                {
                    rating = rating with { Score = value };
                    Draw();
                }, 39, 24, i <= rating.Score ? Amber : Quiet);
                if (i > rating.Score) button.Opacity = .48;
                AutomationProperties.SetHelpText(button, label.Text);
                stars.Children.Add(button);
            }
            options.Children.Clear();
            options.Children.Add(Toggle("仅自己可见", rating.Private, () => rating = rating with { Private = !rating.Private }));
            if (!rating.Private) options.Children.Add(Text("更新后其他人可以看到这条收藏。", 12, Amber).Gap(l: 31, b: 4));
            options.Children.Add(Toggle("同时更新本机追番状态", sync, () => sync = !sync));
            submit.IsEnabled = original != rating;
        }

        Button Toggle(string caption, bool value, Action toggle)
        {
            var mark = new Border
            {
                Width = 20, Height = 20, CornerRadius = new(6), Background = Ink(value ? Amber : Fill),
                Child = value ? IconOf("check", 15, OnAccent) : null
            };
            var button = ButtonOf(Row(mark, Text(caption, 14).Gap(l: 11)), caption, () => { toggle(); Draw(); });
            AutomationProperties.SetHelpText(button, value ? "已选" : "未选");
            button.Height = compact ? 30 : 36;
            button.HorizontalAlignment = HorizontalAlignment.Left;
            return button;
        }
    }
}
