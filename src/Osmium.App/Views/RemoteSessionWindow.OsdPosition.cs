using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Osmium.App.Controls;
using Osmium.Core.Models;
using Windows.Foundation;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private RemoteOsdLayout _osdLayout;
    private InputSystemCursor? _osdMoveCursor;
    private volatile CursorLockGrid? _hoveredOsd;
    private volatile CursorLockGrid? _draggedOsd;
    private Pointer? _osdDragPointer;
    private Point _osdPressPoint;
    private Point _osdGrabOffset;
    private bool _osdMoved;
    private bool _osdInputEnabled;

    private bool IsOsdPointerActive => _draggedOsd != null || _hoveredOsd != null;

    private void InitializeOsdPositions()
    {
        _osdLayout = App.Engine.SettingsService.GetSessionOsdLayout(_launchArgs.TargetDeviceId);
        _osdMoveCursor = InputSystemCursor.Create(InputSystemCursorShape.SizeAll);
        foreach (var panel in new[] { OsdOverlayBorder, NetworkOsdBorder })
        {
            panel.CustomCursor = _osdMoveCursor;
            panel.PointerEntered += Osd_PointerEntered;
            panel.PointerExited += Osd_PointerExited;
            panel.PointerPressed += Osd_PointerPressed;
            panel.PointerMoved += Osd_PointerMoved;
            panel.PointerReleased += Osd_PointerReleased;
            panel.PointerCanceled += Osd_PointerCanceled;
            panel.PointerCaptureLost += Osd_PointerCanceled;
        }
        OsdOverlayBorder.SizeChanged += (_, _) => LayoutOsdPositions();
        VideoStageGrid.SizeChanged += (_, _) => LayoutOsdPositions();
        App.Engine.SettingsService.OsdPositionLockChanged += RefreshOsdPositionLock;
        SyncOsdHitTesting();
    }

    private void DisposeOsdPositions()
    {
        App.Engine.SettingsService.OsdPositionLockChanged -= RefreshOsdPositionLock;
        SyncOsdHitTesting();
        OsdOverlayBorder.CustomCursor = null;
        NetworkOsdBorder.CustomCursor = null;
        _osdMoveCursor?.Dispose();
    }

    private void RefreshOsdPositionLock()
    {
        SyncOsdHitTesting();
        UpdateNetworkOsdMenu();
    }

    private void SyncOsdHitTesting()
    {
        bool enabled = !_isClosed && !_remoteSessionEnded && !_isCursorCaptured &&
                       !App.Engine.SettingsService.Settings.OsdPositionLocked;
        if (_osdInputEnabled == enabled) return;
        _osdInputEnabled = enabled;
        if (!enabled)
        {
            _hoveredOsd = null;
            FinishOsdDrag();
        }
        OsdOverlayBorder.IsHitTestVisible = enabled;
        NetworkOsdBorder.IsHitTestVisible = enabled;
    }

    private void OsdPositionLockMenuItem_Click(object sender, RoutedEventArgs e)
    {
        bool locked = OsdPositionLockMenuItem.IsChecked;
        if (!locked && IsVirtualMouseEngagedNow &&
            (OsdOverlayBorder.Visibility == Visibility.Visible || NetworkOsdBorder.Visibility == Visibility.Visible))
            ReleaseCursorCapture(manualPause: true);
        App.Engine.SettingsService.SetOsdPositionLocked(locked);
    }

    private void ResetOsdPositionMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (App.Engine.SettingsService.Settings.OsdPositionLocked) return;
        _osdLayout = new();
        LayoutOsdPositions();
        SaveOsdPositions();
        UpdateNetworkOsdMenu();
    }

    private void SaveOsdPositions()
    {
        try
        {
            App.Engine.SettingsService.SaveSessionOsdLayout(_launchArgs.TargetDeviceId, _osdLayout);
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        {
            App.Engine.Logging.Warn($"Could not save remote OSD positions: {ex.Message}");
        }
    }

    private void Osd_PointerEntered(object sender, PointerRoutedEventArgs e)
    {
        if (!_osdInputEnabled || VideoInputSurface.PointerCaptures is { Count: > 0 }) return;
        _hoveredOsd = (CursorLockGrid)sender;
    }

    private void Osd_PointerExited(object sender, PointerRoutedEventArgs e)
    {
        if (ReferenceEquals(_hoveredOsd, sender)) _hoveredOsd = null;
    }

    private void Osd_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        e.Handled = true;
        if (!_osdInputEnabled || _draggedOsd != null) return;
        var panel = (CursorLockGrid)sender;
        var point = e.GetCurrentPoint(VideoStageGrid);
        if (!point.Properties.IsLeftButtonPressed || !panel.CapturePointer(e.Pointer)) return;

        _draggedOsd = panel;
        _osdDragPointer = e.Pointer;
        _osdPressPoint = point.Position;
        _osdGrabOffset = e.GetCurrentPoint(panel).Position;
        _osdMoved = false;
    }

    private void Osd_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!ReferenceEquals(_draggedOsd, sender) || e.Pointer.PointerId != _osdDragPointer?.PointerId) return;
        e.Handled = true;
        var panel = (CursorLockGrid)sender;
        var point = e.GetCurrentPoint(VideoStageGrid).Position;
        if (!_osdMoved && Math.Abs(point.X - _osdPressPoint.X) < 2 && Math.Abs(point.Y - _osdPressPoint.Y) < 2)
            return;

        var area = OsdAvailableSize();
        var margin = panel.Margin;
        double x = point.X - margin.Left - _osdGrabOffset.X;
        double y = point.Y - margin.Top - _osdGrabOffset.Y;
        var position = new RemoteOsdPosition(
            NormalizeOsdOffset(x, area.Width - panel.ActualWidth),
            NormalizeOsdOffset(y, area.Height - panel.ActualHeight));
        _osdLayout = panel == OsdOverlayBorder
            ? _osdLayout with { Performance = position }
            : _osdLayout with { Network = position };
        _osdMoved = true;
        LayoutOsdPositions();
    }

    private void Osd_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        e.Handled = true;
        if (ReferenceEquals(_draggedOsd, sender) && e.Pointer.PointerId == _osdDragPointer?.PointerId)
            FinishOsdDrag();
    }

    private void Osd_PointerCanceled(object sender, PointerRoutedEventArgs e)
    {
        if (ReferenceEquals(_draggedOsd, sender) && e.Pointer.PointerId == _osdDragPointer?.PointerId)
            FinishOsdDrag(releaseCapture: false);
    }

    private void FinishOsdDrag(bool releaseCapture = true)
    {
        if (_draggedOsd is not { } panel || _osdDragPointer is not { } pointer) return;
        _draggedOsd = null;
        _osdDragPointer = null;
        if (releaseCapture) panel.ReleasePointerCapture(pointer);
        if (_osdMoved) SaveOsdPositions();
    }

    private Size OsdAvailableSize()
    {
        var margin = OsdOverlayBorder.Margin;
        return new Size(Math.Max(0, VideoStageGrid.ActualWidth - margin.Left - margin.Right),
                        Math.Max(0, VideoStageGrid.ActualHeight - margin.Top - margin.Bottom));
    }

    private static double NormalizeOsdOffset(double offset, double range) =>
        range > 0 && double.IsFinite(offset) ? Math.Clamp(offset / range, 0, 1) : 1;

    private static double ResolveOsdOffset(double? position, double range) =>
        (position is double value && double.IsFinite(value) ? Math.Clamp(value, 0, 1) : 1) * Math.Max(0, range);

    private static void MoveOsd(TranslateTransform transform, Rect rect, double scale)
    {
        transform.X = Math.Round(rect.X * scale) / scale;
        transform.Y = Math.Round(rect.Y * scale) / scale;
    }

    private void LayoutOsdPositions()
    {
        if (_hoveredOsd?.Visibility == Visibility.Collapsed) _hoveredOsd = null;
        if (_draggedOsd?.Visibility == Visibility.Collapsed) FinishOsdDrag();
        var area = OsdAvailableSize();
        if (area.Width <= 0 || area.Height <= 0) return;

        double scale = VideoStageGrid.XamlRoot?.RasterizationScale ?? 1;
        Rect performance = default;
        if (OsdOverlayBorder.Visibility == Visibility.Visible)
        {
            double width = OsdOverlayBorder.ActualWidth;
            double height = OsdOverlayBorder.ActualHeight;
            performance = new Rect(ResolveOsdOffset(_osdLayout.Performance?.X, area.Width - width),
                                   ResolveOsdOffset(_osdLayout.Performance?.Y, area.Height - height), width, height);
            MoveOsd(PerformanceOsdOffset, performance, scale);
        }

        if (NetworkOsdBorder.Visibility != Visibility.Visible) return;
        var preferred = App.Engine.SettingsService.Settings.NetworkOsdSize switch
        {
            NetworkOsdSize.Small => new Size(166, 90),
            NetworkOsdSize.Large => new Size(278, 148),
            _ => new Size(220, 116)
        };
        var network = GetNetworkOsdBounds(area, preferred, performance, _osdLayout.Network);
        if (NetworkOsdBorder.Width != network.Width) NetworkOsdBorder.Width = network.Width;
        if (NetworkOsdBorder.Height != network.Height) NetworkOsdBorder.Height = network.Height;
        MoveOsd(NetworkOsdOffset, network, scale);
    }

    private static Rect GetNetworkOsdBounds(Size area, Size preferred, Rect performance, RemoteOsdPosition? position)
    {
        double width = Math.Min(preferred.Width, area.Width);
        double height = Math.Min(preferred.Height, area.Height);
        if (position != null || performance.Height <= 0)
            return new Rect(ResolveOsdOffset(position?.X, area.Width - width),
                            ResolveOsdOffset(position?.Y, area.Height - height), width, height);

        const double gap = 8;
        double left = Math.Max(0, performance.Left - gap);
        double right = Math.Max(0, area.Width - performance.Right - gap);
        double above = Math.Max(0, performance.Top - gap);
        double below = Math.Max(0, area.Height - performance.Bottom - gap);
        double horizontal = Math.Max(left, right);
        double vertical = Math.Max(above, below);
        if (horizontal >= width || horizontal / width >= vertical / height)
        {
            width = Math.Min(width, horizontal);
            double x = left >= width ? left - width : performance.Right + gap;
            return new Rect(x, Math.Clamp(performance.Bottom - height, 0, area.Height - height), width, height);
        }
        height = Math.Min(height, vertical);
        double y = above >= height ? above - height : performance.Bottom + gap;
        return new Rect(Math.Clamp(performance.Right - width, 0, area.Width - width), y, width, height);
    }
}
