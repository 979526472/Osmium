using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Network;
using Windows.Foundation;
using Windows.Graphics;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private sealed record LocalDesktopPair(RectInt32 Primary, RectInt32 Secondary, RectInt32 Bounds);
    private sealed record DesktopPairLayout(RectInt32 Bounds, OsmiumDesktopPairView First, OsmiumDesktopPairView Second);

    private bool _isImmersiveFullscreen;
    private volatile bool _desktopPairRequested;
    private volatile bool _desktopPairRestoring;
    private uint _desktopPairRequestId;
    private long _desktopPairRequestAt;
    private long _desktopPairSentAt;
    private LocalDesktopPair? _localDesktopPair;
    private DesktopPairLayout? _desktopPairLayout;
    private OverlappedPresenter? _desktopPairPresenter;
    private RectInt32? _preImmersiveWindowBounds;

    private void ImmersiveFullscreen_Click(object sender, RoutedEventArgs e) => ToggleImmersiveFullscreen();

    private void ToggleImmersiveFullscreen()
    {
        if (_isClosed || _appWindow == null || !_firstVideoFrameSeen) return;
        if (_isImmersiveFullscreen)
        {
            StopDesktopPair(keepFullscreen: false);
            _isImmersiveFullscreen = false;
            SetFullscreenState(false);
            if (_preImmersiveWindowBounds is { } bounds &&
                _appWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Restored })
                _appWindow.MoveAndResize(bounds);
            _preImmersiveWindowBounds = null;
            return;
        }

        SessionMenuFlyout.Hide();
        if (!_isFullscreen && _appWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Restored })
        {
            var position = _appWindow.Position;
            var size = _appWindow.Size;
            _preImmersiveWindowBounds = new RectInt32(position.X, position.Y, size.Width, size.Height);
        }

        _isImmersiveFullscreen = true;
        SetFullscreenState(true);
        CollapseFullscreenBar();
        if (GetDesktopPairLayout() == null) return;

        ReleaseHeldRemoteInput(includeKeys: false);
        _desktopPairRestoring = false;
        _desktopPairRequested = true;
        BeginDesktopPairRequest();
        SyncKeyboardHookAndCursorCapture();
    }

    private DesktopPairLayout? GetDesktopPairLayout()
    {
        if (_hostStatus.DesktopPair is not { Available: true }) return null;
        var local = _localDesktopPair;
        if (local == null)
        {
            const int pairSize = 2;
            var displays = new OsmiumDisplayInfo[pairSize + 1];
            int count;
            try
            {
                count = NativeMethods.Osmium_EnumDisplays(displays, displays.Length);
            }
            catch (Exception ex)
            {
                return DesktopPairLayoutUnavailable($"Display query failed ({ex.GetType().Name}, 0x{ex.HResult:X8}): {ex.Message}");
            }

            if (count != pairSize)
            {
                if (count > 0 && !_desktopPairRequested) return null;
                return DesktopPairLayoutUnavailable($"Local display count: {count}");
            }

            int primaryIndex = displays[0].IsPrimary != 0 ? 0 : 1;
            ref readonly var first = ref displays[primaryIndex];
            ref readonly var second = ref displays[1 - primaryIndex];
            var primary = new RectInt32(first.Left, first.Top, first.Width, first.Height);
            var secondary = new RectInt32(second.Left, second.Top, second.Width, second.Height);
            if (first.IsPrimary == 0 || second.IsPrimary != 0 || !TryGetDesktopBounds(primary, secondary, out var bounds))
                return DesktopPairLayoutUnavailable("Invalid local display bounds or primary display");
            local = new LocalDesktopPair(primary, secondary, bounds);
        }

        if (_hostStatus.Displays is not [{ } firstRemote, { } secondRemote] ||
            !TryGetRemoteDisplayRect(firstRemote, out var remotePrimary) ||
            !TryGetRemoteDisplayRect(secondRemote, out var remoteSecondary))
            return DesktopPairLayoutUnavailable("Invalid remote display information");

        bool swapDisplays = firstRemote.IsPrimary == secondRemote.IsPrimary
            ? firstRemote.Index > secondRemote.Index
            : secondRemote.IsPrimary;
        if (swapDisplays) (remotePrimary, remoteSecondary) = (remoteSecondary, remotePrimary);
        if (!TryGetDesktopBounds(remotePrimary, remoteSecondary, out var remoteBounds))
            return DesktopPairLayoutUnavailable("Invalid remote display bounds");

        _localDesktopPair = local;
        return new DesktopPairLayout(local.Bounds,
            MapDesktopView(local.Primary, local.Bounds, remotePrimary, remoteBounds),
            MapDesktopView(local.Secondary, local.Bounds, remoteSecondary, remoteBounds));
    }

    private DesktopPairLayout? DesktopPairLayoutUnavailable(string reason)
    {
        App.Engine.Logging.Warn($"Immersive fullscreen using one display: {reason}");
        ShowTopToast(LocalizationService.GetString("Session_DesktopPairUnavailable"));
        return null;
    }

    private static bool TryGetRemoteDisplayRect(HostStatusDisplayDto display, out RectInt32 rect)
    {
        rect = default;
        if (display.Left is not int left || display.Top is not int top ||
            left is < -65536 or > 65536 || top is < -65536 or > 65536 ||
            display.Width is <= 0 or > 8192 || display.Height is <= 0 or > 8192) return false;
        rect = new RectInt32(left, top, display.Width, display.Height);
        return true;
    }

    private static bool TryGetDesktopBounds(RectInt32 first, RectInt32 second, out RectInt32 bounds)
    {
        bounds = default;
        if (first.Width <= 0 || first.Height <= 0 || second.Width <= 0 || second.Height <= 0) return false;

        int left = Math.Min(first.X, second.X), top = Math.Min(first.Y, second.Y);
        long firstRight = (long)first.X + first.Width, secondRight = (long)second.X + second.Width;
        long firstBottom = (long)first.Y + first.Height, secondBottom = (long)second.Y + second.Height;
        if (Math.Max(first.X, second.X) < Math.Min(firstRight, secondRight) &&
            Math.Max(first.Y, second.Y) < Math.Min(firstBottom, secondBottom)) return false;

        long width = Math.Max(firstRight, secondRight) - left;
        long height = Math.Max(firstBottom, secondBottom) - top;
        if (width > 16384 || height > 16384) return false;
        bounds = new RectInt32(left, top, (int)width, (int)height);
        return true;
    }

    private static OsmiumDesktopPairView MapDesktopView(RectInt32 local, RectInt32 localBounds,
        RectInt32 remote, RectInt32 remoteBounds)
    {
        double scale = Math.Min((double)local.Width / remote.Width, (double)local.Height / remote.Height);
        double width = remote.Width * scale, height = remote.Height * scale;
        return new OsmiumDesktopPairView
        {
            SourceX = (float)(remote.X - remoteBounds.X) / remoteBounds.Width,
            SourceY = (float)(remote.Y - remoteBounds.Y) / remoteBounds.Height,
            SourceWidth = (float)remote.Width / remoteBounds.Width,
            SourceHeight = (float)remote.Height / remoteBounds.Height,
            DestinationX = (float)((local.X - localBounds.X + (local.Width - width) / 2) / localBounds.Width),
            DestinationY = (float)((local.Y - localBounds.Y + (local.Height - height) / 2) / localBounds.Height),
            DestinationWidth = (float)(width / localBounds.Width),
            DestinationHeight = (float)(height / localBounds.Height)
        };
    }

    private void BeginDesktopPairRequest()
    {
        if (++_desktopPairRequestId == 0) ++_desktopPairRequestId;
        _desktopPairRequestAt = Environment.TickCount64;
        SendDesktopPairRequest();
    }

    private void SendDesktopPairRequest()
    {
        _desktopPairSentAt = Environment.TickCount64;
        NativeMethods.Osmium_ClientRequestDesktopPair(_clientHandle, _desktopPairRequestId, _desktopPairRequested ? 1 : 0);
    }

    private void OnLocalDisplaysChanged()
    {
        _localDesktopPair = null;
        UpdateDesktopPair(displaysChanged: true);
    }

    private void UpdateDesktopPair(bool displaysChanged = false)
    {
        if (_isClosed || _desktopPairRequestId == 0 || _clientHandle == IntPtr.Zero || _appWindow == null || _remoteSessionEnded ||
            _hiddenByBossKey) return;
        var state = _hostStatus.DesktopPair;
        var now = Environment.TickCount64;
        if (!_desktopPairRequested)
        {
            if (!_desktopPairRestoring) return;
            bool renderedSingle = NativeMethods.Osmium_ClientIsDesktopPairDisplayed(_clientHandle) == 0;
            bool acknowledged = state is { Active: false } && state.RequestId == _desktopPairRequestId;
            if (renderedSingle && (acknowledged || (state is not { Active: true } && now - _desktopPairRequestAt >= 6000)))
                _desktopPairRestoring = false;
            else if (!acknowledged && now - _desktopPairSentAt >= 500)
                SendDesktopPairRequest();
            return;
        }

        if (state is not { Active: true } || state.RequestId != _desktopPairRequestId)
        {
            if (_desktopPairLayout != null || now - _desktopPairRequestAt >= 6000 || state is { Available: false })
                StopDesktopPair(keepFullscreen: true);
            else if (now - _desktopPairSentAt >= 500)
                SendDesktopPairRequest();
            return;
        }
        if (_desktopPairLayout == null && NativeMethods.Osmium_ClientIsDesktopPairDisplayed(_clientHandle) == 0)
        {
            if (now - _desktopPairRequestAt >= 6000) StopDesktopPair(keepFullscreen: true);
            return;
        }
        if (_desktopPairLayout != null && _localDesktopPair != null && !displaysChanged) return;
        var layout = GetDesktopPairLayout();
        if (layout == null)
        {
            StopDesktopPair(keepFullscreen: true);
            return;
        }
        if (layout == _desktopPairLayout) return;
        if (_desktopPairPresenter == null)
        {
            var presenter = OverlappedPresenter.Create();
            presenter.SetBorderAndTitleBar(false, false);
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
            presenter.IsAlwaysOnTop = IsSessionWindowForeground(out _);
            _appWindow.SetPresenter(presenter);
            ExtendsContentIntoTitleBar = false;
            _desktopPairPresenter = presenter;
        }
        _appWindow.MoveAndResize(layout.Bounds);
        NativeMethods.Osmium_ClientSetDesktopPairViews(_clientHandle, 1, layout.First, layout.Second);
        Volatile.Write(ref _desktopPairLayout, layout);
        UpdateCachedVideoSurfaceBounds();
    }

    private void StopDesktopPair(bool keepFullscreen)
    {
        if (!_desktopPairRequested) return;
        _desktopPairRestoring = true;
        _desktopPairRequested = false;
        _localDesktopPair = null;
        ReleaseHeldRemoteInput(includeKeys: false);
        BeginDesktopPairRequest();
        Volatile.Write(ref _desktopPairLayout, null);
        NativeMethods.Osmium_ClientSetDesktopPairViews(_clientHandle, 0, default, default);
        if (_desktopPairPresenter != null)
        {
            _desktopPairPresenter.IsAlwaysOnTop = false;
            _desktopPairPresenter = null;
            if (keepFullscreen) _appWindow?.SetPresenter(AppWindowPresenterKind.FullScreen);
        }
        SyncKeyboardHookAndCursorCapture();
    }

    private bool TryMapDesktopPairPoint(double x, double y, double width, double height, out float nx, out float ny)
    {
        nx = ny = 0;
        var layout = Volatile.Read(ref _desktopPairLayout);
        var handle = _clientHandle;
        if (layout == null || handle == IntPtr.Zero || width <= 0 || height <= 0 ||
            NativeMethods.Osmium_ClientIsDesktopPairDisplayed(handle) == 0) return false;
        double relativeX = x / width, relativeY = y / height;
        if (TryMapView(layout.First, relativeX, relativeY, out nx, out ny)) return true;
        return TryMapView(layout.Second, relativeX, relativeY, out nx, out ny);
    }

    private static bool TryMapView(OsmiumDesktopPairView view, double x, double y, out float nx, out float ny)
    {
        var bounds = new Rect(view.DestinationX, view.DestinationY, view.DestinationWidth, view.DestinationHeight);
        nx = ny = 0;
        if (!bounds.Contains(new Point(x, y))) return false;
        nx = view.SourceX + (float)((x - bounds.X) / bounds.Width) * view.SourceWidth;
        ny = view.SourceY + (float)((y - bounds.Y) / bounds.Height) * view.SourceHeight;
        return true;
    }

    private bool DisplayTransitionBlocksPointer => _desktopPairRestoring || WaitingForDisplaySwitch;
}
