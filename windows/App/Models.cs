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
    public string Activity { get; private set; } = "";
    public string Draft { get; private set; } = "";
    public string Result { get; private set; } = "";
    public IReadOnlyList<string> Files { get; private set; } = [];
    /// できたファイルを「ダウンロード」に入れられたか。
    public bool Delivered { get; private set; }
    public DateTime StartedAt { get; private set; }

    public event Action? Changed;
    public Action? OnSignedOut;

    readonly Storage storage;
    readonly string home;
    readonly Action<Action> post;
    ClaudeSession? session;
    RunFolder? folder;
    StepRunner? steps;
    bool delivering;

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

    public void Start()
    {
        if (Missing != null || IsWorking) return;
        End();
        Warning = null;
        if (ClaudeCommand.Locate(home) is not { } claude) { OnSignedOut?.Invoke(); return; }
        try
        {
            var environment = ClaudeCommand.CleanEnvironment(home);
            var folder = this.folder = new RunFolder(Skill, storage);
            var prompt = folder.Prompt(Skill.Fields, Values);
            ClaudeSession? next = null;
            next = new ClaudeSession(claude, Skill, folder, environment, post, item => { if (session == next) Receive(item); });
            Result = "";
            Files = [];
            Begin("準備しています");
            Perform(Skill.Before, log =>
            {
                session = next;
                next.Start(prompt + (Skill.Before.Count > 0 ? folder.Prepared(log) : ""));
            });
        }
        catch (Exception error) when (error is SkillException or IOException or UnauthorizedAccessException)
        {
            End();
            Warning = error.Message;
            Move(new Phase.Form());
        }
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
        if (steps != null)
        {
            steps.Cancel();
            steps = null;
            Interrupted();
            return;
        }
        if (session is not { } current) return;
        Activity = "中止しています";
        Move(new Phase.Running());
        current.Interrupt();
        // 応答がないときは、待たせずに終わらせる。
        await Task.Delay(5000);
        if (session != current || !IsWorking || Activity != "中止しています") return;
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
        (Activity, Draft, StartedAt) = (label, "", DateTime.Now);
        Move(new Phase.Running());
    }

    void Move(Phase phase) { Phase = phase; Changed?.Invoke(); }

    // 続きを頼めるのは、AIとの会話が残っているときだけ。
    void Interrupted() { if (Result == "" || session == null) Back(); else Move(new Phase.Done()); }

    void Receive(SessionEvent item)
    {
        switch (item)
        {
            case SessionEvent.Activity activity: (Activity, Draft) = (activity.Label, ""); Changed?.Invoke(); break;
            case SessionEvent.Text text: Draft += text.Value; Changed?.Invoke(); break;
            case SessionEvent.Asked asked: Move(new Phase.Asking(asked.Id, asked.Questions)); break;
            case SessionEvent.Permission ask: Move(new Phase.Permitting(ask.Id, ask.Title, ask.Detail, ask.Remember)); break;
            case SessionEvent.Finished finished: Perform(Skill.After, _ => Deliver(finished.Value)); break;
            case SessionEvent.Interrupted: Interrupted(); break;
            case SessionEvent.SignedOut: End(); Move(new Phase.Form()); OnSignedOut?.Invoke(); break;
            case SessionEvent.Limit limit:
                var when = limit.Reset is { } time ? $"{time.LocalDateTime:M/d H:mm}ごろに、また使えるようになります。" : "しばらくしてから、もう一度試してください。";
                End();
                Move(new Phase.Failed("いまは、Claudeを使える量の上限に達しています。\n" + when));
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
    }

    void Fail(string reason)
    {
        End();
        Move(new Phase.Failed("うまくいきませんでした。もう一度試してください。\n\n" + reason));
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
    public Storage Storage { get; }
    public event Action? Changed;
    /// 決まった場所に入れて、そちらを開き直したとき。
    public Action? OnMoved;

    readonly Func<Setup> makeSetup;
    Setup? setup;
    bool updating;

    public AppModel(RunModel run, Storage storage, Func<Setup> makeSetup)
    {
        (Run, Storage, this.makeSetup) = (run, storage, makeSetup);
        run.OnSignedOut = () => _ = Check(signedOut: true);
    }

    void Move(Gate gate) { Gate = gate; Changed?.Invoke(); }

    /// 足りないものがあるかを確かめる。使っている途中でログインが切れたときは `signedOut` を付ける。
    public async Task Check(bool signedOut = false)
    {
        Move(new Gate.Checking());
        var setup = makeSetup();
        var (needs, problem) = await setup.Needs();
        if (problem != null) Move(new Gate.Failed(problem));
        // アプリの入れ替えだけなら、聞かずに進める。
        else if (needs is [Need.App]) await Start(needs, false);
        else if (needs.Count > 0) Move(new Gate.Needed(needs));
        else if (signedOut) Move(new Gate.Needed([Need.Login]));
        else if (setup.ToolsAreOld) await Start([Need.Tools], true);
        else Move(new Gate.Ready());
    }

    /// 足りないものを確かめ直してから用意する。前に途中で止まっていても、続きから進む。
    public async Task Prepare()
    {
        var expired = Gate is Gate.Needed { Needs: [Need.Login] };
        setup?.Cancel();
        var checking = new Gate.Checking();
        Move(checking);
        var (needs, problem) = await makeSetup().Needs();
        if (!ReferenceEquals(Gate, checking)) return;
        if (problem != null) Move(new Gate.Failed(problem));
        else await Start(needs.Count == 0 && expired ? [Need.Login] : needs, false);
    }

    /// `updating` は、アプリが新しくなったときの道具の入れ直し。失敗しても、今ある道具で使い始められる。
    async Task Start(IReadOnlyList<Need> needs, bool updating)
    {
        var current = setup = makeSetup();
        this.updating = updating;
        var failure = await current.Run(needs, (need, detail) => Move(new Gate.Preparing(need, detail)));
        if (setup != current) return;
        setup = null;
        if (current.Moved) { OnMoved?.Invoke(); return; }
        Move(failure != null && !updating ? new Gate.Failed(failure) : new Gate.Ready());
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
