using System.Windows.Media;

namespace PCL;

/// <summary>Top-level destinations shown in the dock, in visual order.</summary>
public enum SymbioDestination
{
    Launch = 0,
    Download = 1,
    Lan = 2,
    SkinLibrary = 3,
    Setup = 4,
    Tools = 5
}

/// <summary>
///     Immutable presentation snapshot for <see cref="SymbioShell" />. The shell never reads launcher
///     settings or game data itself; FormMain composes this from the legacy pages and modules.
/// </summary>
public sealed record SymbioShellState
{
    public bool IsHome { get; init; } = true;
    public SymbioDestination Destination { get; init; }
    public string PageTitle { get; init; } = string.Empty;
    public bool CanGoBack { get; init; }
    public bool ShowSidebar { get; init; } = true;
    public double SidebarWidth { get; init; }

    public bool IsBedrock { get; init; }
    public bool IsRust { get; init; }
    /// <summary>Position in the edition selector: Java 0, Bedrock 1, Rust 2.</summary>
    internal int Edition => IsRust ? 2 : IsBedrock ? 1 : 0;
    public string AccountName { get; init; } = string.Empty;
    public string AccountDetail { get; init; } = string.Empty;
    internal string AccountIdentity { get; init; } = string.Empty;
    /// <summary>一键切换会换到的账号；没有第二个账号时为空，不显示按钮。</summary>
    internal string NextAccount { get; init; } = string.Empty;
    public ImageSource? AccountAvatar { get; init; }

    public bool HasInstance { get; init; }
    public string InstanceName { get; init; } = string.Empty;
    public string InstanceDescription { get; init; } = string.Empty;
    public ImageSource? InstanceIcon { get; init; }

    public bool CanLaunch { get; init; }
    public string LaunchText { get; init; } = string.Empty;
    public bool IsLaunching { get; init; }
    public bool CanCancelLaunch { get; init; }
    public string LaunchStatus { get; init; } = string.Empty;
    public double? LaunchProgress { get; init; }
}
