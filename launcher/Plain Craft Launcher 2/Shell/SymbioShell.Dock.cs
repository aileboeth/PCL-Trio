using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace PCL;

/// <summary>
///     Dock placement. Inside: the dock floats over the bottom of the main panel. Detached: like PCL LF's floating
///     rail, the dock becomes its own frosted island below the panel with desktop showing through the gap. The shell
///     still spans the whole window (so the dock keeps sampling the wallpaper for its frost); the host window cuts
///     the visible shape out of it with <see cref="BuildWindowShape" />.
/// </summary>
public partial class SymbioShell
{
    /// <summary>Transparent gap between the main panel and the detached dock.</summary>
    public const double DetachedDockGap = 10;

    private const double InsideDockMargin = 14;
    private const double InsideDockTopMargin = 14;
    private const double InsideSheetBottom = 80;
    private const double InsideSheetTop = 80;
    private const double InsideHeroBottom = 92;
    private const double PanelRadius = 8;

    /// <summary>Raised when the window shape must be recomputed (placement or dock size changed).</summary>
    public event EventHandler? WindowShapeChanged;

    /// <summary>Dock height. Before the first layout pass <see cref="FrameworkElement.ActualHeight" /> is 0.</summary>
    private double DockHeight => double.IsFinite(DockSurface.Height) ? DockSurface.Height : DockSurface.ActualHeight;

    /// <summary>
    ///     Bottom band the detached dock takes away from the main panel (dock + gap), measured from the window's bottom
    ///     edge. 0 while the dock sits inside the panel, so callers can offset floating overlays by it unconditionally.
    /// </summary>
    internal double DetachedDockBand => DockDetached ? DockHeight + DetachedDockGap : 0;

    public bool DockDetached
    {
        get => field;
        set
        {
            if (field == value) return;
            field = value;
            ApplyDockPlacement();
        }
    }

    /// <summary>Places the dock above the page surface while keeping it inside the launcher window.</summary>
    public bool DockAtTop
    {
        get => field;
        set
        {
            if (field == value) return;
            field = value;
            ApplyDockPlacement();
        }
    }

    /// <summary>
    ///     Puts the navigation into the title bar as labelled tabs, so it takes no room from the pages. The labels give
    ///     way to tooltips when the window is too narrow for them.
    /// </summary>
    public bool DockInTitleBar
    {
        get => field;
        set
        {
            if (field == value) return;
            field = value;
            ApplyDockPlacement();
        }
    }

    private const double LabelledNavigationWidth = 560;
    private const double CaptionButtonsWidth = 3 * 46;

    private void MoveDock()
    {
        Panel parent = DockInTitleBar ? TitleBar : StageContent;
        if (!ReferenceEquals(DockLayer.Parent, parent))
        {
            ((Panel)DockLayer.Parent).Children.Remove(DockLayer);
            parent.Children.Add(DockLayer);
        }
        Grid.SetColumn(DockLayer, DockInTitleBar ? 1 : 0);
        DockLayer.HorizontalAlignment = DockInTitleBar ? HorizontalAlignment.Left : HorizontalAlignment.Center;
        DockIndicator.Margin = new Thickness(0, 0, 0, DockInTitleBar ? 1 : 3);
        // In the title bar the bar's own frost is enough.
        DockSurface.Height = DockInTitleBar ? 48 : 52;
        DockSurface.PaintsWallpaper = !DockInTitleBar;
        DockSurface.BlurRadius = DockInTitleBar ? 0 : 36;
        if (DockInTitleBar)
        {
            DockSurface.Background = Brushes.Transparent;
            DockSurface.BorderThickness = new Thickness(0);
            ClearDockPointer();
        }
        else
        {
            DockSurface.SetResourceReference(Border.BackgroundProperty, "SyFrostFill");
            DockSurface.ClearValue(Border.BorderThicknessProperty);
        }
        UpdateNavigationLabels();
    }

    private void UpdateNavigationLabels()
    {
        var labels = DockInTitleBar && ActualWidth - TitleIdentity.ActualWidth - AccountTools.ActualWidth -
            CaptionButtonsWidth - 60 >= LabelledNavigationWidth;
        foreach (var button in _dockButtons)
        {
            if (button.Content is not StackPanel { Children: [FrameworkElement icon, TextBlock label] } content) continue;
            label.Visibility = labels ? Visibility.Visible : Visibility.Collapsed;
            content.Margin = labels ? new Thickness(12, 0, 12, 0) : new Thickness();
            icon.Width = icon.Height = DockInTitleBar ? 16 : 20;
            button.Width = labels ? double.NaN : 44;
            button.Height = DockInTitleBar ? 36 : 40;
            button.ToolTip = DockInTitleBar && !labels ? label.Text : null;
        }
    }

    private void InitializeDockPlacement()
    {
        SizeChanged += (_, _) => UpdateNavigationLabels();
        TitleIdentity.SizeChanged += (_, _) => UpdateNavigationLabels();
        AccountTools.SizeChanged += (_, _) => UpdateNavigationLabels();
        DockSurface.SizeChanged += (_, _) => WindowShapeChanged?.Invoke(this, EventArgs.Empty);
        ApplyDockPlacement();
    }

    private void ApplyDockPlacement()
    {
        MoveDock();
        // 置顶或放进标题栏后下方没有 Dock，页面和启动卡片只需保留与侧边一致的间距。
        var insideBottom = !DockAtTop && !DockDetached && !DockInTitleBar;
        DockLayer.VerticalAlignment = DockAtTop ? VerticalAlignment.Top : VerticalAlignment.Bottom;
        DockLayer.Margin = DockInTitleBar
            ? new Thickness(16, 0, 0, 0)
            : DockAtTop
            ? new Thickness(0, InsideDockTopMargin, 0, 0)
            : new Thickness(0, 0, 0, DockDetached ? 0 : InsideDockMargin);
        SheetLayer.Margin = SheetLayer.Margin with
        {
            Top = DockAtTop ? InsideSheetTop : 8,
            Bottom = insideBottom ? InsideSheetBottom : DetachedDockBand + 12
        };
        HeroHost.Margin = HeroHost.Margin with { Bottom = insideBottom ? InsideHeroBottom : DetachedDockBand + 24 };
        UpdateHomeLayout();
        // The dock's drop shadow would be cut off by the window shape; a detached dock relies on its stroke.
        DockShadow.Visibility = DockDetached || DockInTitleBar ? Visibility.Collapsed : Visibility.Visible;
        WindowShapeChanged?.Invoke(this, EventArgs.Empty);
    }

    /// <summary>
    ///     Visible window shape in <paramref name="host" /> coordinates, or null for the plain rounded rectangle.
    ///     Detached: the main panel (top edge to dock top minus the gap) united with the dock pill.
    /// </summary>
    public Geometry? BuildWindowShape(Visual host, Size hostSize)
    {
        if (!DockDetached || !DockSurface.IsVisible || DockSurface.ActualWidth <= 0) return null;
        Rect dock;
        try { dock = DockSurface.TransformToAncestor(host).TransformBounds(new Rect(DockSurface.RenderSize)); }
        catch (InvalidOperationException) { return null; }

        // Ignore render transforms of an in-flight dock entrance: the shape follows the dock's layout slot.
        var panelBottom = Math.Max(0, hostSize.Height - DockSurface.ActualHeight - DetachedDockGap);
        var dockTop = hostSize.Height - DockSurface.ActualHeight;
        var dockRect = new Rect(dock.Left, dockTop, dock.Width, DockSurface.ActualHeight);
        var dockRadius = DockSurface.CornerRadius.TopLeft;

        var shape = new GeometryGroup { FillRule = FillRule.Nonzero };
        shape.Children.Add(new RectangleGeometry(new Rect(0, 0, hostSize.Width, panelBottom), PanelRadius, PanelRadius));
        shape.Children.Add(new RectangleGeometry(dockRect, dockRadius, dockRadius));
        shape.Freeze();
        return shape;
    }
}
