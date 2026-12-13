using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Interop;

namespace Osmium.App.Views;

public sealed partial class SettingsPage
{
    private bool _preparingHidMaestro;
    private bool _hidMaestroSetupFailed;
    private bool? _hidMaestroInstalled;
    private bool _updatingHidMaestro;

    private bool CanChangeHidMaestro => !App.Engine.Coordinator.IsHostSettingsLocked &&
                                        !App.Engine.Coordinator.IsHostStreaming;

    private void RefreshHidMaestroSetting()
    {
        if (HostHidMaestroSwitch == null) return;
        var settings = App.Engine.SettingsService.Settings;
        var available = HidMaestroInput.CanRun;
        bool enabled = settings.HostAllowHidMaestro && (_hidMaestroInstalled ??= HidMaestroInput.HasMatchingDrivers());
        HostHidMaestroSwitch.IsEnabled = !_preparingHidMaestro && CanChangeHidMaestro &&
            (enabled || (settings.HostAllowInputControl &&
                settings.HostAllowVirtualKeyboard && available));
        if (!_preparingHidMaestro)
        {
            _updatingHidMaestro = true;
            try { HostHidMaestroSwitch.IsOn = enabled; }
            finally { _updatingHidMaestro = false; }
        }
        RowHostHidMaestro.Description = LocalizationService.GetString(
            !HidMaestroInput.IsSupported ? "Host_HidMaestroPlatform" :
            !available ? "Host_HidMaestroAdmin" :
            _preparingHidMaestro ? "Host_HidMaestroPreparing" :
            _hidMaestroSetupFailed ? "Host_HidMaestroFailed" : "Host_HidMaestroDesc");
    }

    private async void HostHidMaestroSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || _preparingHidMaestro || _updatingHidMaestro) return;
        var settings = App.Engine.SettingsService.Settings;
        if (!CanChangeHidMaestro)
        {
            RefreshHidMaestroSetting();
            return;
        }

        _preparingHidMaestro = true;
        _hidMaestroSetupFailed = false;
        try
        {
            if (HostHidMaestroSwitch.IsOn)
            {
                if (XamlRoot == null || !HidMaestroInput.CanRun) return;
                RefreshHidMaestroSetting();
                var dialog = new ContentDialog
                {
                    XamlRoot = XamlRoot,
                    RequestedTheme = ActualTheme,
                    Title = LocalizationService.GetString("Host_HidMaestroConfirmTitle"),
                    Content = LocalizationService.GetString("Host_HidMaestroConfirm"),
                    PrimaryButtonText = LocalizationService.GetString("Host_HidMaestroEnable"),
                    CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
                    DefaultButton = ContentDialogButton.Close
                };
                if (await dialog.ShowAsync() != ContentDialogResult.Primary || !CanChangeHidMaestro ||
                    !settings.HostAllowVirtualKeyboard || !settings.HostAllowInputControl) return;
                if (!await Task.Run(HidMaestroInput.PrepareLocally))
                {
                    _hidMaestroSetupFailed = true;
                    return;
                }
                _hidMaestroInstalled = true;
                if (!CanChangeHidMaestro) return;
            }
            settings.HostAllowHidMaestro = HostHidMaestroSwitch.IsOn;
            App.Engine.SettingsService.SaveSettings();
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"HIDMaestro setup failed: {ex.Message}");
            _hidMaestroSetupFailed = true;
        }
        finally
        {
            _preparingHidMaestro = false;
            RefreshHidMaestroSetting();
        }
    }
}
