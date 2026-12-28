using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Kazumi;
using Kazumi.Core;

internal static class ResizeSmoke
{
    internal static async Task Run(MainWindow main, string root, string sample)
    {
        main.Width = 870; main.Height = 538;
        main.Left = SystemParameters.WorkArea.X + 24;
        main.Top = SystemParameters.WorkArea.Y + 24;
        main.Topmost = true;
        try
        {
            await Task.Delay(600);
            var first = main.Page.Children[0];
            await Drag(main, main, false, () =>
            {
                if (!main.Desktop.Interactive || !ReferenceEquals(main.Page.Children[0], first))
                    throw new Exception("Full-page redraw during sizing");
            });
            await Task.Delay(360);
            if (main.Desktop.Interactive || ReferenceEquals(main.Page.Children[0], first))
                throw new Exception("Missing final layout");
            var config = new Library { Online=false, SystemMediaControls=false };
            var item = new Entry(new Show(12,"线路响应测试"));
            var routes = new RouteSelectionSmoke.Routes(config,item,root,sample){ Block=true };
            var player = new PlayerWindow(item,new Episode(1,"第 1 集",""),config,()=>{})
            {
                Owner=main, Sources=routes, ShowInTaskbar=false, ShowActivated=false, DataRoot=root,
                Width=800,Height=450,Topmost=true
            };
            try
            {
                player.Show();
                IconSmoke.CheckWindow(player);
                await RouteSelectionSmoke.Until(()=>routes.Started==2,"pending pages");
                await Task.Delay(320);
                if (!player.Preparing.IsVisible || !player.Finding.IsVisible || !player.ChooseSource.IsVisible)
                    throw new Exception("Loading surface missing");
                PlayerSmoke.Capture(player.Overlay, "finding-routes");
                var hwnd=((HwndSource)PresentationSource.FromVisual(player.Overlay)).Handle;
                foreach (var (x,y,result) in new(int,int,int)[] { (2,2,13),(-2,2,14),(2,-2,16),(-2,-2,17),
                    (2,110,10), (-2,110,11), (60,2,12), (60,-2,15)})
                {
                    var p=player.Overlay.PointToScreen(new(x<0 ? player.Overlay.ActualWidth+x : x,
                        y<0 ? player.Overlay.ActualHeight+y : y));
                    var actual=SendMessage(hwnd,0x84,0,(nint)unchecked(((int)p.X&0xffff)|((int)p.Y<<16)));
                    if((int)actual!=result) throw new Exception($"Player edge {x},{y} reported {actual}, expected {result}.");
                }
                await Drag(player,player.Overlay,true,()=>
                {
                    if(player.Frame.Padding!=new Thickness(0) || Math.Abs(player.Video.ActualWidth-player.ActualWidth)>1 ||
                        Math.Abs(player.Video.ActualHeight-player.ActualHeight)>1)
                        throw new Exception("Unexpected gutter");
                });
            }
            finally{player.Close();}
            await RouteSelectionSmoke.Until(()=>routes.Started==routes.Finished,"closing cancelled all work");
            var local = new Entry(new Show(0,"缩放测试"));
            local.Bind([new(1,"画面",sample)],"测试");
            var live = new PlayerWindow(local,local.Current!, config,()=>{})
                { Owner=main,ShowInTaskbar=false,ShowActivated=false,Topmost=true,Width=800,Height=450,DataRoot=root };
            try
            {
                live.Show();
                await RouteSelectionSmoke.Until(()=>live.CurrentPlayer?.Time>450 && !live.Preparing.IsVisible,"active resize movie");
                var surface=live.CurrentPlayer!.Hwnd;
                var before=live.CurrentPlayer.Time;
                await Drag(live,live.Overlay,false,()=>
                {
                    if(live.CurrentPlayer?.Hwnd!=surface || live.Preparing.IsVisible)
                        throw new Exception("Playback surface recreated during resize");
                },playing:true);
                if(live.CurrentPlayer.Time<=before+300)throw new Exception("Video stalled while resizing");
            }
            finally{live.Close();}
        }
        finally { main.Topmost=false; }
    }

    private static async Task Drag(Window window,FrameworkElement surface,bool dark,Action check,bool playing=false)
    {
        nint hwnd=new WindowInteropHelper(window).Handle;
        var start=DesktopPlacement.Current(window);
        var screen=GetDC(0);
        if(screen==0)throw new Exception("Interactive Windows desktop required");
        int checkedCount=0, inconsistent=0;
        try
        {
            SendMessage(hwnd,0x231,0,0);
            for(int i=0;i<40;i++)
            {
                int delta= i<=20 ? i : 40-i;
                if(!SetWindowPos(hwnd,0,start.X,start.Y,start.Width+delta*4+16,start.Height+delta*2+10,0x0014))
                    throw new Exception("Test resize failed");
                await Task.Delay(i is 11 or 27 ? 185 : 18);
                window.UpdateLayout();
                check();
                var host=(HwndSource)PresentationSource.FromVisual(surface);
                // Sample only a known, opaque surface within the test window.
                var p=surface.PointToScreen(playing ? new(surface.ActualWidth * .5,surface.ActualHeight * .5) :
                    dark ? new(100,145) : new(20,330));
                if(WindowFromPoint(new((int)p.X,(int)p.Y))!=host.Handle) continue;
                var color=GetPixel(screen,(int)p.X,(int)p.Y);
                if(color==uint.MaxValue) continue;
                int green=(int)(color>>8)&255;
                if(playing ? green<24 : dark ? green>75 : green<180)inconsistent++;
                checkedCount++;
            }
        }
        finally
        {
            SendMessage(hwnd,0x232,0,0);
            ReleaseDC(0,screen);
        }
        Console.WriteLine($"{window.GetType().Name} 40 resizes, sampled {checkedCount}, unexpected background {inconsistent}.");
        if(checkedCount<28||inconsistent!=0)throw new Exception("Resize background sampling failed");
    }
    [StructLayout(LayoutKind.Sequential)] private struct XY(int x,int y){public int X=x,Y=y;}
    [DllImport("user32")] private static extern nint WindowFromPoint(XY p);
    [DllImport("user32")] private static extern nint GetDC(nint hwnd);
    [DllImport("user32")] private static extern int ReleaseDC(nint hwnd,nint dc);
    [DllImport("gdi32")] private static extern uint GetPixel(nint dc,int x,int y);
    [DllImport("user32",EntryPoint="SendMessageW")] private static extern nint SendMessage(nint hwnd,int msg,nint w,nint l);
    [DllImport("user32")] private static extern bool SetWindowPos(nint hwnd,nint after,int x,int y,int w,int h,uint flags);
}
