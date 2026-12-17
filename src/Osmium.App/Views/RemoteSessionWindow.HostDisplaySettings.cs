using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Network;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private enum HostDisplaySetting { Scale = 1, RefreshRate = 2, Hdr = 3, Orientation = 4 }

    private HostSystemDisplayDto? _systemDisplay;

    private bool CanChangeHostDisplay => _systemDisplay is { Token: not 0 } display &&
        display.Index == _hostStatus.ActiveDisplayIndex && !WaitingForDisplaySwitch &&
        (!IsViewingSessionVirtualDisplay || _hostStatus.SessionVirtualDisplay?.Exclusive == true) &&
        !_hostStatus.RequiresSecureDesktopInput && !_isClosed && !_remoteSessionEnded;

    private void ApplyHostDisplaySettingsLocalization()
    {
        MenuSubHostDisplay.Text = LocalizationService.GetString("Session_HostDisplaySettings");
        HostScaleMenu.Text = LocalizationService.GetString("Session_HostDisplayScale");
        HostRefreshRateMenu.Text = LocalizationService.GetString("Session_HostDisplayRefreshRate");
        HostSystemHdrItem.Text = LocalizationService.GetString("Session_HostDisplayHdr");
        HostOrientationMenu.Text = LocalizationService.GetString("Session_HostDisplayOrientation");
        if (_systemDisplay is { } display) BuildHostOrientationOptions(display);
    }

    private void UpdateHostDisplaySettings(HostSystemDisplayDto display)
    {
        if (IsViewOnly) return;
        if (_systemDisplay is { } previous && previous.Token == display.Token &&
            previous.Index == display.Index && previous.Scale == display.Scale &&
            previous.RefreshRate == display.RefreshRate && previous.HdrSupported == display.HdrSupported &&
            previous.HdrEnabled == display.HdrEnabled && previous.Scales.SequenceEqual(display.Scales) &&
            previous.RefreshRates.SequenceEqual(display.RefreshRates) &&
            previous.Orientation == display.Orientation && previous.Orientations.SequenceEqual(display.Orientations)) return;

        _systemDisplay = display;
        BuildHostDisplayOptions(HostScaleMenu, display.Scales, display.Scale, value => $"{value}%", HostDisplaySetting.Scale);
        BuildHostDisplayOptions(HostRefreshRateMenu, display.RefreshRates, display.RefreshRate, value => $"{value} Hz",
            HostDisplaySetting.RefreshRate);
        BuildHostOrientationOptions(display);
        HostSystemHdrItem.Visibility = display.HdrSupported ? Visibility.Visible : Visibility.Collapsed;
        HostSystemHdrItem.IsChecked = display.HdrEnabled;
        SyncHostDisplaySettingsMenu();
    }

    private void BuildHostOrientationOptions(HostSystemDisplayDto display)
    {
        int[] options = display.Orientations.Where(value => value is >= 0 and <= 3).Distinct().ToArray();
        BuildHostDisplayOptions(HostOrientationMenu, options.Length > 1 ? options : [], display.Orientation,
            value => RotationLabel((4 - value) % 4), HostDisplaySetting.Orientation);
    }

    private void BuildHostDisplayOptions(MenuFlyoutSubItem menu, int[] options, int selected, Func<int, string> label,
        HostDisplaySetting setting)
    {
        menu.Items.Clear();
        menu.Visibility = options.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        foreach (int option in options)
        {
            var item = new RadioMenuFlyoutItem
            {
                Text = label(option),
                GroupName = setting.ToString(),
                Tag = option,
                IsChecked = option == selected
            };
            item.Click += (_, _) =>
            {
                foreach (var radio in menu.Items.OfType<RadioMenuFlyoutItem>())
                    radio.IsChecked = Equals(radio.Tag, selected);
                SendHostDisplaySetting(setting, option);
            };
            menu.Items.Add(item);
        }
    }

    private void SyncHostDisplaySettingsMenu()
    {
        var visibility = _systemDisplay is { Token: not 0 } display &&
            (display.Scales.Length != 0 || display.RefreshRates.Length != 0 ||
             HostOrientationMenu.Visibility == Visibility.Visible || display.HdrSupported)
            ? Visibility.Visible : Visibility.Collapsed;
        MenuSubHostDisplay.Visibility = visibility;
        HostDisplaySettingsSeparator.Visibility = visibility;
        MenuSubHostDisplay.IsEnabled = CanChangeHostDisplay;
    }

    private void HostSystemHdr_Click(object sender, RoutedEventArgs e)
    {
        if (_systemDisplay is not { HdrSupported: true } display) return;
        HostSystemHdrItem.IsChecked = display.HdrEnabled;
        SendHostDisplaySetting(HostDisplaySetting.Hdr, display.HdrEnabled ? 0 : 1);
    }

    private void SendHostDisplaySetting(HostDisplaySetting setting, int value)
    {
        if (!CanChangeHostDisplay || _clientHandle == IntPtr.Zero || _systemDisplay == null) return;
        NativeMethods.Osmium_ClientSetHostDisplaySetting(_clientHandle, _systemDisplay.Token,
            _systemDisplay.Index, (int)setting, value);
    }
}
