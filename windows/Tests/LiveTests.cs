using Avalonia.Headless.XUnit;
using Xunit;

namespace SkillShell.Tests;

/// 本物の `claude` を使う。ふだんは動かさない。
///   SKILLSHELL_LIVE=1      このPCのログインで、最後まで動かす（使用量を消費する）
///   SKILLSHELL_INSTALL=1   公式の方法で、空のホームに入れ、ログイン前までを確かめる
public class LiveTests : TemporaryFolder
{
    static void Only(string name) => Assert.SkipUnless(Environment.GetEnvironmentVariable(name) == "1", name + " を指定したときだけ。");

    [AvaloniaFact]
    public async Task RealClaudeSummarizesAFileAndFollowsUp()
    {
        Only("SKILLSHELL_LIVE");
        var run = new RunModel(new Skill(Path.Combine(Repo, "Skills", "summarize-document")), Storage, ClaudeCommand.Home, Post);
        System.Text.Encoding.RegisterProvider(System.Text.CodePagesEncodingProvider.Instance);
        var text = "町内会のお知らせ\r\n大掃除は12月30日の朝9時から、㈱山田ビルの前で行います。持ち物は軍手です。参加できない人は12月28日までに髙橋さんへ連絡してください。\r\n";
        run.AddFiles([Write("お知らせ.txt", System.Text.Encoding.GetEncoding(932).GetBytes(text))], run.Skill.Fields[0]);
        run.Set("save", true);
        run.Start();
        await Until(run, phase => phase is Phase.Done or Phase.Failed, 150);
        TestContext.Current.SendDiagnosticMessage(run.Result);
        Assert.IsType<Phase.Done>(run.Phase);
        Assert.Contains("28日", run.Result);
        Assert.NotEmpty(run.Files);
        run.FollowUp("もっと短く");
        await Until(run, phase => phase is Phase.Done or Phase.Failed, 150);
        Assert.IsType<Phase.Done>(run.Phase);
        run.End();
    }

    [AvaloniaFact]
    public async Task OfficialInstallerAndLoginInEmptyHome()
    {
        Only("SKILLSHELL_INSTALL");
        // 壊れた `claude` を持つ人のつもりで、ふだんの場所が変わらないことを見る。
        var usual = Path.Combine(ClaudeCommand.Home, ".local", "bin", "claude" + Exe);
        Assert.SkipWhen(File.Exists(usual), "本物の claude が入っているPCでは、動かさない。");
        Directory.CreateDirectory(Path.GetDirectoryName(usual)!);
        File.WriteAllText(usual, "MZ");
        string[] Usual() =>
        [
            Environment.GetEnvironmentVariable("Path", EnvironmentVariableTarget.User) ?? "", File.ReadAllText(usual),
            .. Directory.GetFileSystemEntries(ClaudeCommand.Home).Where(path => Path.GetFileName(path).StartsWith('.')).Order(),
            .. Directory.GetFileSystemEntries(Path.Combine(ClaudeCommand.Home, ".local"), "*", SearchOption.AllDirectories).Order(),
        ];
        var before = Usual();
        var skill = new Skill(Path.Combine(Repo, "Skills", "polite-mail"));
        var run = new RunModel(skill, Storage, ClaudeCommand.Home, Post);
        var model = new AppModel(run, () => new Setup(skill, Storage, ClaudeCommand.Home, Post));
        await model.Check();
        Assert.Equal([Need.Claude, Need.Login], Assert.IsType<Gate.Needed>(model.Gate).Needs);
        _ = model.Prepare();
        await Until(() => model.Gate is Gate.Preparing { Need: Need.Login } or Gate.Failed, () => model.Gate, 240);
        Assert.IsType<Gate.Preparing>(model.Gate);
        // 承認を待っているあいだは、勝手に先へ進まない。
        await Task.Delay(8000);
        Assert.Equal(Need.Login, Assert.IsType<Gate.Preparing>(model.Gate).Need);
        model.StopPreparing();
        await Until(() => model.Gate is Gate.Needed, () => model.Gate, 60);

        // ログイン前でも、本物がスキルを見つけ、ログインが必要だと返すところまでは確かめられる。
        var asked = false;
        run.OnMissing = _ => asked = true;
        foreach (var field in skill.Fields.Where(field => field.Type is FieldKind.Text or FieldKind.Line)) run.Set(field.Id, "明日の会議を1時間遅らせたい");
        run.Start();
        await Until(() => asked || run.Phase is Phase.Failed or Phase.Done, () => $"{run.Phase} {run.Activity}", 90);
        Assert.True(asked, run.Phase.ToString());
        Assert.Equal(ClaudeCommand.Own(ClaudeCommand.Home), ClaudeCommand.Locate(ClaudeCommand.Home));
        Assert.Equal(before, Usual());
    }
}
