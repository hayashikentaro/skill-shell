using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Avalonia.Threading;
using Avalonia.VisualTree;
using Xunit;

namespace SkillShell.Tests;

/// 画面を開いて動かす。SKILLSHELL_SHOTS に場所を書くと、画像も残す。
public class ScreenTests : TemporaryFolder
{
    static void Shoot(Window window, string name)
    {
        Dispatcher.UIThread.RunJobs();
        AvaloniaHeadlessPlatform.ForceRenderTimerTick();
        using var frame = window.CaptureRenderedFrame();
        if (Environment.GetEnvironmentVariable("SKILLSHELL_SHOTS") is not { Length: > 0 } folder) return;
        Directory.CreateDirectory(folder);
        frame!.Save(Path.Combine(folder, name + ".png"), new PngBitmapEncoderOptions());
    }

    static T Find<T>(Window window, string text) where T : ContentControl
    {
        Dispatcher.UIThread.RunJobs();
        return window.GetVisualDescendants().OfType<T>().First(item => item.Content as string == text);
    }

    static void Press(Window window, string text) => Find<Button>(window, text).RaiseEvent(new Avalonia.Interactivity.RoutedEventArgs(Button.ClickEvent));

    static string Shown(Window window)
    {
        Dispatcher.UIThread.RunJobs();
        return string.Join("\n", window.GetVisualDescendants().OfType<TextBlock>().Where(block => block.IsEffectivelyVisible)
            .Select(block => block.Text ?? string.Concat(block.Inlines?.OfType<Avalonia.Controls.Documents.Run>().Select(run => run.Text) ?? [])));
    }

    [AvaloniaFact]
    public async Task FromSetupToResultByHand()
    {
        PlaceFake("claude", Ready + """
            say {"type":"control_request","request_id":"q1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"だれに送りますか？","options":[{"label":"家族","description":"くだけた言葉にします"},{"label":"仕事の相手","description":"ていねいにします"}],"multiSelect":false}]}}}
            next
            say {"type":"control_request","request_id":"p1","request":{"subtype":"can_use_tool","tool_name":"WebFetch","input":{"url":"https://example.com/a"}}}
            next
            file まとめ.txt=成果
            say {"type":"result","is_error":false,"result":"# 要点\n- **12月28日**までに出す\n  - 会議室\n\n以上です。"}
            next
            """);
        File.WriteAllText(Path.Combine(Home, "wait"), "");
        var skill = MakeSkill("s", """
            {"title":"資料を短くまとめる","summary":"PDFやWord、写真を入れると、要点とやることを抜き出します。","color":"green","button":"まとめる","uses":["web"],"setup":"道具を入れるので、5分ほどかかります。",
             "fields":[{"id":"files","type":"files","label":"資料","required":true,"extensions":["txt","doc"]},{"id":"focus","type":"line","label":"特に知りたいこと","placeholder":"例：いつまでに何を出せばよいか"},
                       {"id":"tone","type":"choice","label":"書き方","options":["ふつう","ていねい"]},{"id":"save","type":"toggle","label":"ファイルにも保存する","default":true}]}
            """);
        var run = new RunModel(skill, Storage, Home, Post);
        var model = new AppModel(run, () => new Setup(skill, Storage, Home, Post, ""));
        var window = new MainWindow(model);
        window.Show();
        await model.Check();
        Assert.Contains("Claudeへのログインが必要です", Shown(window));
        Shoot(window, "1-準備");
        Press(window, "ログインする");
        await Until(() => model.Gate is Gate.Preparing, () => model.Gate);
        Assert.Contains("ブラウザで「承認」を押してください", Shown(window));
        Shoot(window, "2-ログイン");
        Press(window, "やめる");
        await Until(() => model.Gate is Gate.Needed, () => model.Gate);
        File.Delete(Path.Combine(Home, "wait"));
        Press(window, "ログインする");
        await Until(() => model.Gate is Gate.Ready, () => model.Gate);

        Assert.False(Find<Button>(window, "まとめる").IsEffectivelyEnabled);
        run.AddFiles([Write("元/お知らせ.txt", "本文"), Write("元/古い.doc", "x")], skill.Fields[0]);
        Assert.Contains("お知らせ.txt", Shown(window));
        Assert.Contains("「古い.doc」は古い形式です", Shown(window));
        Shoot(window, "3-入力");
        Press(window, "まとめる");
        await Until(run, phase => phase is Phase.Asking);
        Shoot(window, "4-質問");
        Assert.False(Find<Button>(window, "これで続ける").IsEffectivelyEnabled);
        window.GetVisualDescendants().OfType<RadioButton>().First().IsChecked = true;
        Press(window, "これで続ける");
        await Until(run, phase => phase is Phase.Permitting);
        Shoot(window, "5-確認");
        Press(window, "許可");
        await Until(run, phase => phase is Phase.Done);
        var shown = Shown(window);
        Assert.Contains("まとめ.txt", shown);
        Assert.Contains("「ダウンロード」に入っています", shown);
        Assert.Contains("• 12月28日までに出す", shown.Replace("\n", ""));
        Shoot(window, "6-結果");
        window.RequestedThemeVariant = ThemeVariant.Dark;
        Shoot(window, "6-結果-暗い");
        Assert.Equal("家族", (string?)Log()[2]["response"]!["response"]!["updatedInput"]!["answers"]!["だれに送りますか？"]);
        Press(window, "新しく始める");
        Assert.Contains("「資料」を入れてください", Shown(window));
        window.Close();
    }

    [AvaloniaFact]
    public async Task FailuresLeaveAWayForward()
    {
        File.WriteAllText(Path.Combine(Home, "signed"), "");
        async Task<(MainWindow, RunModel)> Open(string steps)
        {
            var run = Model(MakeSkill(), Ready + steps);
            var model = new AppModel(run, () => new Setup(run.Skill, Storage, Home, Post, ""));
            var window = new MainWindow(model);
            window.Show();
            await model.Check();
            run.Set("request", "お願い");
            run.Start();
            return (window, run);
        }
        var (window, run) = await Open(string.Concat(Enumerable.Repeat("err 長い理由です\n", 60)) + "exit 3");
        await Until(run, phase => phase is Phase.Failed);
        var back = Find<Button>(window, "入力に戻る");
        Assert.True(back.TranslatePoint(default, window)!.Value.Y < window.Height - 60, "長い理由でも、ボタンが画面に収まる");
        Shoot(window, "9-失敗");
        window.Close();

        (window, run) = await Open("""say {"type":"result","is_error":false,"result":"一回目"}""" + "\nnext\nerr だめでした\nexit 3");
        await Until(run, phase => phase is Phase.Done);
        Press(window, "もう少し短く");
        await Until(() => run.Phase is Phase.Done && !run.CanFollowUp, () => run.Phase);
        var shown = Shown(window);
        Assert.Contains("直せませんでした", shown);
        Assert.Contains("一回目", shown);
        Assert.Contains("続けて直すことは、もうできません。", shown);
        Shoot(window, "10-直しの失敗");
        Press(window, "入力に戻る");
        Assert.IsType<Phase.Form>(run.Phase);
        window.Close();
    }

    [AvaloniaFact]
    public async Task ClosingWhileWorkingAsksFirst()
    {
        var run = Model(MakeSkill(), Ready + "sleep");
        var model = new AppModel(run, () => new Setup(run.Skill, Storage, Home, Post, ""));
        File.WriteAllText(Path.Combine(Home, "signed"), "");
        var window = new MainWindow(model);
        window.Show();
        await model.Check();
        run.Set("request", "お願い");
        run.Start();
        var pid = await Pid();
        Shoot(window, "7-実行中");
        window.Close();
        Dispatcher.UIThread.RunJobs();
        Assert.True(window.IsVisible);
        var dialog = window.OwnedWindows.Single();
        Shoot(dialog, "8-やめるか");
        Press(dialog, "続ける");
        Dispatcher.UIThread.RunJobs();
        Assert.True(window.IsVisible);
        window.Close();
        Press(window.OwnedWindows.Single(), "やめる");
        await Until(() => !window.IsVisible, () => "閉じない");
        await Gone(pid);
    }
}
