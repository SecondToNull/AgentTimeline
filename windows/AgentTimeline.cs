using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

internal sealed class TaskRecord
{
    public string id { get; set; }
    public string source { get; set; }
    public string title { get; set; }
    public string[] steps { get; set; }
    public int completed { get; set; }
    public string phase { get; set; }
    public string note { get; set; }
    public long created { get; set; }
    public long updated { get; set; }

    public bool Finished { get { return phase == "done" || phase == "stopped"; } }
    public bool Alert { get { return phase == "blocked" || phase == "waiting"; } }
    public string Status
    {
        get
        {
            switch (phase)
            {
                case "waiting": return "需要确认";
                case "blocked": return "遇到阻塞";
                case "stopped": return "已终止";
                case "done": return "已完成";
                default: return "进行中";
            }
        }
    }
    public Color Tint
    {
        get
        {
            if (phase == "waiting") return Color.DarkMagenta;
            if (phase == "blocked") return Color.DarkOrange;
            if (Finished) return Color.SeaGreen;
            return Color.FromArgb(89, 77, 220);
        }
    }
    public string Action
    {
        get
        {
            if (!String.IsNullOrEmpty(note)) return note;
            return !Finished && completed < steps.Length ? steps[completed] : Status;
        }
    }
    public string Progress
    {
        get
        {
            if (steps.Length > 0) return (100 * completed / steps.Length) + "%";
            long end = Finished ? updated : DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
            return Math.Max(0, (end - created) / 60000) + " 分钟";
        }
    }

    public static List<TaskRecord> Read(string folder)
    {
        var rows = new List<TaskRecord>();
        var serializer = new JavaScriptSerializer { MaxJsonLength = 65536 };
        foreach (var file in new DirectoryInfo(folder).EnumerateFiles("*.json"))
        {
            Guid key;
            if (!Guid.TryParseExact(Path.GetFileNameWithoutExtension(file.Name), "D", out key)) continue;
            try
            {
                if ((file.Attributes & FileAttributes.ReparsePoint) != 0 || file.Length >= 65536) continue;
                // Let the CLI atomically replace the snapshot while we read it.
                using (var stream = new FileStream(file.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                using (var reader = new StreamReader(stream, Encoding.UTF8))
                {
                    var row = serializer.Deserialize<TaskRecord>(reader.ReadToEnd());
                    if (row != null && row.id == key.ToString() && row.steps != null && row.steps.Length <= 64 &&
                        row.completed >= 0 && row.completed <= row.steps.Length && row.title != null && row.source != null)
                        rows.Add(row);
                }
            }
            catch (ArgumentException) { /* Ignore a malformed snapshot. */ }
            catch (InvalidOperationException) { /* Unsupported JSON shape. */ }
            catch (FileNotFoundException) { /* Replaced during enumeration. */ }
        }
        return rows.OrderByDescending(r => r.Alert).ThenByDescending(r => r.updated).ToList();
    }
}

internal sealed class Card : Control
{
    readonly TaskRecord task;
    readonly bool detail;
    readonly Action click, hide;
    readonly int unit;
    Point? origin;
    int slide;
    public Card(TaskRecord row, int width, bool expanded, int scale, Action toggle, Action dismiss)
    {
        task = row;
        detail = expanded;
        click = toggle;
        hide = dismiss;
        unit = scale;
        DoubleBuffered = true;
        Width = width;
        Height = Px(112 + (detail ? 24 * row.steps.Length : 0));
        BackColor = Color.FromArgb(235, 235, 239);
        Margin = new Padding(0, 0, 0, Px(8));
        AccessibleName = row.source + " " + row.title + " " + row.Status + " " + row.Progress + " " + row.Action;
        Cursor = Cursors.Hand;
    }

    int Px(int n) { return n * unit / 96; }

    void Line(Graphics g, string text, Font font, Color color, int left, int y, int width, bool right)
    {
        var flags = TextFormatFlags.EndEllipsis | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix;
        TextRenderer.DrawText(g, text, font, new Rectangle(left, Px(y), width, Px(22)), color,
            flags | (right ? TextFormatFlags.Right : TextFormatFlags.Left));
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        int pad = Px(12), radius = Px(22);
        using (var titleFont = new Font(Font.FontFamily, Font.Size + 1, FontStyle.Bold))
        using (var tint = new SolidBrush(task.Tint))
        using (var clip = new GraphicsPath())
        {
            if (slide > 0)
            {
                g.FillRectangle(tint, 0, 0, Width, Height);
                Line(g, task.Finished ? "归档" : "隐藏", titleFont, Color.White, pad, 41, slide, false);
            }
            clip.AddArc(slide, 0, radius, radius, 180, 90);
            clip.AddArc(slide + Width - radius, 0, radius, radius, 270, 90);
            clip.AddArc(slide + Width - radius, Height - radius, radius, radius, 0, 90);
            clip.AddArc(slide, Height - radius, radius, radius, 90, 90);
            clip.CloseFigure();
            g.SetClip(clip);
            g.FillPath(Brushes.White, clip);
            int x = pad + slide, w = Width - 2 * pad;
            Line(g, task.title, titleFont, Color.FromArgb(38, 38, 46), x, 9, w - Px(85), false);
            Line(g, task.Progress, titleFont, task.Tint, x + w - Px(84), 9, Px(84), true);
            string ratio = "";
            if (task.steps.Length > 0)
            {
                g.FillRectangle(Brushes.WhiteSmoke, x, Px(41), w, Px(5));
                g.FillRectangle(tint, x, Px(41), w * task.completed / task.steps.Length, Px(5));
                ratio = " · " + task.completed + "/" + task.steps.Length;
            }
            Line(g, task.Status + " · " + task.source + ratio, Font, task.Tint, x, 54, w - Px(63), false);
            Line(g, "→ 右滑", Font, Color.DimGray, x + w - Px(62), 54, Px(62), true);
            Line(g, task.Action, Font, Color.FromArgb(60, 60, 68), x, 80, w, false);
            if (detail)
            {
                for (int i = 0; i < task.steps.Length; ++i)
                {
                    bool active = !task.Finished && i == task.completed;
                    string prefix = i < task.completed ? "✓  " : active ? "●  " : "○  ";
                    Line(g, prefix + task.steps[i], Font, active ? task.Tint : Color.DimGray, x, 108 + 24 * i, w, false);
                }
            }
        }
    }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (e.Button == MouseButtons.Left) { origin = e.Location; Capture = true; }
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (!origin.HasValue) return;
        int dx = e.X - origin.Value.X;
        slide = dx > Math.Abs(e.Y - origin.Value.Y) ? Math.Min(dx, Width) : 0;
        Invalidate();
    }

    protected override void OnMouseUp(MouseEventArgs e)
    {
        if (!origin.HasValue) return;
        bool remove = slide > Width / 3;
        bool tap = Math.Abs(e.X - origin.Value.X) < Px(6) && Math.Abs(e.Y - origin.Value.Y) < Px(6);
        origin = null;
        Capture = false;
        slide = 0;
        Invalidate();
        if (remove) hide();
        else if (tap) click();
    }
}

internal sealed class Board : Form
{
    static readonly string Root = AppDomain.CurrentDomain.BaseDirectory;
    readonly string folder = Path.Combine(Root, "tasks");
    readonly string hiddenPath = Path.Combine(Root, "hidden.txt");
    readonly string positionPath = Path.Combine(Root, "position.txt");
    readonly NotifyIcon tray = new NotifyIcon();
    readonly ContextMenuStrip menu = new ContextMenuStrip();
    readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
    readonly FlowLayoutPanel list = new FlowLayoutPanel();
    readonly HashSet<string> hidden = new HashSet<string>();
    readonly List<TaskRecord> notices = new List<TaskRecord>();
    readonly List<string> undo = new List<string>();
    readonly EventWaitHandle quit;
    readonly int dpi;
    List<TaskRecord> rows = new List<TaskRecord>();
    List<TaskRecord> active = new List<TaskRecord>();
    string detail;
    bool expanded, history, initialized;
    DateTime stamp, undoUntil, noticeUntil;
    int minute = -1;
    Point? dragging;
    Point? anchor;

    public Board(EventWaitHandle close)
    {
        quit = close;
        using (var g = CreateGraphics()) dpi = (int)g.DpiX;
        Font = new Font("Microsoft YaHei UI", 9);
        Text = "AgentTimeline";
        ShowInTaskbar = false;
        TopMost = true;
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        BackColor = Color.FromArgb(235, 235, 239);
        Width = Px(354);
        list.Dock = DockStyle.Fill;
        list.AutoScroll = true;
        list.FlowDirection = FlowDirection.TopDown;
        list.WrapContents = false;
        list.Padding = new Padding(Px(10));
        Controls.Add(list);
        if (File.Exists(hiddenPath)) hidden.UnionWith(File.ReadAllLines(hiddenPath));
        if (File.Exists(positionPath))
        {
            int x, y;
            var saved = File.ReadAllLines(positionPath);
            if (saved.Length == 2 && Int32.TryParse(saved[0], out x) && Int32.TryParse(saved[1], out y))
                anchor = new Point(x, y);
        }
        tray.Icon = SystemIcons.Application;
        tray.ContextMenuStrip = menu;
        tray.MouseClick += delegate(object sender, MouseEventArgs e) {
            if (e.Button == MouseButtons.Left) Toggle();
        };
        menu.Opening += delegate {
            while (menu.Items.Count > 0) menu.Items[0].Dispose();
            menu.Items.Add("展开或收起", null, (s, e) => Toggle());
            menu.Items.Add("隐藏与归档", null, (s, e) => { history = true; expanded = true; Render(); });
            foreach (var monitor in Screen.AllScreens)
            {
                var area = monitor.WorkingArea;
                menu.Items.Add("移动到 " + monitor.DeviceName, null, (s, e) => {
                    SaveLocation(new Point(area.Right - Width - Px(14), area.Top + Px(12)));
                    expanded = true;
                    Render();
                });
            }
            menu.Items.Add("退出", null, (s, e) => Application.ExitThread());
        };
        menu.Items.Add("AgentTimeline");
        tray.Visible = true;
        timer.Interval = 2000;
        timer.Tick += delegate { Tick(); };
        timer.Start();
        Tick();
    }

    protected override bool ShowWithoutActivation { get { return true; } }
    int Px(int n) { return n * dpi / 96; }

    void Toggle()
    {
        history = false;
        expanded = !expanded;
        detail = null;
        Render();
    }

    void SaveLocation(Point point)
    {
        anchor = point;
        File.WriteAllLines(positionPath, new[] { point.X.ToString(), point.Y.ToString() });
    }

    void Tick()
    {
        if (quit.WaitOne(0)) { Application.ExitThread(); return; }
        if (dragging.HasValue || MouseButtons != MouseButtons.None) return;
        try
        {
            var now = DateTime.UtcNow;
            var updated = Directory.GetLastWriteTimeUtc(folder);
            bool redraw = false;
            if (!initialized || stamp != updated)
            {
                rows = TaskRecord.Read(folder);
                stamp = updated;
                RefreshRows(true);
                initialized = true;
                redraw = true;
            }
            if (notices.Count > 0 && now >= noticeUntil) { NextNotice(); return; }
            if (undo.Count > 0 && now >= undoUntil)
            {
                undo.Clear();
                if (active.Count == 0 && !history) expanded = false;
                redraw = true;
            }
            if (minute != now.Minute && active.Any(r => r.steps.Length == 0)) redraw = true;
            minute = now.Minute;
            if (redraw) Render();
        }
        catch (IOException) { tray.Text = "AgentTimeline · 重连中"; initialized = false; }
        catch (UnauthorizedAccessException) { tray.Text = "AgentTimeline · 无法读取任务"; initialized = false; }
    }

    Dictionary<string, string> previous = new Dictionary<string, string>();
    void RefreshRows(bool announce)
    {
        var visible = rows.Where(r => !hidden.Contains(r.id)).ToList();
        var next = visible.Where(r => !r.Finished).ToList();
        if (next.Any(r => !previous.ContainsKey(r.id))) expanded = true;
        if (active.Count > 0 && next.Count == 0 && !history && undo.Count == 0) expanded = false;
        active = next;
        var first = notices.FirstOrDefault();
        notices.RemoveAll(n => !visible.Any(r => r.id == n.id && r.phase == n.phase));
        if (initialized && announce)
            notices.AddRange(visible.Where(r => (r.Alert || r.Finished) &&
                (!previous.ContainsKey(r.id) || previous[r.id] != r.phase)));
        previous = visible.ToDictionary(r => r.id, r => r.phase);
        if (first != notices.FirstOrDefault()) StartNotice();
        string status = active.Count + " 项";
        if (active.Count > 0 && active.All(r => r.steps.Length > 0))
            status += " " + (100 * active.Sum(r => r.completed) / active.Sum(r => r.steps.Length)) + "%";
        tray.Text = "AgentTimeline · " + status;
        tray.Icon = active.Any(r => r.Alert) ? SystemIcons.Exclamation : SystemIcons.Application;
    }

    void StartNotice()
    {
        if (notices.Count > 0) noticeUntil = DateTime.UtcNow.AddSeconds(notices[0].Alert ? 10 : 6);
    }

    void NextNotice()
    {
        notices.RemoveAt(0);
        StartNotice();
        Render();
    }

    void SaveHidden()
    {
        File.WriteAllLines(hiddenPath, hidden);
        RefreshRows(false);
        Render();
    }

    void Dismiss(TaskRecord row)
    {
        if (history)
        {
            hidden.Remove(row.id);
            undo.Remove(row.id);
        }
        else
        {
            hidden.Add(row.id);
            undo.Add(row.id);
            undoUntil = DateTime.UtcNow.AddSeconds(5);
        }
        SaveHidden();
    }

    Label LabelRow(string text, int height, int width, Action action)
    {
        var label = new Label { Text = text, AutoSize = false, UseMnemonic = false, AutoEllipsis = true,
            Width = width, Height = Px(height), Margin = new Padding(0, 0, 0, Px(7)),
            TextAlign = ContentAlignment.MiddleLeft, Cursor = Cursors.Hand };
        label.Click += delegate { action(); };
        list.Controls.Add(label);
        return label;
    }

    void Render()
    {
        if (!expanded && notices.Count == 0) { Hide(); return; }
        list.SuspendLayout();
        while (list.Controls.Count > 0) list.Controls[0].Dispose();
        int w = Width - Px(20) - SystemInformation.VerticalScrollBarWidth;
        if (notices.Count > 0)
        {
            var alert = notices[0];
            var banner = LabelRow(alert.Status + " · " + alert.title + "\n" + alert.Action, 62, w,
                () => { expanded = true; detail = alert.id; history = false; NextNotice(); });
            banner.BackColor = Color.White;
            banner.ForeColor = alert.Tint;
        }
        if (expanded)
        {
            var header = LabelRow(history ? "隐藏与归档 · 点击卡片恢复" :
                active.Count > 0 ? "任务时间线 · " + active.Count + " 项" : "最近完成", 28, w, () => {});
            header.Cursor = Cursors.SizeAll;
            var close = new Button { Text = "×", Dock = DockStyle.Right, Width = Px(32), FlatStyle = FlatStyle.Flat };
            close.FlatAppearance.BorderSize = 0;
            close.Click += delegate { Toggle(); };
            header.Controls.Add(close);
            header.MouseDown += (s, e) => { if (e.Button == MouseButtons.Left) dragging = e.Location; };
            header.MouseMove += (s, e) => {
                if (dragging.HasValue) Location = new Point(Left + e.X - dragging.Value.X, Top + e.Y - dragging.Value.Y);
            };
            header.MouseUp += delegate { dragging = null; SaveLocation(Location); };
            if (undo.Count > 0) LabelRow("已收起 " + undo.Count + " 项      撤销", 28, w, () => {
                hidden.ExceptWith(undo);
                undo.Clear();
                SaveHidden();
            });
            var shown = history ? rows.Where(r => hidden.Contains(r.id)).ToList() : active.Count > 0 ? active :
                rows.Where(r => r.Finished && !hidden.Contains(r.id)).Take(4).ToList();
            if (!history && detail != null && !shown.Any(r => r.id == detail))
            {
                var selected = rows.FirstOrDefault(r => r.id == detail && !hidden.Contains(r.id));
                if (selected != null) shown = new[] { selected }.Concat(shown).ToList();
            }
            if (shown.Count == 0) LabelRow("暂无任务", 32, w, () => {});
            foreach (var row in shown)
            {
                list.Controls.Add(new Card(row, w, detail == row.id, dpi, () => {
                    if (history) { Dismiss(row); return; }
                    detail = detail == row.id ? null : row.id;
                    Render();
                }, () => Dismiss(row)));
            }
        }
        var screen = anchor.HasValue ? Screen.FromPoint(anchor.Value) : Screen.PrimaryScreen;
        var area = screen.WorkingArea;
        Height = Math.Min(area.Height - 20, Px(16) + list.Controls.Cast<Control>().Sum(c => c.Height + c.Margin.Vertical));
        var point = anchor ?? new Point(area.Right - Width - Px(14), area.Top + Px(12));
        Location = new Point(Math.Max(area.Left, Math.Min(point.X, area.Right - Width)),
                             Math.Max(area.Top, Math.Min(point.Y, area.Bottom - Height)));
        list.ResumeLayout(true);
        if (!Visible) Show();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) { timer.Dispose(); tray.Visible = false; tray.Dispose(); menu.Dispose(); }
        base.Dispose(disposing);
    }
}

// Use the Unicode Shell interface so user profile paths work across system locales.
[ComImport, Guid("000214F9-0000-0000-C000-000000000046")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
internal interface IShellLinkW
{
    void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder name, int length, IntPtr find, uint flags);
    void GetIDList(out IntPtr list);
    void SetIDList(IntPtr list);
    void GetDescription(IntPtr text, int length);
    void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string text);
    void GetWorkingDirectory(IntPtr path, int length);
    void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string path);
    void GetArguments(IntPtr args, int length);
    void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string args);
    void GetHotkey(out short hotkey);
    void SetHotkey(short hotkey);
    void GetShowCmd(out int command);
    void SetShowCmd(int command);
    void GetIconLocation(IntPtr path, int length, out int index);
    void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string path, int index);
    void SetRelativePath([MarshalAs(UnmanagedType.LPWStr)] string path, uint reserved);
    void Resolve(IntPtr parent, uint flags);
    void SetPath([MarshalAs(UnmanagedType.LPWStr)] string target);
}

[ComImport, Guid("00021401-0000-0000-C000-000000000046")]
internal class ShellLink { }

internal static class Program
{
    [DllImport("user32.dll")]
    static extern bool SetProcessDPIAware();

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length == 3 && args[0] == "--shortcut")
        {
            var link = (IShellLinkW)new ShellLink();
            link.SetPath(args[1]);
            ((System.Runtime.InteropServices.ComTypes.IPersistFile)link).Save(args[2], true);
            return 0;
        }
        string root = AppDomain.CurrentDomain.BaseDirectory;
        string name = @"Local\AgentTimeline." + root.ToUpperInvariant().Replace('\\', '_');
        bool created;
        using (var quit = new EventWaitHandle(false, EventResetMode.ManualReset, name, out created))
        {
            if (args.Contains("--quit")) { quit.Set(); return 0; }
            if (!created) return 0;
            SetProcessDPIAware();
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            using (var board = new Board(quit))
            {
                if (args.Contains("--check"))
                {
                    Application.DoEvents();
                    return TaskRecord.Read(Path.Combine(root, "tasks")).Count > 0 ? 0 : 1;
                }
                Application.Run();
            }
        }
        return 0;
    }
}
