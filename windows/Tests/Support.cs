using System.Text;
using System.Text.Json.Nodes;
using Avalonia;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using Avalonia.Threading;
using Xunit;

[assembly: AvaloniaTestApplication(typeof(SkillShell.Tests.TestApp))]

namespace SkillShell.Tests;

public static class TestApp
{
    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<App>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false });
}

/// テストごとに、空のホームと保存場所を作る。
public abstract class TemporaryFolder : IDisposable
{
    protected string Folder { get; } = Path.Combine(Path.GetTempPath(), "SkillShellTests-" + Guid.NewGuid().ToString("N")[..8]);
    /// 空白と日本語を含む名前でも動くことを、いつも確かめる。
    protected string Home => At("山田 太郎");
    protected string Bin => At("山田 太郎/.local/bin");
    protected Storage Storage => new(At("storage"), At("Downloads"));
    protected static readonly string Repo = FindRepo();
    protected static string Exe => OperatingSystem.IsWindows() ? ".exe" : "";

    protected TemporaryFolder() => Directory.CreateDirectory(Home);

    public virtual void Dispose()
    {
        GC.SuppressFinalize(this);
        Remove(Folder);
    }

    /// 止めたばかりのプログラムを、Windowsがまだ放していないことがある。
    protected static void Remove(string folder)
    {
        for (var count = 0; Directory.Exists(folder); count++)
        {
            try { Directory.Delete(folder, true); } catch (Exception error) when (count < 50 && error is IOException or UnauthorizedAccessException) { Thread.Sleep(100); }
        }
    }

    static string FindRepo()
    {
        var folder = AppContext.BaseDirectory;
        while (!Directory.Exists(Path.Combine(folder, "Skills"))) folder = Path.GetDirectoryName(folder)!;
        return folder;
    }

    protected string At(string path) => Path.Combine(Folder, path.Replace('/', Path.DirectorySeparatorChar));

    protected string Write(string path, string text) => Write(path, new UTF8Encoding(false).GetBytes(text));

    protected string Write(string path, byte[] data)
    {
        var file = At(path);
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        File.WriteAllBytes(file, data);
        return file;
    }

    protected Skill MakeSkill(string id = "demo", string? app = null)
    {
        Write($"skills/{id}/SKILL.md", $"---\nname: {id}\ndescription: 説明\n---\n本文\n");
        if (app != null) Write($"skills/{id}/app.json", app);
        return new Skill(At($"skills/{id}"));
    }

    protected const string Ready = """
        next
        say {"type":"control_response","response":{"subtype":"success","request_id":"init","response":{"commands":[{"name":"compact"},{"name":"skillapp:real-name"}]}}}
        next

        """;

    /// 偽のプログラムを、決まった場所に置く。
    protected void PlaceFake(string name, string steps, string? folder = null)
    {
        folder ??= Bin;
        Directory.CreateDirectory(folder);
        foreach (var file in Directory.GetFiles(Path.Combine(AppContext.BaseDirectory, "fake")))
        {
            var target = Path.GetFileName(file) == "FakeClaude" + Exe ? name + Exe : Path.GetFileName(file);
            File.Copy(file, Path.Combine(folder, target), true);
        }
        Write($"山田 太郎/{name}.steps", steps);
    }

    protected static void Post(Action work) => Dispatcher.UIThread.Post(work);

    protected RunModel Model(Skill skill, string steps)
    {
        PlaceFake("claude", steps);
        return new RunModel(skill, Storage, Home, Post);
    }

    protected List<JsonNode> Log() => File.ReadAllLines(Path.Combine(Home, "log")).Select(line => JsonNode.Parse(line)!).ToList();

    protected static async Task Until(Func<bool> done, Func<object?> state, int seconds = 15)
    {
        for (var limit = DateTime.Now.AddSeconds(seconds); !done(); await Task.Delay(20))
            if (DateTime.Now > limit) Assert.Fail($"時間切れ：{state()}");
    }

    protected static Task Until(RunModel run, Func<Phase, bool> done, int seconds = 15) => Until(() => done(run.Phase), () => $"{run.Phase} {run.Activity} {run.Warning}", seconds);

    /// 動かしたプログラムの番号を受け取り、消えるまで待つ。
    protected async Task<int> Pid()
    {
        var file = Path.Combine(Home, "pid");
        string Text() { try { return File.ReadAllText(file); } catch (IOException) { return ""; } }
        await Until(() => Text().EndsWith('\n'), () => "番号が届かない");
        return int.Parse(Text().Trim().TrimStart('\uFEFF'));
    }

    protected static Task Gone(int pid) => Until(() =>
    {
        try { using var process = System.Diagnostics.Process.GetProcessById(pid); return process.HasExited; } catch (ArgumentException) { return true; }
    }, () => $"{pid} が残っている");
}
