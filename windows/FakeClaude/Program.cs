// テスト用の、偽の `claude` と道具。名前を変えて置き、ホームの「<名前>.steps」に書いた順に動く。
using System.Text;
using System.Text.RegularExpressions;

var utf8 = new UTF8Encoding(false);
var input = new StreamReader(Console.OpenStandardInput(), utf8);
var output = new StreamWriter(Console.OpenStandardOutput(), utf8) { AutoFlush = true };
var error = new StreamWriter(Console.OpenStandardError(), utf8) { AutoFlush = true };
var home = Environment.GetEnvironmentVariable(OperatingSystem.IsWindows() ? "USERPROFILE" : "HOME")!;
var name = Path.GetFileNameWithoutExtension(Environment.ProcessPath)!;
string At(string file) => Path.Combine(home, file);

if (args is ["auth", var act, ..])
{
    // ログインは、本物と同じく設定の場所に残る。
    var signed = Path.Combine(Environment.GetEnvironmentVariable("CLAUDE_CONFIG_DIR") ?? home, "signed");
    if (act == "status") output.WriteLine(File.Exists(signed) ? """{"loggedIn":true}""" : """{"loggedIn":false}""");
    else
    {
        File.AppendAllText(At("order"), "login\n");
        if (File.Exists(At("wait"))) Thread.Sleep(30_000);
        if (!File.Exists(At("refuse"))) File.WriteAllText(signed, "");
    }
    return 0;
}

File.AppendAllText(At(name + ".calls"), string.Join("\u001f", args).ReplaceLineEndings(" ") + "\n");
File.WriteAllLines(At("env"), Environment.GetEnvironmentVariables().Keys.Cast<string>());
foreach (var step in File.ReadAllLines(At(name + ".steps")))
{
    var line = step;
    // 「before|」のように始まる行は、最初の引数が同じときだけ動く。
    if (Regex.Match(line, "^([a-z]+)\\|") is { Success: true } only)
    {
        if (args.ElementAtOrDefault(0) != only.Groups[1].Value) continue;
        line = line[only.Length..];
    }
    var (verb, rest) = line.IndexOf(' ') is > 0 and var space ? (line[..space], line[(space + 1)..]) : (line, "");
    switch (verb)
    {
        case "next":
            if (input.ReadLine() is not { } received) return 0;
            File.AppendAllText(At("log"), received + "\n");
            break;
        case "say": output.WriteLine(rest.Replace("{cwd}", Environment.CurrentDirectory)); break;
        case "raw": output.Write(Regex.Unescape(rest)); break;
        case "err": error.WriteLine(rest); break;
        case "file": File.WriteAllText(rest[..rest.IndexOf('=')] is "{last}" ? args[^1] : rest[..rest.IndexOf('=')], rest[(rest.IndexOf('=') + 1)..]); break;
        case "sleep": File.WriteAllText(At("pid"), Environment.ProcessId + "\n"); Thread.Sleep(30_000); break;
        case "exit": return int.Parse(rest);
    }
}
return 0;
