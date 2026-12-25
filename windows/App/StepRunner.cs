using System.Diagnostics;
using System.Text.RegularExpressions;

namespace SkillShell;

/// AIの前後に、アプリ自身が動かす決まった処理を、順に動かす。通知は `post` の中で届く。
public sealed partial class StepRunner(IReadOnlyList<string> folders, IReadOnlyDictionary<string, string> environment, Action<Action> post)
{
    public Action<string>? OnLabel, OnLine;
    readonly List<string> log = [];
    Process? process;
    string lastPlain = "";
    bool cancelled;

    public static IReadOnlyList<string> Folders(string home) => OperatingSystem.IsWindows()
        ? [Path.Combine(home, ".local", "bin")] : [Path.Combine(home, ".local/bin"), "/opt/homebrew/bin", "/usr/local/bin"];

    /// 道具の場所。Windowsでは、実行ファイルか PowerShell のスクリプト。
    public static string? Find(IReadOnlyList<string> folders, string name)
    {
        string[] names = OperatingSystem.IsWindows() ? [name + ".exe", name + ".ps1"] : [name];
        return folders.SelectMany(folder => names.Select(file => Path.Combine(folder, file))).FirstOrDefault(File.Exists);
    }

    /// `null` は成功。失敗したときは、その理由。
    public async Task<(string? Failure, string Log)> Run(IReadOnlyList<Step> steps, string work, IReadOnlyList<Field> fields, IReadOnlyDictionary<string, object> values)
    {
        foreach (var step in steps)
        {
            if (Find(folders, step.Run[0]) is not { } tool) return ($"このアプリに必要な「{step.Run[0]}」が、このPCに入っていません。", "");
            post(() => { if (!cancelled) OnLabel?.Invoke(step.Label); });
            if (await Start(tool, Fill(step, work, fields, values), work) is { } failure) return (failure, "");
            if (cancelled) return ("", "");
        }
        lock (log) return (null, string.Join("\n", log));
    }

    /// 止める。以後、通知は届かない。
    public void Cancel()
    {
        cancelled = true;
        ClaudeCommand.Kill(process);
    }

    /// `{work}` は作業フォルダ、`{欄のid}` は選ばれたファイル、`{欄のid.name}` は拡張子を除いた名前。
    internal static List<string> Fill(Step step, string work, IReadOnlyList<Field> fields, IReadOnlyDictionary<string, object> values)
    {
        var table = new Dictionary<string, string> { ["{work}"] = work };
        foreach (var field in fields)
            if (values.GetValueOrDefault(field.Id) is IReadOnlyList<string> { Count: > 0 } files)
            {
                table[$"{{{field.Id}}}"] = files[0];
                table[$"{{{field.Id}.name}}"] = Path.GetFileNameWithoutExtension(files[0]);
            }
        return step.Run.Skip(1).Select(argument => Placeholder().Replace(argument, match => table.GetValueOrDefault(match.Value, match.Value))).ToList();
    }

    /// PowerShell に渡す引数。何も指定しないと、日本語の表示が別の文字コードで届く。
    public static string[] PowerShell(string command) =>
        ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", "[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false; " + command];

    /// PowerShell は、曲がった引用符も、引用符として読む。
    internal static string Quote(string text) => $"'{Regex.Replace(text, "['\u2018-\u201B]", "$0$0")}'";

    public async Task<string?> Start(string tool, IReadOnlyList<string> arguments, string work)
    {
        var first = log.Count;
        var script = tool.EndsWith(".ps1", StringComparison.OrdinalIgnoreCase);
        var name = Path.GetFileNameWithoutExtension(tool);
        process = ClaudeCommand.Prepare(script ? "powershell.exe" : tool,
            script ? PowerShell($"& {Quote(tool)} {string.Join(' ', arguments.Select(Quote))}; exit $LASTEXITCODE") : arguments, work, environment);
        try { process.Start(); }
        catch (System.ComponentModel.Win32Exception error) { return $"「{name}」を動かせませんでした。{error.Message}"; }
        process.StandardInput.Close();
        await Task.WhenAll(Read(process.StandardOutput), Read(process.StandardError));
        await process.WaitForExitAsync();
        // 途中経過が、結果より後に届いて画面を戻さないよう、届け終わるのを待つ。
        var delivered = new TaskCompletionSource();
        post(delivered.SetResult);
        await delivered.Task;
        if (process.ExitCode == 0) return null;
        lock (log)
        {
            var detail = string.Join("\n", log.Skip(first).TakeLast(6));
            return detail == "" ? $"「{name}」が途中で終わりました。" : detail;
        }
    }

    /// 進み具合の表示は、改行せずに同じ行を書き直すことがある。ReadLine は、行頭に戻る文字でも区切る。
    async Task Read(StreamReader reader)
    {
        while (await reader.ReadLineAsync() is { } line) Line(line.Trim());
    }

    void Line(string text)
    {
        if (text == "") return;
        string? shown = null;
        lock (log)
        {
            if (Percent().Match(text) is { Success: true } bar) shown = $"{lastPlain} {bar.Value[..^1]}";
            else
            {
                lastPlain = text;
                log.Add(text);
                // 道具の案内文は使う人には難しいことがあるので、「…」で終わる途中経過だけを見せる。
                if (text.EndsWith('…')) shown = text;
            }
        }
        if (shown != null) post(() => { if (!cancelled) OnLine?.Invoke(shown); });
    }

    [GeneratedRegex(@"\{[^}]*\}")] private static partial Regex Placeholder();
    [GeneratedRegex(@"\d+%\|")] private static partial Regex Percent();
}
