using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.Documents;
using Avalonia.Controls.Primitives;
using Avalonia.Input;
using Avalonia.Input.Platform;
using Avalonia.Interactivity;
using Avalonia.Layout;
using Avalonia.Media;
using Avalonia.Media.Imaging;
using Avalonia.Platform.Storage;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;
using Piece = Avalonia.Controls.Documents.Run;

namespace SkillShell;

/// 画面。Mac版と同じ並びと言葉にする。
public sealed partial class MainWindow : Window
{
    readonly AppModel model;
    RunModel Run => model.Run;
    readonly ContentControl page = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
    readonly DispatcherTimer clock = new() { Interval = TimeSpan.FromSeconds(1) };
    /// 今出している画面。同じ画面のあいだは、変わる所だけを直す（入力中の文字が消えないように）。
    object? shown;
    Action? refresh;
    bool closing;

    public MainWindow(string problem)
    {
        model = null!;
        Dress("");
        Content = new TextBlock { Text = problem, Margin = new Thickness(32), VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
    }

    public MainWindow(AppModel model)
    {
        this.model = model;
        Dress(Run.Skill.Title);
        Accent();
        Content = page;
        model.Changed += Redraw;
        model.OnMoved = Close;
        model.OnPrepared = () => { Activate(); Flash(); };
        Run.OnAttention = Flash;
        Run.Changed += Redraw;
        clock.Tick += (_, _) => refresh?.Invoke();
        clock.Start();
        Closing += Ask;
        Closed += (_, _) => { clock.Stop(); model.End(); };
        Redraw();
    }

    void Dress(string title)
    {
        (Title, Width, Height, MinWidth, MinHeight) = (title, 780, 720, 560, 520);
        FontFamily = new FontFamily(OperatingSystem.IsWindows() ? "Yu Gothic UI, Meiryo UI, Segoe UI" : "Hiragino Sans");
        FontSize = OperatingSystem.IsWindows() ? 15 : 14; // Windowsの日本語の文字は、同じ大きさでも細く小さく見える。
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        // 画面の小さいPCで、上や下がはみ出さないようにする。
        if ((Screens.ScreenFromWindow(this) ?? Screens.Primary) is { } screen)
        {
            (Width, Height) = (Math.Min(Width, screen.WorkingArea.Width / screen.Scaling - 20), Math.Min(Height, screen.WorkingArea.Height / screen.Scaling - 50));
            (MinWidth, MinHeight) = (Math.Min(MinWidth, Width), Math.Min(MinHeight, Height));
        }
        if (Picture is { } picture) Icon = new WindowIcon(picture);
    }

    static readonly Bitmap? Picture = typeof(MainWindow).Assembly.GetManifestResourceStream("icon.png") is { } stream ? new Bitmap(stream) : null;

    void Accent()
    {
        var color = Color.Parse(Run.Skill.Color switch
        {
            "red" => "#D93A30", "orange" => "#C75B00", "yellow" => "#946200", "green" => "#1E8540", "mint" => "#0B7F78", "teal" => "#1B7A94",
            "blue" => "#1769E0", "purple" => "#8E44B8", "pink" => "#D02C5B", "brown" => "#8A6A43", "gray" => "#6B6B70", _ => "#4F4DC8",
        });
        if (Application.Current?.Styles.OfType<FluentTheme>().FirstOrDefault() is { } theme)
            foreach (var variant in new[] { ThemeVariant.Light, ThemeVariant.Dark }) theme.Palettes[variant] = new ColorPaletteResources { Accent = color, RegionColor = Color.Parse(variant == ThemeVariant.Light ? "#FFFFFF" : "#202123") };
        foreach (var (name, strength) in new[] { ("", 0.14), ("PointerOver", 0.24), ("Pressed", 0.34), ("Disabled", 0.08) })
            Resources["ButtonBackground" + name] = new SolidColorBrush(Colors.Gray, strength);
        Resources["ControlCornerRadius"] = new CornerRadius(7);
        Resources["Accent"] = new SolidColorBrush(color);
    }

    /// 実行中なら、やめてよいかを聞く。
    async void Ask(object? sender, WindowClosingEventArgs e)
    {
        if (closing || !Run.IsWorking) return;
        e.Cancel = true;
        var dialog = new Window
        {
            Title = Title, SizeToContent = SizeToContent.WidthAndHeight, CanResize = false, ShowInTaskbar = false, FontFamily = FontFamily, FontSize = FontSize,
            WindowStartupLocation = WindowStartupLocation.CenterOwner,
        };
        dialog.Content = new StackPanel
        {
            Margin = new Thickness(28), Spacing = 14,
            Children =
            {
                Bold("まだ途中です。やめますか？", 17), Faint("やめると、ここまでの作業は残りません。"),
                Row(10, Primary("続ける", () => dialog.Close(false)), Plain("やめる", () => dialog.Close(true))),
            },
        };
        if (!await dialog.ShowDialog<bool>(this)) return;
        closing = true;
        Close();
    }

    /// ほかの画面を見ている人に、タスクバーを光らせて知らせる。開くまで続く。
    void Flash()
    {
        if (!OperatingSystem.IsWindows() || IsActive || TryGetPlatformHandle() is not { } handle) return;
        FlashWindowEx(new FlashInfo((uint)Marshal.SizeOf<FlashInfo>(), handle.Handle, 14, uint.MaxValue, 0));
    }

    readonly record struct FlashInfo(uint Size, nint Window, uint Flags, uint Count, uint Timeout);
    [DllImport("user32")] static extern int FlashWindowEx(in FlashInfo info);

    void Redraw()
    {
        object key = model.Gate is Gate.Ready ? Run.Phase is Phase.Running ? "running" : Run.Phase is Phase.Done ? (Run.CanFollowUp, Run.Notice) : Run.Phase : model.Gate is Gate.Preparing preparing ? preparing.Need : model.Gate;
        if (!key.Equals(shown))
        {
            shown = key;
            refresh = null;
            page.Content = model.Gate is not Gate.Ready ? SetupPage() : Framed(Run.Phase switch
            {
                Phase.Form => FormPage(),
                Phase.Running => WorkingPage(),
                Phase.Asking asking => QuestionPage(asking),
                Phase.Permitting asking => PermissionPage(asking),
                Phase.Failed failed => FailedPage(failed.Reason),
                _ => ResultPage(),
            });
        }
        refresh?.Invoke();
    }

    // MARK: 部品

    static TextBlock Words(string text) => new() { Text = text, TextWrapping = TextWrapping.Wrap };
    static TextBlock Bold(string text, double size = 14) => new() { Text = text, FontSize = size, FontWeight = FontWeight.Bold, TextWrapping = TextWrapping.Wrap };
    static TextBlock Faint(string text) => new() { Text = text, Opacity = 0.65, TextWrapping = TextWrapping.Wrap };
    static TextBlock Centered(TextBlock block) { (block.TextAlignment, block.HorizontalAlignment) = (TextAlignment.Center, HorizontalAlignment.Center); return block; }

    static Button Plain(string text, Action act)
    {
        var button = new Button { Content = text, Padding = new Thickness(14, 7) };
        button.Click += (_, _) => act();
        return button;
    }

    static Button Primary(string text, Action act)
    {
        var button = Plain(text, act);
        (button.FontWeight, button.Padding) = (FontWeight.Bold, new Thickness(24, 9));
        button.Classes.Add("accent");
        return button;
    }

    static StackPanel Row(double spacing, params Control[] children)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = spacing };
        row.Children.AddRange(children);
        return row;
    }

    static IBrush Line => new SolidColorBrush(Colors.Gray, 0.3);

    static Border Card(Control child, double padding = 12) => new()
    {
        Child = child, Padding = new Thickness(padding), CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), BorderBrush = Line,
        Background = new SolidColorBrush(Colors.Gray, 0.06),
    };

    static Control Badge(double size) => Picture == null ? new Panel() : new Image { Source = Picture, Width = size, Height = size };

    /// 上に中身、下に決まった操作を並べる。
    static DockPanel Split(Control body, Control bottom)
    {
        var bar = new Border { Child = bottom, Padding = new Thickness(24, 14), BorderBrush = Line, BorderThickness = new Thickness(0, 1, 0, 0) };
        DockPanel.SetDock(bar, Dock.Bottom);
        body.Margin = new Thickness(24);
        return new DockPanel { Children = { bar, new ScrollViewer { Content = body, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled } } };
    }

    static DockPanel Ends(Control? left, Control right)
    {
        DockPanel.SetDock(right, Dock.Right);
        var row = new DockPanel { Children = { right } };
        if (left != null) { left.VerticalAlignment = VerticalAlignment.Center; row.Children.Add(left); }
        return row;
    }

    static StackPanel Middle(params Control[] children)
    {
        var column = new StackPanel { Spacing = 18, MaxWidth = 540, Margin = new Thickness(24), VerticalAlignment = VerticalAlignment.Center };
        foreach (var child in children) { child.HorizontalAlignment = HorizontalAlignment.Center; column.Children.Add(child); }
        return column;
    }

    static ProgressBar Busy() => new() { IsIndeterminate = true, Width = 220 };

    Control Framed(Control body)
    {
        var words = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center, Children = { Bold(Run.Skill.Title, 18), Faint(Run.Skill.Summary) } };
        var icon = Badge(40);
        DockPanel.SetDock(icon, Dock.Left);
        words.Margin = new Thickness(Picture == null ? 0 : 12, 0, 0, 0);
        var head = new Border
        {
            Child = new DockPanel { Children = { icon, words } }, Padding = new Thickness(24, 16), BorderBrush = Line, BorderThickness = new Thickness(0, 0, 0, 1),
        };
        DockPanel.SetDock(head, Dock.Top);
        return new DockPanel { Children = { head, body } };
    }

    // MARK: 準備

    Control SetupPage()
    {
        switch (model.Gate)
        {
            case Gate.Needed(var needs):
                var first = !needs.SequenceEqual([Need.Login]);
                var words = new StackPanel { Spacing = 8 };
                if (first) words.Children.Add(Centered(Faint("このアプリは、AIの「Claude」で動きます。必要なものは、自動で入ります。")));
                if (first && needs.Contains(Need.Tools) && Run.Skill.Setup is { } note) words.Children.Add(Centered(Faint(note)));
                if (needs.Contains(Need.Login))
                    words.Children.Add(Centered(Faint((first ? "途中で" : "") + "ブラウザが開いたら、ご自分のClaudeでログインして「承認」を押してください。")));
                return Middle(Badge(80), Bold(first ? "はじめに、1回だけ準備をします" : "Claudeへのログインが必要です", 24), words,
                    Primary(first ? "準備をはじめる" : "ログインする", () => _ = model.Prepare()));
            case Gate.Preparing(var need, _):
                var login = need == Need.Login;
                var detail = Centered(Faint(""));
                refresh = () => detail.Text = login ? "承認すると、自動で次に進みます。"
                    : model.Gate is Gate.Preparing { Detail: not "" } now ? now.Detail : "そのままお待ちください。";
                var buttons = Row(10, Plain("やめる", model.StopPreparing));
                if (login) buttons.Children.Insert(0, Plain("ブラウザをもう一度開く", () => _ = model.Prepare()));
                return Middle(Badge(80), Bold(login ? "ブラウザで「承認」を押してください" : "準備しています", 24), Busy(), detail, buttons);
            case Gate.Failed(var reason):
                return Middle(Badge(80), Bold("準備が終わりませんでした", 24), Centered(Faint(reason)), Primary("もう一度試す", () => _ = model.Prepare()));
            default:
                return Middle(Busy(), Faint("確かめています"));
        }
    }

    // MARK: 入力

    Control FormPage()
    {
        var column = new StackPanel { Spacing = 22 };
        Action? update = null;
        foreach (var field in Run.Skill.Fields)
        {
            var item = new StackPanel { Spacing = 7 };
            if (field.Type != FieldKind.Toggle)
            {
                var label = Row(6, Bold(field.Label, 15));
                if (field.Required) label.Children.Add(new TextBlock { Text = "必須", FontSize = 12, Opacity = 0.65, VerticalAlignment = VerticalAlignment.Center });
                item.Children.Add(label);
            }
            item.Children.Add(Input(field, ref update));
            if (field.Help != null) item.Children.Add(Faint(field.Help));
            column.Children.Add(item);
        }
        var note = Words("");
        var start = Primary(Run.Skill.Button, Run.Start);
        start.HotKey = new KeyGesture(Key.Enter, KeyModifiers.Control);
        update += () =>
        {
            note.Text = Run.Warning ?? Run.Missing ?? "";
            note.Opacity = Run.Warning != null ? 1 : 0.65;
            if (Run.Warning != null) note.Foreground = Brushes.DarkOrange; else note.ClearValue(TextBlock.ForegroundProperty);
            start.IsEnabled = Run.Missing == null;
        };
        refresh = update;
        return Split(column, Ends(note, start));
    }

    Control Input(Field field, ref Action? update)
    {
        switch (field.Type)
        {
            case FieldKind.Text or FieldKind.Line:
                var many = field.Type == FieldKind.Text;
                var box = new TextBox
                {
                    Text = (string)Run.Values[field.Id], PlaceholderText = field.Placeholder, AcceptsReturn = many, Padding = new Thickness(10, 8),
                    TextWrapping = many ? TextWrapping.Wrap : TextWrapping.NoWrap,
                };
                if (many) (box.MinHeight, box.MaxHeight) = (140, 260);
                box.TextChanged += (_, _) => Run.Set(field.Id, box.Text ?? "");
                return box;
            case FieldKind.Choice when field.Options.Length <= 4:
                var row = new WrapPanel();
                foreach (var option in field.Options)
                {
                    var radio = new RadioButton { Content = option, GroupName = field.Id, IsChecked = option.Equals(Run.Values[field.Id]), Margin = new Thickness(0, 0, 18, 0) };
                    radio.IsCheckedChanged += (_, _) => { if (radio.IsChecked == true) Run.Set(field.Id, option); };
                    row.Children.Add(radio);
                }
                return row;
            case FieldKind.Choice:
                var list = new ComboBox { ItemsSource = field.Options, SelectedItem = Run.Values[field.Id], MinWidth = 220 };
                list.SelectionChanged += (_, _) => Run.Set(field.Id, list.SelectedItem as string ?? "");
                return list;
            case FieldKind.Toggle:
                var check = new CheckBox { Content = field.Label, IsChecked = (bool)Run.Values[field.Id] };
                check.IsCheckedChanged += (_, _) => Run.Set(field.Id, check.IsChecked == true);
                return check;
            default:
                return FilesInput(field, ref update);
        }
    }

    Control FilesInput(Field field, ref Action? update)
    {
        var words = new StackPanel
        {
            Spacing = 6, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center,
            Children = { Centered(Bold("ここにファイルを入れる", 15)), Centered(Faint("ドラッグするか、クリックして選びます")) },
        };
        var place = new Button
        {
            Content = words, MinHeight = 104, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center, CornerRadius = new CornerRadius(12), BorderThickness = new Thickness(1.5), BorderBrush = Line,
        };
        place.Click += async (_, _) =>
        {
            var usable = field.Extensions?.Except(WordText.Old).Select(name => "*." + name).ToList();
            var picked = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
            {
                AllowMultiple = field.Multiple, FileTypeFilter = usable == null ? null : [new FilePickerFileType("使えるファイル") { Patterns = usable }],
            });
            if (picked.Count > 0) Run.AddFiles(picked.Select(file => file.TryGetLocalPath()).OfType<string>(), field);
        };
        DragDrop.SetAllowDrop(place, true);
        place.AddHandler(DragDrop.DragOverEvent, (_, e) => { place.BorderBrush = (IBrush?)Resources["Accent"]; e.DragEffects = DragDropEffects.Copy; });
        place.AddHandler(DragDrop.DragLeaveEvent, (_, _) => place.BorderBrush = Line);
        place.AddHandler(DragDrop.DropEvent, (_, e) =>
        {
            place.BorderBrush = Line;
            Run.AddFiles((e.DataTransfer.TryGetFiles() ?? []).Select(file => file.TryGetLocalPath()).OfType<string>(), field);
        });
        var rows = new StackPanel { Spacing = 6 };
        List<string>? listed = null;
        update += () =>
        {
            var files = (List<string>)Run.Values[field.Id];
            if (ReferenceEquals(files, listed)) return;
            listed = files;
            rows.Children.Clear();
            foreach (var file in files)
                rows.Children.Add(Ends(Words(Path.GetFileName(file)), Plain("外す", () => Run.Set(field.Id, files.Where(other => other != file).ToList()))));
        };
        return new StackPanel { Spacing = 8, Children = { place, rows, Faint("元のファイルは変わりません。") } };
    }

    // MARK: 実行中

    Control WorkingPage()
    {
        var activity = Centered(Bold("", 18));
        var time = Centered(Faint(" "));
        var draft = Faint("");
        (draft.MaxLines, draft.TextTrimming) = (6, TextTrimming.CharacterEllipsis);
        refresh = () =>
        {
            activity.Text = Run.Activity;
            var seconds = (int)(DateTime.Now - Run.StartedAt).TotalSeconds;
            time.Text = seconds < 10 ? " " : seconds < 60 ? $"{seconds}秒たちました" : $"{seconds / 60}分{seconds % 60}秒たちました";
            draft.Text = Run.Draft.Length > 400 ? Run.Draft[^400..] : Run.Draft;
        };
        var stop = Plain("中止", Run.Cancel);
        stop.HotKey = new KeyGesture(Key.Escape);
        return Middle(Busy(), activity, time, draft, stop);
    }

    Control QuestionPage(Phase.Asking asking)
    {
        var column = new StackPanel { Spacing = 26 };
        var answers = new List<Func<string>>();
        var go = Primary("これで続ける", () => Run.Answer(asking.Id, asking.Questions.Select((question, index) => (question.Text, Answer: answers[index]()))
            .DistinctBy(pair => pair.Text).ToDictionary(pair => pair.Text, pair => pair.Answer)));
        void Update() => go.IsEnabled = answers.All(answer => answer() != "");
        foreach (var question in asking.Questions)
        {
            var item = new StackPanel { Spacing = 10, Children = { Bold(question.Text, 18) } };
            if (question.MultiSelect) item.Children.Add(Faint("いくつでも選べます"));
            var buttons = new List<ToggleButton>();
            var other = new TextBox { PlaceholderText = "ほかの答えを書く", Padding = new Thickness(10, 8) };
            foreach (var option in question.Options)
            {
                var words = new StackPanel { Spacing = 2, Children = { Bold(option.Label) } };
                if (option.Description != "") words.Children.Add(Faint(option.Description));
                ToggleButton button = question.MultiSelect ? new CheckBox { Content = words } : new RadioButton { Content = words, GroupName = question.Text };
                (button.Tag, button.HorizontalAlignment) = (option.Label, HorizontalAlignment.Stretch);
                button.IsCheckedChanged += (_, _) => { if (button.IsChecked == true && !question.MultiSelect) other.Text = ""; Update(); };
                buttons.Add(button);
                item.Children.Add(Card(button, 10));
            }
            other.TextChanged += (_, _) =>
            {
                if (!question.MultiSelect && !string.IsNullOrEmpty(other.Text)) foreach (var button in buttons) button.IsChecked = false;
                Update();
            };
            item.Children.Add(other);
            answers.Add(() => string.Join(", ", buttons.Where(button => button.IsChecked == true).Select(button => (string)button.Tag!)
                .Append(other.Text?.Trim() ?? "").Where(text => text != "")));
            column.Children.Add(item);
        }
        Update();
        var stop = Plain("中止", Run.Cancel);
        stop.HorizontalAlignment = HorizontalAlignment.Left;
        return Split(column, Ends(stop, go));
    }

    Control PermissionPage(Phase.Permitting asking) => Middle(
        Centered(Bold(asking.Title, 22)),
        Card(new ScrollViewer { MaxHeight = 180, Content = new SelectableTextBlock { Text = asking.Detail, TextWrapping = TextWrapping.Wrap } }),
        Faint("よくわからないときは「許可しない」を選んでください。"),
        Row(12, Primary("許可しない", () => Run.Refuse(asking.Id)), Plain(asking.Remember == null ? "今回だけ許可" : "許可", () => Run.Permit(asking.Id, asking.Remember))));

    Control FailedPage(string reason) => Middle(
        new ScrollViewer { MaxHeight = 280, Content = new SelectableTextBlock { Text = reason, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center } },
        Primary("入力に戻る", Run.Back));

    // MARK: 結果

    Control ResultPage()
    {
        var column = new StackPanel { Spacing = 18 };
        if (Run.Notice != null) column.Children.Add(new SelectableTextBlock { Text = Run.Notice, TextWrapping = TextWrapping.Wrap, Foreground = Brushes.DarkOrange });
        if (Run.Files.Count > 0)
        {
            var place = Faint(Run.Delivered ? "「ダウンロード」に入っています" : "「ダウンロード」に入れられませんでした。「保存…」を押してください");
            place.VerticalAlignment = VerticalAlignment.Center;
            column.Children.Add(Ends(Row(10, Bold("できたファイル", 15), place), Run.Delivered ? Plain("フォルダを開く", () => Reveal(Run.Files[0])) : new Panel()));
            foreach (var file in Run.Files)
            {
                var acts = Row(8, Plain("開く", () => Open(file)));
                if (!Run.Delivered)
                {
                    var problem = Words("");
                    (problem.Foreground, problem.VerticalAlignment) = (Brushes.DarkOrange, VerticalAlignment.Center);
                    acts.Children.Insert(0, problem);
                    acts.Children.Add(Primary("保存…", async () => problem.Text = await Save(file) ? "" : "保存できませんでした"));
                }
                column.Children.Add(Card(Ends(Bold(Path.GetFileName(file), 15), acts)));
            }
        }
        if (Run.Result != "")
        {
            column.Children.Add(Card(new SelectableTextBlock { Inlines = ResultText(Run.Result), TextWrapping = TextWrapping.Wrap, LineHeight = 23 }, 18));
            Button copy = null!;
            copy = Plain("コピー", async () =>
            {
                try
                {
                    if (Clipboard != null) await Clipboard.SetTextAsync(Run.Result);
                    copy.Content = "コピーしました";
                }
                catch (Exception) { copy.Content = "コピーできませんでした"; } // ほかのアプリが使っている間は、写せない。
                await Task.Delay(1500);
                copy.Content = "コピー";
            });
            column.Children.Add(copy);
        }
        if (!Run.CanFollowUp)
        {
            var again = Row(8, Plain("入力に戻る", Run.Back), Plain("新しく始める", Run.Reset));
            return Split(column, Ends(Faint("続けて直すことは、もうできません。"), again));
        }
        var request = new TextBox { PlaceholderText = "ほかに直したいところを書く", Padding = new Thickness(10, 8) };
        var fix = Plain("直す", () => Run.FollowUp(request.Text ?? ""));
        fix.IsEnabled = false;
        request.TextChanged += (_, _) => fix.IsEnabled = !string.IsNullOrWhiteSpace(request.Text);
        request.KeyDown += (_, e) => { if (e.Key == Key.Enter) Run.FollowUp(request.Text ?? ""); };
        var quick = new WrapPanel { ItemSpacing = 8, LineSpacing = 8 };
        var label = Bold("直す", 15);
        label.VerticalAlignment = VerticalAlignment.Center;
        quick.Children.Add(label);
        foreach (var text in Run.Skill.FollowUps) quick.Children.Add(Plain(text, () => Run.FollowUp(text)));
        var ends = Row(8, fix, Plain("新しく始める", Run.Reset));
        ends.Margin = new Thickness(8, 0, 0, 0);
        DockPanel.SetDock(ends, Dock.Right);
        return Split(column, new StackPanel { Spacing = 10, Children = { quick, new DockPanel { Children = { ends, request } } } });
    }

    static void Open(string file) => Launch(new ProcessStartInfo(file) { UseShellExecute = true, ErrorDialog = true });

    static void Reveal(string file) => Launch(OperatingSystem.IsWindows()
        ? new ProcessStartInfo("explorer.exe", $"/select,\"{file}\"") : new ProcessStartInfo("open", ["-R", file]));

    static void Launch(ProcessStartInfo info)
    {
        try { Process.Start(info)?.Dispose(); } catch (System.ComponentModel.Win32Exception) { }
    }

    async Task<bool> Save(string file)
    {
        var target = await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions { SuggestedFileName = Path.GetFileName(file) });
        // 置き換えるかどうかは、保存画面で確認済み。
        try { if (target?.TryGetLocalPath() is { } path) await Task.Run(() => File.Copy(file, path, overwrite: true)); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
        return true;
    }

    /// 見出し・箇条書き・太字だけを整える、軽い表示。
    internal static InlineCollection ResultText(string text)
    {
        var result = new InlineCollection();
        foreach (var raw in text.Replace("\r\n", "\n").TrimEnd().Split('\n'))
        {
            if (result.Count > 0) result.Add(new LineBreak());
            var line = raw.Trim();
            if (Heading().Match(line) is { Success: true } heading)
            {
                result.Add(new Piece(heading.Groups[1].Value.Replace("**", "")) { FontWeight = FontWeight.Bold, FontSize = 17 });
                continue;
            }
            if (Bullet().Match(raw) is { Success: true } bullet)
            {
                result.Add(new Piece(new string('　', Math.Min(bullet.Groups[1].Length / 2, 4)) + "• "));
                line = bullet.Groups[2].Value;
            }
            foreach (var (piece, index) in Strong().Split(line).Select((piece, index) => (piece, index)))
                if (piece != "") result.Add(new Piece(piece) { FontWeight = index % 2 == 1 ? FontWeight.Bold : FontWeight.Normal });
        }
        return result;
    }

    [GeneratedRegex(@"^#{1,6} +(.*)$")] private static partial Regex Heading();
    [GeneratedRegex(@"^( *)[-*+] (.*)$")] private static partial Regex Bullet();
    [GeneratedRegex(@"\*\*(.+?)\*\*")] private static partial Regex Strong();
}
