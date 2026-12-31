using System.IO;
using System.Text.Json;
using System.Text.RegularExpressions;
using PCL.Core.App;
using PCL.Network;

namespace PCL;

/// <summary>可以安装的一个 Rust 版。下载地址由 Build 推出来，列表里不能指定别的网址。</summary>
internal sealed partial record RustVersion
{
    /// <summary>Minecraft 版本，也是文件夹的名字。</summary>
    public string Id { get; init; } = "";
    /// <summary>客户端的版本，对应 Release 的标签 rust-{Build}。</summary>
    public string Build { get; init; } = "";
    public string Sha256 { get; init; } = "";
    public long Size { get; init; }
    /// <summary>Mojang 版本清单的 SHA1；其他文件的地址和校验值都来自这个清单。</summary>
    public string Manifest { get; init; } = "";
    public int Java { get; init; }
    /// <summary>能安装它的最低启动器版本代码。</summary>
    public int Launcher { get; init; }
    public string Description { get; init; } = "";

    internal string Url => $"https://github.com/{UpdateManager.GitHubOwner}/{UpdateManager.GitHubRepo}/releases/download/rust-{Build}/PCL-Trio-Rust-{Build}.zip";
    internal string ManifestUrl => $"https://piston-meta.mojang.com/v1/packages/{Manifest}/{Id}.json";
    internal bool IsSupported => Launcher <= ModBase.versionCode;

    // Id 和 Build 会用在路径和网址里，只接受版本号的写法。
    internal bool IsValid => Name().IsMatch(Id) && Name().IsMatch(Build) && Hex().IsMatch(Sha256) && Sha256.Length == 64 &&
                             Hex().IsMatch(Manifest) && Manifest.Length == 40 && Size > 0 && Java > 0;

    [GeneratedRegex(@"\A[0-9]+(\.[0-9]+)*(-[0-9a-z]+)*\z")]
    private static partial Regex Name();
    [GeneratedRegex(@"\A[0-9a-f]+\z")]
    private static partial Regex Hex();
}

/// <summary>
///     Rust 版的版本列表：启动器自带一份，仓库里的更新时下载新的一份，所以发布新版本不需要更新启动器。
/// </summary>
internal static class RustCatalog
{
    internal const string First = "26.3";
    private const string FileName = "rust-versions.json";
    private const string Url = "https://raw.githubusercontent.com/" + UpdateManager.GitHubOwner + "/" + UpdateManager.GitHubRepo +
                               "/main/launcher/Plain%20Craft%20Launcher%202/" + FileName;

    private sealed record Listing(int Revision, List<RustVersion> Versions);

    private static readonly JsonSerializerOptions Options = new() { PropertyNameCaseInsensitive = true };
    private static readonly string CachePath = Path.Combine(Paths.Data, FileName);
    private static readonly object Gate = new();
    private static Listing? current;
    private static bool refreshed;

    /// <summary>从新到旧，最少有一个。</summary>
    internal static IReadOnlyList<RustVersion> Versions => Current.Versions;

    internal static RustVersion Find(string id) => Versions.FirstOrDefault(version => version.Id == id) ?? Versions.First(version => version.Id == First);

    internal static bool Contains(string id) => Versions.Any(version => version.Id == id);

    private static Listing Current
    {
        get
        {
            lock (Gate)
            {
                if (current is not null) return current;
                using var stream = typeof(RustCatalog).Assembly.GetManifestResourceStream(FileName) ??
                                   throw new InvalidOperationException("启动器里缺少 " + FileName);
                current = Parse(new StreamReader(stream).ReadToEnd()) ?? throw new InvalidOperationException(FileName + " 无效");
                try
                {
                    if (File.Exists(CachePath) && Parse(File.ReadAllText(CachePath)) is { } cached && cached.Revision > current.Revision) current = cached;
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    ModBase.Log(ex, "[Rust] 读取版本列表失败，使用自带的列表", ModBase.LogLevel.Debug);
                }
                return current;
            }
        }
    }

    /// <summary>内容不对时返回 null；写错的单个版本会被跳过，但必须有第一个版本。</summary>
    private static Listing? Parse(string text)
    {
        try
        {
            var listing = JsonSerializer.Deserialize<Listing>(text, Options);
            if (listing?.Versions is null) return null;
            var versions = listing.Versions.Where(version => version is { IsValid: true }).DistinctBy(version => version.Id)
                .OrderByDescending(version => System.Version.TryParse(version.Id, out var number) ? number : new System.Version(0, 0)).ToList();
            return versions.Any(version => version.Id == First) ? listing with { Versions = versions } : null;
        }
        catch (JsonException)
        {
            return null;
        }
    }

    /// <summary>每次打开启动器最多成功检查一次；没有网络时继续用现在的列表。</summary>
    internal static void Refresh(Action changed)
    {
        if (refreshed) return;
        refreshed = true;
        ModBase.RunInNewThread(() =>
        {
            try
            {
                var text = Requester.FetchString(Url, new RequestParam { Retries = 2, Timeout = 15000 });
                if (Parse(text) is not { } listing || listing.Revision <= Current.Revision) return;
                lock (Gate) current = listing;
                File.WriteAllText(CachePath, text);
                ModBase.Log($"[Rust] 版本列表已更新到 {listing.Revision}");
                ModBase.RunInUi(changed);
            }
            catch (Exception ex)
            {
                refreshed = false;
                ModBase.Log(ex, "[Rust] 检查版本列表失败", ModBase.LogLevel.Debug);
            }
        }, "Rust Versions");
    }
}
