using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Models;
using Windows.Foundation;

namespace Osmium.App.Views;

/// <summary>
/// The native renderer owns the actual placement; this side mirrors the same
/// maths so pointer coordinates stay aligned with what is on screen.
/// </summary>
public sealed partial class RemoteSessionWindow
{
    private RemoteDisplayMode _displayMode = RemoteDisplayMode.Fit;
    private volatile int _viewQuarterTurns;
    private float _viewPanX;
    private float _viewPanY;
    private volatile bool _isPanningView;
    private Point _panLastPoint;
    private float _panStartX;
    private float _panStartY;

    private bool HasPannableLayout =>
        _displayMode is RemoteDisplayMode.Original or RemoteDisplayMode.Fill or RemoteDisplayMode.Expand;

    private RemoteDisplayMode InitialDisplayMode()
    {
        var mode = App.Engine.SettingsService.Settings.DisplayMode;
        return Enum.IsDefined(mode) ? mode : RemoteDisplayMode.Fit;
    }

    /// <summary>True when the picture is larger than the surface, so panning is possible.</summary>
    private bool CanPanView
    {
        get
        {
            if (!HasPannableLayout) return false;
            Rect viewport = CurrentVideoViewportDip();
            return viewport.Width > VideoInputSurface.ActualWidth + 0.5 ||
                   viewport.Height > VideoInputSurface.ActualHeight + 0.5;
        }
    }

    /// <summary>
    /// Viewport of the picture inside a surface of [surfaceW] x [surfaceH].
    /// Scale converts physical pixels to surface units. In Tile mode the rectangle is one tile.
    /// </summary>
    private Rect ComputeVideoViewportRect(double surfaceW, double surfaceH, int srcW, int srcH, double scale)
    {
        double sw = Math.Max(1.0, surfaceW);
        double sh = Math.Max(1.0, surfaceH);
        if (srcW <= 0 || srcH <= 0) return new Rect(0, 0, sw, sh);
        if (scale <= 0.0) scale = 1.0;
        if ((_viewQuarterTurns & 1) != 0) (srcW, srcH) = (srcH, srcW);

        if (_displayMode == RemoteDisplayMode.Stretch) return new Rect(0, 0, sw, sh);
        double sourceW = srcW / scale, sourceH = srcH / scale;
        if (_displayMode == RemoteDisplayMode.Tile) return new Rect(0, 0, sourceW, sourceH);
        if (_displayMode == RemoteDisplayMode.Original)
        {
            int backbufferW = _lastSwapChainPxW;
            int backbufferH = _lastSwapChainPxH;
            if (backbufferW == 0 || backbufferH == 0)
            {
                backbufferW = Math.Max(1, (int)Math.Round(sw * scale));
                backbufferH = Math.Max(1, (int)Math.Round(sh * scale));
            }
            double pixelsPerUnit = backbufferW / sw;
            float extraX = backbufferW - srcW;
            float extraY = backbufferH - srcH;
            float x = MathF.Ceiling((extraX - _viewPanX * Math.Max(0f, -extraX)) * 0.5f - 0.5f);
            float y = MathF.Ceiling((extraY - _viewPanY * Math.Max(0f, -extraY)) * 0.5f - 0.5f);
            return new Rect(x / pixelsPerUnit, y / pixelsPerUnit, srcW / pixelsPerUnit, srcH / pixelsPerUnit);
        }
        double fit = Math.Min(sw / sourceW, sh / sourceH);
        double zoom = _displayMode switch
        {
            RemoteDisplayMode.Fill => Math.Max(sw / sourceW, sh / sourceH),
            RemoteDisplayMode.Expand => Math.Max(1, fit),
            _ => fit
        };
        double w = sourceW * zoom, h = sourceH * zoom;
        return new Rect((sw - w - _viewPanX * Math.Max(0, w - sw)) * 0.5,
            (sh - h - _viewPanY * Math.Max(0, h - sh)) * 0.5, w, h);
    }

    private (float X, float Y) MapToVideo(double x, double y, Rect viewport)
    {
        double u = (x - viewport.X) / Math.Max(1, viewport.Width);
        double v = (y - viewport.Y) / Math.Max(1, viewport.Height);
        var (viewX, viewY) = _displayMode == RemoteDisplayMode.Tile
            ? ((float)(u - Math.Floor(u)), (float)(v - Math.Floor(v)))
            : ((float)Math.Clamp(u, 0, 1), (float)Math.Clamp(v, 0, 1));
        return RotateCoordinates(viewX, viewY, (4 - _viewQuarterTurns) % 4);
    }

    private static (float X, float Y) RotateCoordinates(float x, float y, int quarterTurns, float extent = 1f) =>
        quarterTurns switch
        {
            1 => (extent - y, x),
            2 => (extent - x, extent - y),
            3 => (y, extent - x),
            _ => (x, y)
        };

    /// <summary>Viewport in DIP, matching what the renderer draws.</summary>
    private Rect CurrentVideoViewportDip()
    {
        double vw = Math.Max(1.0, VideoInputSurface.ActualWidth);
        double vh = Math.Max(1.0, VideoInputSurface.ActualHeight);
        int srcW = _latestStats.VideoWidth > 0 ? _latestStats.VideoWidth : _hostStatus.StreamWidth;
        int srcH = _latestStats.VideoHeight > 0 ? _latestStats.VideoHeight : _hostStatus.StreamHeight;
        double scale = VideoInputSurface.XamlRoot?.RasterizationScale ?? 1.0;
        return ComputeVideoViewportRect(vw, vh, srcW, srcH, scale);
    }

    private void PushDisplayModeToNative(bool syncRotation = false)
    {
        IntPtr handle = _clientHandle;
        if (handle == IntPtr.Zero) return;
        try
        {
            NativeMethods.Osmium_ClientSetDisplayMode(handle, (int)_displayMode);
            NativeMethods.Osmium_ClientSetViewPan(handle, _viewPanX, _viewPanY);
        }
        catch
        {
        }
        if (syncRotation) ApplyNativeViewRotation(handle, _viewQuarterTurns);
    }

    private bool ApplyNativeViewRotation(IntPtr handle, int quarterTurns)
    {
        try
        {
            NativeMethods.Osmium_ClientSetViewRotation(handle, quarterTurns);
            ViewRotationMenu.IsEnabled = true;
            return true;
        }
        catch (EntryPointNotFoundException)
        {
            _viewQuarterTurns = 0;
            ViewRotationMenu.IsEnabled = false;
            return false;
        }
    }

    private static string RotationLabel(int quarterTurns) => LocalizationService.GetString(quarterTurns switch
    {
        1 => "Session_RotateClockwise",
        2 => "Session_RotateHalfTurn",
        3 => "Session_RotateCounterclockwise",
        _ => "Session_RotateDefault"
    });

    private void SetViewRotation(int quarterTurns)
    {
        if (_clientHandle == IntPtr.Zero || _remoteSessionEnded || _isClosed ||
            !ApplyNativeViewRotation(_clientHandle, quarterTurns)) return;

        lock (_mousePacerLock)
        {
            _pendingRelX = 0;
            _pendingRelY = 0;
            _hasPendingAbsMove = false;
            _viewQuarterTurns = quarterTurns;
        }
        _viewPanX = 0;
        _viewPanY = 0;
        EndViewPan();
        PushDisplayModeToNative();
        foreach (var item in ViewRotationMenu.Items.OfType<RadioMenuFlyoutItem>())
            item.IsChecked = Equals(item.Tag, quarterTurns);
        UpdateCachedVideoSurfaceBounds();
        int width = _cachedStreamWidth;
        int height = _cachedStreamHeight;
        TryAdaptWindowSizeToHostAspect(width, height, recenter: false, markAdapted: true);
    }

    private void SetDisplayMode(RemoteDisplayMode mode, bool persist)
    {
        if (!Enum.IsDefined(mode)) mode = RemoteDisplayMode.Fit;
        _displayMode = mode;
        _viewPanX = 0;
        _viewPanY = 0;
        _isPanningView = false;

        PushDisplayModeToNative();
        UpdateDisplayModeMenuChecks();
        UpdateCachedVideoSurfaceBounds();

        if (persist)
        {
            var settings = App.Engine.SettingsService;
            if (settings.Settings.DisplayMode != mode)
            {
                settings.Settings.DisplayMode = mode;
                settings.SaveSettings();
            }
        }
    }

    private void DisplayModeMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (_isUpdatingUi) return;
        if (sender is not RadioMenuFlyoutItem { Tag: string tagStr }) return;
        if (!int.TryParse(tagStr, out int modeValue)) return;
        if (!Enum.IsDefined((RemoteDisplayMode)modeValue)) return;
        SetDisplayMode((RemoteDisplayMode)modeValue, persist: true);
        ShowTopToast(LocalizationService.GetString("Session_AspectChanged"));
    }

    private void UpdateDisplayModeMenuChecks()
    {
        bool prev = _isUpdatingUi;
        _isUpdatingUi = true;
        try
        {
            AspectFitMenuItem.IsChecked = _displayMode == RemoteDisplayMode.Fit;
            AspectStretchMenuItem.IsChecked = _displayMode == RemoteDisplayMode.Stretch;
            AspectOriginalMenuItem.IsChecked = _displayMode == RemoteDisplayMode.Original;
            AspectFillMenuItem.IsChecked = _displayMode == RemoteDisplayMode.Fill;
            AspectExpandMenuItem.IsChecked = _displayMode == RemoteDisplayMode.Expand;
            AspectTileMenuItem.IsChecked = _displayMode == RemoteDisplayMode.Tile;
        }
        finally
        {
            _isUpdatingUi = prev;
        }
    }

    private void ApplyDisplayModeLocalization()
    {
        MenuSubAspect.Text = LocalizationService.GetString("Session_MenuAspect");
        AspectFitMenuItem.Text = LocalizationService.GetString("Session_AspectFit");
        AspectStretchMenuItem.Text = LocalizationService.GetString("Session_AspectStretch");
        AspectOriginalMenuItem.Text = LocalizationService.GetString("Session_AspectOriginal");
        AspectFillMenuItem.Text = LocalizationService.GetString("Session_AspectFill");
        AspectExpandMenuItem.Text = LocalizationService.GetString("Session_AspectExpand");
        AspectTileMenuItem.Text = LocalizationService.GetString("Session_AspectTile");
        ViewRotationMenu.Text = LocalizationService.GetString("Session_ViewRotation");
        ViewRotationMenu.Items.Clear();
        for (int value = 0; value < 4; ++value)
        {
            int quarterTurns = value;
            var item = new RadioMenuFlyoutItem
            {
                Text = RotationLabel(quarterTurns),
                GroupName = "ViewRotation",
                Tag = quarterTurns,
                IsChecked = quarterTurns == _viewQuarterTurns
            };
            item.Click += (_, _) => SetViewRotation(quarterTurns);
            ViewRotationMenu.Items.Add(item);
        }
        UpdateDisplayModeMenuChecks();
    }

    /// <summary>
    /// Scrolls the original-resolution picture. [delta] is in surface units,
    /// so the same code serves DIP pointer input and raw pixel input.
    /// </summary>
    private bool PanViewBy(Point delta, double surfaceW, double surfaceH, double scale)
    {
        if (!CanPanView) return false;
        int srcW = _latestStats.VideoWidth > 0 ? _latestStats.VideoWidth : _hostStatus.StreamWidth;
        int srcH = _latestStats.VideoHeight > 0 ? _latestStats.VideoHeight : _hostStatus.StreamHeight;
        Rect viewport = ComputeVideoViewportRect(surfaceW, surfaceH, srcW, srcH, scale);
        double overflowX = Math.Max(0.0, viewport.Width - surfaceW);
        double overflowY = Math.Max(0.0, viewport.Height - surfaceH);
        if (overflowX <= 0.5 && overflowY <= 0.5) return false;

        if (overflowX > 0.5)
        {
            double next = _viewPanX - (float)(delta.X * 2.0 / overflowX);
            _viewPanX = (float)Math.Clamp(next, -1.0, 1.0);
        }
        else
        {
            _viewPanX = 0;
        }

        if (overflowY > 0.5)
        {
            double next = _viewPanY - (float)(delta.Y * 2.0 / overflowY);
            _viewPanY = (float)Math.Clamp(next, -1.0, 1.0);
        }
        else
        {
            _viewPanY = 0;
        }

        PushDisplayModeToNative();
        UpdateCachedVideoSurfaceBounds();
        return true;
    }

    private bool TryBeginViewPan(Point localDip)
    {
        if (!CanPanView) return false;
        _isPanningView = true;
        _panLastPoint = localDip;
        _panStartX = _viewPanX;
        _panStartY = _viewPanY;
        return true;
    }

    private bool TryContinueViewPan(Point localDip)
    {
        if (!_isPanningView) return false;
        var delta = new Point(localDip.X - _panLastPoint.X, localDip.Y - _panLastPoint.Y);
        _panLastPoint = localDip;
        if (delta.X == 0 && delta.Y == 0) return true;
        PanViewBy(delta, VideoInputSurface.ActualWidth, VideoInputSurface.ActualHeight,
            VideoInputSurface.XamlRoot?.RasterizationScale ?? 1.0);
        return true;
    }

    private void EndViewPan()
    {
        _isPanningView = false;
    }
}
