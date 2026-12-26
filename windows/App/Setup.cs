using System.Diagnostics;

namespace SkillShell;

/// 準備で用意するもの。
public enum Need
{
    /// アプリ自身を決まった場所に置き、スタートメニューとデスクトップに出す。
    App,
    /// 公式の `claude` を、アプリ専用の場所に入れる。
    Claude,
    /// スキルが使う道具を、スキルに付いている install.ps1 で入れる。
    Tools,
    /// 本人のアカウントでログインする。画面は公式のものだけを使い、結果は受け取らない。
    Login,
}

/// 初回の準備。足りないものだけを、公式の方法で順にそろえる。使う人には、手順もコマンドも見せない。
public sealed class Setup(Skill skill, Storage storage, string home, Action<Action> post, string? installer = null, AppPlace? place = null)
{
    /// 公式の導入スクリプトを、最後まで受け取ってから動かす。途中で切れたものを動かさないため。
    const string Official = """
        $ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
        $file = Join-Path $env:TEMP ('claude-install-' + [Guid]::NewGuid() + '.ps1')
        try { Invoke-WebRequest -UseBasicParsing https://claude.ai/install.ps1 -OutFile $file; & $file; exit $LASTEXITCODE } finally { Remove-Item -Force $file }
        """;

    readonly IReadOnlyList<string> folders = StepRunner.Folders(home);
    StepRunner? runner;
    Process? login;
    bool stopped;
    /// 専用の `claude` を入れ直したとき、前のログインが残っていた。
    bool loggedIn;

    Dictionary<string, string> CleanEnvironment => ClaudeCommand.CleanEnvironment(home);

    /// 決まった場所に入れて、そちらを開き直した。こちらは閉じてよい。
    public bool Moved { get; private set; }

    static string ScriptName => OperatingSystem.IsWindows() ? "install.ps1" : "install.sh";
    string? Script => Path.Combine(skill.Folder, ScriptName) is var path && skill.Tools.Count > 0 && File.Exists(path) ? path : null;
    bool ToolsAreMissing => Script != null && skill.Tools.Any(name => StepRunner.Find(folders, name) == null);

    /// 道具を入れたときのアプリの版を書いておく場所。
    string Mark => Path.Combine(storage.Root, "道具の版.txt");

    /// 道具はあるが、アプリのほうが新しい。
    public bool ToolsAreOld => Script != null && !ToolsAreMissing && (!File.Exists(Mark) || File.ReadAllText(Mark) != skill.Version);

    /// 足りないもの。順番どおりに用意する。`outdated` は、今ある `claude` が古くて使えないとわかっているとき。
    public async Task<List<Need>> Needs(bool outdated = false)
    {
        List<Need> needs = place?.IsMissing == true ? [Need.App] : [];
        var status = outdated ? ClaudeStatus.Missing : await ClaudeCommand.Check(home, CleanEnvironment);
        if (status is ClaudeStatus.Missing or ClaudeStatus.Broken) needs.Add(Need.Claude);
        if (ToolsAreMissing) needs.Add(Need.Tools);
        if (status != ClaudeStatus.Ready) needs.Add(Need.Login);
        return needs;
    }

    /// `null` は成功。失敗したときは、画面に出す理由。
    public async Task<string?> Run(IReadOnlyList<Need> needs, Action<Need, string> onProgress)
    {
        foreach (var need in needs)
        {
            if (stopped) return "";
            onProgress(need, "");
            var failure = need switch
            {
                Need.App => await Task.Run(place!.Install),
                Need.Claude => await InstallClaude(),
                Need.Tools => await InstallTools(detail => onProgress(need, detail)),
                _ => await SignIn(),
            };
            if (failure != null) return failure;
            // 続きは、入れたほうで行う。受け取った場所のまま使うと、あとで片づけたときに開けなくなる。
            if (need == Need.App && (Moved = place!.Open(prepare: needs.Count > 1))) return null;
        }
        return null;
    }

    async Task<string?> InstallClaude()
    {
        var place = ClaudeCommand.Place(home);
        // 公式のスクリプトは、同じ版があると、壊れていても入れ直さない。設定とログインは残す。
        await Remove(Path.Combine(place, ".local"));
        if (stopped) return "";
        Directory.CreateDirectory(place);
        // 公式のスクリプトは、ホームの下に入れる。ホームを専用の場所に見せて、本人の `claude` を入れ替えさせない。
        var inside = ClaudeCommand.CleanEnvironment(place);
        inside["CLAUDE_CONFIG_DIR"] = Path.Combine(place, ".claude");
        runner = new StepRunner([], inside, post);
        var command = installer ?? Official;
        if (OperatingSystem.IsWindows()) await runner.Start("powershell.exe", StepRunner.PowerShell(command), place);
        else await runner.Start("/bin/bash", ["-c", command], place);
        // 「入った」と言われても、動くとは限らない。
        var status = File.Exists(ClaudeCommand.Own(home)) ? await ClaudeCommand.Check(home, CleanEnvironment) : ClaudeStatus.Missing;
        loggedIn = status == ClaudeStatus.Ready;
        return status is ClaudeStatus.Ready or ClaudeStatus.SignedOut ? null : "必要なものを取得できませんでした。インターネットの接続を確かめて、もう一度試してください。";
    }

    /// 動かした直後のプログラムは、Windowsがまだ放していないことがある。少し待っても消せなければ、ほかのアプリが使っているので、そのまま進む。
    async Task Remove(string folder)
    {
        for (var count = 0; count < 50 && !stopped && Directory.Exists(folder); count++)
        {
            try { Directory.Delete(folder, true); }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { await Task.Delay(100); }
        }
    }

    async Task<string?> InstallTools(Action<string> onLine)
    {
        runner = new StepRunner([], CleanEnvironment, post) { OnLine = line => { if (!stopped) onLine(line); } };
        var failure = OperatingSystem.IsWindows() ? await runner.Start(Script!, [], home) : await runner.Start("/bin/bash", [Script!], home);
        // 理由は、最後の行に書かれている。
        if (failure != null) return failure.Split('\n')[^1];
        Directory.CreateDirectory(storage.Root);
        await File.WriteAllTextAsync(Mark, skill.Version);
        return null;
    }

    /// 公式のログインを動かし、終わるのを待つ。表示や確認コードは読まない。
    async Task<string?> SignIn()
    {
        const string failed = "ログインを確かめられませんでした。もう一度試して、開いたページで「承認」を押してください。";
        if (loggedIn) return null;
        var environment = CleanEnvironment;
        if (ClaudeCommand.Locate(home) is not { } claude) return failed;
        login = ClaudeCommand.Prepare(claude, ["auth", "login"], home, environment);
        try { login.Start(); } catch (System.ComponentModel.Win32Exception) { return failed; }
        // 出力は、たまって止まらないように捨てる。入力は、閉じると待たずに終わることがあるので開けておく。
        await Task.WhenAll(login.StandardOutput.BaseStream.CopyToAsync(Stream.Null), login.StandardError.BaseStream.CopyToAsync(Stream.Null));
        await login.WaitForExitAsync();
        return stopped || await ClaudeCommand.Check(home, environment) == ClaudeStatus.Ready ? null : failed;
    }

    /// 止める。以後、通知は届かない。
    public void Cancel()
    {
        stopped = true;
        runner?.Cancel();
        ClaudeCommand.Kill(login);
    }
}

/// アプリの置き場所。受け取った exe をどこで開いても、決まった場所に写して、次からはそこから開く。
public sealed class AppPlace(string source, string title, string folder, string menu, string desktop)
{
    /// 入れたほうを開き直すときに付ける。準備の続きから始める。
    public const string Continue = "--prepare";

    public string Target => Path.Combine(folder, title + ".exe");

    /// 開発中や、ほかのOSでは null。
    public static AppPlace? Current(Skill skill)
    {
        if (!OperatingSystem.IsWindows() || Environment.ProcessPath is not { } path || Path.GetFileName(path) is "dotnet.exe" or "testhost.exe") return null;
        static string At(Environment.SpecialFolder folder) => Environment.GetFolderPath(folder);
        return new AppPlace(path, skill.FileTitle, Path.Combine(At(Environment.SpecialFolder.LocalApplicationData), "Programs", "SkillShell", skill.AppId),
            At(Environment.SpecialFolder.Programs), At(Environment.SpecialFolder.DesktopDirectory));
    }

    public bool IsMissing
    {
        get
        {
            if (string.Equals(Path.GetFullPath(source), Path.GetFullPath(Target), StringComparison.OrdinalIgnoreCase)) return false;
            // 前に受け取った古いほうを開いても、新しいほうを残す。
            return !File.Exists(Target) || (VersionOf(source) >= VersionOf(Target) && !File.ReadAllBytes(Target).AsSpan().SequenceEqual(File.ReadAllBytes(source)));
        }
    }

    static Version VersionOf(string file)
    {
        var info = FileVersionInfo.GetVersionInfo(file);
        return new Version(info.FileMajorPart, info.FileMinorPart, info.FileBuildPart, info.FilePrivatePart);
    }

    public string? Install()
    {
        try
        {
            Directory.CreateDirectory(folder);
            // 中身だけを写す。「ダウンロードした印」は、この1つを開いてよいと本人が答えたあとなので、写さない。
            File.WriteAllBytes(Target, File.ReadAllBytes(source));
            // 会社のPCでは、どちらかに置けないことがある。1つあれば、次から開ける。
            var made = new[] { menu, desktop }.Count(place => Shortcut.Create(Path.Combine(place, title + ".lnk"), Target));
            return made > 0 ? null : $"「{title}」を、デスクトップにもスタートメニューにも置けませんでした。PCを管理している人に相談してください。";
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            return $"「{title}」を入れられませんでした。前の「{title}」が開いていたら、閉じてから、もう一度試してください。";
        }
    }

    public bool Open(bool prepare)
    {
        try { return Process.Start(new ProcessStartInfo(Target, prepare ? [Continue] : []) { WorkingDirectory = folder }) != null; }
        catch (System.ComponentModel.Win32Exception) { return false; }
    }
}
