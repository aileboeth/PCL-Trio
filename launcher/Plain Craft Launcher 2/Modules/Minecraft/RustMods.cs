using System.IO;
using System.IO.Compression;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace PCL;

/// <summary>Rust 版的一个模组。File 为 null 表示编在客户端里，只能开关，不能删除。</summary>
internal sealed record RustMod(string Id, string Name, string Version, string Description, bool On, string? File, byte[]? Icon)
{
    /// <summary>没有这些模组就不能用。</summary>
    public IReadOnlyList<string> Needs { get; init; } = [];
    /// <summary>旧的客户端里，改了引擎的模组关不干净（按键页会变空白），所以不能关。</summary>
    public bool CanSwitch { get; init; } = true;
}

/// <summary>
///     Rust 版的模组：.hmod 放进 horizon-mods 文件夹就生效，和 Java 版的 mods 文件夹一样；编在客户端里的可以开关。
///     开关写在游戏文件夹的 horizon-mods.txt 里，每行一个 mod.编号:true 或 false。
/// </summary>
internal static partial class RustMods
{
    internal const string Folder = "horizon-mods";
    private const string ListName = "horizon-mods.txt";
    private const string NativeFolder = "horizon-native-mods";

    /// <summary>不是给玩家用的模组，而是我们对客户端的修正，不列出来。</summary>
    private static readonly string[] Hidden = ["trio_video_memory"];

    /// <summary>第一次玩时先不打开：功能多、快捷键多，不用的人会觉得碍事。</summary>
    private static readonly string[] OffAtFirst = ["litematica", "litematica_printer", "minihud", "tweakeroo_port", "tweakermore"];

    private static readonly Dictionary<string, (string Name, string Description)> Known = new()
    {
        ["litematica"] = ("投影（Litematica）", "把原理图显示成虚影，照着搭；也能把自己的建筑存成原理图。M+C 打开设置。"),
        ["litematica_printer"] = ("投影打印机（Litematica Printer）", "走到哪里，就自动照着投影放方块。"),
        ["minihud"] = ("MiniHUD", "左上角显示你选的信息，还能画出亮度、刷怪范围等。H+C 打开设置。"),
        ["tweakeroo_port"] = ("Tweakeroo", "放置和挖掘的各种小开关、灵魂出窍、自动补货等。X+C 打开设置。"),
        ["tweakermore"] = ("TweakerMore", "更多小功能：自动整理容器、信息显示、画面开关等。"),
        ["jade_port"] = ("Jade", "准星指着什么，就在屏幕上方显示什么：血量、作物进度、箱子里的东西。"),
        ["zoomify_port"] = ("Zoomify", "按住 C 放大画面，滚轮调整倍数。"),
        ["controlling"] = ("Controlling", "按键设置里可以搜索，还能找出冲突的按键。"),
        ["inventoryprofilesnext"] = ("一键整理（Inventory Profiles Next）", "整理背包和箱子，锁定格子，工具用坏后自动补上。"),
        ["minimap_worldmap_waypoints_reworked"] = ("小地图", "小地图、世界地图和路径点。"),
        ["appleskin_plus"] = ("AppleSkin", "显示食物能恢复多少饱食度和饱和度。"),
        ["item_scroller"] = ("Item Scroller", "用滚轮和拖动快速搬运物品。"),
        ["shulkerboxtooltip_hzn"] = ("潜影盒预览（Shulker Box Tooltip）", "鼠标指着潜影盒，就能看到里面的东西。"),
        ["pickupnotifications"] = ("拾取提示（Pickup Notifications）", "捡到物品和经验时，在角落显示出来。"),
        ["worldeditcui"] = ("WorldEdit 选区显示（WorldEditCUI）", "把创世神选中的范围画出来。")
    };

    [GeneratedRegex(@"^\s*mod\.([^:\s]+)\s*:\s*(\S*)\s*$", RegexOptions.Multiline)]
    private static partial Regex ListedLine();

    [GeneratedRegex(@"^\s*\[", RegexOptions.Multiline)]
    private static partial Regex Table();

    [GeneratedRegex(@"^\[dependencies\][^\n]*\n(.*?)(?=^\s*\[|\z)", RegexOptions.Multiline | RegexOptions.Singleline)]
    private static partial Regex Dependencies();

    [GeneratedRegex(@"^\s*""?([a-z0-9_\-]+)""?\s*=\s*(.+)$", RegexOptions.Multiline)]
    private static partial Regex Dependency();

    internal static IReadOnlyList<RustMod> BuiltIn(string? client, string gameDir)
    {
        var root = client is null ? null : Path.GetDirectoryName(client);
        if (root is null || !File.Exists(Path.Combine(root, "native-mods.json"))) return [];
        try
        {
            using var record = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(root, "native-mods.json")));
            var listed = Listed(ReadList(gameDir));
            return record.RootElement.GetProperty("mods").EnumerateArray().Select(row => row.GetProperty("id").GetString()!)
                .Where(id => !Hidden.Contains(id)).Select(id => Native(Path.Combine(root, NativeFolder, id), id, listed.GetValueOrDefault(id, true)))
                .OfType<RustMod>().OrderBy(mod => Array.IndexOf([.. Known.Keys], mod.Id) is var at && at < 0 ? int.MaxValue : at).ToList();
        }
        catch (Exception ex) when (ex is IOException or JsonException or UnauthorizedAccessException or KeyNotFoundException or InvalidOperationException)
        {
            return [];
        }
    }

    private static RustMod? Native(string folder, string id, bool on)
    {
        var path = Path.Combine(folder, "horizon-mod.toml");
        if (!File.Exists(path)) return null;
        var manifest = File.ReadAllText(path);
        var icon = Path.Combine(folder, "icon.png");
        // 从源码看混入认不认开关：没有混入的一直可以关。
        var helpers = Regex.Matches(manifest, """^helper\s*=\s*"([^"]+)""", RegexOptions.Multiline).Select(match => match.Groups[1].Value).ToList();
        var gated = helpers.Count == 0 || helpers.Any(helper => Path.Combine(folder, helper) is var file && File.Exists(file) && File.ReadAllText(file).Contains("mod_index_on"));
        return Describe(manifest, id, on, null, File.Exists(icon) ? File.ReadAllBytes(icon) : null) with { CanSwitch = gated };
    }

    /// <summary>坏掉的文件也列出来，名字用文件名，这样才能删掉它。</summary>
    internal static IReadOnlyList<RustMod> Added(string gameDir)
    {
        var folder = Path.Combine(gameDir, Folder);
        if (!Directory.Exists(folder)) return [];
        var listed = Listed(ReadList(gameDir));
        return Directory.EnumerateFiles(folder, "*.hmod").Order(StringComparer.OrdinalIgnoreCase).Select(file =>
        {
            var (manifest, icon) = Read(file);
            return manifest is not null && Value(manifest, "id") is { } id ? Describe(manifest, id, listed.GetValueOrDefault(id, true), file, icon)
                : new RustMod("", Path.GetFileName(file), "", "这个文件打不开，可能没有下载完整。", false, file, null) { CanSwitch = false };
        }).ToList();
    }

    private static RustMod Describe(string manifest, string id, bool on, string? file, byte[]? icon)
    {
        var known = Known.TryGetValue(id, out var text);
        var needs = Dependencies().Match(manifest) is { Success: true } section
            ? Dependency().Matches(section.Groups[1].Value).Where(row => !Regex.IsMatch(row.Groups[2].Value, @"optional\s*=\s*true"))
                .Select(row => row.Groups[1].Value).ToList() : [];
        return new RustMod(id, known ? text.Name : Value(manifest, "name") ?? id, Value(manifest, "version") ?? "",
            known ? text.Description : Value(manifest, "description") ?? "", on, file, icon) { Needs = needs };
    }

    internal static string DisplayName(string id) => Known.TryGetValue(id, out var text) ? text.Name : id;

    /// <summary>
    ///     开关一个模组，连带它需要的（打开时）和需要它的（关闭时）。返回一起改变的其他模组。
    /// </summary>
    internal static IReadOnlyList<string> Switch(string gameDir, IReadOnlyList<RustMod> mods, string id, bool on)
    {
        var change = new List<string> { id };
        for (var i = 0; i < change.Count; i++)
        {
            var current = change[i];
            change.AddRange((on ? mods.FirstOrDefault(mod => mod.Id == current)?.Needs.Where(need => mods.Any(mod => mod.Id == need)) ?? []
                : mods.Where(mod => mod.Needs.Contains(current)).Select(mod => mod.Id)).Where(other => !change.Contains(other)).ToList());
        }
        var text = ReadList(gameDir);
        foreach (var other in change) text = Write(text, other, on);
        SaveList(gameDir, text);
        return change.Skip(1).Where(other => mods.Any(mod => mod.Id == other && mod.On != on)).ToList();
    }

    /// <summary>
    ///     游戏默认不加载新放进来的模组，要在 horizon-mods.txt 里写一行才行，这里代劳。
    ///     已经写过的不动，所以玩家关掉的（false）不会又被打开。返回这次打开的模组。
    /// </summary>
    internal static IReadOnlyList<string> EnableNew(string gameDir)
    {
        var folder = Path.Combine(gameDir, Folder);
        if (!Directory.Exists(folder)) return [];
        var text = ReadList(gameDir);
        var listed = Listed(text).Keys.ToHashSet();
        var added = Directory.EnumerateFiles(folder, "*.hmod").Order(StringComparer.OrdinalIgnoreCase)
            .Select(ReadId).OfType<string>().Where(listed.Add).ToList();
        if (added.Count == 0) return added;
        foreach (var id in added) text = Write(text, id, true);
        SaveList(gameDir, text);
        return added;
    }

    /// <summary>全新的游戏文件夹：功能很多的那几个先关着。玩过的文件夹保持原样。</summary>
    internal static void SetFirstChoice(string? client, string gameDir)
    {
        if (File.Exists(Path.Combine(gameDir, ListName)) || File.Exists(Path.Combine(gameDir, "options.txt"))) return;
        var off = BuiltIn(client, gameDir).Where(mod => mod.CanSwitch && OffAtFirst.Contains(mod.Id)).ToList();
        // 有一个关不掉就都不关：它们互相依赖。
        if (off.Count == 0 || BuiltIn(client, gameDir).Any(mod => !mod.CanSwitch)) return;
        Directory.CreateDirectory(gameDir);
        SaveList(gameDir, off.Aggregate("", (text, mod) => Write(text, mod.Id, false)));
    }

    /// <summary>新版本沿用旧版本里编进去的那些模组的开关。</summary>
    internal static void BringSwitches(string from, string? client, string gameDir)
    {
        if (File.Exists(Path.Combine(gameDir, ListName))) return;
        var old = Listed(ReadList(from));
        var text = BuiltIn(client, gameDir).Where(mod => mod.CanSwitch && !old.GetValueOrDefault(mod.Id, true))
            .Aggregate("", (list, mod) => Write(list, mod.Id, false));
        if (text.Length == 0) return;
        Directory.CreateDirectory(gameDir);
        SaveList(gameDir, text);
    }

    /// <summary>放进一个模组。不能放时抛出 InvalidDataException，内容可以直接给玩家看。同一个模组的旧文件会被换掉。</summary>
    internal static string Add(string file, string? client, string gameDir)
    {
        var (manifest, _) = Read(file);
        if (manifest is null || Value(manifest, "id") is not { } id) throw new InvalidDataException($"{Path.GetFileName(file)} 不是 Rust 版的模组，或者没有下载完整");
        var name = Known.TryGetValue(id, out var text) ? text.Name : Value(manifest, "name") ?? id;
        if (BuiltIn(client, gameDir).Any(mod => mod.Id == id)) throw new InvalidDataException($"{name} 已经编在客户端里了，打开它的开关就行");
        if (Regex.IsMatch(manifest, @"^\s*\[native", RegexOptions.Multiline)) throw new InvalidDataException($"{name} 要编进客户端才能用，不能直接放进来");
        var folder = Path.Combine(gameDir, Folder);
        Directory.CreateDirectory(folder);
        var target = Path.Combine(folder, id + ".hmod");
        if (!string.Equals(Path.GetFullPath(file), Path.GetFullPath(target), StringComparison.OrdinalIgnoreCase)) File.Copy(file, target, true);
        foreach (var old in Directory.EnumerateFiles(folder, "*.hmod").Where(other => !string.Equals(other, target, StringComparison.OrdinalIgnoreCase) && ReadId(other) == id).ToList())
            File.Delete(old);
        SaveList(gameDir, Write(ReadList(gameDir), id, true));
        return name;
    }

    /// <summary>删除放进来的模组。模组自己的设置留着，放回来时还在。</summary>
    internal static void Remove(RustMod mod, string gameDir)
    {
        if (mod.File is null) return;
        File.Delete(mod.File);
        if (mod.Id.Length > 0) SaveList(gameDir, Regex.Replace(ReadList(gameDir), $@"^\s*mod\.{Regex.Escape(mod.Id)}\s*:.*\n?", "", RegexOptions.Multiline));
    }

    internal static string? ReadId(string file) => Read(file).Manifest is { } manifest ? Value(manifest, "id") : null;

    /// <summary>坏掉的文件返回 null，不影响其他模组和启动。</summary>
    private static (string? Manifest, byte[]? Icon) Read(string file)
    {
        try
        {
            using var package = ZipFile.OpenRead(file);
            if (package.GetEntry("horizon-mod.toml") is not { } entry) return default;
            using var reader = new StreamReader(entry.Open());
            var manifest = reader.ReadToEnd();
            if (package.GetEntry("icon.png") is not { Length: < 1 << 20 } picture) return (manifest, null);
            using var stream = picture.Open();
            using var bytes = new MemoryStream();
            stream.CopyTo(bytes);
            return (manifest, bytes.ToArray());
        }
        catch (Exception ex) when (ex is IOException or InvalidDataException or UnauthorizedAccessException)
        {
            return default;
        }
    }

    /// <summary>清单开头的一项。表格里的同名项是别的东西（依赖、混入），只看第一个表格之前的。</summary>
    private static string? Value(string manifest, string key)
    {
        var table = Table().Match(manifest);
        var match = Regex.Match(table.Success ? manifest[..table.Index] : manifest, $"""^\s*{key}\s*=\s*(?:"((?:[^"\\]|\\.)*)"|'([^']*)')""", RegexOptions.Multiline);
        return !match.Success ? null : match.Groups[2].Success ? match.Groups[2].Value : Regex.Replace(match.Groups[1].Value, @"\\(.)", "$1");
    }

    private static string ReadList(string gameDir) => Path.Combine(gameDir, ListName) is var path && File.Exists(path) ? File.ReadAllText(path) : "";

    private static Dictionary<string, bool> Listed(string text)
    {
        var listed = new Dictionary<string, bool>();
        foreach (Match match in ListedLine().Matches(text)) listed[match.Groups[1].Value] = match.Groups[2].Value != "false";
        return listed;
    }

    private static string Write(string text, string id, bool on)
    {
        var line = $"mod.{id}:{(on ? "true" : "false")}";
        var pattern = new Regex($@"^[ \t]*mod\.{Regex.Escape(id)}[ \t]*:[^\r\n]*", RegexOptions.Multiline);
        if (pattern.IsMatch(text)) return pattern.Replace(text, line);
        return text + (text.Length == 0 || text.EndsWith('\n') ? "" : "\n") + line + "\n";
    }

    private static void SaveList(string gameDir, string text)
    {
        // 先写临时文件，写到一半被关闭也不会留下残缺的清单。
        var path = Path.Combine(gameDir, ListName);
        File.WriteAllText(path + ".tmp", text);
        File.Move(path + ".tmp", path, true);
    }
}