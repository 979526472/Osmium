using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Interop;

namespace Osmium.App.Views;

public sealed partial class SettingsPage
{
    private bool? _hidMaestroInstalled;
    private bool _updatingHidMaestro;

    private static bool CanManageInputDrivers => !InputDriverSetup.IsBusy &&
        !App.Engine.Coordinator.IsHostSettingsLocked && !App.Engine.Coordinator.IsHostStreaming;

    private void RefreshInputDriverSettings()
    {
        _hidMaestroInstalled = null;
        RefreshHidMaestroSetting();
        RefreshHostDriverRowStatus();
    }

    private void RefreshHidMaestroSetting()
    {
        if (HostHidMaestroSwitch == null) return;
        var settings = App.Engine.SettingsService.Settings;
        bool installed = _hidMaestroInstalled ??= HidMaestroInput.HasMatchingDrivers();
        bool enabled = settings.HostAllowHidMaestro && installed;
        HostHidMaestroSwitch.IsEnabled = CanManageInputDrivers && (enabled ||
            (settings.HostAllowInputControl && settings.HostAllowVirtualKeyboard && HidMaestroInput.IsSupported));
        UninstallHidMaestroBtn.Visibility = installed ? Visibility.Visible : Visibility.Collapsed;
        UninstallHidMaestroBtn.IsEnabled = CanManageInputDrivers && installed;
        _updatingHidMaestro = true;
        try { HostHidMaestroSwitch.IsOn = enabled; }
        finally { _updatingHidMaestro = false; }
        RowHostHidMaestro.Description = LocalizationService.GetString(
            !HidMaestroInput.IsSupported ? "Host_HidMaestroPlatform" :
            !installed ? "Host_HidMaestroMissing" :
            !HidMaestroInput.CanRun ? "Host_HidMaestroAdmin" : "Host_HidMaestroDesc");
    }

    private async void HostHidMaestroSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || _updatingHidMaestro) return;
        var settings = App.Engine.SettingsService.Settings;
        bool enable = HostHidMaestroSwitch.IsOn;
        if (!CanManageInputDrivers || (enable && (!settings.HostAllowVirtualKeyboard || !settings.HostAllowInputControl)))
        {
            RefreshHidMaestroSetting();
            return;
        }

        if (enable && _hidMaestroInstalled != true)
        {
            await InputDriverSetup.ExecuteAsync(InputDrivers.HidMaestro, install: true);
            return;
        }

        settings.HostAllowHidMaestro = enable;
        settings.AutoInstallHidMaestro = enable;
        App.Engine.SettingsService.SaveSettings();
        RefreshHidMaestroSetting();
    }

    private async void UninstallHidMaestroBtn_Click(object sender, RoutedEventArgs e) =>
        await ConfirmInputDriverRemovalAsync(InputDrivers.HidMaestro);
}
