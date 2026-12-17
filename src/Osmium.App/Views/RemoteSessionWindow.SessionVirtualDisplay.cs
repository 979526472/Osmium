using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Network;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private const long VirtualDisplayRequestTimeoutMs = 20000;
    private uint _nextVirtualDisplayRequest;
    private uint _pendingVirtualDisplayRequest;
    private long _virtualDisplayRequestAt;
    private bool _virtualDisplayDialogOpen;

    private bool IsViewingSessionVirtualDisplay => GetViewedSessionVirtualDisplay(_hostStatus) != null;

    private static HostSessionVirtualDisplayDto? GetViewedSessionVirtualDisplay(HostSessionStatusDto status) =>
        status.SessionVirtualDisplay is { Index: >= 0 } display && display.Index == status.ActiveDisplayIndex
            ? display : null;

    private bool IsSuperScreenOwner =>
        !_launchArgs.IsLan && _launchArgs.Encrypted && !string.IsNullOrWhiteSpace(_launchArgs.LockPinOwner) &&
        App.Engine.AccountService.IsLoggedIn && !App.Engine.AccountService.IsLocked &&
        App.Engine.AccountService.CurrentUserId == _launchArgs.LockPinOwner;

    private bool CanRequestVirtualDisplay(bool exclusive, bool remove = false) =>
        !IsViewOnly && !_isClosed && !_remoteSessionEnded && _clientHandle != IntPtr.Zero &&
        _hostStatus.SessionVirtualDisplay is { } display &&
        (exclusive ? display.SuperSupported && IsSuperScreenOwner : display.StandardSupported) &&
        (display.Width == 0 ? !remove : display.Exclusive == exclusive) &&
        (!_hostStatus.RequiresSecureDesktopInput || (remove && exclusive)) &&
        _pendingVirtualDisplayRequest == 0;

    private void SyncSessionVirtualDisplayMenu()
    {
        var display = IsViewOnly ? null : _hostStatus.SessionVirtualDisplay;
        bool exists = display is { Width: > 0 };
        bool active = display?.Exclusive == true;
        MenuSubFps.IsEnabled = !active;
        MenuSubResolution.IsEnabled = !active;
        MenuSubSuperScreen.Visibility = display?.SuperSupported == true && IsSuperScreenOwner
            ? Visibility.Visible : Visibility.Collapsed;
        MenuSubSuperScreen.Text = LocalizationService.GetString("Session_SuperScreen");
        ConfigureSuperScreenItem.Text = LocalizationService.GetString(active
            ? "Session_SuperScreenAdjust" : "Session_SuperScreenStart");
        ConfigureSuperScreenItem.IsEnabled = !_virtualDisplayDialogOpen && CanRequestVirtualDisplay(true);
        ExitSuperScreenItem.Text = LocalizationService.GetString("Session_SuperScreenExit");
        ExitSuperScreenItem.Visibility = active ? Visibility.Visible : Visibility.Collapsed;
        ExitSuperScreenItem.IsEnabled = !_virtualDisplayDialogOpen && CanRequestVirtualDisplay(true, true);
        MenuSubSuperScreen.IsEnabled = ConfigureSuperScreenItem.IsEnabled || ExitSuperScreenItem.IsEnabled;
        MenuSubSessionVirtualDisplay.Visibility = display?.StandardSupported == true && !active
            ? Visibility.Visible : Visibility.Collapsed;
        MenuSubSessionVirtualDisplay.Text = LocalizationService.GetString("Session_VirtualDisplay");
        MenuSubSessionVirtualDisplay.IsEnabled = CanRequestVirtualDisplay(false) && !_virtualDisplayDialogOpen;
        ConfigureSessionVirtualDisplayItem.Text = LocalizationService.GetString(exists
            ? "Session_ConfigureVirtualDisplay" : "Session_CreateVirtualDisplay");
        RemoveSessionVirtualDisplayItem.Text = LocalizationService.GetString("Session_RemoveVirtualDisplay");
        RemoveSessionVirtualDisplayItem.Visibility = exists ? Visibility.Visible : Visibility.Collapsed;
    }

    private async void ConfigureSessionVirtualDisplay_Click(object sender, RoutedEventArgs e)
    {
        bool exclusive = ReferenceEquals(sender, ConfigureSuperScreenItem);
        if (!CanRequestVirtualDisplay(exclusive) || _virtualDisplayDialogOpen ||
            RootSessionGrid.XamlRoot == null || _hostStatus.SessionVirtualDisplay is not { } display) return;
        if (!display.Ready)
        {
            ShowTopToast(LocalizationService.GetString("Session_VirtualDisplayDriverRequired"));
            return;
        }

        bool exists = display.Width > 0;
        var width = CreateVirtualDisplayNumberBox("Session_VirtualDisplayWidth", exists ? display.Width : 1920);
        var height = CreateVirtualDisplayNumberBox("Session_VirtualDisplayHeight", exists ? display.Height : 1080);
        var refresh = CreateVirtualDisplayNumberBox("Session_VirtualDisplayRefresh", exists ? display.RefreshRate : 60);
        var validation = new InfoBar { Severity = InfoBarSeverity.Error, IsClosable = false };
        var content = new StackPanel { Spacing = 8 };
        content.Children.Add(new TextBlock
        {
            Text = LocalizationService.GetString(exclusive ? "Session_SuperScreenHint" : "Session_VirtualDisplayLimits"),
            TextWrapping = TextWrapping.Wrap
        });
        if (exclusive)
        {
            var presets = new ComboBox
            {
                PlaceholderText = LocalizationService.GetString("Session_SuperScreenPreset"),
                HorizontalAlignment = HorizontalAlignment.Stretch
            };
            void AddMode(int w, int h, int hz, string prefix = "")
            {
                if (!IsValidVirtualDisplayMode(w, h, hz)) return;
                hz = Math.Min(hz, 3840 * 2160 * 144 / (w * h));
                presets.Items.Add(new ComboBoxItem { Content = $"{prefix}{w}×{h} - {hz} Hz", Tag = (w, h, hz) });
            }
            if (_appWindow != null && DisplayArea.GetFromWindowId(_appWindow.Id, DisplayAreaFallback.Nearest) is { } area)
            {
                int hz = GetSessionMonitorRefreshRate();
                AddMode(area.OuterBounds.Width, area.OuterBounds.Height, hz < 30 ? 60 : Math.Min(240, hz),
                    LocalizationService.GetString("Session_SuperScreenLocal") + " - ");
            }
            AddMode(1920, 1080, 60);
            AddMode(1920, 1080, 120);
            AddMode(2560, 1440, 180);
            AddMode(3840, 2160, 144);
            presets.SelectionChanged += (_, _) =>
            {
                if (presets.SelectedItem is ComboBoxItem { Tag: ValueTuple<int, int, int> mode })
                    (width.Value, height.Value, refresh.Value) = mode;
                presets.SelectedIndex = -1;
            };
            content.Children.Add(presets);
        }
        else if (exists)
        {
            content.Children.Add(new TextBlock
            {
                Text = LocalizationService.GetString("Session_VirtualDisplayAdjustHint"),
                TextWrapping = TextWrapping.Wrap
            });
        }
        content.Children.Add(width);
        content.Children.Add(height);
        content.Children.Add(refresh);
        content.Children.Add(validation);

        var dialog = new ContentDialog
        {
            XamlRoot = RootSessionGrid.XamlRoot,
            RequestedTheme = RootSessionGrid.ActualTheme,
            Title = exclusive ? ConfigureSuperScreenItem.Text : ConfigureSessionVirtualDisplayItem.Text,
            Content = new ScrollViewer { Content = content, MaxHeight = Math.Max(160, RootSessionGrid.ActualHeight - 220) },
            PrimaryButtonText = LocalizationService.GetString("Dialog_Ok"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Primary
        };
        dialog.PrimaryButtonClick += (_, args) =>
        {
            args.Cancel = !IsValidVirtualDisplayMode(width.Value, height.Value, refresh.Value) ||
                (exclusive && width.Value * height.Value * refresh.Value > 3840 * 2160 * 144);
            validation.Message = LocalizationService.GetString(exclusive ? "Session_SuperScreenInvalid" : "Session_VirtualDisplayInvalidMode");
            validation.IsOpen = args.Cancel;
        };

        _virtualDisplayDialogOpen = true;
        _openFlyoutCount++;
        SyncSessionVirtualDisplayMenu();
        ReleaseCursorCapture(manualPause: false);
        ReleaseHeldRemoteInput(includeKeys: false);
        SyncKeyboardHookAndCursorCapture();
        try
        {
            if (await dialog.ShowAsync() == ContentDialogResult.Primary && CanRequestVirtualDisplay(exclusive))
            {
                SendSessionVirtualDisplayRequest((int)width.Value, (int)height.Value, (int)refresh.Value, exclusive);
            }
        }
        catch (Exception ex)
        {
            if (!_isClosed) App.Engine.Logging.Warn($"Could not configure session virtual display: {ex.Message}");
        }
        finally
        {
            _virtualDisplayDialogOpen = false;
            if (_openFlyoutCount > 0) _openFlyoutCount--;
            if (!_isClosed && !_remoteSessionEnded)
            {
                SyncSessionVirtualDisplayMenu();
                if (_openFlyoutCount == 0)
                {
                    VideoInputSurface.Focus(FocusState.Programmatic);
                    SyncKeyboardHookAndCursorCapture();
                }
            }
        }
    }

    private static NumberBox CreateVirtualDisplayNumberBox(string resource, int value) => new()
    {
        Header = LocalizationService.GetString(resource),
        Value = value,
        ValidationMode = NumberBoxValidationMode.Disabled
    };

    private static bool IsValidVirtualDisplayMode(double width, double height, double refresh) =>
        Math.Min(width, height) is >= 320 and <= 2160 && Math.Max(width, height) <= 3840 &&
        width % 2 == 0 && height % 2 == 0 && refresh is >= 30 and <= 240 && refresh % 1 == 0;

    private void RemoveSessionVirtualDisplay_Click(object sender, RoutedEventArgs e)
    {
        bool exclusive = ReferenceEquals(sender, ExitSuperScreenItem);
        if (CanRequestVirtualDisplay(exclusive, true))
            SendSessionVirtualDisplayRequest(0, 0, 0, exclusive);
    }

    private void SendSessionVirtualDisplayRequest(int width, int height, int refresh, bool exclusive)
    {
        if (width > 0 && _hostStatus.SessionVirtualDisplay is not { Ready: true })
        {
            ShowTopToast(LocalizationService.GetString("Session_VirtualDisplayDriverRequired"));
            return;
        }
        var request = unchecked(++_nextVirtualDisplayRequest);
        if (request == 0) request = ++_nextVirtualDisplayRequest;
        try
        {
            if (exclusive)
            {
                if (NativeMethods.Osmium_ClientSetSuperScreen(_clientHandle, request, width, height, refresh) == 0)
                {
                    ShowTopToast(LocalizationService.GetString("Session_VirtualDisplayFailed"));
                    return;
                }
            }
            else NativeMethods.Osmium_ClientSetSessionVirtualDisplay(_clientHandle, request, width, height, refresh);
        }
        catch (EntryPointNotFoundException)
        {
            ShowTopToast(LocalizationService.GetString("Session_VirtualDisplayFailed"));
            return;
        }
        _pendingVirtualDisplayRequest = request;
        _virtualDisplayRequestAt = Environment.TickCount64;
        SyncSessionVirtualDisplayMenu();
        ShowTopToast(LocalizationService.GetString(width == 0
            ? "Session_VirtualDisplayRemoving" : "Session_VirtualDisplayApplying"));
    }

    private void ObserveSessionVirtualDisplayStatus(HostSessionStatusDto status)
    {
        var display = status.SessionVirtualDisplay;
        if (display is { Index: >= 0, Width: > 0 })
        {
            var entry = status.Displays.FirstOrDefault(item => item.Index == display.Index);
            if (entry == null)
            {
                entry = new HostStatusDisplayDto
                {
                    Index = display.Index,
                    Width = display.Width,
                    Height = display.Height,
                    RefreshRate = display.RefreshRate
                };
                status.Displays.Add(entry);
            }
            entry.DeviceName = LocalizationService.GetString(display.Exclusive ? "Session_SuperScreen" : "Session_VirtualDisplay");
        }

        bool streamFailed = display?.StreamFailed == true && _hostStatus.SessionVirtualDisplay?.StreamFailed != true;
        if (streamFailed)
        {
            _pendingDisplaySwitchIndex = -1;
            ShowTopToast(LocalizationService.GetString("Session_VirtualDisplayStreamFailed"));
        }

        if (_pendingVirtualDisplayRequest == 0) return;
        if (display == null)
        {
            _pendingVirtualDisplayRequest = 0;
            ShowTopToast(LocalizationService.GetString("Session_VirtualDisplayRestricted"));
            return;
        }
        if (display.RequestId != _pendingVirtualDisplayRequest) return;
        _pendingVirtualDisplayRequest = 0;
        if (display.Result is SessionVirtualDisplayResult.Created or SessionVirtualDisplayResult.Removed)
            _pendingDisplaySwitchIndex = -1;
        if (display.Result == SessionVirtualDisplayResult.Created && display.StreamFailed) return;
        ShowTopToast(display.Result switch
        {
            SessionVirtualDisplayResult.Created => LocalizationService.Format(
                "Session_VirtualDisplayReadyFmt", display.Width, display.Height, display.RefreshRate),
            SessionVirtualDisplayResult.Removed => LocalizationService.GetString("Session_VirtualDisplayRemoved"),
            SessionVirtualDisplayResult.InvalidMode => LocalizationService.GetString("Session_VirtualDisplayInvalidMode"),
            SessionVirtualDisplayResult.DriverUnavailable => LocalizationService.GetString("Session_VirtualDisplayDriverRequired"),
            SessionVirtualDisplayResult.Restricted => LocalizationService.GetString("Session_VirtualDisplayRestricted"),
            _ => LocalizationService.GetString("Session_VirtualDisplayFailed")
        });
    }

    private void CheckSessionVirtualDisplayRequestTimeout()
    {
        if (_pendingVirtualDisplayRequest == 0 ||
            Environment.TickCount64 - _virtualDisplayRequestAt < VirtualDisplayRequestTimeoutMs) return;
        _pendingVirtualDisplayRequest = 0;
        SyncSessionVirtualDisplayMenu();
        if (!_remoteSessionEnded) ShowTopToast(LocalizationService.GetString("Session_VirtualDisplayTimedOut"));
    }
}
