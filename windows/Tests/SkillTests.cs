using Xunit;

namespace SkillShell.Tests;

public class SkillTests : TemporaryFolder
{
    [Fact]
    public void SampleSkillsLoad()
    {
        var folders = Directory.GetDirectories(Path.Combine(Repo, "Skills"));
        Assert.True(folders.Length >= 2);
        foreach (var folder in folders) Assert.NotEqual(Path.GetFileName(folder), new Skill(folder).Title);
    }

    [Fact]
    public void SkillWithoutManifestGetsDefaultScreen()
    {
        var skill = MakeSkill();
        Assert.Equal(("demo", "説明"), (skill.Title, skill.Summary));
        Assert.Equal([FieldKind.Text, FieldKind.Files], skill.Fields.Select(field => field.Type));
        Assert.Empty(skill.Uses);
    }

    [Fact]
    public void FrontmatterForms()
    {
        var header = Skill.Frontmatter("---\r\nname: \"a: b\"\r\ndescription: >-\r\n  一行目\r\n  二行目\r\nmetadata:\r\n  name: 無視\r\n---\r\nname: 本文");
        Assert.Equal(("a: b", "一行目 二行目"), (header["name"], header["description"]));
        Assert.Empty(Skill.Frontmatter("本文だけ"));
    }

    [Fact]
    public void BundledSkillIsUnpackedOnceAndReused()
    {
        var skill = Skill.Bundled(Folder);
        Assert.Equal(File.ReadAllText(Path.Combine(Repo, "Skills", skill.Id, "SKILL.md")), File.ReadAllText(Path.Combine(skill.Folder, "SKILL.md")));
        Assert.Equal(skill.Folder, Skill.Bundled(Folder).Folder);
        Assert.Single(Directory.GetDirectories(At("Skill")));
    }

    [Fact]
    public void AppIdIsStableAndSeparate()
    {
        var (first, again, other) = (MakeSkill("道具"), MakeSkill("道具", """{"title":"別の名前"}"""), MakeSkill("道具2"));
        Assert.Equal(first.AppId, again.AppId);
        Assert.NotEqual(first.AppId, other.AppId);
    }

    [Theory]
    [InlineData("a/b:c?", "a-b-c-")]
    [InlineData("終わり. ", "終わり")]
    [InlineData("", "-")]
    public void NamesAreSafe(string name, string expected) => Assert.Equal(expected, Names.Safe(name));

    [Fact]
    public void AppIsPlacedAndNeverReplacedByAnOlderOne()
    {
        var source = Write("Downloads/受け取った.exe", "新しい中身");
        var place = new AppPlace(source, "要約 '26", At("Programs/x"), At("menu"), At("desktop"));
        Directory.CreateDirectory(At("menu")); Directory.CreateDirectory(At("desktop"));
        Assert.True(place.IsMissing);
        Assert.SkipUnless(OperatingSystem.IsWindows(), "ショートカットは、Windowsだけ。");
        Assert.Null(place.Install());
        Assert.False(place.IsMissing);
        Assert.False(new AppPlace(place.Target, "要約 '26", At("Programs/x"), At("menu"), At("desktop")).IsMissing);
        foreach (var folder in new[] { "menu", "desktop" }) Assert.True(File.Exists(At($"{folder}/要約 '26.lnk")));
        using (File.Open(place.Target, FileMode.Open, FileAccess.Read, FileShare.Read))
        {
            File.WriteAllText(source, "もっと新しい中身");
            Assert.Contains("閉じて", place.Install());
        }
        Assert.Null(place.Install());
        Assert.Equal("もっと新しい中身", File.ReadAllText(place.Target));
        // 本物の実行ファイルで、版の新しいほうを残すことを確かめる。
        var windows = Environment.GetFolderPath(Environment.SpecialFolder.System);
        File.Copy(Path.Combine(windows, "notepad.exe"), place.Target, true);
        File.Copy(Path.Combine(AppContext.BaseDirectory, "fake", "FakeClaude.exe"), source, true);
        Assert.False(place.IsMissing);
    }
}
