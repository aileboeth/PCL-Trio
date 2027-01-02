using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using PCL.Core.App;

namespace PCL;

/// <summary>Rust 版（Horizon）的设置，保存在启动器数据目录的 rust.json 中。空路径表示自动查找。</summary>
internal sealed record RustSettings
{
    public string Client { get; init; } = "";
    public string Resources { get; init; } = "";
    public string GameDir { get; init; } = "";
    public string Server { get; init; } = "";
    public int Width { get; init; } = 1280;
    public int Height { get; init; } = 720;
    public bool Fullscreen { get; init; }
    public bool SinglePlayerOnly { get; init; }
    /// <summary>上次关闭启动器时首页停在 Rust 版。</summary>
    public bool Selected { get; init; }
    /// <summary>正在使用的版本；Client、Resources 和 GameDir 是这个版本的。</summary>
    public string Version { get; init; } = RustCatalog.First;
    /// <summary>其他版本自己选过的位置。</summary>
    public Dictionary<string, RustLocations>? Others { get; init; }
}

internal sealed record RustLocations(string Client, string Resources, string GameDir);

/// <summary>实际使用的路径；Client 或 Resources 为 null 表示没有找到。</summary>
internal sealed record RustInstallation(string? Client, string? Resources, string GameDir)
{
    public bool IsReady => Client is not null && Resources is not null;
    public string Logs => Path.Combine(GameDir, "logs");
    public string CrashReports => Path.Combine(GameDir, "crash-reports");
    public string Saves => Path.Combine(GameDir, "saves");
    public string Mods => Path.Combine(GameDir, RustMods.Folder);
}

/// <summary>
///     启动自己编译的 Horizon 客户端（Launch API 0.1.1，见 horizon/docs/api/launch.md）。
/// </summary>
internal static class RustLaunchSession
{
    internal const string HistoryPrefix = "rust:";
    internal static string InstanceName => $"Minecraft {Settings.Version} (Rust)";
    internal const string ClientName = "horizon-client.exe";

    private static readonly string SettingsPath = Path.Combine(Paths.Data, "rust.json");
    private static readonly JsonSerializerOptions JsonOptions = new() { WriteIndented = true };
    private static readonly object Gate = new();

    private static RustSettings? settings;
    private static CancellationTokenSource? cancellation;

    /// <summary>在 UI 线程触发。</summary>
    internal static event Action? Changed;

    internal static bool IsLaunching { get; private set; }
    /// <summary>正在运行的游戏，按账号记录：不同账号可以同时玩，同一个账号不能重复进同一个服务器。</summary>
    private static readonly HashSet<string> Running = [];
    internal static bool IsRunning { get { lock (Running) return Running.Count > 0; } }
    internal static bool IsAccountRunning { get { lock (Running) return Running.Contains(AccountKey); } }
    private static string AccountKey => ModProfile.selectedProfile?.Uuid ?? "";
    internal static string Stage { get; private set; } = "";
    internal static double? Progress { get; private set; }

    /// <summary>正在使用的版本的安装包。</summary>
    internal static RustPackage Package => new(RustCatalog.Find(Settings.Version));

    internal static RustSettings Settings
    {
        get
        {
            lock (Gate)
            {
                if (settings is not null) return settings;
                try
                {
                    if (File.Exists(SettingsPath))
                        settings = JsonSerializer.Deserialize<RustSettings>(File.ReadAllText(SettingsPath));
                }
                catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException)
                {
                    ModBase.Log(ex, "[Rust] 读取 rust.json 失败，使用默认设置", ModBase.LogLevel.Debug);
                }
                return settings = Normalize(settings ?? new RustSettings());
            }
        }
    }

    /// <summary>手工改过的文件里可能有空值或游戏不接受的窗口大小，不能让它们影响启动器打开。</summary>
    private static RustSettings Normalize(RustSettings value) => value with
    {
        Client = value.Client ?? "", Resources = value.Resources ?? "", GameDir = value.GameDir ?? "", Server = value.Server ?? "",
        // 列表里没有的版本不能启动，回到第一个；它自己的位置设置不能留给别的版本用。
        Version = value.Version is { Length: > 0 } id && RustCatalog.Contains(id) ? id : RustCatalog.First,
        Others = value.Others?.Where(item => item.Value is not null).ToDictionary(item => item.Key,
            item => new RustLocations(item.Value.Client ?? "", item.Value.Resources ?? "", item.Value.GameDir ?? "")),
        Width = IsWindowSize(value.Width) ? value.Width : 1280, Height = IsWindowSize(value.Height) ? value.Height : 720
    };

    /// <summary>换一个版本。每个版本有自己的客户端、资源和游戏文件夹。</summary>
    internal static void Select(string id)
    {
        if (IsLaunching || !RustCatalog.Contains(id)) return;
        Update(settings => Switch(settings, id));
    }

    internal static RustSettings Switch(RustSettings settings, string id)
    {
        if (settings.Version == id) return settings;
        var others = new Dictionary<string, RustLocations>(settings.Others ?? [])
        {
            [settings.Version] = new(settings.Client, settings.Resources, settings.GameDir)
        };
        others.Remove(id, out var next);
        return settings with
        {
            Version = id, Others = others, Client = next?.Client ?? "", Resources = next?.Resources ?? "", GameDir = next?.GameDir ?? ""
        };
    }

    /// <summary>首页的游玩记录里是哪个版本，就换到哪个版本。</summary>
    internal static void SelectFromHistory(string instance)
    {
        var id = RustCatalog.Versions.FirstOrDefault(version => instance == $"{HistoryPrefix}Minecraft {version.Id} (Rust)")?.Id;
        if (id is not null) Select(id);
    }

    internal static bool IsWindowSize(int value) => value is >= 320 and <= 16384;

    internal static void Update(Func<RustSettings, RustSettings> change)
    {
        lock (Gate)
        {
            var next = change(Settings);
            if (next == settings) return;
            settings = next;
            try
            {
                // 先写临时文件，写到一半被关闭也不会留下残缺的设置。
                var temp = SettingsPath + ".tmp";
                File.WriteAllText(temp, JsonSerializer.Serialize(next, JsonOptions));
                File.Move(temp, SettingsPath, true);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                ModBase.Log(ex, "保存 Rust 版设置失败", ModBase.LogLevel.Hint);
            }
        }
        Notify();
    }

    /// <summary>
    ///     查找客户端、资源和游戏目录。没有指定时依次看启动器旁边和上三级目录里的 rust、bin 文件夹，
    ///     这样启动器放在 pcl-trio 的子文件夹里就能直接使用编译好的客户端。
    /// </summary>
    internal static RustInstallation Resolve() => Resolve(Settings, Basics.ExecutableDirectory);

    internal static RustInstallation Resolve(RustSettings current, string launcherDirectory)
    {
        var client = File.Exists(current.Client) ? Path.GetFullPath(current.Client) : null;
        var package = new RustPackage(RustCatalog.Find(current.Version));
        if (current.Version != RustCatalog.First)
        {
            // 后来的版本只用自己文件夹里的，不会误用别的版本。
            var folder = RustPackage.FolderOf(launcherDirectory, current.Version);
            if (client is null && current.Client.Length == 0 && File.Exists(Path.Combine(folder, ClientName))) client = Path.Combine(folder, ClientName);
            var prepared = current.Resources.Length > 0 ? current.Resources : client is null ? "" : Path.Combine(Path.GetDirectoryName(client)!, "resources");
            return new RustInstallation(client,
                prepared.Length > 0 && IsPrepared(prepared) && (current.Resources.Length > 0 || !package.IsManaged(client) || package.HasCompleteResources)
                    ? Path.GetFullPath(prepared) : null,
                current.GameDir.Length > 0 ? Path.GetFullPath(current.GameDir) : Path.Combine(launcherDirectory, "RustGame-" + current.Version));
        }
        if (client is null && current.Client.Length == 0)
        {
            var directory = new DirectoryInfo(launcherDirectory);
            for (var level = 0; level < 4 && directory is not null && client is null; level++, directory = directory.Parent)
                client = new[] { "rust", "bin" }.Select(name => Path.Combine(directory.FullName, name, ClientName))
                    .FirstOrDefault(File.Exists);
        }

        var root = client is null ? null : Path.GetDirectoryName(Path.GetDirectoryName(client));
        string? resources;
        if (current.Resources.Length > 0) resources = IsPrepared(current.Resources) ? Path.GetFullPath(current.Resources) : null;
        else
            resources = client is null ? null : new[]
            {
                Path.Combine(Path.GetDirectoryName(client)!, "resources"),
                Path.Combine(root ?? "", "horizon", ".local", "horizon-client", "26.3")
            }.FirstOrDefault(folder => IsPrepared(folder) && (!package.IsManaged(client) || package.HasCompleteResources));

        var existingHome = root is null ? null : Path.Combine(root, "run", "home");
        var gameDir = current.GameDir.Length > 0 ? Path.GetFullPath(current.GameDir)
            : existingHome is not null && Directory.Exists(existingHome) ? existingHome
            : Path.Combine(launcherDirectory, "RustGame");
        return new RustInstallation(client, resources, gameDir);
    }

    private static bool IsPrepared(string directory) =>
        File.Exists(Path.Combine(directory, "asset-index.json")) && Directory.Exists(Path.Combine(directory, "assets"));

    /// <summary>当前账号能否联机：需要选中正版账号，且没有打开“仅单人”。</summary>
    internal static bool IsOnline =>
        !Settings.SinglePlayerOnly && ModProfile.selectedProfile?.Type == ModLaunch.McLoginType.Ms;

    internal static ProcessStartInfo BuildStartInfo(RustInstallation installation, RustSettings current, bool online)
    {
        var info = new ProcessStartInfo(installation.Client!)
        {
            WorkingDirectory = installation.GameDir,
            UseShellExecute = false,
            CreateNoWindow = true,
            // 只接管标准输入。输出若接到启动器的管道上，启动器先退出时游戏会在下一次打印时崩溃；
            // 日志和崩溃报告游戏自己会写到 --home。
            RedirectStandardInput = online
        };
        if (online) info.StandardInputEncoding = new UTF8Encoding(false);

        void Add(params string[] values)
        {
            foreach (var value in values) info.ArgumentList.Add(value);
        }
        Add("--resources", installation.Resources!, "--game-dir", installation.GameDir, "--home", installation.GameDir);
        Add("--width", current.Width.ToString(), "--height", current.Height.ToString());
        if (current.Fullscreen) Add("--fullscreen");
        if (online)
        {
            Add("--session-stdin");
            if (current.Server.Trim() is { Length: > 0 } server) Add("--quickPlayMultiplayer", server);
        }
        else Add("--developer-single-player");

        info.Environment["HORIZON_HOME"] = installation.GameDir;
        info.Environment.Remove("HORIZON_SESSION_FILE"); // 空值也算一个登录来源，会和仅单人冲突
        info.Environment["HORIZON_TELEMETRY_URL"] = "off";
        info.Environment["HORIZON_NO_DISCORD"] = "1";
        return info;
    }

    internal static string BuildSession(ModLaunch.McLoginResult login) => JsonSerializer.Serialize(new Dictionary<string, string>
    {
        ["name"] = login.Name, ["uuid"] = login.Uuid, ["access_token"] = login.AccessToken, ["user_type"] = "msa"
    });

    /// <summary>需要下载客户端、更新客户端或生成资源。玩家自己选的文件不会去动。</summary>
    internal static bool NeedsInstall(RustSettings current, RustInstallation installation) =>
        installation.Client is null ? current.Client.Length == 0
        : new RustPackage(RustCatalog.Find(current.Version)) is var package && package.IsManaged(installation.Client) &&
          (package.IsOutdated(installation.Client) || (installation.Resources is null && current.Resources.Length == 0));

    /// <summary>开始启动，需要时先安装。没有文件又不能自动安装，或玩家想自己选文件时返回 false，由界面打开设置页。</summary>
    internal static bool Launch()
    {
        if (IsLaunching || IsAccountRunning) return true;
        var installation = Resolve();
        // 另一个账号的游戏还开着时不能替换客户端文件，等都关了再更新。
        var install = !IsRunning && NeedsInstall(Settings, installation);
        if (!installation.IsReady)
        {
            if (!install) return false;
            switch (ConfirmInstall())
            {
                case 2: return false;
                case 3: return true;
            }
        }
        Start(install, true);
        return true;
    }

    /// <summary>只安装或修复，不启动游戏。</summary>
    internal static void Install(string id)
    {
        if (IsLaunching || IsRunning) return;
        var previous = Settings.Version;
        Select(id);
        if (ConfirmInstall(false) == 1) Start(true, false);
        else Select(previous); // 没有安装就不换过去
    }

    private static int ConfirmInstall(bool canChoose = true)
    {
        var choose = canChoose ? "选择已有文件" : "";
        var version = Package.Version;
        if (!version.IsSupported)
        {
            ModMain.MyMsgBox($"Minecraft {version.Id} 的 Rust 版需要更新的 PCL Trio。\n请先在设置里更新启动器，再回来安装。", "请先更新启动器", "知道了");
            return 3;
        }
        if (!RustPackage.SkipOwnerCheck && Settings.Resources.Length == 0 && ModProfile.selectedProfile?.Type != ModLaunch.McLoginType.Ms)
        {
            var choice = ModMain.MyMsgBox("Rust 版的画面和声音来自你自己的 Minecraft Java 版，第一次安装需要登录拥有它的正版账号。\n请点右上角的头像登录，再回来安装。",
                "请先登录正版账号", "知道了", choose);
            return choice == 2 ? 2 : 3;
        }
        var answer = ModMain.MyMsgBox($"将下载 Rust 版客户端（{version.Size / 1048576.0:N0} MB），并用你自己的 Minecraft {version.Id} 文件生成游戏资源。\n" +
            $"当前 .minecraft 文件夹里缺少的游戏文件会从 Mojang 下载（最多约 700 MB），没有 Java {version.Java} 时也会一起下载。\n安装后占用约 1 GB，过程中可以取消，下次会接着做。",
            $"安装 Rust 版 {version.Id}", "安装", canChoose ? choose : "取消", canChoose ? "取消" : "");
        return answer == 1 ? 1 : canChoose && answer == 2 ? 2 : 3;
    }

    private static void Start(bool install, bool launch)
    {
        var online = IsOnline;
        var package = Package;
        var source = new CancellationTokenSource();
        cancellation = source;
        SetStage(install ? "正在准备安装" : online ? "正在登录正版账号" : "正在启动（仅单人）", install ? 0 : online ? .1 : .4);
        ModBase.RunInNewThread(() =>
        {
            if (install && !InstallPackage(package, source, launch) || !launch)
            {
                Release(source);
                return;
            }
            var installation = Resolve();
            BringSettings(installation, Settings.Version);
            EnableNewMods(installation.GameDir);
            Run(installation, Settings, source);
        }, "Rust Launch");
    }

    /// <summary>返回是否可以继续启动。</summary>
    private static bool InstallPackage(RustPackage package, CancellationTokenSource source, bool launch)
    {
        try
        {
            package.Install(Settings.Resources.Length == 0, SetStage, source.Token);
            if (!launch) HintService.Hint("Rust 版已安装好", HintType.Success);
            return true;
        }
        catch (Exception) when (source.IsCancellationRequested)
        {
            HintService.Hint("已取消安装", HintType.Info);
            return false;
        }
        catch (Exception ex)
        {
            // 更新失败但旧的还完整时照样可以玩，例如没有网络。
            if (launch && Resolve().IsReady && package.InstalledVersion is not null)
            {
                ModBase.Log(ex, "[Rust] 更新失败，继续使用已安装的版本", ModBase.LogLevel.Debug);
                HintService.Hint("Rust 版更新失败，先用已安装的版本启动", HintType.Info);
                return true;
            }
            ModBase.Log(ex, "安装 Rust 版失败", ModBase.LogLevel.Msgbox, userSummary: "安装 Rust 版失败：" + ex.Message);
            return false;
        }
    }

    /// <summary>新版本第一次启动时，带上已有版本的按键、画面设置和服务器列表。世界和模组不带：它们只适合自己的版本。</summary>
    internal static void BringSettings(RustInstallation installation, string id)
    {
        var gameDir = installation.GameDir;
        try
        {
            if (File.Exists(Path.Combine(gameDir, "options.txt"))) return;
            // 新版本能读旧版本的设置，反过来不一定，所以只从更旧的里面选最新的。
            var played = RustCatalog.Versions.SkipWhile(version => version.Id != id).Skip(1)
                .Select(version => Resolve(Switch(Settings, version.Id), Basics.ExecutableDirectory))
                .Where(old => File.Exists(Path.Combine(old.GameDir, "options.txt"))).ToList();
            if (played.FirstOrDefault(old => RustMods.BuiltIn(old.Client, old.GameDir).Count > 0) is { } chosen)
                RustMods.BringSwitches(chosen.GameDir, installation.Client, gameDir);
            else RustMods.SetFirstChoice(installation.Client, gameDir);
            if (played.FirstOrDefault()?.GameDir is not { } from) return;
            Directory.CreateDirectory(gameDir);
            // options.txt 最后复制：有它就表示已经带过了。
            foreach (var name in new[] { "horizon-graphics.txt", "servers.dat", "options.txt" })
                if (File.Exists(Path.Combine(from, name)) && !File.Exists(Path.Combine(gameDir, name)))
                    File.Copy(Path.Combine(from, name), Path.Combine(gameDir, name));
            ModBase.Log($"[Rust] 已从 {from} 带来设置");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ModBase.Log(ex, "[Rust] 带来设置失败，使用默认设置", ModBase.LogLevel.Debug);
        }
    }

    private static void EnableNewMods(string gameDir)
    {
        try
        {
            var added = RustMods.EnableNew(gameDir);
            if (added.Count > 0) ModBase.Log($"[Rust] 已打开新放进来的模组：{string.Join("、", added)}");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            ModBase.Log(ex, "[Rust] 没能打开新放进来的模组", ModBase.LogLevel.Debug);
        }
    }

    internal static void Cancel()
    {
        if (!IsLaunching) return;
        cancellation?.Cancel();
        if (ModLaunch.mcLoginMsLoader.State == ModBase.LoadState.Loading) ModLaunch.mcLoginMsLoader.Abort();
    }

    private static void Run(RustInstallation installation, RustSettings current, CancellationTokenSource source)
    {
        var token = source.Token;
        Process? process = null;
        // 安装可能花了几分钟，以现在选中的账号为准。
        var online = IsOnline;
        var account = AccountKey;
        var added = false;
        try
        {
            string? session = null;
            if (online)
            {
                ModLaunch.mcLoginMsLoader.WaitForExit(ModProfile.GetLoginData());
                token.ThrowIfCancellationRequested();
                var login = ModLaunch.mcLoginMsLoader.output;
                if (string.IsNullOrEmpty(login.AccessToken) || string.IsNullOrEmpty(login.Uuid))
                    throw new InvalidOperationException("没有取得正版登录信息，请重新登录账号，或在 Rust 版设置里打开“仅单人”");
                session = BuildSession(login);
            }

            if (!installation.IsReady) throw new InvalidOperationException("没有找到客户端或游戏资源");
            SetStage("正在启动游戏", .5);
            Directory.CreateDirectory(installation.GameDir);
            var info = BuildStartInfo(installation, current, online);
            ModBase.Log($"[Rust] 启动 {info.FileName}，{(online ? "正版登录" : "仅单人")}，游戏目录 {installation.GameDir}");
            var started = DateTime.Now;
            process = Process.Start(info) ?? throw new InvalidOperationException("系统没有创建游戏进程");
            if (session is not null)
            {
                // 登录信息只经过标准输入，不上命令行、不落盘、不进日志。
                process.StandardInput.Write(session);
                process.StandardInput.Close();
            }

            SetStage("正在等待游戏窗口", .7);
            var watch = Stopwatch.StartNew();
            while (process.MainWindowHandle == 0 && !process.HasExited && watch.Elapsed < TimeSpan.FromMinutes(2))
            {
                if (token.WaitHandle.WaitOne(200))
                {
                    process.Kill();
                    token.ThrowIfCancellationRequested();
                }
                process.Refresh();
            }
            if (process.HasExited)
            {
                ReportExit(process.ExitCode, installation, started);
                return;
            }

            lock (Running) added = Running.Add(account);
            HomePlayHistory.Track(process, HistoryPrefix + InstanceName, false);
            HintService.Hint(online ? "Rust 版已启动" : "Rust 版已启动（仅单人，不能联机）", HintType.Success);
            Release(source);
            process.WaitForExit();
            ReportExit(process.ExitCode, installation, started);
        }
        catch (OperationCanceledException)
        {
            HintService.Hint("已取消启动", HintType.Info);
        }
        catch (Exception ex)
        {
            if (token.IsCancellationRequested) HintService.Hint("已取消启动", HintType.Info);
            else ModBase.Log(ex, "Rust 版启动失败", ModBase.LogLevel.Msgbox, userSummary: "Rust 版启动失败：" + ex.Message);
        }
        finally
        {
            if (added)
                lock (Running) Running.Remove(account);
            process?.Dispose();
            Release(source);
            Notify();
        }
    }

    /// <summary>结束启动进度。这时可能已经在启动另一个账号的游戏，不能动它的进度。</summary>
    private static void Release(CancellationTokenSource source)
    {
        if (!ReferenceEquals(cancellation, source)) return;
        cancellation = null;
        EndStage();
    }

    private static void ReportExit(int code, RustInstallation installation, DateTime started)
    {
        ModBase.Log($"[Rust] 游戏已退出，返回值 {code}");
        if (code == 0) return;

        var report = NewestReport(installation.CrashReports, started);
        var reason = code == 2 ? "客户端不接受启动参数，可能和启动器的版本不匹配。" : "游戏意外退出。";
        ModBase.RunInUi(() =>
        {
            var target = report ?? Path.Combine(installation.Logs, "latest.log");
            if (ModMain.MyMsgBox($"{reason}\n返回值：{code}\n{(report is null ? "日志" : "崩溃报告")}：{target}", "Rust 版异常退出",
                    report is null ? "打开日志" : "打开崩溃报告", "关闭") == 1 && File.Exists(target)) Basics.OpenPath(target);
        });
    }

    internal static string? NewestReport(string directory, DateTime since) =>
        !Directory.Exists(directory) ? null : new DirectoryInfo(directory).EnumerateFiles()
            .Where(file => file.LastWriteTime >= since).OrderByDescending(file => file.LastWriteTime).FirstOrDefault()?.FullName;

    private static void SetStage(string stage, double progress)
    {
        IsLaunching = true;
        Stage = stage;
        Progress = progress;
        Notify();
    }

    private static void EndStage()
    {
        IsLaunching = false;
        Stage = "";
        Progress = null;
        Notify();
    }

    private static void Notify() => ModBase.RunInUi(() => Changed?.Invoke());

    /// <summary>问客户端自己的版本（--launch-api 只打印一段 JSON 就退出）。</summary>
    internal static async Task<string?> ReadVersionAsync(string client)
    {
        try
        {
            using var process = Process.Start(new ProcessStartInfo(client, "--launch-api")
            {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true
            });
            if (process is null) return null;
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            try
            {
                using var reply = JsonDocument.Parse(await process.StandardOutput.ReadToEndAsync(timeout.Token));
                return $"Minecraft {reply.RootElement.GetProperty("minecraft").GetString()} · 启动接口 {reply.RootElement.GetProperty("launch_api").GetString()}";
            }
            finally
            {
                if (!process.HasExited && timeout.IsCancellationRequested) process.Kill();
            }
        }
        catch (Exception ex)
        {
            ModBase.Log(ex, "[Rust] 读取客户端版本失败", ModBase.LogLevel.Debug);
            return null;
        }
    }
}
