using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Styling;
using Avalonia.Themes.Fluent;
using Avalonia.Threading;

namespace SkillShell;

static class Program
{
    [STAThread]
    static void Main(string[] arguments) => BuildAvaloniaApp().StartWithClassicDesktopLifetime(arguments);

    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App>().UsePlatformDetect();
}

public sealed class App : Application
{
    public override void Initialize()
    {
        Styles.Add(new FluentTheme());
        RequestedThemeVariant = ThemeVariant.Default;
    }

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop) desktop.MainWindow = Open(desktop.Args?.Contains(AppPlace.Continue) == true);
        base.OnFrameworkInitializationCompleted();
    }

    static MainWindow Open(bool prepare)
    {
        static void Post(Action work) => Dispatcher.UIThread.Post(work);
        try
        {
            // 取り出す場所はアプリごとに分けたいが、名前は取り出すまでわからないので、共通の場所を使う。
            var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "SkillShell");
            var skill = Skill.Bundled(root);
            var storage = Storage.For(skill.AppId);
            var place = AppPlace.Current(skill);
            var model = new AppModel(new RunModel(skill, storage, ClaudeCommand.Home, Post), storage,
                () => new Setup(skill, storage, ClaudeCommand.Home, Post, place: place));
            var window = new MainWindow(model);
            window.Opened += (_, _) => _ = prepare ? model.Prepare() : model.Check();
            return window;
        }
        catch (Exception error) when (error is SkillException or IOException or UnauthorizedAccessException)
        {
            return new MainWindow(error.Message);
        }
    }
}
