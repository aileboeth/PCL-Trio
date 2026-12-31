using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Text;
using System.Text.Json;
using PCL.Core.App;
using PCL.Network;
using PCL.Network.Loaders;

namespace PCL;

/// <summary>
///     安装 Rust 版：从自己的 GitHub Release 下载客户端，再用玩家自己的 Minecraft 文件生成资源
///     （步骤见 horizon/docs/api/launch-guide.md）。安装包和仓库里都没有 Mojang 的文件，缺少的由玩家从 Mojang 下载。
/// </summary>
internal sealed class RustPackage(RustVersion version)
{
    private const string VersionsFolder = "versions";

    internal RustVersion Version => version;

    // 第一个版本留在原来的位置，其他版本各有一个文件夹。
    internal string Folder => FolderOf(Basics.ExecutableDirectory, version.Id);
    private string Client => Path.Combine(Folder, RustLaunchSession.ClientName);
    private string Preparer => Path.Combine(Folder, "horizon-prepare.exe");
    private string Resources => Path.Combine(Folder, "resources");
    private string Files => Path.Combine(Folder, ".files");
    private string VersionFile => Path.Combine(Folder, "version.txt");
    // 安装包里有哪些文件，更新时用来删掉新版本里没有的。
    private string ContentsFile => Path.Combine(Folder, "contents.txt");
    // 全部生成成功后才有这个文件：中途取消会留下看起来正常、其实不完整的资源。
    private string ResourcesMark => Path.Combine(Folder, "resources-complete.txt");

    internal static string FolderOf(string launcherDirectory, string id) => id == RustCatalog.First
        ? Path.Combine(launcherDirectory, "rust") : Path.Combine(launcherDirectory, "rust", VersionsFolder, id);

    /// <summary>已安装的组件版本，没有安装时为 null。</summary>
    internal string? InstalledVersion
    {
        get
        {
            try
            {
                return File.Exists(Client) && File.Exists(VersionFile) ? File.ReadAllText(VersionFile).Trim() : null;
            }
            catch (IOException)
            {
                return null;
            }
        }
    }

    /// <summary>正在使用的是不是这里安装的客户端（而不是玩家自己选的）。</summary>
    internal bool IsManaged(string? client) =>
        client is not null && string.Equals(Path.GetFullPath(client), Client, StringComparison.OrdinalIgnoreCase);

    internal bool HasCompleteResources => File.Exists(ResourcesMark);

    internal bool IsOutdated(string? client) => IsManaged(client) && InstalledVersion != version.Build;

    /// <summary>安装在这里的内容；世界、设置和模组在游戏文件夹里，不会动。</summary>
    internal void Uninstall()
    {
        // 版本号最先删：删到一半时会当作没有安装。
        File.Delete(VersionFile);
        File.Delete(ResourcesMark);
        if (version.Id != RustCatalog.First)
        {
            Directory.Delete(Folder, true);
            return;
        }
        foreach (var file in Directory.EnumerateFiles(Folder)) File.Delete(file);
        foreach (var directory in Directory.EnumerateDirectories(Folder))
            if (Path.GetFileName(directory) != VersionsFolder) Directory.Delete(directory, true);
    }

    /// <summary>
    ///     安装或更新客户端；资源不完整时重新生成。已经完整的部分会跳过。
    /// </summary>
    /// <param name="withResources">玩家自己选了资源文件夹时为 false，只装客户端。</param>
    internal void Install(bool withResources, Action<string, double> report, CancellationToken token)
    {
        Directory.CreateDirectory(Folder);
        if (InstalledVersion != version.Build) InstallClient(report, token);
        if (!withResources) return;
        report("正在检查游戏资源", .15);
        if (Directory.Exists(Resources) && Run(["--check", "--root", Folder, "--output", Resources], null, token) == 0)
        {
            File.WriteAllText(ResourcesMark, version.Build);
            return;
        }
        File.Delete(ResourcesMark);
        Prepare(report, token);
        File.WriteAllText(ResourcesMark, version.Build);
    }

    private void InstallClient(Action<string, double> report, CancellationToken token)
    {
        var archive = Path.Combine(Paths.Temp, $"PCL-Trio-Rust-{version.Build}.zip");
        Download([new DownloadFile([version.Url], archive, new ModBase.FileChecker(hash: version.Sha256))],
            "正在下载 Rust 版客户端", 0, .13, report, token);

        report("正在解压客户端", .13);
        var staging = Path.Combine(Folder, ".new");
        if (Directory.Exists(staging)) Directory.Delete(staging, true);
        ZipFile.ExtractToDirectory(archive, staging);
        token.ThrowIfCancellationRequested();
        // 版本号最后写：中途断电或被关闭时，下次会当作没有装好而重新安装。
        File.Delete(VersionFile);
        var contents = Directory.EnumerateFiles(staging, "*", SearchOption.AllDirectories)
            .Select(source => Path.GetRelativePath(staging, source)).ToHashSet(StringComparer.OrdinalIgnoreCase);
        if (File.Exists(ContentsFile))
            foreach (var old in File.ReadAllLines(ContentsFile).Where(old => old.Length > 0 && !contents.Contains(old)))
            {
                // 列表是自己写的，但仍然只删这个文件夹里面的。
                var target = Path.GetFullPath(Path.Combine(Folder, old));
                if (target.StartsWith(Folder + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase)) File.Delete(target);
            }
        foreach (var file in contents)
        {
            var target = Path.Combine(Folder, file);
            Directory.CreateDirectory(Path.GetDirectoryName(target)!);
            File.Move(Path.Combine(staging, file), target, true);
        }
        Directory.Delete(staging, true);
        File.WriteAllLines(ContentsFile, contents.Order());
        File.WriteAllText(VersionFile, version.Build);
        File.Delete(archive);
    }

    /// <summary>自动测试没有账号可用；正式版永远要检查。</summary>
    internal static bool SkipOwnerCheck =>
#if DEBUG
        Environment.GetEnvironmentVariable("PCL_TRIO_TEST_NO_ACCOUNT") is not null;
#else
        false;
#endif

    private static void CheckOwner(Action<string, double> report, CancellationToken token)
    {
        if (ModProfile.selectedProfile?.Type != ModLaunch.McLoginType.Ms)
            throw new InvalidOperationException("生成游戏资源需要拥有 Minecraft Java 版，请先登录正版账号");
        report("正在登录正版账号", .15);
        ModLaunch.mcLoginMsLoader.WaitForExit(ModProfile.GetLoginData());
        token.ThrowIfCancellationRequested();
    }

    private void Prepare(Action<string, double> report, CancellationToken token)
    {
        if (!SkipOwnerCheck) CheckOwner(report, token);

        // 支持库和素材与 Java 版共用当前的 .minecraft 文件夹，已经有的不会重复下载。
        var game = string.IsNullOrWhiteSpace(ModFolder.mcFolderSelected) ? Files : ModFolder.mcFolderSelected;
        var libraries = Path.Combine(game, "libraries");
        var assets = Path.Combine(game, "assets");
        var manifestPath = Path.Combine(Files, version.Id + ".json");
        Download([new DownloadFile(ModDownload.DlSourceLauncherOrMetaGet(version.ManifestUrl), manifestPath,
            new ModBase.FileChecker(hash: version.Manifest))], "正在读取版本信息", .15, .16, report, token);
        using var manifest = JsonDocument.Parse(File.ReadAllBytes(manifestPath));
        var root = manifest.RootElement;

        var index = root.GetProperty("assetIndex");
        var indexPath = Path.Combine(assets, "indexes", index.GetProperty("id").GetString() + ".json");
        Download([FileOf(index, indexPath, ModDownload.DlSourceLauncherOrMetaGet)], "正在读取素材列表", .16, .17, report, token);

        var clientJar = FindClientJar(game, root.GetProperty("downloads").GetProperty("client"), token);
        var serverJar = Path.Combine(Files, "server.jar");
        var java = FindJava(report, token);

        // 先按大小判断已有的文件；如果生成工具发现内容损坏，第二次再逐个核对校验值。
        for (var attempt = 0; ; attempt++)
        {
            var missing = Missing(root, indexPath, libraries, assets, clientJar, serverJar, attempt > 0, token);
            if (missing.Count > 0) Download(missing, "正在下载游戏文件", .25, .7, report, token);

            string? error = null;
            report("正在生成游戏资源", .7);
            var code = Run(["--prepare", "--complete", "--progress", "json", "--root", Folder, "--output", Resources,
                    "--version-json", manifestPath, "--client-jar", clientJar, "--server-jar", serverJar,
                    "--libraries-dir", libraries, "--assets-dir", assets, "--java-home", java],
                line => error = ReadProgress(line, report) ?? error, token);
            if (code == 0) break;
            ModBase.Log($"[Rust] 生成资源失败（{code}）：{error}");
            if (attempt > 0) throw new InvalidOperationException("生成游戏资源失败：" + (error ?? $"返回值 {code}"));
        }

        // 只有生成时才用到的文件，占 300 MB 左右。
        foreach (var directory in new[] { Files, Path.Combine(Folder, ".local") })
            try
            {
                if (Directory.Exists(directory)) Directory.Delete(directory, true);
            }
            catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
            {
                ModBase.Log(ex, "[Rust] 清理临时文件失败", ModBase.LogLevel.Debug);
            }
    }

    private static List<DownloadFile> Missing(JsonElement root, string indexPath, string libraries, string assets,
        string clientJar, string serverJar, bool verify, CancellationToken token)
    {
        var result = new List<DownloadFile>();
        void Need(string path, long size, string sha1, Func<IEnumerable<string>> urls)
        {
            token.ThrowIfCancellationRequested();
            var file = new FileInfo(path);
            if (file.Exists && file.Length == size && (!verify || ModBase.GetFileSHA1(path) == sha1)) return;
            result.Add(new DownloadFile(urls(), path, new ModBase.FileChecker(actualSize: size, hash: sha1)));
        }
        void NeedEntry(JsonElement entry, string path, Func<string, IEnumerable<string>> source) =>
            Need(path, entry.GetProperty("size").GetInt64(), entry.GetProperty("sha1").GetString()!,
                () => source(entry.GetProperty("url").GetString()!));

        var downloads = root.GetProperty("downloads");
        NeedEntry(downloads.GetProperty("client"), clientJar, ModDownload.DlSourceLauncherOrMetaGet);
        NeedEntry(downloads.GetProperty("server"), serverJar, ModDownload.DlSourceLauncherOrMetaGet);
        foreach (var library in root.GetProperty("libraries").EnumerateArray())
        {
            if (!IsForWindows(library) || !library.GetProperty("downloads").TryGetProperty("artifact", out var artifact)) continue;
            NeedEntry(artifact, Path.Combine(libraries, artifact.GetProperty("path").GetString()!.Replace('/', '\\')),
                ModDownload.DlSourceLibraryGet);
        }

        using var index = JsonDocument.Parse(File.ReadAllBytes(indexPath));
        var seen = new HashSet<string>();
        foreach (var asset in index.RootElement.GetProperty("objects").EnumerateObject())
        {
            var hash = asset.Value.GetProperty("hash").GetString()!;
            if (!seen.Add(hash)) continue;
            Need(Path.Combine(assets, "objects", hash[..2], hash), asset.Value.GetProperty("size").GetInt64(), hash,
                () => ModDownload.DlSourceAssetsGet($"https://resources.download.minecraft.net/{hash[..2]}/{hash}"));
        }
        return result;
    }

    private static DownloadFile FileOf(JsonElement entry, string path, Func<string, IEnumerable<string>> source) =>
        new(source(entry.GetProperty("url").GetString()!), path,
            new ModBase.FileChecker(actualSize: entry.GetProperty("size").GetInt64(), hash: entry.GetProperty("sha1").GetString()));

    /// <summary>官方规则：最后一条符合的规则决定；没有规则就是允许。</summary>
    internal static bool IsForWindows(JsonElement library)
    {
        if (!library.TryGetProperty("rules", out var rules) || rules.GetArrayLength() == 0) return true;
        var allowed = false;
        foreach (var rule in rules.EnumerateArray())
            if (!rule.TryGetProperty("os", out var os) || !os.TryGetProperty("name", out var name) || name.GetString() == "windows")
                allowed = rule.GetProperty("action").GetString() == "allow";
        return allowed;
    }

    /// <summary>任何一个相同版本的实例里没有改过的客户端 jar 都可以用，找不到就下载到临时文件夹。</summary>
    private string FindClientJar(string game, JsonElement entry, CancellationToken token)
    {
        var versions = Path.Combine(game, "versions");
        if (Directory.Exists(versions))
            foreach (var path in Directory.EnumerateDirectories(versions).SelectMany(folder => Directory.EnumerateFiles(folder, "*.jar")))
            {
                token.ThrowIfCancellationRequested();
                if (new FileInfo(path).Length == entry.GetProperty("size").GetInt64() &&
                    ModBase.GetFileSHA1(path) == entry.GetProperty("sha1").GetString()) return path;
            }
        return Path.Combine(Files, "client.jar");
    }

    private string FindJava(Action<string, double> report, CancellationToken token)
    {
        lock (ModJava.javaLock)
        {
            var java = Select();
            if (java is null)
            {
                Wait(ModJava.GetJavaDownloadLoader(version.Java), version.Java, "正在下载 Java " + version.Java, .17, .25, report, token);
                java = Select() ?? throw new InvalidOperationException($"没有找到 Java {version.Java}，请在设置的 Java 页面里安装后重试");
            }
            // JavaFolder 是 java.exe 所在的 bin 文件夹。
            return Path.GetDirectoryName(Path.TrimEndingDirectorySeparator(java.Installation.JavaFolder))!;
        }

        PCL.Core.Minecraft.JavaEntry? Select() => ModJava.JavaSelect("已取消", new Version(version.Java, 0), new Version(version.Java, 999));
    }

    private static void Download(List<DownloadFile> files, string stage, double from, double to,
        Action<string, double> report, CancellationToken token)
    {
        foreach (var file in files) Directory.CreateDirectory(Path.GetDirectoryName(file.LocalPath)!);
        Wait(new LoaderDownload(stage, files), files, stage, from, to, report, token);
    }

    private static void Wait(ModLoader.LoaderBase loader, object input, string stage, double from, double to,
        Action<string, double> report, CancellationToken token)
    {
        loader.Start(input, true);
        try
        {
            while (loader.State == ModBase.LoadState.Loading)
            {
                report(stage, from + (to - from) * loader.Progress);
                token.WaitHandle.WaitOne(200);
                token.ThrowIfCancellationRequested();
            }
        }
        finally
        {
            if (loader.State == ModBase.LoadState.Loading) loader.Abort();
        }
        if (loader.State != ModBase.LoadState.Finished)
            throw new IOException($"{stage}失败：{loader.Error?.Message ?? "下载被中断"}", loader.Error);
    }

    /// <summary>读取生成工具的一行进度；这一行是错误时返回错误内容。</summary>
    private static string? ReadProgress(string line, Action<string, double> report)
    {
        try
        {
            using var json = JsonDocument.Parse(line);
            if (json.RootElement.TryGetProperty("fraction", out var fraction)) report("正在生成游戏资源", .7 + .28 * fraction.GetDouble());
            else if (json.RootElement.TryGetProperty("message", out var message)) ModBase.Log("[Rust] " + message.GetString());
            else if (json.RootElement.TryGetProperty("error", out var error)) return error.GetString();
        }
        catch (JsonException)
        {
            ModBase.Log("[Rust] " + line);
        }
        return null;
    }

    private int Run(string[] arguments, Action<string>? output, CancellationToken token)
    {
        var info = new ProcessStartInfo(Preparer)
        {
            UseShellExecute = false, CreateNoWindow = true, WorkingDirectory = Folder,
            RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8
        };
        foreach (var argument in arguments) info.ArgumentList.Add(argument);
        using var process = Process.Start(info) ?? throw new InvalidOperationException("无法运行 horizon-prepare.exe");
        process.OutputDataReceived += (_, e) => { if (e.Data is { Length: > 0 }) output?.Invoke(e.Data); };
        process.ErrorDataReceived += (_, e) => { if (e.Data is { Length: > 0 }) ModBase.Log("[Rust] " + e.Data); };
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();
        while (!process.WaitForExit(200))
            if (token.IsCancellationRequested)
            {
                process.Kill(true);
                process.WaitForExit();
                token.ThrowIfCancellationRequested();
            }
        process.WaitForExit(); // 等剩余的输出读完
        return process.ExitCode;
    }
}
