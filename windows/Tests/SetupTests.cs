using Avalonia.Headless.XUnit;
using Xunit;

namespace SkillShell.Tests;

public class SetupTests : TemporaryFolder
{
    const string App = """{"before":[{"label":"x","run":["demo-tool"]}],"version":"1.2"}""";

    public SetupTests()
    {
        PlaceFake("claude", "", At("公式"));
        PlaceFake("demo-tool", "", At("道具"));
    }

    /// 公式の代わりに、偽の `claude` を置く。本物と同じく、同じ版があると入れ直さない。ログインすると、次からログイン済みになる。
    string Installer => OperatingSystem.IsWindows()
        ? $"Add-Content '{Switch("order")}' claude; $bin = \"$env:USERPROFILE\\.local\\bin\"; New-Item -ItemType Directory -Force $bin, \"$env:USERPROFILE\\.claude\" | Out-Null; if (-not (Test-Path \"$bin\\claude.exe\")) {{ Copy-Item '{At("公式")}\\*' $bin }}"
        : $"echo claude >> '{Switch("order")}'; mkdir -p \"$HOME/.local/bin\" \"$HOME/.claude\"; [ -e \"$HOME/.local/bin/claude\" ] || cp '{At("公式")}'/* \"$HOME/.local/bin/\"";

    AppModel Make(string app = App, string? installer = null)
    {
        Write("skills/s/install.sh", $"""
            #!/bin/bash
            echo "1/1 部品を入れています…"
            [ -e "$HOME/offline" ] && echo "1/1 案内…" && echo "入れられませんでした：つながりません。" && exit 1
            echo tools >> "$HOME/order"
            mkdir -p "$HOME/.local/bin" && cp '{At("道具")}'/* "$HOME/.local/bin/"
            """);
        Write("skills/s/install.ps1", [.. System.Text.Encoding.UTF8.GetPreamble(), .. System.Text.Encoding.UTF8.GetBytes($$"""
            Write-Output "1/1 部品を入れています…"
            if (Test-Path "$env:USERPROFILE\offline") { Write-Output "1/1 案内…"; Write-Output "入れられませんでした：つながりません。"; exit 1 }
            Add-Content "$env:USERPROFILE\order" tools
            New-Item -ItemType Directory -Force "$env:USERPROFILE\.local\bin" | Out-Null
            Copy-Item '{{At("道具")}}\*' "$env:USERPROFILE\.local\bin"
            """)]);
        var skill = MakeSkill("s", app);
        return new AppModel(new RunModel(skill, Storage, Home, Post), () => new Setup(skill, Storage, Home, Post, installer ?? Installer));
    }

    string[] Order => File.Exists(Path.Combine(Home, "order")) ? File.ReadAllLines(Path.Combine(Home, "order")) : [];
    string Switch(string name) => Path.Combine(Home, name);
    static Task Wait(AppModel model, Func<Gate, bool> done) => Until(() => done(model.Gate), () => model.Gate, 30);

    [AvaloniaFact]
    public async Task OneButtonPreparesEverythingInOrder()
    {
        var model = Make();
        await model.Check();
        Assert.Equal([Need.Claude, Need.Tools, Need.Login], Assert.IsType<Gate.Needed>(model.Gate).Needs);
        await model.Prepare();
        await Wait(model, gate => gate is Gate.Ready);
        Assert.Equal(["claude", "tools", "login"], Order);

        var again = Make();
        await again.Check();
        Assert.IsType<Gate.Ready>(again.Gate);
        Assert.Equal(3, Order.Length);
    }

    [AvaloniaFact]
    public async Task NewVersionRefreshesToolsAndSurvivesFailure()
    {
        await Make().Prepare();
        var newer = App.Replace("1.2", "1.3");
        File.WriteAllText(Switch("offline"), "");
        var offline = Make(newer);
        await offline.Check();
        Assert.IsType<Gate.Ready>(offline.Gate);
        Assert.Equal(["claude", "tools", "login"], Order);
        File.Delete(Switch("offline"));
        await Make(newer).Check();
        Assert.Equal(["claude", "tools", "login", "tools"], Order);
    }

    [AvaloniaFact]
    public async Task FailureIsExplainedAndContinues()
    {
        File.WriteAllText(Switch("offline"), "");
        var model = Make();
        await model.Prepare();
        Assert.Equal("入れられませんでした：つながりません。", Assert.IsType<Gate.Failed>(model.Gate).Reason);
        File.Delete(Switch("offline"));
        File.WriteAllText(Switch("refuse"), "");
        await model.Prepare();
        Assert.Contains("承認", Assert.IsType<Gate.Failed>(model.Gate).Reason);
        File.Delete(Switch("refuse"));
        await model.Prepare();
        Assert.IsType<Gate.Ready>(model.Gate);
        Assert.Equal(["claude", "tools", "login", "login"], Order);

        Remove(ClaudeCommand.Place(Home));
        var broken = Make("{}", "Write-Output 'curl: (6) Could not resolve host'; exit 6");
        await broken.Prepare();
        var reason = Assert.IsType<Gate.Failed>(broken.Gate).Reason;
        // 「入った」と言うのに、動かないとき。
        var bin = Path.GetDirectoryName(ClaudeCommand.Own(Home))!;
        var useless = Make("{}", OperatingSystem.IsWindows()
            ? $"New-Item -ItemType Directory -Force '{bin}' | Out-Null; Set-Content '{ClaudeCommand.Own(Home)}' MZ; exit 0"
            : $"mkdir -p '{bin}'; echo MZ > '{ClaudeCommand.Own(Home)}'; chmod +x '{ClaudeCommand.Own(Home)}'");
        await useless.Prepare();
        Assert.Equal(reason, Assert.IsType<Gate.Failed>(useless.Gate).Reason);
        Assert.Contains("インターネット", reason);
        Assert.DoesNotContain("curl", reason);
    }

    [AvaloniaFact]
    public async Task StoppingEndsTheWholeInstall()
    {
        var command = OperatingSystem.IsWindows()
            ? "$p = Start-Process powershell.exe -PassThru -NoNewWindow -ArgumentList '-NoProfile','-Command','Start-Sleep 30'; [IO.File]::WriteAllText('" + Switch("pid") + "', \"$($p.Id)`n\"); Wait-Process $p.Id"
            : $"sleep 30 & echo $! > '{Switch("pid")}'; wait";
        var model = Make("{}", command);
        _ = model.Prepare();
        var pid = await Pid();
        model.StopPreparing();
        await Wait(model, gate => gate is Gate.Needed);
        await Gone(pid);
    }

    [AvaloniaFact]
    public async Task ExpiredLoginAsksOnlyForLogin()
    {
        PlaceFake("claude", "");
        File.WriteAllText(Switch("signed"), "");
        var model = Make("{}");
        await model.Check(Need.Login);
        Assert.Equal([Need.Login], Assert.IsType<Gate.Needed>(model.Gate).Needs);
        await model.Check();
        Assert.Equal([Need.Login], Assert.IsType<Gate.Needed>(model.Gate).Needs); // やめても、忘れない。
        await model.Prepare();
        Assert.IsType<Gate.Ready>(model.Gate);
        Assert.Equal(["login"], Order);
        await model.Check();
        Assert.IsType<Gate.Ready>(model.Gate);
    }

    [AvaloniaFact]
    public async Task OpeningTheBrowserAgainStartsANewLogin()
    {
        PlaceFake("claude", "");
        File.WriteAllText(Switch("wait"), "");
        var model = Make("{}");
        _ = model.Prepare();
        await Until(() => Order.Length == 1, () => model.Gate);
        var second = model.Prepare();
        await Until(() => Order.Length == 2, () => model.Gate);
        await Task.Delay(100);
        Assert.Equal(Need.Login, Assert.IsType<Gate.Preparing>(model.Gate).Need);
        model.StopPreparing();
        await second;
        await Wait(model, gate => gate is Gate.Needed);
    }

    /// 途中で切れたファイル。
    static async Task Break(string file)
    {
        // 動かした直後は、Windowsがまだ放していないことがある。
        for (var count = 0; File.Exists(file); count++)
        {
            try { File.Delete(file); } catch (UnauthorizedAccessException) when (count < 50) { await Task.Delay(100); }
        }
        File.WriteAllText(file, "MZ");
        if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(file, (UnixFileMode)0b111_101_101);
    }

    /// ふだん使っている人の `claude` は、壊れていても古くても、入れ替えない。
    [AvaloniaFact]
    public async Task UnusableClaudeIsLeftAloneAndOwnOneIsAdded()
    {
        var usual = Path.Combine(Bin, "claude" + Exe);
        Directory.CreateDirectory(Bin);
        await Break(usual);
        File.WriteAllText(Switch("signed"), "");
        var model = Make("{}");
        await model.Check();
        Assert.Equal([Need.Claude, Need.Login], Assert.IsType<Gate.Needed>(model.Gate).Needs);
        await model.Prepare();
        Assert.IsType<Gate.Ready>(model.Gate);
        Assert.Equal(["claude", "login"], Order); // ログインも、本人のものとは分ける。
        Assert.Equal("MZ", File.ReadAllText(usual));
        Assert.Equal(ClaudeCommand.Own(Home), ClaudeCommand.Locate(Home));
        var environment = ClaudeCommand.CleanEnvironment(Home);
        Assert.Equal(Path.Combine(ClaudeCommand.Place(Home), ".claude"), environment["CLAUDE_CONFIG_DIR"]);
        Assert.Equal("1", environment["DISABLE_AUTOUPDATER"]);

        // 専用のほうが壊れたら、そちらだけを入れ直す。ログインはやり直さない。
        await Break(ClaudeCommand.Own(Home));
        await model.Check();
        Assert.IsType<Gate.Needed>(model.Gate);
        await model.Prepare();
        Assert.IsType<Gate.Ready>(model.Gate);
        Assert.Equal(["claude", "login", "claude"], Order);
    }

    /// 状態は答えるのに、動かすと古すぎるとわかることがある。
    [AvaloniaFact]
    public async Task OutdatedClaudeIsLeftAloneAndOwnOneIsAdded()
    {
        PlaceFake("claude", "");
        File.WriteAllText(Switch("signed"), "");
        var usual = Path.Combine(Bin, "claude" + Exe);
        var before = File.ReadAllBytes(usual);
        var model = Make("{}");
        await model.Check();
        Assert.IsType<Gate.Ready>(model.Gate);
        Assert.Equal(usual, ClaudeCommand.Locate(Home)); // 使えるなら、ふだんのものを使う。
        await model.Check(Need.Claude);
        Assert.Equal([Need.Claude, Need.Login], Assert.IsType<Gate.Needed>(model.Gate).Needs);
        await model.Prepare();
        Assert.IsType<Gate.Ready>(model.Gate);
        Assert.Equal(["claude", "login"], Order);
        Assert.Equal(before, File.ReadAllBytes(usual));
        await model.Check();
        Assert.IsType<Gate.Ready>(model.Gate);
    }

    [AvaloniaFact]
    public async Task UnexpectedTroubleCanBeRetried()
    {
        var count = 0;
        var skill = MakeSkill("s", "{}");
        PlaceFake("claude", "");
        File.WriteAllText(Switch("signed"), "");
        var model = new AppModel(new RunModel(skill, Storage, Home, Post), () => ++count == 1 ? throw new IOException("使用中") : new Setup(skill, Storage, Home, Post));
        await model.Check();
        Assert.Contains("使用中", Assert.IsType<Gate.Failed>(model.Gate).Reason);
        await model.Prepare();
        Assert.IsType<Gate.Ready>(model.Gate);
    }
}

/// skill-to-app が写して使う `install.ps1` のひな形。
public class TemplateTests : TemporaryFolder
{
    [AvaloniaFact]
    public async Task ToolInstallerWorksInEveryCase()
    {
        Assert.SkipUnless(OperatingSystem.IsWindows(), "PowerShell のひな形は、Windowsだけ。");
        PlaceFake("tool", "say 道具です…", At("配布元"));
        // 取得するのは、部品の入った zip。
        System.IO.Compression.ZipFile.CreateFromDirectory(At("配布元"), At("tool.zip"));
        var sha = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(File.ReadAllBytes(At("tool.zip"))));
        var template = File.ReadAllText(Path.Combine(Repo, ".agents", "skills", "skill-to-app", "assets", "install.ps1"));
        string Fill(string hash, string url) => template.Replace("〈スキル名〉-tool", "demo-tool").Replace("〈取得する実行ファイル〉", "tool.exe")
            .Replace("〈Windows 用〉", url).Replace("〈SHA-256〉", hash)
            .Replace("    Copy-Item $file \"$folder\\$binary\" ", "    # Copy-Item ").Replace("    # Expand-Archive $file $folder ", "    Expand-Archive $file $folder ");
        var environment = ClaudeCommand.CleanEnvironment(Home);
        environment["LOCALAPPDATA"] = At("local");
        async Task<(string? Failure, string Log)> Install(string script)
        {
            Write("skill/install.ps1", [.. System.Text.Encoding.UTF8.GetPreamble(), .. System.Text.Encoding.UTF8.GetBytes(script)]);
            var runner = new StepRunner([At("skill"), Bin], environment, Post);
            return await runner.Run([new Step("x", ["install"])], Folder, [], new Dictionary<string, object>());
        }
        async Task<string> Use(params string[] words) =>
            (await new StepRunner([Bin], environment, Post).Run([new Step("x", ["demo-tool", .. words])], Folder, [], new Dictionary<string, object>())).Log;
        var good = Fill(sha, new Uri(At("tool.zip")).AbsoluteUri);

        Assert.Equal("入れられませんでした：取得したファイルが、決めた版と違います。", (await Install(Fill(new string('0', 64), new Uri(At("tool.zip")).AbsoluteUri))).Failure?.Split('\n')[^1]);
        Assert.StartsWith("途中で止まりました。", (await Install(Fill(sha, "http://127.0.0.1:9/x"))).Failure?.Split('\n')[^1]);
        Assert.Empty(Directory.Exists(Bin) ? Directory.GetFiles(Bin) : []);

        var (failure, log) = await Install(good);
        Assert.True(failure == null, failure);
        Assert.Equal("1/2 道具を取得しています…\n2/2 動くか確かめています…\n準備ができました", log);
        Assert.Equal("道具です…", await Use("会議 1.mp4"));
        Assert.Equal("会議 1.mp4", File.ReadAllLines(Path.Combine(Home, "tool.calls"))[^1]);
        Assert.Equal("2/2 動くか確かめています…\n準備ができました", (await Install(good)).Log);

        Write("skill/demo-tool.ps1", [.. System.Text.Encoding.UTF8.GetPreamble(), .. "Write-Output \"間に挟む：$($args[0])\"; exit 0"u8.ToArray()]);
        Assert.Null((await Install(good)).Failure);
        Assert.Equal("間に挟む：会議 1.mp4", await Use("会議 1.mp4"));

        Write("山田 太郎/.local/bin/demo-tool.ps1", "Write-Output other");
        Assert.Contains("上書きしません", (await Install(good)).Failure);
        Assert.Equal("Write-Output other", File.ReadAllText(Path.Combine(Bin, "demo-tool.ps1")));
    }
}
