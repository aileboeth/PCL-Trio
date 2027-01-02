using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using PCL.Core.App;

namespace PCL;

/// <summary>Rust 版的模组页：开关编在客户端里的模组，添加和删除 .hmod。</summary>
public partial class RustModsView : IRefreshable
{
    private bool wasRunning;

    public RustModsView()
    {
        InitializeComponent();
        Loaded += (_, _) =>
        {
            Scroll.ScrollToHome();
            Refresh();
            RustLaunchSession.Changed += Update;
        };
        Unloaded += (_, _) => RustLaunchSession.Changed -= Update;
    }

    private void Update()
    {
        if (wasRunning != RustLaunchSession.IsRunning) Refresh();
    }

    public void Refresh()
    {
        wasRunning = RustLaunchSession.IsRunning;
        var installation = RustLaunchSession.Resolve();
        var builtIn = RustMods.BuiltIn(installation.Client, installation.GameDir);
        var added = RustMods.Added(installation.GameDir);
        var all = builtIn.Concat(added).ToList();

        // 游戏退出时会把自己记着的开关写回去，开着时改了也会丢。
        TextNote.Text = wasRunning ? $"Minecraft {RustLaunchSession.Settings.Version} 正在运行，关掉游戏后才能改。"
            : $"用于 Minecraft {RustLaunchSession.Settings.Version}（Rust），下次启动生效。把 .hmod 文件拖进窗口就能添加，也可以直接发给朋友。";
        ButtonAdd.IsEnabled = !wasRunning;

        PanAdded.Children.Clear();
        foreach (var mod in added) PanAdded.Children.Add(CreateCard(mod, all, installation.GameDir));
        if (added.Count == 0)
            PanAdded.Children.Add(new SettingsCard { Icon = "lucide/puzzle", Header = "还没有添加模组", Description = "只支持 Rust 版的 .hmod 文件，Java 版的 .jar 不能用。" });
        PanBuiltIn.Children.Clear();
        foreach (var mod in builtIn) PanBuiltIn.Children.Add(CreateCard(mod, all, installation.GameDir));
        HeaderBuiltIn.Visibility = builtIn.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private SettingsCard CreateCard(RustMod mod, IReadOnlyList<RustMod> all, string gameDir)
    {
        var actions = new StackPanel { Orientation = Orientation.Horizontal };
        if (mod.File is not null)
        {
            var remove = new Button { Content = "删除", Margin = new Thickness(0, 0, 12, 0), IsEnabled = !wasRunning };
            remove.SetResourceReference(StyleProperty, "SySubtleButton");
            AutomationProperties.SetAutomationId(remove, $"Remove{mod.Id}");
            remove.Click += (_, _) => Remove(mod, gameDir);
            actions.Children.Add(remove);
        }
        if (mod.Id.Length > 0)
        {
            var toggle = new SymbioCheck { IsEnabled = !wasRunning && mod.CanSwitch };
            toggle.SetResourceReference(StyleProperty, "SyToggleSwitch");
            toggle.Checked = mod.On;
            AutomationProperties.SetAutomationId(toggle, $"Switch{mod.Id}");
            AutomationProperties.SetName(toggle, mod.Name);
            toggle.Change += (_, _) => Switch(mod, all, toggle.Checked == true, gameDir);
            actions.Children.Add(toggle);
        }
        var notes = new List<string> { mod.Description };
        if (!mod.CanSwitch && mod.File is null) notes.Add("这个客户端里的关不干净，更新 Rust 版后才能关。");
        if (mod.Needs.Count > 0) notes.Add("需要 " + string.Join("、", mod.Needs.Select(RustMods.DisplayName)) + "。");
        var picture = Picture(mod.Icon);
        return new SettingsCard
        {
            Icon = picture is null ? "lucide/puzzle" : "", Picture = picture, Action = actions,
            Header = mod.Version.Length > 0 ? $"{mod.Name}  {mod.Version}" : mod.Name, Description = string.Join("", notes)
        };
    }

    private static ImageSource? Picture(byte[]? bytes)
    {
        if (bytes is null) return null;
        try
        {
            var image = new BitmapImage();
            image.BeginInit();
            image.CacheOption = BitmapCacheOption.OnLoad;
            image.DecodePixelWidth = 84;
            image.StreamSource = new MemoryStream(bytes);
            image.EndInit();
            image.Freeze();
            return image;
        }
        catch (Exception ex) when (ex is NotSupportedException or FileFormatException or IOException or ArgumentException)
        {
            return null;
        }
    }

    private void Switch(RustMod mod, IReadOnlyList<RustMod> all, bool on, string gameDir)
    {
        Try("没能改变模组的开关", () =>
        {
            var others = RustMods.Switch(gameDir, all, mod.Id, on);
            if (others.Count == 0) return;
            HintService.Hint($"一起{(on ? "打开" : "关闭")}了 {string.Join("、", others.Select(RustMods.DisplayName))}", HintType.Info);
            Refresh();
        });
    }

    private void Remove(RustMod mod, string gameDir)
    {
        if (ModMain.MyMsgBox($"将删除 {mod.Name}。\n它的设置会留着，以后再添加时还在。", "删除模组", "删除", "取消", isWarn: true) != 1) return;
        Try("没能删除模组", () => RustMods.Remove(mod, gameDir));
        Refresh();
    }

    private void ChooseFiles(object sender, RoutedEventArgs e)
    {
        var dialog = new Microsoft.Win32.OpenFileDialog { Title = "选择 Rust 版模组", Filter = "Rust 版模组 (*.hmod)|*.hmod", CheckFileExists = true, Multiselect = true };
        if (dialog.ShowDialog(Window.GetWindow(this)) == true) Add(dialog.FileNames);
    }

    internal void Add(IReadOnlyList<string> files)
    {
        AddFiles(files);
        Refresh();
    }

    /// <summary>返回是否至少添加了一个。</summary>
    internal static bool AddFiles(IReadOnlyList<string> files)
    {
        if (RustLaunchSession.IsRunning)
        {
            HintService.Hint("Rust 版正在运行，关掉游戏后再添加模组", HintType.Error);
            return false;
        }
        var installation = RustLaunchSession.Resolve();
        var added = new List<string>();
        foreach (var file in files)
            try
            {
                added.Add(RustMods.Add(file, installation.Client, installation.GameDir));
            }
            catch (InvalidDataException ex)
            {
                HintService.Hint(ex.Message, HintType.Error);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                ModBase.Log(ex, $"没能添加 {Path.GetFileName(file)}", ModBase.LogLevel.Hint);
            }
        if (added.Count > 0) HintService.Hint($"已添加 {string.Join("、", added)}，下次启动生效", HintType.Success);
        return added.Count > 0;
    }

    private static void Try(string failure, Action action)
    {
        try
        {
            action();
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ModBase.Log(ex, failure, ModBase.LogLevel.Hint);
        }
    }

    private void OpenFolder(object sender, RoutedEventArgs e)
    {
        var folder = RustLaunchSession.Resolve().Mods;
        Directory.CreateDirectory(folder);
        Basics.OpenPath(folder);
    }
}