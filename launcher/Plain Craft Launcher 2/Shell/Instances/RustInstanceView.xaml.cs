using System.IO;
using System.Windows;
using System.Windows.Input;
using PCL.Core.App;
using PCL.Core.UI;

namespace PCL;

/// <summary>Rust 版（Horizon）的设置页：启动选项、文件位置和常用文件夹。</summary>
public partial class RustInstanceView : IRefreshable
{
    private bool refreshing;
    private string? versionOf;
    private string? version;

    public RustInstanceView()
    {
        InitializeComponent();
        Loaded += (_, _) =>
        {
            Scroll.ScrollToHome();
            Refresh();
            RustLaunchSession.Changed += ShowPackage;
        };
        // 直接点返回或 Dock 时文本框可能还没失去焦点。
        Unloaded += (_, _) =>
        {
            RustLaunchSession.Changed -= ShowPackage;
            SaveText();
        };
    }

    public void Refresh()
    {
        var settings = RustLaunchSession.Settings;
        var found = RustLaunchSession.Resolve();
        refreshing = true;
        CheckSinglePlayer.Checked = settings.SinglePlayerOnly;
        CheckFullscreen.Checked = settings.Fullscreen;
        TextServer.Text = settings.Server;
        TextWidth.Text = settings.Width.ToString();
        TextHeight.Text = settings.Height.ToString();
        refreshing = false;

        ShowPackage();
        ShowClient(found.Client);
        CardResources.Description = found.Resources ?? "还没有。安装时会用你自己的 26.3 游戏文件生成，也可以选择已经生成好的文件夹。";
        CardGameDir.Description = found.GameDir;
        ResetClient.Visibility = Shown(settings.Client);
        ResetResources.Visibility = Shown(settings.Resources);
        ResetGameDir.Visibility = Shown(settings.GameDir);
    }

    private bool wasBusy;

    private void ShowPackage()
    {
        var busy = RustLaunchSession.IsLaunching;
        var installed = RustPackage.InstalledVersion;
        CardPackage.Description = busy ? $"{RustLaunchSession.Stage}（{RustLaunchSession.Progress ?? 0:P0}）"
            : installed is null ? "没有安装。下载客户端，并用你自己的 Minecraft 文件生成游戏资源。"
            : installed == RustPackage.Version ? $"已安装 {installed}" : $"已安装 {installed}，下次启动时更新到 {RustPackage.Version}";
        BtnInstall.Content = busy ? "取消" : installed is null ? "安装" : "检查并修复";
        BtnInstall.IsEnabled = !RustLaunchSession.IsRunning;
        if (wasBusy == busy) return;
        wasBusy = busy;
        if (!busy) Refresh(); // 刚装好，文件位置已经变了
    }

    private void InstallClick(object sender, RoutedEventArgs e)
    {
        if (RustLaunchSession.IsLaunching) RustLaunchSession.Cancel();
        else RustLaunchSession.Install();
    }

    private static Visibility Shown(string path) => path.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    private async void ShowClient(string? client)
    {
        CardClient.Description = client is null ? "还没有。点上面的“安装”下载，也可以手动选择 horizon-client.exe。"
            : versionOf == client && version is not null ? $"{version}\n{client}" : client;
        if (client is null || versionOf == client) return;
        versionOf = client;
        version = await RustLaunchSession.ReadVersionAsync(client);
        if (versionOf == client) CardClient.Description = version is null ? $"无法读取版本\n{client}" : $"{version}\n{client}";
    }

    private void SettingChanged(object sender, bool user)
    {
        if (refreshing) return;
        RustLaunchSession.Update(settings => settings with
        {
            SinglePlayerOnly = CheckSinglePlayer.Checked == true, Fullscreen = CheckFullscreen.Checked == true
        });
    }

    private void TextLeft(object sender, KeyboardFocusChangedEventArgs e) => SaveText();

    private void TextKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter) SaveText();
    }

    private void SaveText()
    {
        if (refreshing) return;
        RustLaunchSession.Update(settings => settings with
        {
            Server = TextServer.Text.Trim(),
            Width = Size(TextWidth.Text, settings.Width), Height = Size(TextHeight.Text, settings.Height)
        });
        // 无效的数字恢复成当前值。
        TextWidth.Text = RustLaunchSession.Settings.Width.ToString();
        TextHeight.Text = RustLaunchSession.Settings.Height.ToString();
    }

    private static int Size(string text, int current) => int.TryParse(text, out var value) && RustLaunchSession.IsWindowSize(value) ? value : current;

    private static void OpenFolder(string path)
    {
        Directory.CreateDirectory(path);
        Basics.OpenPath(path);
    }

    private void OpenGameDir(object sender, RoutedEventArgs e) => OpenFolder(RustLaunchSession.Resolve().GameDir);
    private void OpenSaves(object sender, RoutedEventArgs e) => OpenFolder(RustLaunchSession.Resolve().Saves);
    private void OpenMods(object sender, RoutedEventArgs e) => OpenFolder(RustLaunchSession.Resolve().Mods);
    private void OpenLogs(object sender, RoutedEventArgs e) => OpenFolder(RustLaunchSession.Resolve().Logs);
    private void OpenCrashReports(object sender, RoutedEventArgs e) => OpenFolder(RustLaunchSession.Resolve().CrashReports);

    private void ChooseClient(object sender, RoutedEventArgs e)
    {
        var dialog = new Microsoft.Win32.OpenFileDialog { Title = "选择 Rust 版客户端", Filter = "horizon-client.exe|horizon-client.exe", CheckFileExists = true };
        if (dialog.ShowDialog(Window.GetWindow(this)) == true) Set(settings => settings with { Client = dialog.FileName });
    }

    private void ChooseResources(object sender, RoutedEventArgs e)
    {
        if (ChooseFolder("选择 horizon-prepare 生成的资源文件夹") is { } folder) Set(settings => settings with { Resources = folder });
    }

    private void ChooseGameDir(object sender, RoutedEventArgs e)
    {
        if (ChooseFolder("选择 Rust 版的游戏文件夹") is { } folder) Set(settings => settings with { GameDir = folder });
    }

    private static string? ChooseFolder(string title) => SystemDialogs.SelectFolder(title) is { Length: > 0 } folder ? folder : null;

    private void ResetClientClick(object sender, RoutedEventArgs e) => Set(settings => settings with { Client = "" });
    private void ResetResourcesClick(object sender, RoutedEventArgs e) => Set(settings => settings with { Resources = "" });
    private void ResetGameDirClick(object sender, RoutedEventArgs e) => Set(settings => settings with { GameDir = "" });

    private void Set(Func<RustSettings, RustSettings> change)
    {
        SaveText();
        RustLaunchSession.Update(change);
        Refresh();
    }
}
