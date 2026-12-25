using System.Runtime.InteropServices;
using System.Text.Json.Nodes;

namespace SkillShell;

public abstract record Decision
{
    public sealed record Allow : Decision;
    public sealed record Deny(string Reason) : Decision;
    public sealed record Ask(string Title, string Detail, string? Remember) : Decision;
}

/// AIが道具を使う許可を求めてきたときの判断。
/// 使う人に聞くのは、その人が見て判断できることだけにする。答えが決まっているものは、聞かずに断る。
public sealed class PermissionPolicy(string work, IReadOnlyList<string> readable, IReadOnlySet<string> uses)
{
    /// この実行中に許可されたサイト。
    public HashSet<string> AllowedHosts { get; } = [];

    public Decision Decide(string tool, JsonNode? input)
    {
        string? Get(string key) => input?[key] is JsonValue value && value.TryGetValue(out string? text) ? text : null;
        switch (tool)
        {
            case "Write" or "Edit":
                return Get("file_path") is { } target && Contains(work, target)
                    ? new Decision.Allow() : new Decision.Deny("作業フォルダの外には保存できません。作業フォルダに保存してください。");
            case "Read" or "Glob" or "Grep":
                return (Get("file_path") ?? Get("path")) is not { } path || readable.Prepend(work).Any(folder => Contains(folder, path))
                    ? new Decision.Allow() : new Decision.Deny("渡されたファイル以外は読めません。");
            case "WebSearch" when uses.Contains("web"):
                return new Decision.Allow();
            case "WebFetch" when uses.Contains("web"):
                if (!Uri.TryCreate(Get("url"), UriKind.Absolute, out var url) || url.Scheme is not ("http" or "https"))
                    return new Decision.Deny("このアドレスは開けません。");
                return AllowedHosts.Contains(url.Host) ? new Decision.Allow()
                    : new Decision.Ask($"「{url.Host}」のページを読んでもよいですか？", url.OriginalString, url.Host);
            case "Bash" or "PowerShell" when uses.Contains("commands"):
                var (command, purpose) = (Get("command") ?? "", Get("description") ?? "");
                return new Decision.Ask("このPCで処理を実行してもよいですか？", purpose == "" ? command : $"{purpose}\n\n{command}", null);
            default:
                return new Decision.Deny("この操作は、このアプリでは使えません。");
        }
    }

    /// リンクや `..` をたどった実際の場所で比べる。まだないファイルは、ある所までさかのぼる。
    internal static bool Contains(string folder, string path)
    {
        if (path.StartsWith('~')) return false; // ホームの下のこと。
        try
        {
            var (inside, target) = (Real(folder), Real(Path.Combine(folder, path)));
            var compare = OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal;
            return target.Equals(inside, compare) || target.StartsWith(inside + Path.DirectorySeparatorChar, compare);
        }
        catch (Exception error) when (error is IOException or ArgumentException or UnauthorizedAccessException or NotSupportedException) { return false; }
    }

    internal static string Real(string path)
    {
        var rest = "";
        for (var existing = Path.GetFullPath(path); ;)
        {
            // リンク先がないリンクも、リンクとして扱う（たどれないので、使わせない）。
            if (new FileInfo(existing).LinkTarget != null && !Path.Exists(existing)) throw new IOException();
            if (Path.Exists(existing)) return Path.TrimEndingDirectorySeparator(Resolve(existing)) + rest;
            rest = Path.DirectorySeparatorChar + Path.GetFileName(existing) + rest;
            existing = Path.GetDirectoryName(existing) ?? throw new IOException();
        }
    }

    static string Resolve(string path)
    {
        if (!OperatingSystem.IsWindows())
        {
            var found = realpath(path, 0);
            if (found == 0) throw new IOException();
            try { return Marshal.PtrToStringUTF8(found)!; } finally { free(found); }
        }
        // 短い名前（YAMADA~1）や、途中のリンクも、実際の場所に直る。
        using var handle = CreateFileW(path, 0, 7, 0, 3, 0x02000000, 0);
        if (handle.IsInvalid) throw new IOException();
        var buffer = new char[32768];
        var length = GetFinalPathNameByHandleW(handle, buffer, buffer.Length, 0);
        if (length <= 0 || length >= buffer.Length) throw new IOException();
        var result = new string(buffer, 0, length);
        return result.StartsWith(@"\\?\UNC\") ? @"\\" + result[8..] : result.StartsWith(@"\\?\") ? result[4..] : result;
    }

    [DllImport("libc", CharSet = CharSet.Ansi)] static extern nint realpath([MarshalAs(UnmanagedType.LPUTF8Str)] string path, nint buffer);
    [DllImport("libc")] static extern void free(nint pointer);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern Microsoft.Win32.SafeHandles.SafeFileHandle CreateFileW(string name, uint access, uint share, nint security, uint mode, uint flags, nint template);
    [DllImport("kernel32", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern int GetFinalPathNameByHandleW(Microsoft.Win32.SafeHandles.SafeFileHandle file, [Out] char[] path, int size, uint flags);
}
