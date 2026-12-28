using System.Globalization;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Threading;
using static Kazumi.Design;

namespace Kazumi;

public partial class MainWindow
{
    private readonly DispatcherTimer reminderTimer = new() { Interval = TimeSpan.FromSeconds(25) };
    private readonly DispatcherTimer reminderCleanup = new() { Interval = TimeSpan.FromMinutes(1) };
    private NotificationIcon notification;

    private void ReminderEditor(Show show, int? day = null)
    {
        if (show.Id <= 0) return;
        var existing = library.Reminders.Find(r => r.Subject == show.Id);
        int selected = existing?.Weekday ?? day ?? calendar.FirstOrDefault(p => p.Value.Any(s => s.Id == show.Id)).Key;
        if (selected is < 1 or > 7) selected = Today;
        ShowSheet("放送提醒");
        Dialog.Children.Add(Text(show.Title, 17, Pale, true).Gap(b:14));
        var weekdays = new WrapPanel();
        void RenderDays()
        {
            weekdays.Children.Clear();
            for (int index = 1; index <= 7; index++)
            {
                int number = index;
                var option = Tab(WeeklyReminder.Days[index-1], selected == number, () =>
                {
                    selected = number;
                    RenderDays();
                });
                option.Padding = new(12, 7, 12, 7);
                weekdays.Children.Add(option);
            }
        }
        RenderDays();
        Dialog.Children.Add(weekdays.Gap(b:16));
        var time = Field("每周提醒时间（24 小时制）", existing == null ? "20:00" : $"{existing.Hour:00}:{existing.Minute:00}");
        time.MaxLength = 5;
        Dialog.Children.Add(Para("按本机时间，在 Kazumi 运行时发送通知。当天晚些时候打开会补发一次。提醒不代表播放来源已更新。").Gap(b:16));
        var buttons = Row(Pill("保存提醒", "bell", () =>
        {
            if (!TimeOnly.TryParseExact(time.Text.Trim().Replace('：', ':'), ["HH:mm", "H:mm"], CultureInfo.InvariantCulture,
                DateTimeStyles.None, out var value))
            {
                Notify("时间格式应为 20:00，小时范围为 0 到 23。");
                return;
            }
            var reminder = new WeeklyReminder(show.Id, show.Title, selected, value.Hour, value.Minute);
            if (existing != null && selected == existing.Weekday && value.Hour == existing.Hour && value.Minute == existing.Minute)
                reminder.LastShown = existing.LastShown;
            library.Reminders.RemoveAll(r => r.Subject == show.Id);
            library.Reminders.Add(reminder);
            Save();
            Dismiss();
            Refresh();
            RefreshPreferences(PreferencePage.Reminders);
            if (!writeFailed) Notify($"将于每{reminder.Label} 提醒");
        }, true));
        if (existing != null)
            buttons.Children.Add(Pill("移除提醒", "trash", () =>
            {
                library.Reminders.RemoveAll(r => r.Subject == show.Id);
                Save();
                Dismiss();
                Refresh();
                RefreshPreferences(PreferencePage.Reminders);
                if (!writeFailed) Notify("已移除提醒");
            }).Gap(10));
        Dialog.Children.Add(buttons);
    }

    private void StartReminders()
    {
        reminderTimer.Tick += CheckReminders;
        reminderCleanup.Tick += (_, _) => RemoveNotification();
        reminderTimer.Start();
        CheckReminders(this, EventArgs.Empty);
    }

    private void StopReminders()
    {
        reminderTimer.Stop();
        RemoveNotification();
    }

    private void CheckReminders(object? sender, EventArgs args)
    {
        var now = DateTime.Now;
        var due = library.Reminders.Where(r => r.Due(now)).ToList();
        if (due.Count == 0) return;
        string message = due.Count == 1 ? $"《{due[0].Title}》 · {due[0].Label}" :
            $"《{due[0].Title}》等 {due.Count} 部作品今日放送";
        foreach (var reminder in due) reminder.LastShown = DateOnly.FromDateTime(now);
        Notify("放送提醒    " + message);
        Save();
        RemoveNotification();
        IntPtr hwnd = new WindowInteropHelper(this).Handle;
        notification = new()
        {
            Size = (uint)Marshal.SizeOf<NotificationIcon>(), Window = hwnd, Id = 1, Flags = 2 | 4 | 16,
            Icon = SendMessageW(hwnd, 0x007F, (IntPtr)1, IntPtr.Zero),
            Tip = "Kazumi", Title = "Kazumi · 放送提醒", Info = message.Length <= 190 ? message : message[..189] + "…",
            InfoFlags = 1
        };
        if (Shell_NotifyIconW(0, ref notification)) reminderCleanup.Start();
        else notification = default;
    }

    private void RemoveNotification()
    {
        reminderCleanup.Stop();
        if (notification.Window != IntPtr.Zero) Shell_NotifyIconW(2, ref notification);
        notification = default;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct NotificationIcon
    {
        internal uint Size;
        internal IntPtr Window;
        internal uint Id, Flags, Message;
        internal IntPtr Icon;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] internal string Tip;
        internal uint State, StateMask;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] internal string Info;
        internal uint Version;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] internal string Title;
        internal uint InfoFlags;
        internal Guid IconGuid;
        internal IntPtr Balloon;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern bool Shell_NotifyIconW(uint operation, ref NotificationIcon icon);
    [DllImport("user32.dll", ExactSpelling = true)]
    private static extern IntPtr SendMessageW(IntPtr hwnd, uint message, IntPtr wParam, IntPtr lParam);
}
