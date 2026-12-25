namespace SkillShell;

public abstract record Phase
{
    public sealed record Form : Phase;
    public sealed record Running : Phase;
    public sealed record Asking(string Id, IReadOnlyList<Question> Questions) : Phase;
    public sealed record Permitting(string Id, string Title, string Detail, string? Remember) : Phase;
    public sealed record Done : Phase;
    public sealed record Failed(string Reason) : Phase;
}

/// スキル1つの、入力から結果までの状態。
public sealed class RunModel
{
    public Skill Skill { get; }
    public Phase Phase { get; private set; } = new Phase.Form();
    /// 欄の値。文章は string、チェックは bool、ファイルは List<string>。
    public Dictionary<string, object> Values { get; private set; }
    public string? Warning { get; private set; }
    /// 直しがうまくいかなかったときに、前の結果に添える説明。
    public string? Notice { get; private set; }
    /// 続きを頼めるか。AIとの会話が終わっていると、頼めない。
    public bool CanFollowUp => session != null;
    public string Activity { get; private set; } = "";
    public string Draft { get; private set; } = "";
    public string Result { get; private set; } = "";
    public IReadOnlyList<string> Files { get; private set; } = [];
    /// できたファイルを「ダウンロード」に入れられたか。
    public bool Delivered { get; private set; }
    public DateTime StartedAt { get; private set; }

    public event Action? Changed;
    /// 動かしてみて、足りないものがわかったとき（ログインが切れている、`claude` がない、など）。
    public Action<Need>? OnMissing;
    /// 使う人が見ていないかもしれないときに、知らせる。
    public Action? OnAttention;

    readonly Storage storage;
    readonly string home;
    readonly Action<Action> post;
    ClaudeSession? session;
    RunFolder? folder;
    StepRunner? steps;
    /// ファイルを写している途中の作業フォルダ。やめたときは、写し終わってから片づける。
    RunFolder? preparing;
    bool delivering, cancelling;

    public RunModel(Skill skill, Storage storage, string home, Action<Action> post)
    {
        (Skill, this.storage, this.home, this.post) = (skill, storage, home, post);
        Values = Initial(skill);
    }

    static Dictionary<string, object> Initial(Skill skill) => skill.Fields.ToDictionary(field => field.Id, field => (object)(field.Type switch
    {
        FieldKind.Text or FieldKind.Line => field.Initial ?? "",
        FieldKind.Choice => field.Initial ?? field.Options.FirstOrDefault() ?? "",
        FieldKind.Toggle => field.Initial == "true",
        _ => new List<string>(),
    }));

    public bool IsWorking => Phase is Phase.Running or Phase.Asking or Phase.Permitting;

    bool IsEmpty(Field field) => Values[field.Id] switch { string text => text.Trim() == "", List<string> files => files.Count == 0, _ => false };

    /// 足りない入力。なければ null。
    public string? Missing
    {
        get
        {
            if (Skill.Fields.FirstOrDefault(item => item.Required && IsEmpty(item)) is { } first) return $"「{first.Label}」を入れてください";
            var written = Skill.Fields.Where(item => item.Type is not (FieldKind.Choice or FieldKind.Toggle)).ToList();
            return written.Count > 0 && written.All(IsEmpty) ? "入力してください" : null;
        }
    }

    public void Set(string id, object value)
    {
        Values[id] = value;
        Changed?.Invoke();
    }

    public void AddFiles(IEnumerable<string> paths, Field field)
    {
        var current = new List<string>((List<string>)Values[field.Id]);
        var problems = new List<string>();
        foreach (var path in paths.Where(path => !current.Contains(path)))
        {
            if (RunFolder.Reject(path, field, Skill.Uses) is { } problem) { problems.Add(problem); continue; }
            if (!field.Multiple) current.Clear();
            current.Add(path);
        }
        Warning = problems.Count == 0 ? null : string.Join("\n", problems);
        Set(field.Id, current);
    }

    public async void Start()
    {
        if (Missing != null || IsWorking) return;
        End();
        Warning = null;
        if (ClaudeCommand.Locate(home) is not { } claude) { OnMissing?.Invoke(Need.Claude); return; }
        RunFolder folder;
        try { folder = new RunFolder(Skill, storage); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            Warning = "作業の準備ができませんでした。空き容量を確かめてください。";
            Changed?.Invoke();
            return;
        }
        (Result, Files) = ("", []);
        Begin("準備しています");
        preparing = folder;
        var (values, prompt, problem) = (new Dictionary<string, object>(Values), "", "");
        // ファイルがネットの上（OneDriveなど）にあると、写すのに時間がかかる。画面が固まらないよう、裏で行う。
        try { prompt = await Task.Run(() => folder.Prompt(Skill.Fields, values)); }
        catch (Exception error) when (error is SkillException or IOException or UnauthorizedAccessException) { problem = error.Message; }
        if (preparing != folder) { folder.CleanUp(); return; }
        preparing = null;
        if (problem == "") { Launch(claude, folder, prompt); return; }
        folder.CleanUp();
        Warning = problem;
        Move(new Phase.Form());
    }

    void Launch(string claude, RunFolder folder, string prompt)
    {
        this.folder = folder;
        ClaudeSession? next = null;
        next = new ClaudeSession(claude, Skill, folder, ClaudeCommand.CleanEnvironment(home), post, item => { if (session == next) Receive(item); });
        Perform(Skill.Before, log =>
        {
            session = next;
            next.Start(prompt + (Skill.Before.Count > 0 ? folder.Prepared(log) : ""));
        });
    }

    /// アプリ自身の処理を動かす。失敗したら、その理由を出して終わる。
    async void Perform(IReadOnlyList<Step> list, Action<string> next)
    {
        if (folder == null) return;
        var log = "";
        if (list.Count > 0)
        {
            var runner = steps = new StepRunner(StepRunner.Folders(home), ClaudeCommand.CleanEnvironment(home), post);
            runner.OnLabel = label => { (Activity, Draft) = (label, ""); Changed?.Invoke(); };
            runner.OnLine = line => { Draft = line; Changed?.Invoke(); };
            var outcome = await runner.Run(list, folder.Work, Skill.Fields, Values);
            if (steps != runner) return;
            steps = null;
            if (outcome.Failure != null) { Fail(outcome.Failure); return; }
            log = outcome.Log;
        }
        try { next(log); }
        catch (Exception error) when (error is IOException or InvalidOperationException or System.ComponentModel.Win32Exception) { Fail(error.Message); }
    }

    public void FollowUp(string text)
    {
        text = text.Trim();
        if (Phase is not Phase.Done || session == null || text == "") return;
        Begin("直しています");
        session.Send($"{text}\n\n直したあとの成果の全文を、返答に書いてください。");
    }

    public void Answer(string id, IReadOnlyDictionary<string, string> answers) { Begin("続けています"); session?.Answer(id, answers); }
    public void Permit(string id, string? host) { Begin("続けています"); session?.Allow(id, host); }
    public void Refuse(string id) { Begin("続けています"); session?.Deny(id); }

    public async void Cancel()
    {
        if (!IsWorking || delivering) return;
        if (preparing != null) { Back(); return; }
        if (steps != null)
        {
            steps.Cancel();
            steps = null;
            Interrupted();
            return;
        }
        if (session is not { } current) return;
        Begin("中止しています");
        cancelling = true;
        current.Interrupt();
        // 応答がないときは、待たせずに終わらせる。
        await Task.Delay(5000);
        if (session != current || !IsWorking || !cancelling) return;
        End();
        Interrupted();
    }

    /// 入力を残したまま、最初の画面に戻る。
    public void Back() { End(); Move(new Phase.Form()); }

    /// 入力も消して、最初からやり直す。
    public void Reset() { Values = Initial(Skill); Warning = null; Back(); }

    /// 裏で動いているものを終わらせ、複製を片づける。結果は残る。
    public void End()
    {
        preparing = null;
        steps?.Cancel();
        steps = null;
        session?.Stop();
        session = null;
        // 写している途中なら、終わってから片づける。
        if (!delivering) folder?.CleanUp();
        delivering = false;
        folder = null;
    }

    void Begin(string label)
    {
        (Activity, Draft, Notice, cancelling, StartedAt) = (label, "", null, false, DateTime.Now);
        Move(new Phase.Running());
    }

    void Move(Phase phase) { Phase = phase; Changed?.Invoke(); }

    /// 前の結果があれば、そこに戻る。
    void Interrupted() { if (Result == "") Back(); else Move(new Phase.Done()); }

    void Receive(SessionEvent item)
    {
        // 中止を押したあとに届いた途中経過は、出さない。
        if (item is SessionEvent.Activity or SessionEvent.Text or SessionEvent.Asked or SessionEvent.Permission) { if (cancelling) return; }
        else cancelling = false;
        switch (item)
        {
            case SessionEvent.Activity activity: (Activity, Draft) = (activity.Label, ""); Changed?.Invoke(); break;
            case SessionEvent.Text text: Draft += text.Value; Changed?.Invoke(); break;
            case SessionEvent.Asked asked: Move(new Phase.Asking(asked.Id, asked.Questions)); OnAttention?.Invoke(); break;
            case SessionEvent.Permission ask: Move(new Phase.Permitting(ask.Id, ask.Title, ask.Detail, ask.Remember)); OnAttention?.Invoke(); break;
            case SessionEvent.Finished finished: Perform(Skill.After, _ => Deliver(finished.Value)); break;
            case SessionEvent.Interrupted: Interrupted(); break;
            case SessionEvent.SignedOut or SessionEvent.Outdated:
                End();
                Interrupted();
                OnMissing?.Invoke(item is SessionEvent.SignedOut ? Need.Login : Need.Claude);
                break;
            case SessionEvent.Closed: session = null; Changed?.Invoke(); break;
            case SessionEvent.Limit limit:
                var when = limit.Reset is { } time ? $"{time.LocalDateTime:M/d H:mm}ごろに、また使えるようになります。" : "しばらくしてから、もう一度試してください。";
                Stop("いまは、Claudeを使える量の上限に達しています。\n" + when);
                break;
            case SessionEvent.Failed failed: Fail(failed.Reason); break;
        }
    }

    /// できたファイルを「ダウンロード」に入れる。大きいこともあるので、裏で行う。
    async void Deliver(string text)
    {
        if (folder is not { } current) return;
        (Activity, Draft, delivering) = ("「ダウンロード」に入れています", "", true);
        Changed?.Invoke();
        IReadOnlyList<string>? made = null;
        try { made = await Task.Run(current.Deliver); } catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
        if (folder != current) { current.CleanUp(); return; }
        delivering = false;
        Delivered = made != null;
        Files = made ?? current.Outputs();
        Result = text;
        current.Keep(text);
        Move(new Phase.Done());
        OnAttention?.Invoke();
    }

    void Fail(string reason) => Stop(reason, "うまくいきませんでした。もう一度試してください。\n\n");

    void Stop(string reason, string advice = "")
    {
        // できていた結果は、直しに失敗しても残す。
        if (Result != "")
        {
            Notice = "直せませんでした。下は、直す前の結果です。\n" + reason;
            Move(new Phase.Done());
            return;
        }
        End();
        Move(new Phase.Failed(advice + reason));
    }
}

/// 使い始める前の状態。
public abstract record Gate
{
    public sealed record Checking : Gate;
    public sealed record Needed(IReadOnlyList<Need> Needs) : Gate;
    public sealed record Preparing(Need Need, string Detail) : Gate;
    public sealed record Failed(string Reason) : Gate;
    public sealed record Ready : Gate;
}

/// アプリ全体の状態。1つのアプリは、1つのスキルだけを持つ。
public sealed class AppModel
{
    public Gate Gate { get; private set; } = new Gate.Checking();
    public RunModel Run { get; }
    public event Action? Changed;
    /// 準備が終わったとき。ブラウザから、アプリに戻す。
    public Action? OnPrepared;
    /// 決まった場所に入れて、そちらを開き直したとき。
    public Action? OnMoved;

    readonly Func<Setup> makeSetup;
    Setup? setup;
    bool updating;
    /// 動かしてみてわかった、足りないもの。調べただけでは「足りている」に見えるので、用意が済むまで覚えておく。
    Need? missing;

    public AppModel(RunModel run, Func<Setup> makeSetup)
    {
        (Run, this.makeSetup) = (run, makeSetup);
        run.OnMissing = need => _ = Check(need);
    }

    void Move(Gate gate) { Gate = gate; Changed?.Invoke(); }

    /// 思わぬことが起きても、「確かめています」のまま止まらず、やり直せるようにする。
    async Task Safely(Func<Task> work)
    {
        try { await work(); }
        catch (Exception error) { setup = null; Move(new Gate.Failed("うまくいきませんでした。もう一度試してください。\n\n" + error.Message)); }
    }

    async Task<(List<Need> Needs, string? Problem)> Needs(Setup setup)
    {
        var (needs, problem) = await setup.Needs();
        if (missing is { } need && !needs.Contains(need)) { if (need == Need.Claude) needs.Insert(0, need); else needs.Add(need); }
        return (needs, problem);
    }

    /// 足りないものがあるかを確かめる。
    public Task Check(Need? found = null) => Safely(async () =>
    {
        missing = found ?? missing;
        Move(new Gate.Checking());
        var setup = makeSetup();
        var (needs, problem) = await Needs(setup);
        if (problem != null) Move(new Gate.Failed(problem));
        // アプリの入れ替えだけなら、聞かずに進める。
        else if (needs is [Need.App]) await Start(needs, false);
        else if (needs.Count > 0) Move(new Gate.Needed(needs));
        else if (setup.ToolsAreOld) await Start([Need.Tools], true);
        else Move(new Gate.Ready());
    });

    /// 足りないものを確かめ直してから用意する。前に途中で止まっていても、続きから進む。
    public Task Prepare() => Safely(async () =>
    {
        setup?.Cancel();
        setup = null; // 止めたほうの後始末が、新しいほうの画面を変えないように。
        var checking = new Gate.Checking();
        Move(checking);
        var (needs, problem) = await Needs(makeSetup());
        if (!ReferenceEquals(Gate, checking)) return;
        // 入っているのに答えない `claude` は、入れ直す。
        if (problem != null && !needs.Contains(Need.Claude)) needs.Insert(needs.Contains(Need.App) ? 1 : 0, Need.Claude);
        await Start(needs, false);
    });

    /// `updating` は、アプリが新しくなったときの道具の入れ直し。失敗しても、今ある道具で使い始められる。
    async Task Start(IReadOnlyList<Need> needs, bool updating)
    {
        var current = setup = makeSetup();
        this.updating = updating;
        var failure = await current.Run(needs, (need, detail) => Move(new Gate.Preparing(need, detail)));
        if (setup != current) return;
        setup = null;
        if (current.Moved) { OnMoved?.Invoke(); return; }
        OnPrepared?.Invoke();
        if (failure != null && !updating) { Move(new Gate.Failed(failure)); return; }
        if (!updating) missing = null;
        // 入れ直しただけのときは、ログインが要るかがまだわからない。
        if (needs.Contains(Need.Claude) && !needs.Contains(Need.Login)) await Check(); else Move(new Gate.Ready());
    }

    public void StopPreparing()
    {
        setup?.Cancel();
        setup = null;
        // 入れ直しをやめたときは、今ある道具のまま使い始める。
        if (updating) Move(new Gate.Ready()); else _ = Check();
    }

    public void End()
    {
        setup?.Cancel();
        setup = null;
        Run.End();
    }
}
