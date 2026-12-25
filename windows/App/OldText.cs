using System.IO.Compression;
using System.Text;
using System.Text.RegularExpressions;
using System.Xml.Linq;

namespace SkillShell;

/// Windowsなどで作った古い形式のテキストを、AIが読めるUTF-8にする。
static partial class OldText
{
    public static readonly HashSet<string> Types = ["txt", "text", "md", "csv", "tsv", "log", "srt", "vtt"];

    static OldText() => Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);

    /// UTF-8に直した中身。直さなくてよいときと、形式がわからないときは null。
    public static byte[]? Utf8(byte[] data) => Decode(data) is { } text ? new UTF8Encoding(false).GetBytes(text) : null;

    static string? Decode(byte[] data)
    {
        if (data.AsSpan().StartsWith((ReadOnlySpan<byte>)[0xFF, 0xFE])) return Try(data[2..], 1200);
        if (data.AsSpan().StartsWith((ReadOnlySpan<byte>)[0xFE, 0xFF])) return Try(data[2..], 1201);
        // JIS は英数字と同じ範囲の文字だけでできているので、UTF-8より先に見分ける。
        if (data.AsSpan().IndexOf((ReadOnlySpan<byte>)[0x1B, 0x24]) >= 0 && Try(data, 50220) is { } jis) return jis;
        if (Try(data, 65001) != null) return null;
        // 半角カナだけの Shift_JIS は、EUC の漢字としても読めてしまう。かなが出てくるときだけ EUC とみなす。
        if (Try(data, 51932) is { } euc && Kana().IsMatch(euc)) return euc;
        return Try(data, 932);
    }

    static string? Try(byte[] data, int page)
    {
        try { return Encoding.GetEncoding(page, EncoderFallback.ExceptionFallback, DecoderFallback.ExceptionFallback).GetString(data); }
        catch (DecoderFallbackException) { return null; }
    }

    [GeneratedRegex("[\u3041-\u30FA]")]
    private static partial Regex Kana();
}

/// Wordなどの文書から、文章だけを取り出す。
static class WordText
{
    public static readonly HashSet<string> Types = ["docx", "odt"];
    /// 取り出せない古い形式。
    public static readonly HashSet<string> Old = ["doc", "rtf"];

    public static string Read(string path)
    {
        using var zip = ZipFile.OpenRead(path);
        var entry = zip.GetEntry("word/document.xml") ?? zip.GetEntry("content.xml") ?? throw new InvalidDataException();
        using var stream = entry.Open();
        var text = new StringBuilder();
        Walk(XDocument.Load(stream).Root!, text);
        return Regex.Replace(text.ToString(), "\n{3,}", "\n\n").Trim() + "\n";
    }

    static void Walk(XElement element, StringBuilder text)
    {
        switch (element.Name.LocalName)
        {
            case "t" or "span" or "a" when !element.HasElements: text.Append(element.Value); return;
            case "tab": text.Append('\t'); return;
            case "br" or "cr" or "line-break": text.Append('\n'); return;
            case "s": text.Append(' '); return;
            // 消した文字と、欄の計算式は、文章ではない。
            case "del" or "instrText" or "tracked-changes" or "annotation" or "Fallback": return;
        }
        var paragraph = element.Name.LocalName is "p" or "h";
        var odt = element.Name.NamespaceName.Contains("opendocument");
        foreach (var node in element.Nodes())
        {
            if (node is XElement child) Walk(child, text);
            else if (odt && node is XText words && element.Name.LocalName is "p" or "h" or "span" or "a") text.Append(words.Value);
        }
        if (paragraph) text.Append('\n');
    }
}
