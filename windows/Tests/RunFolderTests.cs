using System.IO.Compression;
using System.Text;
using Xunit;

namespace SkillShell.Tests;

public class RunFolderTests : TemporaryFolder
{
    static Field Files(params string[]? extensions) => new("f", FieldKind.Files, "資料") { Extensions = extensions is { Length: > 0 } ? extensions : null };
    static Dictionary<string, object> With(params string[] files) => new() { ["f"] = files.ToList() };
    static HashSet<string> NamesOf(IEnumerable<string> files) => files.Select(file => Path.GetFileName(file)).ToHashSet();

    [Fact]
    public void PromptCopiesFilesAndKeepsOriginals()
    {
        var skill = MakeSkill();
        var (first, second) = (Write("a/memo.txt", "一"), Write("b/memo.txt", "二"));
        var run = new RunFolder(skill, Storage);
        var prompt = run.Prompt(skill.Fields, new Dictionary<string, object> { ["request"] = " お願い ", ["files"] = new List<string> { first, second } });
        Assert.Contains("■ お願いしたいこと\nお願い", prompt);
        Assert.Contains("- 入力/memo.txt\n- 入力/memo 2.txt", prompt);
        Assert.Empty(run.Outputs());

        File.WriteAllText(Path.Combine(run.Work, "入力", "memo.txt"), "変更後の文章");
        File.WriteAllText(Path.Combine(run.Work, "まとめ.md"), "成果");
        Assert.Equal(["memo.txt", "まとめ.md"], NamesOf(run.Outputs()));
        Assert.Equal("一", File.ReadAllText(first));

        run.CleanUp();
        Assert.Equal(["memo.txt", "まとめ.md"], NamesOf(run.Outputs()));
        Assert.False(File.Exists(Path.Combine(run.Work, "入力", "memo 2.txt")));
        Assert.False(Directory.Exists(run.Plugin));
        Assert.True(File.Exists(second));
    }

    [Fact]
    public void DeliveryNeverOverwritesTheUsersFiles()
    {
        var run = new RunFolder(MakeSkill(), Storage);
        string Place(string text) { File.WriteAllText(Path.Combine(run.Work, "完成.txt"), text); return run.Deliver()[0]; }
        var own = Write("Downloads/完成.txt", "使う人のファイル");
        var first = Place("1回目");
        Assert.Equal("完成 2.txt", Path.GetFileName(first));
        Assert.Equal(first, Place("直した2回目"));
        Assert.Equal("直した2回目", File.ReadAllText(first));
        File.WriteAllText(first, "使う人が書き足した");
        var third = Place("さらに直した3回目");
        Assert.Equal("完成 3.txt", Path.GetFileName(third));
        File.Delete(third);
        Assert.Equal(third, Place("4回目"));
        Assert.Equal("使う人のファイル", File.ReadAllText(own));
        Assert.Equal("使う人が書き足した", File.ReadAllText(first));
        Assert.Equal(["完成.txt", "完成 2.txt", "完成 3.txt"], NamesOf(Directory.GetFiles(Storage.Downloads)));
    }

    [Fact]
    public void AnOpenedFileIsNotReplaced()
    {
        Assert.SkipUnless(OperatingSystem.IsWindows(), "開いているファイルを守るのは、Windowsだけの動き。");
        var run = new RunFolder(MakeSkill(), Storage);
        var made = Path.Combine(run.Work, "完成.txt");
        File.WriteAllText(made, "1回目");
        var first = run.Deliver()[0];
        using var opened = File.Open(first, FileMode.Open, FileAccess.Read, FileShare.Read);
        File.WriteAllText(made, "2回目です");
        Assert.Equal("完成 2.txt", Path.GetFileName(run.Deliver()[0]));
        Assert.Equal(2, Directory.GetFiles(Storage.Downloads).Length);
    }

    [Fact]
    public void CleanUpRemovesEmptyRunButKeepsText()
    {
        var skill = MakeSkill();
        var empty = new RunFolder(skill, Storage);
        empty.CleanUp();
        Assert.False(Directory.Exists(empty.Root));
        var kept = new RunFolder(skill, Storage);
        kept.Keep("結果");
        kept.CleanUp();
        Assert.Equal(["結果.txt"], NamesOf(Directory.GetFileSystemEntries(kept.Root)));
    }

    string Zip(string name, string entry, string xml)
    {
        using var zip = ZipFile.Open(At(name), ZipArchiveMode.Create);
        using var writer = new StreamWriter(zip.CreateEntry(entry).Open());
        writer.Write(xml);
        return At(name);
    }

    [Fact]
    public void WordFileBecomesText()
    {
        var word = Zip("案内.docx", "word/document.xml", """
            <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006"><w:body>
              <w:p><w:r><w:t>会議は</w:t></w:r><w:del><w:r><w:delText>27日</w:delText></w:r></w:del><w:ins><w:r><w:t xml:space="preserve">12月28日 </w:t></w:r></w:ins><w:r><w:t>です。</w:t><w:br/><w:t>場所は会議室</w:t></w:r></w:p>
              <w:tbl><w:tr><w:tc><w:p><w:r><w:t>持ち物</w:t><w:tab/><w:t>軍手</w:t></w:r></w:p></w:tc></w:tr></w:tbl>
              <w:p><w:r><mc:AlternateContent><mc:Choice><w:p><w:r><w:t>囲み</w:t></w:r></w:p></mc:Choice><mc:Fallback><w:p><w:r><w:t>囲み</w:t></w:r></w:p></mc:Fallback></mc:AlternateContent></w:r></w:p>
            </w:body></w:document>
            """);
        var open = Zip("案内.odt", "content.xml", """
            <office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"><office:body><office:text>
              <text:h>題</text:h><text:p>会議は<text:span>12月<text:s/>28日</text:span>です。</text:p></office:text></office:body></office:document-content>
            """);
        var run = new RunFolder(MakeSkill(), Storage);
        var prompt = run.Prompt([Files()], With(word, open));
        Assert.Contains("- 入力/案内.docx.txt\n- 入力/案内.odt.txt", prompt);
        string Read(string name) => File.ReadAllText(Path.Combine(run.Work, "入力", name));
        Assert.Equal("会議は12月28日 です。\n場所は会議室\n持ち物\t軍手\n囲み\n", Read("案内.docx.txt"));
        Assert.Equal("題\n会議は12月 28日です。\n", Read("案内.odt.txt"));
        Assert.Empty(run.Outputs());

        var broken = Assert.Throws<SkillException>(() => run.Prompt([Files()], With(Write("壊れた.docx", "x"))));
        Assert.Contains("PDF", broken.Message);
        Assert.Contains(".docx", RunFolder.Reject(Write("古い.doc", "x"), Files("pdf", "docx", "doc"), new HashSet<string>()));
    }

    [Fact]
    public void OldTextBecomesUtf8()
    {
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        const string text = "おはようございます。大掃除は12月30日、㈱山田の髙橋さんが担当です。①軍手\r\n", plain = "おはようございます。大掃除は12月30日です。\n";
        byte[] In(int page, string words) => [.. Encoding.GetEncoding(page).GetPreamble(), .. Encoding.GetEncoding(page).GetBytes(words)];
        (string Name, byte[] Data, string Expected)[] cases =
        [
            ("windows.txt", In(932, text), text), ("表.CSV", In(932, text), text), ("半角.txt", [0xB1, 0xB2, 0xB3, 0xB4], "ｱｲｳｴ"),
            ("euc.txt", In(51932, plain), plain), ("jis.txt", In(50220, plain), plain), ("utf16.txt", In(1200, text), text), ("utf16be.txt", In(1201, text), text),
            ("utf8.txt", Encoding.UTF8.GetBytes(text), text), ("bom.txt", In(65001, text), text), ("英語.md", "hello"u8.ToArray(), "hello"), ("空.txt", [], ""),
        ];
        var sources = cases.Select(item => Write(item.Name, item.Data)).ToArray();
        File.SetAttributes(sources[0], FileAttributes.ReadOnly);
        var run = new RunFolder(MakeSkill(), Storage);
        run.Prompt([Files()], With(sources));
        foreach (var ((name, data, expected), source) in cases.Zip(sources))
        {
            Assert.Equal(expected, File.ReadAllText(Path.Combine(run.Work, "入力", name)));
            Assert.Equal(data, File.ReadAllBytes(source));
        }
        Assert.Empty(run.Outputs());
        File.SetAttributes(sources[0], FileAttributes.Normal);

        byte[] broken = [0x89, 0x50, 0xFF, 0xFE, 0x82];
        run.Prompt([Files()], With(Write("写真.png", broken)));
        Assert.Equal(broken, File.ReadAllBytes(Path.Combine(run.Work, "入力", "写真.png")));
        Assert.Null(OldText.Utf8([0x82, 0xA0, 0x82]));
    }

    [Fact]
    public void RejectExplainsUnreadableFiles()
    {
        var (excel, text) = (Write("表.xlsx", ""), Write("a.txt", ""));
        HashSet<string> none = [], commands = ["commands"];
        Assert.Contains("ExcelでPDF", RunFolder.Reject(excel, Files(), none));
        Assert.Null(RunFolder.Reject(excel, Files(), commands));
        Assert.Null(RunFolder.Reject(text, Files(), none));
        Assert.Contains("pdf", RunFolder.Reject(text, Files("pdf"), none));
        Assert.Contains("フォルダ", RunFolder.Reject(Folder, Files(), none));
        Assert.Contains("ショートカット", RunFolder.Reject(Write("a.lnk", ""), Files("pdf"), commands));
    }

    [Fact]
    public void PolicyKeepsFilesInside()
    {
        Write("work/a.txt", ""); Write("skills/x.md", ""); Write("secret/s.txt", "");
        var (work, skills) = (At("work"), At("skills"));
        if (OperatingSystem.IsWindows()) // 管理者でなくても作れる種類のリンク。
            System.Diagnostics.Process.Start("cmd.exe", $"/c mklink /J \"{Path.Combine(work, "link")}\" \"{At("secret")}\"").WaitForExit();
        else Directory.CreateSymbolicLink(Path.Combine(work, "link"), At("secret"));
        Assert.True(File.Exists(Path.Combine(work, "link", "s.txt")));
        var policy = new PermissionPolicy(work, [skills], new HashSet<string>());
        bool Decide(string tool, string path) => policy.Decide(tool, new System.Text.Json.Nodes.JsonObject { ["file_path"] = path }) is Decision.Allow;
        Assert.True(Decide("Write", work + "/新しい/b.txt"));
        Assert.True(Decide("Write", "相対.txt"));
        if (OperatingSystem.IsWindows()) Assert.True(Decide("Write", Path.Combine(work.ToUpperInvariant(), "b.txt")));
        Assert.False(Decide("Write", work + "/../secret/new.txt"));
        Assert.False(Decide("Write", work + "/link/new.txt"));
        Assert.False(Decide("Write", work + "-other/new.txt"));
        Assert.False(Decide("Write", skills + "/x.md"));
        Assert.True(Decide("Read", skills + "/x.md"));
        Assert.False(Decide("Read", At("secret/s.txt")));
        Assert.False(Decide("Write", "~/s.txt"));
        if (OperatingSystem.IsWindows()) Assert.False(Decide("Read", @"\\server\share\s.txt"));
    }

    [Fact]
    public void PolicyAsksOnlyForDeclaredTools()
    {
        System.Text.Json.Nodes.JsonObject Input(string key, string value) => new() { [key] = value, ["description"] = "一覧" };
        var none = new PermissionPolicy(Folder, [], new HashSet<string>());
        foreach (var tool in new[] { "Bash", "PowerShell", "WebSearch", "WebFetch", "mcp__x__y" })
            Assert.IsType<Decision.Deny>(none.Decide(tool, Input("command", "ls")));
        var web = new PermissionPolicy(Folder, [], new HashSet<string> { "web", "commands" });
        Assert.Equal("example.com", Assert.IsType<Decision.Ask>(web.Decide("WebFetch", Input("url", "https://example.com/a"))).Remember);
        web.AllowedHosts.Add("example.com");
        Assert.IsType<Decision.Allow>(web.Decide("WebFetch", Input("url", "https://example.com/b")));
        Assert.IsType<Decision.Deny>(web.Decide("WebFetch", Input("url", "file:///etc/passwd")));
        Assert.Equal("一覧\n\ndir", Assert.IsType<Decision.Ask>(web.Decide("PowerShell", Input("command", "dir"))).Detail);
    }
}
