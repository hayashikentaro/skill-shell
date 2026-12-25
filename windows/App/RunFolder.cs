using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json.Nodes;

namespace SkillShell;

/// アプリごとの保存場所。ほかのアプリの結果とは混ざらない。
public sealed record Storage(string Root, string Downloads)
{
    public string Runs => Path.Combine(Root, "Runs");

    public static Storage For(string appId) =>
        new(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SkillShell", appId), DownloadsFolder());

    /// 「ダウンロード」は、別のドライブに移している人もいるので、Windowsに聞く。
    static string DownloadsFolder()
    {
        if (OperatingSystem.IsWindows() && SHGetKnownFolderPath(new Guid("374DE290-123F-4565-9164-39C4925E467B"), 0, 0, out var pointer) == 0)
        {
            try { return Marshal.PtrToStringUni(pointer)!; } finally { Marshal.FreeCoTaskMem(pointer); }
        }
        return Path.Combine(ClaudeCommand.Home, "Downloads");
    }

    [DllImport("shell32")] static extern int SHGetKnownFolderPath([MarshalAs(UnmanagedType.LPStruct)] Guid id, uint flags, nint token, out nint path);
}

/// 1回の実行に使う専用フォルダ。元のファイルには触らせず、複製だけを渡す。
///
///     <日時 スキル名>/
///       作業/        AIが読み書きできる場所
///         入力/      渡されたファイルの複製
///       plugin/      スキルの複製（読み取り用）
///       結果.txt     最後に表示した文章
public sealed class RunFolder
{
    public const string PluginName = "skillapp", InputName = "入力";

    public string Root { get; }
    public string Work { get; }
    public string Plugin { get; }
    public string Skills => Path.Combine(Plugin, "skills");
    string Input => Path.Combine(Work, InputName);

    readonly string downloads;
    readonly Dictionary<string, Stamp> copies = [];
    readonly Dictionary<string, (string Target, Stamp Stamp)> delivered = [];

    readonly record struct Stamp(long Size, DateTime Modified)
    {
        public static Stamp? Of(string path) => new FileInfo(path) is { Exists: true } file ? new Stamp(file.Length, file.LastWriteTimeUtc) : null;
    }

    public RunFolder(Skill skill, Storage storage)
    {
        downloads = storage.Downloads;
        Directory.CreateDirectory(storage.Runs);
        // Windowsでは場所の長さに限りがあるので、名前は短くする。
        Root = Names.Unused(storage.Runs, $"{DateTime.Now:yyyy-MM-dd HHmmss} {skill.FileTitle[..Math.Min(20, skill.FileTitle.Length)].TrimEnd()}");
        Work = Path.Combine(Root, "作業");
        Plugin = Path.Combine(Root, "plugin");
        Directory.CreateDirectory(Work);
        Directory.CreateDirectory(Path.Combine(Plugin, ".claude-plugin"));
        File.WriteAllText(Path.Combine(Plugin, ".claude-plugin", "plugin.json"),
            new JsonObject { ["name"] = PluginName, ["version"] = "1.0.0", ["description"] = "Skill Shell" }.ToJsonString());
        CopyFolder(skill.Folder, Path.Combine(Skills, skill.Id));
    }

    static void CopyFolder(string source, string target)
    {
        Directory.CreateDirectory(target);
        foreach (var file in Directory.GetFiles(source)) File.Copy(file, Path.Combine(target, Path.GetFileName(file)));
        foreach (var folder in Directory.GetDirectories(source)) CopyFolder(folder, Path.Combine(target, Path.GetFileName(folder)));
    }

    /// 入力をまとめて、スキルに渡す文章にする。ファイルはここで複製する。
    public string Prompt(IEnumerable<Field> fields, IReadOnlyDictionary<string, object> values)
    {
        var parts = new List<string>();
        foreach (var field in fields)
        {
            var body = values.GetValueOrDefault(field.Id) switch
            {
                string text when text.Trim() != "" => text.Trim(),
                bool flag => flag ? "はい" : "いいえ",
                IReadOnlyList<string> { Count: > 0 } files when !field.Copy =>
                    string.Join("\n", files.Select(file => $"- {Path.GetFileName(file)}（名前だけ。中身は渡していません）")),
                IReadOnlyList<string> { Count: > 0 } files => string.Join("\n", files.Select(file => $"- {InputName}/{Path.GetFileName(CopyIn(file))}")),
                _ => null,
            };
            if (body != null) parts.Add($"■ {field.Label}\n{body}");
        }
        return parts.Count == 0 ? "入力はありません。" : "以下は、使う人が画面で入力した内容です。\n\n" + string.Join("\n\n", parts);
    }

    /// AIの前に動かした処理の結果を、スキルに渡す文章にする。
    public string Prepared(string log)
    {
        var names = Outputs().Select(file => $"- {Path.GetFileName(file)}").ToList();
        // 場所は使う人に見せないので、AIにも伝えない。
        log = log.Replace(PermissionPolicy.Real(Work), "作業フォルダ").Replace(Work, "作業フォルダ");
        if (log.Length > 4000) log = log[^4000..];
        return (names.Count == 0 ? "" : "\n\n■ 用意されたファイル\n" + string.Join("\n", names)) + (log == "" ? "" : "\n\n■ 用意したときのお知らせ\n" + log);
    }

    string CopyIn(string source)
    {
        var name = Path.GetFileName(source);
        var type = Extension(source);
        Directory.CreateDirectory(Input);
        var target = Names.Unused(Input, name);
        try
        {
            File.Copy(source, target);
            File.SetAttributes(target, FileAttributes.Normal);
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException)
        {
            throw new SkillException($"「{name}」を読み込めませんでした。ほかのアプリで開いていたら、閉じてから試してください。");
        }
        if (OldText.Types.Contains(type) && OldText.Utf8(File.ReadAllBytes(target)) is { } text) File.WriteAllBytes(target, text);
        copies[target] = Stamp.Of(target)!.Value;
        if (!WordText.Types.Contains(type)) return target;

        // Word形式はAIがそのままでは読めないため、文章だけを取り出して渡す。
        var plain = Names.Unused(Input, Path.GetFileName(target) + ".txt");
        try { File.WriteAllText(plain, WordText.Read(target)); }
        catch (Exception error) when (error is InvalidDataException or System.Xml.XmlException or IOException)
        {
            throw new SkillException($"「{name}」から文章を取り出せませんでした。PDFにしてから入れてみてください。");
        }
        copies[plain] = Stamp.Of(plain)!.Value;
        return plain;
    }

    static string Extension(string path) => Path.GetExtension(path).TrimStart('.').ToLowerInvariant();

    static readonly Dictionary<string, string> Unreadable = new()
    {
        ["xlsx"] = "Excel", ["xls"] = "Excel", ["pptx"] = "PowerPoint", ["ppt"] = "PowerPoint",
        ["numbers"] = "Numbers", ["key"] = "Keynote", ["pages"] = "Pages",
    };

    /// 渡しても読めないファイルを、実行前に断る。使えるときは null。
    public static string? Reject(string path, Field field, IReadOnlySet<string> uses)
    {
        var (name, type) = (Path.GetFileName(path), Extension(path));
        if (Directory.Exists(path)) return $"「{name}」はフォルダです。中のファイルを選んでください。";
        if (type == "lnk") return $"「{name}」はショートカットです。元のファイルを選んでください。";
        if (field.Copy && WordText.Old.Contains(type)) return $"「{name}」は古い形式です。Wordで開き、「名前を付けて保存」で「Word 文書（.docx）」にしてから入れてください。";
        if (field.Extensions is { } allowed && !allowed.Contains(type)) return $"「{name}」は使えません。使える種類：{string.Join("、", allowed.Except(WordText.Old))}";
        if (field.Extensions == null && !uses.Contains("commands") && Unreadable.TryGetValue(type, out var app)) return $"「{name}」は読めません。{app}でPDFにしてから入れてください。";
        return File.Exists(path) ? null : $"「{name}」が見つかりません。";
    }

    /// できあがったファイル。入力の複製は、中身が変わったものだけを含める。
    public IReadOnlyList<string> Outputs() =>
        !Directory.Exists(Work) ? [] : Directory.EnumerateFiles(Work, "*", new EnumerationOptions { RecurseSubdirectories = true, AttributesToSkip = FileAttributes.Hidden })
            .Where(file => !Path.GetRelativePath(Work, file).Split(Path.DirectorySeparatorChar).Any(part => part.StartsWith('.')))
            .Where(file => !copies.TryGetValue(file, out var stamp) || Stamp.Of(file) != stamp)
            .Order(StringComparer.CurrentCulture).ToList();

    /// できたファイルを「ダウンロード」に入れ、入れた先を返す。
    /// 直しでできた新しい版は、前に入れたものと置き換える。使う人のファイルや、使う人が変えたものは上書きしない。
    public IReadOnlyList<string> Deliver()
    {
        Directory.CreateDirectory(downloads);
        return Outputs().Select(source =>
        {
            var reusable = delivered.TryGetValue(source, out var previous) && (!Path.Exists(previous.Target) || Stamp.Of(previous.Target) == previous.Stamp);
            var target = reusable ? previous.Target : Names.Unused(downloads, Path.GetFileName(source));
            // 写し終えてから名前を付ける。途中で止まっても、壊れたファイルを見せない。
            var temporary = Path.Combine(downloads, "." + Guid.NewGuid().ToString("N"));
            try
            {
                File.Copy(source, temporary);
                try { File.Move(temporary, target, overwrite: reusable); }
                // 前の版を開いたままのときは、別の名前で入れる。
                catch (Exception error) when (reusable && error is IOException or UnauthorizedAccessException)
                {
                    target = Names.Unused(downloads, Path.GetFileName(source));
                    File.Move(temporary, target);
                }
            }
            finally { File.Delete(temporary); }
            delivered[source] = (target, Stamp.Of(target)!.Value);
            return target;
        }).ToList();
    }

    public void Keep(string text) => Quietly(() => File.WriteAllText(Path.Combine(Root, "結果.txt"), text, new UTF8Encoding(true)));

    /// 自分で作った複製だけを片づける。結果と、変更されたファイルは残す。
    public void CleanUp()
    {
        foreach (var (file, stamp) in copies) if (Stamp.Of(file) == stamp) Quietly(() => File.Delete(file));
        copies.Clear();
        Quietly(() => Directory.Delete(Plugin, true));
        foreach (var folder in new[] { Input, Work, Root })
            Quietly(() => { if (Directory.Exists(folder) && !Directory.EnumerateFileSystemEntries(folder).Any()) Directory.Delete(folder); });
    }

    static void Quietly(Action work)
    {
        try { work(); } catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }
}
