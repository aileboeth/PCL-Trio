using System.IO;
using System.Windows;
using System.Windows.Controls;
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
            RustLaunchSession.Changed += ShowVersions;
            RustCatalog.Refresh(ShowVersions);
        };
        // 直接点返回或 Dock 时文本框可能还没失去焦点。
        Unloaded += (_, _) =>
        {
            RustLaunchSession.Changed -= ShowVersions;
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

        ShowVersions();
        ShowClient(found.Client);
        CardResources.Description = found.Resources ?? "还没有。安装时会用你自己的 Minecraft 文件生成，也可以选择已经生成好的文件夹。";
        CardGameDir.Description = found.GameDir;
        ResetClient.Visibility = Shown(settings.Client);
        ResetResources.Visibility = Shown(settings.Resources);
        ResetGameDir.Visibility = Shown(settings.GameDir);
    }

    private bool wasBusy;
    private string shown = "";

    /// <summary>每个版本一张卡片。内容没变时不重建，安装进度只改正在安装的那一张。</summary>
    private void ShowVersions()
    {
        var busy = RustLaunchSession.IsLaunching;
        var selected = RustLaunchSession.Settings.Version;
        var packages = RustCatalog.Versions.Select(version => new RustPackage(version)).ToList();
        var state = $"{busy} {selected} {RustLaunchSession.IsRunning} " + string.Join(" ", packages.Select(package => $"{package.Version.Build}={package.InstalledVersion}"));
        if (state != shown)
        {
            shown = state;
            PanVersions.Children.Clear();
            foreach (var package in packages) PanVersions.Children.Add(CreateCard(package, package.Version.Id == selected, busy));
        }
        if (busy && PanVersions.Children.OfType<SettingsCard>().FirstOrDefault(card => (string)card.Tag == selected) is { } current)
            current.Description = $"{RustLaunchSession.Stage}（{RustLaunchSession.Progress ?? 0:P0}）";
        if (wasBusy == busy) return;
        wasBusy = busy;
        if (!busy) Refresh(); // 刚装好，文件位置已经变了
    }

    private SettingsCard CreateCard(RustPackage package, bool selected, bool busy)
    {
        var version = package.Version;
        var installed = package.InstalledVersion;
        var status = installed is null ? $"没有安装 · 下载 {version.Size / 1048576.0:N0} MB"
            : installed == version.Build ? $"已安装 {installed}" : $"已安装 {installed}，下次启动时更新到 {version.Build}";
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        // 安装、修复和删除都会动文件，游戏开着时不行；切换随时可以。
        void Add(string text, string style, Action click, bool files)
        {
            var button = new Button { Content = text, Margin = new Thickness(actions.Children.Count == 0 ? 0 : 8, 0, 0, 0), IsEnabled = !files || !RustLaunchSession.IsRunning };
            button.SetResourceReference(StyleProperty, style);
            System.Windows.Automation.AutomationProperties.SetAutomationId(button, $"Rust{version.Id}{text}");
            button.Click += (_, _) => click();
            actions.Children.Add(button);
        }
        if (busy)
        {
            if (selected) Add("取消", "SyButton", RustLaunchSession.Cancel, false);
        }
        else
        {
            if (installed is not null) Add("删除", "SySubtleButton", () => Uninstall(package), true);
            if (installed is not null && selected) Add("检查并修复", "SyButton", () => RustLaunchSession.Install(version.Id), true);
            if (installed is null)
                Add("安装", "SyAccentButton", () =>
                {
                    SaveText();
                    RustLaunchSession.Install(version.Id);
                    Refresh();
                }, true);
            else if (!selected) Add("使用", "SyAccentButton", () => Choose(version.Id), false);
        }
        return new SettingsCard
        {
            Tag = version.Id, Icon = selected ? "lucide/circle-check" : "lucide/box",
            Header = $"Minecraft {version.Id}" + (!selected ? "" : installed is null ? "（已选择）" : "（正在使用）"),
            Description = version.Description.Length > 0 ? $"{status}\n{version.Description}" : status, Action = actions
        };
    }

    private void Choose(string id)
    {
        if (RustLaunchSession.Settings.Version == id) return;
        SaveText();
        RustLaunchSession.Select(id);
        Refresh();
    }

    private void Uninstall(RustPackage package)
    {
        if (ModMain.MyMsgBox($"将删除 Minecraft {package.Version.Id} 的 Rust 版客户端和游戏资源，约 1 GB。\n世界、设置和模组在游戏文件夹里，不会删除。",
                "删除 Rust 版", "删除", "取消", isWarn: true) != 1) return;
        try
        {
            package.Uninstall();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ModBase.Log(ex, "没有全部删除", ModBase.LogLevel.Hint);
        }
        Refresh();
    }

    private static Visibility Shown(string path) => path.Length > 0 ? Visibility.Visible : Visibility.Collapsed;

    private async void ShowClient(string? client)
    {
        CardClient.Description = client is null ? "还没有。在上面的版本列表里安装，也可以手动选择 horizon-client.exe。"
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
    private void OpenMods(object sender, RoutedEventArgs e) => ModMain.frmMain.PageChange(FormMain.PageType.RustMods);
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
