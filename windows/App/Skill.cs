using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace SkillShell;

public sealed class SkillException(string message) : Exception(message);

public enum FieldKind { Text, Line, Choice, Toggle, Files }

/// 入力欄ひとつ分の定義。
public sealed record Field(string Id, FieldKind Type, string Label)
{
    public string? Help { get; init; }
    public string? Placeholder { get; init; }
    public bool Required { get; init; }
    public string[] Options { get; init; } = [];
    public string? Initial { get; init; }
    public string[]? Extensions { get; init; }
    /// ファイルをいくつも入れられるか。
    public bool Multiple { get; init; } = true;
    /// AIに複製を渡すか。false なら、AIには名前だけを伝える。
    public bool Copy { get; init; } = true;
}

/// AIの前後に、アプリ自身が動かす決まった処理。
public sealed record Step(string Label, string[] Run);

/// スキル1つ分の定義。Mac版と同じ `SKILL.md` と `app.json` を読む。
public sealed class Skill
{
    public string Id { get; }
    public string Folder { get; }
    public string Title { get; }
    public string Summary { get; }
    public string Color { get; }
    public string Button { get; }
    public string Version { get; }
    public IReadOnlyList<Field> Fields { get; }
    public IReadOnlySet<string> Uses { get; }
    public string? Model { get; }
    public IReadOnlyList<string> FollowUps { get; }
    public IReadOnlyList<Step> Before { get; }
    public IReadOnlyList<Step> After { get; }
    public string? Setup { get; }

    public IReadOnlyList<string> Tools => Before.Concat(After).Select(step => step.Run[0]).Distinct().Order(StringComparer.Ordinal).ToList();

    /// 同じフォルダ名なら同じアプリの更新として扱い、保存場所も引き継ぐ。
    public string AppId => Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(Id)))[..12];

    /// ファイルやフォルダの名前に使える形の題名。
    public string FileTitle => Names.Safe(Title);

    public Skill(string folder)
    {
        Folder = Path.GetFullPath(folder);
        Id = Path.GetFileName(Path.TrimEndingDirectorySeparator(Folder));
        string source;
        try { source = File.ReadAllText(Path.Combine(Folder, "SKILL.md")); }
        catch (IOException) { throw new SkillException("SKILL.md が見つからないか、読めません。"); }
        var header = Frontmatter(source);
        var app = new JsonObject();
        var manifest = Path.Combine(Folder, "app.json");
        try
        {
            if (File.Exists(manifest)) app = JsonNode.Parse(File.ReadAllText(manifest)) as JsonObject ?? throw new JsonException();
            Title = Text(app["title"]) ?? header.GetValueOrDefault("name") ?? Id;
            Summary = Text(app["summary"]) ?? header.GetValueOrDefault("description") ?? "";
            Color = Text(app["color"]) ?? "indigo";
            Button = Text(app["button"]) ?? "はじめる";
            Version = Text(app["version"]) ?? "1.0";
            Model = Text(app["model"]);
            Setup = Text(app["setup"]);
            Fields = app["fields"] is JsonArray fields ? fields.Select(node => ReadField(node!)).ToList() : DefaultFields;
            Uses = Strings(app["uses"])?.ToHashSet() ?? [];
            FollowUps = Strings(app["followUps"]) ?? ["もう少し短く", "もう少し詳しく"];
            Before = Steps(app["before"]);
            After = Steps(app["after"]);
        }
        catch (Exception error) when (error is JsonException or InvalidOperationException or NullReferenceException or FormatException)
        {
            throw new SkillException("app.json を読めません。書き方に誤りがあります。");
        }
    }

    /// `app.json` がないスキルに使う、文章とファイルだけの画面。
    static readonly IReadOnlyList<Field> DefaultFields =
    [
        new("request", FieldKind.Text, "お願いしたいこと") { Placeholder = "ここに書いてください" },
        new("files", FieldKind.Files, "ファイル"),
    ];

    static string? Text(JsonNode? node) => node?.GetValue<string>();
    static string[]? Strings(JsonNode? node) => (node as JsonArray)?.Select(item => item!.GetValue<string>()).ToArray();
    static bool Flag(JsonNode? node, bool otherwise) => node?.GetValue<bool>() ?? otherwise;

    static List<Step> Steps(JsonNode? node) =>
        (node as JsonArray)?.Select(step => new Step(Text(step!["label"])!, Strings(step["run"])!)).ToList() ?? [];

    static Field ReadField(JsonNode node) =>
        new(Text(node["id"])!, Enum.Parse<FieldKind>(Text(node["type"])!, ignoreCase: true), Text(node["label"])!)
        {
            Help = Text(node["help"]),
            Placeholder = Text(node["placeholder"]),
            Required = Flag(node["required"], false),
            Options = Strings(node["options"]) ?? [],
            Initial = node["default"] is { } value ? value.GetValueKind() == JsonValueKind.String ? Text(value) : value.ToJsonString() : null,
            Extensions = Strings(node["extensions"])?.Select(name => name.ToLowerInvariant()).ToArray(),
            Multiple = Flag(node["multiple"], true),
            Copy = Flag(node["copy"], true),
        };

    /// 先頭の `---` に挟まれた部分から、名前と説明に必要な範囲だけを読む。
    internal static Dictionary<string, string> Frontmatter(string source)
    {
        var result = new Dictionary<string, string>();
        var lines = source.Replace("\r\n", "\n").Split('\n');
        if (lines[0].Trim() != "---") return result;
        string? block = null;
        foreach (var line in lines.Skip(1))
        {
            if (line.Trim() == "---") break;
            if (line.StartsWith(' ') || line.StartsWith('\t'))
            {
                if (block != null) result[block] = $"{result.GetValueOrDefault(block)} {line.Trim()}".Trim();
                continue;
            }
            block = null;
            var colon = line.IndexOf(':');
            if (colon < 0) continue;
            var (key, value) = (line[..colon].Trim(), line[(colon + 1)..].Trim());
            if (value == "" || value[0] is '>' or '|') { block = key; continue; }
            if (value.Length >= 2 && value[0] is '"' or '\'' && value[^1] == value[0]) value = value[1..^1];
            result[key] = value;
        }
        return result;
    }

    /// アプリに入っているスキルを、読める場所に出す。中身が同じなら、前に出したものを使う。
    public static Skill Bundled(string root)
    {
        var assembly = typeof(Skill).Assembly;
        var names = assembly.GetManifestResourceNames().Where(name => name.StartsWith("skill/")).Order(StringComparer.Ordinal).ToList();
        if (names.Count == 0) throw new SkillException("アプリの中身が壊れています。もう一度受け取ってください。");
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var files = names.Select(name =>
        {
            using var stream = assembly.GetManifestResourceStream(name)!;
            var data = new byte[stream.Length];
            stream.ReadExactly(data);
            // 古い PowerShell は、先頭の印がないと日本語を読み違える。
            if (name.EndsWith(".ps1") && !data.AsSpan().StartsWith(Encoding.UTF8.Preamble)) data = [.. Encoding.UTF8.Preamble, .. data];
            hash.AppendData(Encoding.UTF8.GetBytes(name));
            hash.AppendData(data);
            return (Name: name["skill/".Length..], Data: data);
        }).ToList();
        var id = files[0].Name[..files[0].Name.IndexOf('/')];
        var parent = Path.Combine(root, "Skill");
        var target = Path.Combine(parent, Convert.ToHexStringLower(hash.GetHashAndReset())[..12]);
        if (!Directory.Exists(target))
        {
            var temporary = Path.Combine(parent, Path.GetRandomFileName());
            foreach (var (name, data) in files)
            {
                var path = Path.Combine(temporary, name.Replace('/', Path.DirectorySeparatorChar));
                Directory.CreateDirectory(Path.GetDirectoryName(path)!);
                File.WriteAllBytes(path, data);
            }
            try { Directory.Move(temporary, target); } catch (IOException) when (Directory.Exists(target)) { Directory.Delete(temporary, true); }
        }
        return new Skill(Path.Combine(target, id));
    }
}

public static class Names
{
    /// Windowsで使えない文字を置きかえる。
    public static string Safe(string name)
    {
        var text = Regex.Replace(name, "[\\\\/:*?\"<>|\0-\x1f]", "-").TrimEnd(' ', '.');
        return text.Length > 40 ? text[..40].TrimEnd() : text.Length == 0 ? "-" : text;
    }

    /// 重ならない名前を選ぶ。「報告書.pdf」があれば「報告書 2.pdf」にする。
    public static string Unused(string folder, string name)
    {
        var (stem, extension) = (Path.GetFileNameWithoutExtension(name), Path.GetExtension(name));
        var path = Path.Combine(folder, name);
        for (var number = 2; Path.Exists(path); number++) path = Path.Combine(folder, $"{stem} {number}{extension}");
        return path;
    }
}
