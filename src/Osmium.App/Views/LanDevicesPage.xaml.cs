using System.Globalization;
using System.Net.NetworkInformation;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Navigation;
using Osmium.App.Helpers;
using Osmium.App.Services;
using Osmium.Core.Network;

namespace Osmium.App.Views;

public sealed partial class LanDevicesPage : Page
{
    private LanRemoteService Service => App.Engine.LanRemote;
    private LanPairingPrompt? _pairing;
    private CancellationTokenSource? _operation;
    private bool _showOperationInPage;
    private string? _selectedFingerprint;
    private LanPeer? _selectedPeer;
    private bool _loading;
    private bool _active;
    private string? _pairingQr;
    private readonly DispatcherTimer _pairingQrTimer = new() { Interval = TimeSpan.FromMinutes(1) };

    public LanDevicesPage()
    {
        InitializeComponent();
        _pairingQrTimer.Tick += (_, _) => RefreshPairingQr(renew: true);
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        _active = true;
        _selectedPeer = e.Parameter as LanPeer;
        _selectedFingerprint = _selectedPeer?.Fingerprint ?? e.Parameter as string;
        _loading = true;
        var settings = App.Engine.SettingsService.Settings;
        HostingSwitch.IsOn = Service.IsHosting;
        ListenPortBox.Text = settings.LanListenPort.ToString(CultureInfo.InvariantCulture);
        PortBox.Text = LanRemoteService.DefaultPort.ToString(CultureInfo.InvariantCulture);
        _loading = false;
        LocalizationService.LanguageChanged += UpdateLanguage;
        Service.DevicesChanged += OnDevicesChanged;
        App.Engine.Coordinator.RemoteSessionStateChanged += OnHostStateChanged;
        ApplyLocalization();
        RefreshDevices();
        if (_selectedFingerprint == null && settings.AllowLanRemoteControl && !Service.IsHosting)
            ShowFeedback("Lan_ErrorListen");
    }

    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        _active = false;
        HidePairingQr();
        _pairing = null;
        _operation?.Cancel();
        _operation = null;
        App.Engine.Coordinator.RemoteSessionStateChanged -= OnHostStateChanged;
        Service.DevicesChanged -= OnDevicesChanged;
        LocalizationService.LanguageChanged -= UpdateLanguage;
        base.OnNavigatedFrom(e);
    }

    private void UpdateLanguage() => DispatcherQueue.TryEnqueue(() =>
    {
        if (!_active) return;
        ApplyLocalization();
        RefreshDevices();
    });

    private void OnDevicesChanged() => DispatcherQueue.TryEnqueue(RefreshDevices);

    private void OnHostStateChanged() => DispatcherQueue.TryEnqueue(RefreshDevices);

    private void ApplyLocalization()
    {
        HostingSwitch.Header = LocalizationService.GetString("Lan_AllowHosting");
        HostingSwitch.OnContent = LocalizationService.GetString("Lan_HostEnabled");
        HostingSwitch.OffContent = LocalizationService.GetString("Lan_HostDisabled");
        ListenPortBox.Header = LocalizationService.GetString("Lan_ListenPort");
        ApplyPortButton.Content = LocalizationService.GetString("Lan_ApplyPort");
        PairingQrLabel.Text = LocalizationService.GetString("Lan_ShowPairingQr");
        ManualTitle.Text = LocalizationService.GetString("Lan_ManualTitle");
        AddressBox.Header = LocalizationService.GetString("Lan_HostAddress");
        PortBox.Header = LocalizationService.GetString("Lan_Port");
        ProbeButton.Content = LocalizationService.GetString("Lan_Probe");
        AuthorizedTitle.Text = LocalizationService.GetString("Lan_AuthorizedTitle");
        ForgetPeerButton.Content = LocalizationService.GetString("Lan_Forget");
        CancelButton.Content = LocalizationService.GetString("Dialog_Cancel");
    }

    private void RefreshDevices()
    {
        if (!_active) return;
        bool managing = _selectedFingerprint == null;
        ManagePanel.Visibility = managing ? Visibility.Visible : Visibility.Collapsed;
        PeerPanel.Visibility = managing ? Visibility.Collapsed : Visibility.Visible;
        try
        {
            if (managing)
            {
                PageTitle.Text = LocalizationService.GetString("Lan_Title");
                RefreshAuthorizedControllers(Service.GetAuthorizedControllers());
            }
            else
            {
                var peer = Service.GetDevices().FirstOrDefault(item => item.Fingerprint == _selectedFingerprint);
                if (peer == null && _selectedPeer != null) peer = _selectedPeer with { IsOnline = false, IsPaired = false };
                _selectedPeer = peer;
                PageTitle.Text = peer?.Name ?? LocalizationService.GetString("Lan_Title");
                PeerDetails.Text = peer == null ? LocalizationService.GetString("Status_Offline") :
                    peer.ControllerOnly ? LocalizationService.GetString(peer.IsMobile ? "Lan_MobileController" : "Lan_ControllerOnly") :
                    $"{peer.Address}:{peer.Port} - {LocalizationService.GetString(peer.IsPaired ? "Lan_Paired" : "Lan_Unpaired")}";
                PeerHint.Text = LocalizationService.GetString(peer?.ControllerOnly == true ? "Lan_ControllerOnlyHint" :
                    peer?.IsOnline != true ? "Lan_HostUnavailable" : peer.IsPaired ? "Lan_ConnectHint" : "Lan_PairHint");
                PeerActionButton.Visibility = peer?.CanControl == true ? Visibility.Visible : Visibility.Collapsed;
                PeerActionButton.Content = LocalizationService.GetString(peer?.IsPaired == true ? "Lan_Connect" : "Lan_Pair");
                ForgetPeerButton.Content = LocalizationService.GetString(peer?.ControllerOnly == true ? "Lan_Revoke" : "Lan_Forget");
                ForgetPeerButton.Visibility = peer?.IsPaired == true ? Visibility.Visible : Visibility.Collapsed;
            }
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Could not read local paired devices ({ex.GetType().Name})");
            ShowFeedback("Lan_ErrorStorage");
        }

        RefreshHostingControls();
    }

    private void RefreshAuthorizedControllers(IReadOnlyList<LanPeer> controllers)
    {
        AuthorizedList.Children.Clear();
        if (controllers.Count == 0)
        {
            AuthorizedList.Children.Add(new TextBlock { Text = LocalizationService.GetString("Lan_NoAuthorizedControllers") });
            return;
        }

        foreach (var controller in controllers)
        {
            var label = new TextBlock
            {
                Text = controller.IsMobile ? $"{controller.Name} - {LocalizationService.GetString("Lan_MobileController")}" : controller.Name,
                TextWrapping = TextWrapping.Wrap,
                VerticalAlignment = VerticalAlignment.Center
            };
            var revoke = new Button { Content = LocalizationService.GetString("Lan_Revoke"), Tag = controller };
            revoke.Click += RevokeController_Click;
            var row = new Grid { ColumnSpacing = 12 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            Grid.SetColumn(revoke, 1);
            row.Children.Add(label);
            row.Children.Add(revoke);
            AuthorizedList.Children.Add(row);
        }
    }

    private void RefreshHostingControls()
    {
        if (!_active) return;
        bool hosting = Service.IsHosting;
        if (HostingSwitch.IsOn != hosting)
        {
            _loading = true;
            HostingSwitch.IsOn = hosting;
            _loading = false;
        }
        bool beingControlled = App.Engine.Coordinator.HasActiveHostPipeline;
        bool canAccept = App.Engine.Coordinator.EffectiveAllowRemoteControl;
        PairingQrButton.IsEnabled = hosting && canAccept && !beingControlled && _selectedFingerprint == null;
        if (!PairingQrButton.IsEnabled) HidePairingQr();
        else if (PairingQrButton.IsChecked == true) RefreshPairingQr();
        HostingSwitch.IsEnabled = !beingControlled;
        ListenPortBox.IsEnabled = !beingControlled;
        ApplyPortButton.IsEnabled = !beingControlled;
        AuthorizedList.IsHitTestVisible = !beingControlled;
        PairingStatus.Text = LocalizationService.GetString(!hosting ? "Lan_HostOffHint" :
            !canAccept ? "Lan_HostControlDisabled" : "Lan_HostPairingHint");
        PairingProgress.Visibility = _pairing == null ? Visibility.Collapsed : Visibility.Visible;
        PeerHint.Visibility = _pairing == null ? Visibility.Visible : Visibility.Collapsed;
        PairingCode.Text = _pairing?.Code ?? string.Empty;
        PairingInstructions.Text = _pairing == null ? string.Empty :
            LocalizationService.Format("Lan_PairOutgoingFmt", _pairing.PeerName, _pairing.PeerAddress);
        bool busy = _operation != null;
        ProbeButton.IsEnabled = !busy;
        PeerActionButton.IsEnabled = !busy && _selectedPeer is { CanControl: true } && (_selectedPeer.IsPaired || !beingControlled);
        ForgetPeerButton.IsEnabled = !busy && !beingControlled;
        bool showProgress = busy && _showOperationInPage;
        CancelButton.Visibility = showProgress ? Visibility.Visible : Visibility.Collapsed;
        WorkProgress.Visibility = CancelButton.Visibility;
        WorkProgress.IsActive = showProgress;
    }

    private void PairingQrButton_Click(object sender, RoutedEventArgs e)
    {
        if (PairingQrButton.IsChecked != true)
        {
            HidePairingQr();
            return;
        }
        NetworkChange.NetworkAddressChanged += OnPairingAddressChanged;
        PairingQrPanel.Visibility = Visibility.Visible;
        RefreshPairingQr(renew: true);
    }

    private void OnPairingAddressChanged(object? sender, EventArgs e) => DispatcherQueue.TryEnqueue(() => RefreshPairingQr());

    private void HidePairingQr()
    {
        if (PairingQrPanel.Visibility != Visibility.Visible) return;
        NetworkChange.NetworkAddressChanged -= OnPairingAddressChanged;
        _pairingQrTimer.Stop();
        Service.HidePairingCode();
        PairingQrButton.IsChecked = false;
        PairingQrPanel.Visibility = Visibility.Collapsed;
        PairingQrImage.Source = null;
        _pairingQr = null;
    }

    private void RefreshPairingQr(bool renew = false)
    {
        if (!_active || PairingQrButton.IsChecked != true) return;
        string? code = Service.GetPairingCode(renew);
        if (code != _pairingQr)
        {
            _pairingQrTimer.Stop();
            PairingQrImage.Source = code == null ? null : QrCodeBitmap.Create(code, targetPixels: 660);
            _pairingQr = code;
            if (code != null) _pairingQrTimer.Start();
        }
        PairingQrFrame.Visibility = code == null ? Visibility.Collapsed : Visibility.Visible;
        PairingQrHint.Text = LocalizationService.GetString(code == null ? "Lan_PairingQrNoNetwork" : "Lan_PairingQrHint");
    }

    private void HostingSwitch_Toggled(object sender, RoutedEventArgs e)
    {
        if (!_loading && _active) ApplyHosting(HostingSwitch.IsOn);
    }

    private void ApplyPortButton_Click(object sender, RoutedEventArgs e) => ApplyHosting(Service.IsHosting);

    private void ApplyHosting(bool enabled)
    {
        if (App.Engine.Coordinator.HasActiveHostPipeline) return;
        var settingsService = App.Engine.SettingsService;
        var settings = settingsService.Settings;
        bool wasEnabled = settings.AllowLanRemoteControl;
        int oldPort = settings.LanListenPort;
        bool wasHosting = Service.IsHosting;
        try
        {
            if (!TryReadPort(ListenPortBox.Text, out int port) || port < 1024)
            {
                if (enabled || (!wasHosting && !wasEnabled)) throw new LanRemoteException("Lan_ErrorListenPort");
                port = oldPort;
            }
            Service.SetHosting(enabled, port);
            settings.AllowLanRemoteControl = enabled;
            settings.LanListenPort = port;
            settingsService.SaveSettings();
            ShowFeedback(null);
        }
        catch (Exception ex)
        {
            settings.AllowLanRemoteControl = wasEnabled;
            settings.LanListenPort = oldPort;
            try { Service.SetHosting(wasHosting, oldPort); }
            catch (Exception restore) { App.Engine.Logging.Warn($"Could not restore the LAN listener ({restore.GetType().Name})"); }
            ShowFeedback(ex is LanRemoteException failure ? failure.ResourceKey : "Lan_ErrorListen");
        }
        RefreshHostingControls();
    }

    private async void ProbeButton_Click(object sender, RoutedEventArgs e)
    {
        string address = AddressBox.Text;
        if (!TryReadPort(PortBox.Text, out int port))
        {
            ShowFeedback("Lan_ErrorAddress");
            return;
        }
        await RunOperationAsync(async operation =>
        {
            var peer = await Service.ProbeAsync(address, port, operation.Token);
            if (!operation.IsCancellationRequested) App.MainWindowInstance?.NavigateToLanPeer(peer);
        });
    }

    private async void PeerActionButton_Click(object sender, RoutedEventArgs e)
    {
        if (_selectedPeer is not { CanControl: true } peer) return;
        if (peer.IsPaired)
        {
            if (App.CurrentApp is not { } app) return;
            await RunOperationAsync(operation => app.RunRemoteConnectionAsync(peer.Name, async (ui, token) =>
            {
                try
                {
                    await Service.ConnectAsync(peer, () => DispatcherQueue.TryEnqueue(() => EndOperation(operation)), token, ui);
                    return (true, string.Empty);
                }
                catch (LanRemoteException ex)
                {
                    if ((ui.Recovering && ex.ResourceKey == "Lan_ErrorBusy") ||
                        ex.ResourceKey == "Lan_ErrorAddress" ||
                        (ex.ResourceKey == "Lan_ErrorMedia" && ui.Recovery?.RetryLanMedia() == true))
                        ui.RetryDelayMs = 0;
                    return (false, LocalizationService.GetString(ex.ResourceKey));
                }
                catch (OperationCanceledException) when (!token.IsCancellationRequested)
                {
                    ui.RetryDelayMs = 0;
                    return (false, LocalizationService.GetString("Lan_ErrorTimeout"));
                }
                catch (Exception ex) when (ex is not OperationCanceledException)
                {
                    if (ex is System.Net.Sockets.SocketException or IOException) ui.RetryDelayMs = 0;
                    App.Engine.Logging.Warn($"LAN connection failed ({ex.GetType().Name})");
                    return (false, LocalizationService.GetString("Lan_ErrorUnavailable"));
                }
            }, cancellation: operation.Token, pairedLan: true), showInPage: false);
        }
        else
        {
            await RunOperationAsync(async operation =>
            {
                var progress = new Progress<LanPairingPrompt>(prompt =>
                {
                    if (!_active || !ReferenceEquals(_operation, operation) || operation.IsCancellationRequested) return;
                    _pairing = prompt;
                    RefreshHostingControls();
                });
                var paired = await Service.PairAsync(peer, progress, operation.Token);
                if (!_active || !ReferenceEquals(_operation, operation)) return;
                _selectedPeer = paired;
                RefreshDevices();
            });
        }
    }

    private void CancelButton_Click(object sender, RoutedEventArgs e) => _operation?.Cancel();

    private async Task RunOperationAsync(Func<CancellationTokenSource, Task> action, bool showInPage = true)
    {
        if (_operation != null) return;
        using var operation = new CancellationTokenSource();
        _operation = operation;
        _showOperationInPage = showInPage;
        ShowFeedback(null);
        RefreshHostingControls();
        try
        {
            await action(operation);
        }
        catch (OperationCanceledException)
        {
            if (_active && !operation.IsCancellationRequested) ShowFeedback("Lan_ErrorTimeout");
        }
        catch (LanRemoteException ex)
        {
            if (_active) ShowFeedback(ex.ResourceKey);
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"LAN operation failed ({ex.GetType().Name})");
            if (_active) ShowFeedback("Lan_ErrorUnavailable");
        }
        finally
        {
            EndOperation(operation);
        }
    }

    private void EndOperation(CancellationTokenSource operation)
    {
        if (!ReferenceEquals(_operation, operation)) return;
        _operation = null;
        _pairing = null;
        RefreshHostingControls();
    }

    private async void RevokeController_Click(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Tag: LanPeer peer }) await ForgetAsync(peer, controller: true);
    }

    private async void ForgetPeerButton_Click(object sender, RoutedEventArgs e)
    {
        if (_selectedPeer is { } peer) await ForgetAsync(peer, peer.ControllerOnly);
    }

    private async Task ForgetAsync(LanPeer peer, bool controller)
    {
        if (App.Engine.Coordinator.HasActiveHostPipeline) return;
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            Title = LocalizationService.GetString("Lan_Forget"),
            Content = LocalizationService.Format("Lan_ForgetPromptFmt", peer.Name),
            PrimaryButtonText = LocalizationService.GetString(controller ? "Lan_Revoke" : "Lan_Forget"),
            CloseButtonText = LocalizationService.GetString("Dialog_Cancel"),
            DefaultButton = ContentDialogButton.Close
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary || App.Engine.Coordinator.HasActiveHostPipeline) return;
        try
        {
            Service.Forget(peer.Fingerprint, controller);
            RefreshDevices();
        }
        catch (Exception ex)
        {
            App.Engine.Logging.Warn($"Could not revoke local pairing ({ex.GetType().Name})");
            ShowFeedback("Lan_ErrorStorage");
        }
    }

    private void ShowFeedback(string? key) => Feedback.Text = key == null ? string.Empty : LocalizationService.GetString(key);

    private static bool TryReadPort(string text, out int port) =>
        int.TryParse(text.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out port) && port is > 0 and <= 65535;
}
