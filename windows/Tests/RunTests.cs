using Avalonia.Headless.XUnit;
using Xunit;

namespace SkillShell.Tests;

/// 入力から結果まで。偽の `claude` と道具を、本物と同じ場所に置いて動かす。
public class RunTests : TemporaryFolder
{
    static string Result(string text) => $$"""say {"type":"result","is_error":false,"result":"{{text}}"}""" + "\nnext\n";

    RunModel Asked(string steps)
    {
        var run = Model(MakeSkill(), Ready + steps);
        run.Set("request", "お願い");
        return run;
    }

    [AvaloniaFact]
    public async Task QuestionThenResultThenFollowUp()
    {
        var run = Asked("""
            say {"type":"control_request","request_id":"q1","request":{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{"questions":[{"question":"誰に？","header":"h","options":[{"label":"家族","description":"d"}],"multiSelect":false}]}}}
            next
            file できたもの.txt=成果

            """ + Result("一回目") + Result("二回目"));
        run.Start();
        await Until(run, phase => phase is Phase.Asking);
        var asking = (Phase.Asking)run.Phase;
        Assert.Equal("家族", asking.Questions[0].Options[0].Label);
        run.Answer(asking.Id, new Dictionary<string, string> { ["誰に？"] = "家族" });
        await Until(run, phase => phase is Phase.Done);
        Assert.Equal("一回目", run.Result);
        Assert.Equal([Path.Combine(Storage.Downloads, "できたもの.txt")], run.Files);
        run.FollowUp("短く");
        await Until(run, phase => phase is Phase.Done);
        Assert.Equal("二回目", run.Result);

        var sent = Log();
        Assert.StartsWith("/skillapp:real-name ", (string?)sent[1]["message"]!["content"]);
        Assert.Equal("家族", (string?)sent[2]["response"]!["response"]!["updatedInput"]!["answers"]!["誰に？"]);
        Assert.StartsWith("短く", (string?)sent[3]["message"]!["content"]);
        run.End();
    }

    [AvaloniaFact]
    public async Task OutsideWriteIsDeniedWithoutAsking()
    {
        var run = Asked("""say {"type":"control_request","request_id":"w","request":{"subtype":"can_use_tool","tool_name":"Write","input":{"file_path":"/etc/x"}}}""" + "\nnext\n" + Result("終わり"));
        run.Start();
        await Until(run, phase => phase is Phase.Done);
        Assert.Equal("deny", (string?)Log()[2]["response"]!["response"]!["behavior"]);
        run.End();
    }

    /// サイトの確認は、2つ同時に来ることがある。
    [AvaloniaFact]
    public async Task RequestsAtTheSameTimeAreAskedOneByOne()
    {
        static string Ask(string id, string url) =>
            """say {"type":"control_request","request_id":"ID","request":{"subtype":"can_use_tool","tool_name":"WebFetch","input":{"url":"URL"}}}""".Replace("ID", id).Replace("URL", url) + "\n";
        var run = Model(MakeSkill("w", """{"uses":["web"]}"""), Ready + Ask("a", "https://a.example/1") + Ask("b", "https://b.example/1") + Ask("a2", "https://a.example/2")
            + Ask("c", "https://c.example/1") + "next\nnext\nnext\nnext\n" + Result("終わり"));
        run.Set("request", "調べて");
        run.Start();
        foreach (var (id, host) in new[] { ("a", "a.example"), ("b", "b.example"), ("c", "c.example") })
        {
            await Until(run, phase => phase is Phase.Permitting asking && asking.Id == id);
            await Task.Delay(50);
            Assert.Equal(host, Assert.IsType<Phase.Permitting>(run.Phase).Remember);
            if (id == "b") run.Refuse(id); else run.Permit(id, host);
        }
        await Until(run, phase => phase is Phase.Done);
        var replies = Log().Where(line => line["response"] != null).Select(line => line["response"]!).ToList();
        Assert.Equal(["a", "b", "a2", "c"], replies.Select(reply => (string?)reply["request_id"])); // 許可したサイトは、もう聞かない。
        Assert.Equal(["allow", "deny", "allow", "allow"], replies.Select(reply => (string?)reply["response"]!["behavior"]));
        run.End();
    }

    [AvaloniaFact]
    public async Task FailedFollowUpKeepsTheResult()
    {
        var run = Asked(Result("一回目") + """
            say {"type":"rate_limit_event","rate_limit_info":{"status":"rejected"}}
            say {"type":"result","is_error":true,"result":"limit"}
            next
            exit 3
            """);
        run.Start();
        await Until(run, phase => phase is Phase.Done);
        run.FollowUp("短く");
        await Until(run, phase => phase is Phase.Done);
        Assert.Equal("一回目", run.Result);
        Assert.Contains("上限", run.Notice);
        Assert.True(run.CanFollowUp);
        run.FollowUp("短く");
        Assert.Null(run.Notice);
        await Until(() => run.Phase is Phase.Done && !run.CanFollowUp, () => run.Phase);
        Assert.Equal("一回目", run.Result);
        Assert.NotNull(run.Notice);
    }

    [AvaloniaFact]
    public async Task CancelBeforeAskingSendsNothing()
    {
        var run = Model(MakeSkill(), "next\nsleep\n");
        run.Set("request", "お願い");
        run.Start();
        run.Cancel();
        Assert.IsType<Phase.Form>(run.Phase);
        run.Start();
        var pid = await Pid();
        run.Cancel();
        Assert.IsType<Phase.Form>(run.Phase);
        await Gone(pid);
        Assert.Single(Log()); // 頼む前なら、使用量を使わない。
    }

    [AvaloniaFact]
    public async Task CancelReturnsToFormWithInputKept()
    {
        var run = Asked("next\n" + """say {"type":"result","is_error":true,"terminal_reason":"aborted_streaming"}""" + "\nnext\n");
        run.Start();
        await Until(() => run.Activity == "考えています", () => run.Phase);
        run.Cancel();
        await Until(run, phase => phase is Phase.Form);
        Assert.Equal("お願い", run.Values["request"]);
    }

    [AvaloniaFact]
    public async Task FailuresAreExplained()
    {
        var signedOut = Asked("""say {"type":"result","is_error":true,"result":"Not logged in · Please run /login"}""" + "\nnext\n");
        Need? missing = null;
        signedOut.OnMissing = need => missing = need;
        signedOut.Start();
        await Until(() => missing == Need.Login, () => signedOut.Phase);

        var old = Asked("err error: unknown option '--restricted'\nexit 1");
        old.OnMissing = need => missing = need;
        old.Start();
        await Until(() => missing == Need.Claude, () => old.Phase);

        var limited = Asked("""
            say {"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1798150800}}
            say {"type":"result","is_error":true,"result":"limit"}
            next
            """);
        limited.Start();
        await Until(limited, phase => phase is Phase.Failed failed && failed.Reason.Contains("上限") && failed.Reason.Contains("ごろ"));

        var crashed = Asked("err 壊れました\nexit 3");
        crashed.Start();
        await Until(crashed, phase => phase is Phase.Failed failed && failed.Reason.Contains("壊れました"));
    }

    [Fact]
    public void EnvironmentCarriesNoKeys()
    {
        var result = ClaudeCommand.CleanEnvironment("/h", new Dictionary<string, string>
        {
            ["PATH"] = "x", ["ANTHROPIC_API_KEY"] = "x", ["CLAUDE_CODE_OAUTH_TOKEN"] = "y", ["CLAUDECODE"] = "1",
        });
        Assert.DoesNotContain(result.Keys, key => key is "ANTHROPIC_API_KEY" or "CLAUDE_CODE_OAUTH_TOKEN" or "CLAUDECODE");
        Assert.StartsWith(Path.Combine("/h", ".local", "bin"), result["PATH"]);
    }

    [Fact]
    public void RequiredFieldsBlockStart()
    {
        var run = new RunModel(MakeSkill("req", """{"fields":[{"id":"a","type":"line","label":"名前","required":true}]}"""), Storage, Home, Post);
        Assert.Equal("「名前」を入れてください", run.Missing);
        run.Set("a", "  ");
        Assert.NotNull(run.Missing);
        run.Set("a", "x");
        Assert.Null(run.Missing);
    }

    // MARK: 道具

    const string WithTools = """
        {"fields":[{"id":"video","type":"files","label":"動画","required":true,"multiple":false,"copy":false}],
         "before":[{"label":"聞き取り中","run":["tool","before","{video}","{work}/{video.name}.srt"]}],
         "after":[{"label":"仕上げ中","run":["tool","after","{video}","{work}/{video.name}.srt"]}]}
        """;

    RunModel Tooled(string tool, string claude = Ready)
    {
        PlaceFake("tool", tool);
        var run = Model(MakeSkill("s", WithTools), claude);
        run.AddFiles([Write("元/{work} 会議.mp4", "映像")], run.Skill.Fields[0]);
        return run;
    }

    [AvaloniaFact]
    public async Task ToolsRunAroundTheAI()
    {
        var run = Tooled("before|say 聞き取れない所: 0:12\nbefore|say 保存先 {cwd}\nbefore|file {last}=原文\nafter|file 完成.xml=x", Ready + Result("一回目") + Result("二回目"));
        run.Start();
        await Until(run, phase => phase is Phase.Done);
        Assert.Equal(["{work} 会議.srt", "完成.xml"], run.Files.Select(file => Path.GetFileName(file)!).ToHashSet());
        var sent = (string)Log()[1]["message"]!["content"]!;
        Assert.Contains("中身は渡していません", sent);
        Assert.Contains("- {work} 会議.srt", sent);
        Assert.Contains("聞き取れない所: 0:12", sent);
        Assert.Contains("保存先 作業フォルダ", sent);
        Assert.DoesNotContain(Path.GetFileName(Folder), sent);
        run.FollowUp("直して");
        await Until(run, phase => phase is Phase.Done);
        var calls = File.ReadAllLines(Path.Combine(Home, "tool.calls")).Select(line => line.Split('\u001f')).ToList();
        Assert.Equal(["before", "after", "after"], calls.Select(call => call[0]));
        Assert.EndsWith("{work} 会議.mp4", calls[0][1]);
        run.End();
    }

    [AvaloniaFact]
    public async Task ToolFailureShowsItsMessage()
    {
        var run = Tooled("err この動画には音声が入っていません\nexit 1");
        run.Start();
        await Until(run, phase => phase is Phase.Failed failed && failed.Reason.Contains("音声が入っていません"));
        Assert.False(File.Exists(Path.Combine(Home, "log")), "AIは呼ばない");
    }

    [AvaloniaFact]
    public async Task CancelStopsTheTool()
    {
        var run = Tooled("sleep");
        run.Start();
        var pid = await Pid();
        Assert.Equal("聞き取り中", run.Activity);
        run.Cancel();
        Assert.IsType<Phase.Form>(run.Phase);
        await Gone(pid);
        Assert.NotEmpty((List<string>)run.Values["video"]);
    }

    [AvaloniaFact]
    public async Task MissingToolIsExplained()
    {
        var run = Tooled("exit 0");
        File.Delete(Path.Combine(Bin, "tool" + Exe));
        run.Start();
        await Until(run, phase => phase is Phase.Failed failed && failed.Reason.Contains("「tool」が、このPCに入っていません"));
    }

    [AvaloniaFact]
    public async Task ProgressBarsBecomePercent()
    {
        PlaceFake("tool", "say 取得中…\nsay 案内 --option\nsay 取得中…\nraw model: 10%|# | 1G\\rmodel: 55%|## | 1G\\r");
        var lines = new List<string>();
        var runner = new StepRunner([Bin], ClaudeCommand.CleanEnvironment(Home), Post) { OnLine = lines.Add };
        var (failure, log) = await runner.Run([new Step("x", ["tool"])], Folder, [], new Dictionary<string, object>());
        Assert.Null(failure);
        Assert.Equal("取得中…\n案内 --option\n取得中…", log);
        await Until(() => lines.Count == 4, () => string.Join("|", lines));
        Assert.Equal(["取得中…", "取得中…", "取得中… 10%", "取得中… 55%"], lines);
    }

    [AvaloniaFact]
    public async Task PowerShellToolsReceiveJapaneseAndQuotes()
    {
        Assert.Equal("'a''b\u2019\u2019c'", StepRunner.Quote("a'b\u2019c"));
        Assert.SkipUnless(OperatingSystem.IsWindows(), "PowerShell の道具は、Windowsだけ。");
        Write("山田 太郎/.local/bin/script.ps1", [.. System.Text.Encoding.UTF8.GetPreamble(), .. System.Text.Encoding.UTF8.GetBytes("Write-Output \"受け取り：$($args -join '/')\"; if ($args[0] -eq 'だめ') { Write-Output '理由です'; exit 4 }")]);
        var runner = new StepRunner([Bin], ClaudeCommand.CleanEnvironment(Home), Post);
        string[] words = ["会議 's\u2019 $(1+1).mp4", "二"];
        var (failure, log) = await runner.Run([new Step("x", ["script", .. words])], Folder, [], new Dictionary<string, object>());
        Assert.Null(failure);
        Assert.Equal("受け取り：" + string.Join("/", words), log);
        (failure, _) = await runner.Run([new Step("x", ["script", "だめ"])], Folder, [], new Dictionary<string, object>());
        Assert.EndsWith("理由です", failure);
    }

    [Fact]
    public void SingleFileFieldReplaces()
    {
        var run = new RunModel(MakeSkill("s", WithTools), Storage, Home, Post);
        var (first, second) = (Write("1.mp4", ""), Write("2.mp4", ""));
        run.AddFiles([first], run.Skill.Fields[0]);
        run.AddFiles([second], run.Skill.Fields[0]);
        Assert.Equal([second], (List<string>)run.Values["video"]);
    }
}
