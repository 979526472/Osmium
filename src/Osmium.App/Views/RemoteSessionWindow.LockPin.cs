using System.Security.Cryptography;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Interop;
using Osmium.Core.Services;

namespace Osmium.App.Views;

public sealed partial class RemoteSessionWindow
{
    private enum LockPinStage { Initial, Preparing, Sent, Done }

    private LockPinStage _pinStage;
    private LockPinStore? _pinStore;

    private void InitializeLockPin()
    {
        if (IsViewOnly || !_launchArgs.Encrypted || string.IsNullOrWhiteSpace(_launchArgs.TargetDeviceId)) return;
        if (_launchArgs.IsLan)
        {
            _pinStore = new LockPinStore("lan", "", _launchArgs.TargetDeviceId);
        }
        else if (!string.IsNullOrWhiteSpace(_launchArgs.LockPinOwner))
        {
            _pinStore = new LockPinStore(_launchArgs.SignalingServerUrl, _launchArgs.LockPinOwner,
                _launchArgs.TargetDeviceId);
        }
    }

    private bool CanManageLockPin => _pinStore != null && !_isClosed && !_remoteSessionEnded &&
        _clientHandle != IntPtr.Zero && _hostStatus.LockPinSupported && _hostStatus.Keyboard?.InputAllowed != false &&
        (_launchArgs.IsLan || (App.Engine.AccountService.IsLoggedIn && !App.Engine.AccountService.IsLocked &&
                               App.Engine.AccountService.CurrentUserId == _launchArgs.LockPinOwner));

    private void CancelPendingLockPin()
    {
        if (_pinStage is LockPinStage.Initial or LockPinStage.Preparing) _pinStage = LockPinStage.Done;
    }

    private void UpdateLockPin()
    {
        LockPinMenuItem.Visibility = CanManageLockPin ? Visibility.Visible : Visibility.Collapsed;
        if (!_firstVideoFrameSeen || _pinStore == null || _pinStage == LockPinStage.Done) return;
        try
        {
            if (!CanManageLockPin || !_hostStatus.ScreenLocked)
            {
                if (_pinStage == LockPinStage.Sent && CanManageLockPin && !_hostStatus.ScreenLocked)
                    _pinStore.ConfirmUnlock();
                _pinStage = LockPinStage.Done;
                return;
            }

            if (_pinStage == LockPinStage.Sent)
            {
                if (_hostStatus.LockPinReadyAt < 0) LockPinFailed();
                return;
            }
            if (!CanForwardKeyboard)
            {
                _pinStage = LockPinStage.Done;
                return;
            }
            if (_pinStage == LockPinStage.Initial)
            {
                _pinStage = LockPinStage.Done;
                if (!_pinStore.Exists) return;
                if (_pinStore.Paused)
                {
                    ShowTopToast(LocalizationService.GetString("Session_LockPinPaused"));
                    return;
                }
                _pinStage = LockPinStage.Preparing;
                NativeMethods.Osmium_ClientSendSystemAction(_clientHandle, 8);
                _ = WatchLockPinAsync();
                return;
            }
            long readyAt = _hostStatus.LockPinReadyAt;
            if (readyAt == 0 || !_hostStatus.SecureDesktopActive) return;
            if (readyAt < 0)
            {
                LockPinFailed();
                return;
            }
            byte[] digits = _pinStore.Take();
            try
            {
                _pinStage = LockPinStage.Sent;
                if (!CanForwardKeyboard || NativeMethods.Osmium_ClientSendLockPin(
                        _clientHandle, (ulong)readyAt, digits, digits.Length) == 0)
                    LockPinFailed();
            }
            finally
            {
                CryptographicOperations.ZeroMemory(digits);
            }
        }
        catch
        {
            _pinStage = LockPinStage.Done;
            ShowTopToast(LocalizationService.GetString("Session_LockPinStorageError"));
        }
    }

    private async Task WatchLockPinAsync()
    {
        await Task.Delay(TimeSpan.FromSeconds(10));
        if (!_isClosed && !_remoteSessionEnded && _pinStage is LockPinStage.Preparing or LockPinStage.Sent)
            LockPinFailed();
    }

    private void LockPinFailed()
    {
        bool preparing = _pinStage == LockPinStage.Preparing;
        _pinStage = LockPinStage.Done;
        ShowTopToast(LocalizationService.GetString(preparing ? "Session_LockPinNotReady" : "Session_LockPinManual"));
    }

    private async void LockPinMenuItem_Click(object sender, RoutedEventArgs e)
    {
        if (!CanManageLockPin || _pinStore == null || RootSessionGrid.XamlRoot == null) return;
        _pinStage = LockPinStage.Done;
        var box = new PasswordBox
        {
            PlaceholderText = LocalizationService.GetString("Session_LockPinDigits"),
            PasswordRevealMode = PasswordRevealMode.Hidden,
            MaxLength = 127
        };
        var body = new StackPanel { Spacing = 12 };
        body.Children.Add(new TextBlock
        {
            TextWrapping = TextWrapping.Wrap,
            Text = LocalizationService.GetString(_pinStore.Paused ? "Session_LockPinPaused" :
                _pinStore.Exists ? "Session_LockPinEnabled" : "Session_LockPinHint")
        });
        body.Children.Add(box);
        var dialog = new ContentDialog
        {
            XamlRoot = RootSessionGrid.XamlRoot,
            RequestedTheme = RootSessionGrid.ActualTheme,
            Title = LocalizationService.GetString("Session_LockPin"),
            Content = body,
            PrimaryButtonText = LocalizationService.GetString("Session_LockPinSave"),
            IsPrimaryButtonEnabled = false,
            SecondaryButtonText = _pinStore.Exists ? LocalizationService.GetString("Session_LockPinDelete") : "",
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel")
        };
        box.PasswordChanged += (_, _) => dialog.IsPrimaryButtonEnabled = LockPinStore.IsValid(box.Password);
        _openFlyoutCount++;
        ReleaseCursorCapture(manualPause: false);
        ReleaseHeldRemoteInput(includeKeys: true);
        SyncKeyboardHookAndCursorCapture();
        try
        {
            var result = await dialog.ShowAsync();
            if (!CanManageLockPin || result == ContentDialogResult.None) return;
            if (result == ContentDialogResult.Primary)
                _pinStore.Save(box.Password);
            else
                _pinStore.Delete();
            ShowTopToast(LocalizationService.GetString(result == ContentDialogResult.Primary
                ? "Session_LockPinSaved" : "Session_LockPinRemoved"));
        }
        catch
        {
            if (!_isClosed) ShowTopToast(LocalizationService.GetString("Session_LockPinStorageError"));
        }
        finally
        {
            box.Password = "";
            _openFlyoutCount--;
            if (!_isClosed && !_remoteSessionEnded && _openFlyoutCount == 0)
            {
                VideoInputSurface.Focus(FocusState.Programmatic);
                SyncKeyboardHookAndCursorCapture();
            }
        }
    }
}
