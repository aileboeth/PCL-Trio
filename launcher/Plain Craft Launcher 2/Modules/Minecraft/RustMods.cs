using System.IO;
using System.IO.Compression;
using System.Text.RegularExpressions;

namespace PCL;

/// <summary>Rust 版的 .hmod 模组：放进 horizon-mods 文件夹就生效，和 Java 版的 mods 文件夹一样。</summary>
internal static partial class RustMods
{
    internal const string Folder = "horizon-mods";
    private const string ListName = "horizon-mods.txt";

    [GeneratedRegex("""^\s*id\s*=\s*["']([a-z0-9_\-]+)["']""", RegexOptions.Multiline)]
    private static partial Regex IdLine();

    [GeneratedRegex(@"^\s*mod\.([^:\s]+)\s*:", RegexOptions.Multiline)]
    private static partial Regex ListedLine();

    /// <summary>
    ///     游戏默认不加载新放进来的模组，要在 horizon-mods.txt 里写一行才行，这里代劳。
    ///     已经写过的不动，所以玩家关掉的（false）不会又被打开。返回这次打开的模组。
    /// </summary>
    internal static IReadOnlyList<string> EnableNew(string gameDir)
    {
        var folder = Path.Combine(gameDir, Folder);
        if (!Directory.Exists(folder)) return [];
        var list = Path.Combine(gameDir, ListName);
        var text = File.Exists(list) ? File.ReadAllText(list) : "";
        var listed = ListedLine().Matches(text).Select(match => match.Groups[1].Value).ToHashSet();
        var added = Directory.EnumerateFiles(folder, "*.hmod").Order(StringComparer.OrdinalIgnoreCase)
            .Select(ReadId).OfType<string>().Where(listed.Add).ToList();
        if (added.Count == 0) return added;
        var start = text.Length == 0 || text.EndsWith('\n') ? "" : "\n";
        File.WriteAllText(list + ".tmp", text + start + string.Concat(added.Select(id => $"mod.{id}:true\n")));
        File.Move(list + ".tmp", list, true);
        return added;
    }

    /// <summary>坏掉的文件返回 null，不影响其他模组和启动。</summary>
    internal static string? ReadId(string file)
    {
        try
        {
            using var package = ZipFile.OpenRead(file);
            if (package.GetEntry("horizon-mod.toml") is not { } entry) return null;
            using var reader = new StreamReader(entry.Open());
            var manifest = reader.ReadToEnd();
            // 表格里的 id 是别的东西（依赖、混入），只看第一个表格之前的。
            var table = Regex.Match(manifest, @"^\s*\[", RegexOptions.Multiline);
            var match = IdLine().Match(table.Success ? manifest[..table.Index] : manifest);
            return match.Success ? match.Groups[1].Value : null;
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            return null;
        }
    }
}