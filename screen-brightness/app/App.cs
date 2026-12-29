using System;
using System.Collections.Generic;
using System.Linq;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Markup;
using System.Windows.Media;
using System.Windows.Threading;

/// Runs all monitor traffic on one thread, because each command takes tens of milliseconds.
/// Only the newest value per screen is kept, so dragging never builds up a backlog.
class Worker
{
    readonly object gate = new object();
    readonly Dictionary<Screen, int> pending = new Dictionary<Screen, int>();
    List<Screen> screens = new List<Screen>();
    bool refresh = true, stop;
    public Action<List<Screen>> Found;
    public Action<Screen, bool> Written;

    Thread thread;

    public void Start() { thread = new Thread(Run) { Name = "DDC" }; thread.Start(); }
    public void Join() { thread.Join(); }
    public void Set(Screen s, int percent) { lock (gate) { pending[s] = percent; Monitor.Pulse(gate); } }
    public void Refresh() { lock (gate) { refresh = true; Monitor.Pulse(gate); } }
    public void Stop() { lock (gate) { stop = true; Monitor.Pulse(gate); } }

    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);

    void Run()
    {
        SetThreadDpiAwarenessContext(new IntPtr(-4)); // report true resolutions on scaled screens
        var unconfirmed = new Dictionary<Screen, int>();
        while (true)
        {
            KeyValuePair<Screen, int>[] writes;
            bool doRefresh;
            lock (gate)
            {
                while (pending.Count == 0 && unconfirmed.Count == 0 && !refresh && !stop) Monitor.Wait(gate);
                if (stop && pending.Count == 0 && unconfirmed.Count == 0) break; // finish the last change before exiting
                writes = pending.ToArray();
                pending.Clear();
                doRefresh = refresh && !stop;
                refresh = false;
            }
            foreach (var w in writes)
                if (!w.Key.Closed) { Monitors.Write(w.Key, w.Value); unconfirmed[w.Key] = w.Value; }
            // Confirm once the slider settles, so checking never slows down a drag.
            if (writes.Length == 0 || doRefresh)
            {
                foreach (var c in unconfirmed) Written(c.Key, Monitors.Confirm(c.Key, c.Value));
                unconfirmed.Clear();
            }
            if (doRefresh)
            {
                screens.ForEach(Monitors.Close);
                screens = Monitors.Open();
                Found(screens);
            }
        }
        screens.ForEach(Monitors.Close);
    }
}

class Row { public Screen Screen; public Slider Slider; public TextBlock Value; public double Base; }

public class Program
{
    const int WM_DISPLAYCHANGE = 0x7E;
    readonly Worker worker = new Worker();
    readonly List<Row> rows = new List<Row>();
    readonly Window window;
    readonly StackPanel panel;
    readonly CheckBox link;
    readonly TextBlock status;
    bool updating;

    public static void Start(string xamlPath)
    {
        var program = new Program(xamlPath);
        new Application().Run(program.window);
        program.worker.Join(); // PowerShell exits right after this, so let the last change reach the screens
    }

    T Get<T>(string name) { return (T)window.FindName(name); }

    Program(string xamlPath)
    {
        using (var xaml = File.OpenRead(xamlPath))
            window = (Window)XamlReader.Load(xaml);
        panel = Get<StackPanel>("Screens");
        link = Get<CheckBox>("Link");
        status = Get<TextBlock>("Status");
        link.Checked += delegate { RememberDifference(); };
        Get<Button>("Refresh").Click += delegate { Refresh(); };

        foreach (int percent in new[] { 0, 25, 50, 75, 100 })
        {
            int p = percent;
            var b = new Button { Content = p + "%", Margin = new Thickness(4, 0, 4, 0) };
            AutomationProperties.SetName(b, "Set all screens to " + p + "%");
            b.Click += delegate { foreach (var r in rows) Apply(r, p); RememberDifference(); };
            Get<Panel>("Presets").Children.Add(b);
        }

        // Screens need a moment after being plugged in or woken before they answer.
        var settle = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
        settle.Tick += delegate { settle.Stop(); Refresh(); };
        window.SourceInitialized += delegate
        {
            HwndSource.FromHwnd(new WindowInteropHelper(window).Handle).AddHook(
                delegate(IntPtr h, int msg, IntPtr w, IntPtr l, ref bool handled)
                {
                    if (msg == WM_DISPLAYCHANGE) { settle.Stop(); settle.Start(); }
                    return IntPtr.Zero;
                });
        };

        worker.Found = list => window.Dispatcher.BeginInvoke(new Action(() => Show(list)));
        worker.Written = (s, ok) => window.Dispatcher.BeginInvoke(new Action(() =>
            status.Text = ok ? "" : s.Name + " didn't respond. Check it's on, then choose Refresh."));
        window.Closed += delegate { worker.Stop(); };
        worker.Start();
    }

    void Refresh() { status.Text = "Looking for screens…"; worker.Refresh(); }

    void Show(List<Screen> screens)
    {
        rows.Clear();
        panel.Children.Clear();
        foreach (var s in screens)
        {
            var box = new StackPanel { Margin = new Thickness(0, 0, 0, 22) };
            var head = new DockPanel();
            var value = new TextBlock { FontSize = 26, FontWeight = FontWeights.SemiBold, VerticalAlignment = VerticalAlignment.Center };
            DockPanel.SetDock(value, Dock.Right);
            head.Children.Add(value);
            var names = new StackPanel();
            names.Children.Add(new TextBlock { Text = s.Name, FontSize = 16, FontWeight = FontWeights.SemiBold, TextTrimming = TextTrimming.CharacterEllipsis });
            names.Children.Add(new TextBlock { Text = s.Detail, Foreground = status.Foreground, FontSize = 12 });
            head.Children.Add(names);
            box.Children.Add(head);
            panel.Children.Add(box);

            if (!s.Supported)
            {
                box.Children.Add(new TextBlock
                {
                    Text = "This screen isn't accepting brightness commands. Turn on DDC/CI in its on-screen menu, then choose Refresh.",
                    TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 8, 0, 0)
                });
                continue;
            }
            var slider = new Slider
            {
                Minimum = 0, Maximum = 100, Value = s.Percent, SmallChange = 1, LargeChange = 10,
                IsSnapToTickEnabled = true, TickFrequency = 1, IsMoveToPointEnabled = true, Margin = new Thickness(0, 8, 0, 0)
            };
            AutomationProperties.SetName(slider, s.Name + " brightness");
            value.Text = s.Percent + "%";
            var row = new Row { Screen = s, Slider = slider, Value = value };
            slider.ValueChanged += delegate { OnSlide(row); };
            box.Children.Add(slider);
            rows.Add(row);
        }
        RememberDifference();
        status.Text = screens.Count == 0 ? "No screens found." : "";
    }

    void RememberDifference() { foreach (var r in rows) r.Base = r.Slider.Value; }

    void OnSlide(Row moved)
    {
        if (updating) return;
        Apply(moved, moved.Slider.Value);
        if (link.IsChecked != true) return;
        // Measured from the remembered levels, so hitting 0 or 100 doesn't lose the difference.
        double delta = moved.Slider.Value - moved.Base;
        foreach (var r in rows) if (r != moved) Apply(r, r.Base + delta);
    }

    void Apply(Row row, double percent)
    {
        int p = (int)Math.Round(Math.Max(0, Math.Min(100, percent)));
        updating = true;
        row.Slider.Value = p;
        updating = false;
        row.Value.Text = p + "%";
        worker.Set(row.Screen, p);
    }
}
