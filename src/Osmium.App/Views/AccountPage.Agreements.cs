using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;
using Osmium.Core.Services;

namespace Osmium.App.Views;

public sealed partial class AccountPage
{
    private AgreementManifest? _agreements;
    private Uri? _agreementOrigin;
    private int _agreementGeneration;

    private void ApplyAgreementStrings()
    {
        TermsCheck.Content = PrivacyCheck.Content = LocalizationService.GetString("Acc_AgreementRead");
        TermsLink.Content = LocalizationService.GetString("Acc_Terms");
        PrivacyLink.Content = LocalizationService.GetString("Acc_Privacy");
        CrossBorderLink.Content = LocalizationService.GetString("Acc_CrossBorder");
        RecipientsLink.Content = LocalizationService.GetString("Acc_Recipients");
        RetryAgreements.Content = LocalizationService.GetString("Acc_AgreementsRetry");
        AgreementsChangedText.Text = LocalizationService.GetString("Acc_AgreementsChanged");
    }

    private void ResetAgreementConsent()
    {
        _agreementGeneration++;
        _agreements = null;
        var account = App.Engine.AccountService;
        _agreementOrigin = account.GetServiceBaseUri();
        account.SetAgreementConsent(_agreementOrigin, null);
        TermsCheck.IsChecked = PrivacyCheck.IsChecked = false;
        TermsCheck.IsEnabled = PrivacyCheck.IsEnabled = false;
    }

    private async Task LoadAgreementsAsync(bool changed = false)
    {
        ResetAgreementConsent();
        int generation = _agreementGeneration;
        AgreementsChangedText.Visibility = changed ? Visibility.Visible : Visibility.Collapsed;
        RetryAgreements.Visibility = Visibility.Collapsed;
        AgreementsLoading.Visibility = Visibility.Visible;
        ApplyAuthAvailabilityUi();
        var account = App.Engine.AccountService;
        var manifest = await account.GetAgreementsAsync();
        if (generation != _agreementGeneration || account.IsLoggedIn) return;
        AgreementsLoading.Visibility = Visibility.Collapsed;
        if (_agreementOrigin != account.GetServiceBaseUri()) manifest = null;
        _agreements = manifest;
        TermsCheck.IsEnabled = PrivacyCheck.IsEnabled = manifest != null;
        RetryAgreements.Visibility = manifest == null ? Visibility.Visible : Visibility.Collapsed;
    }

    private void AgreementCheck_Changed(object sender, RoutedEventArgs e)
    {
        if (_agreementOrigin == null) return;
        var accepted = TermsCheck.IsChecked == true && PrivacyCheck.IsChecked == true;
        App.Engine.AccountService.SetAgreementConsent(_agreementOrigin, accepted ? _agreements : null);
        if (accepted) AgreementsChangedText.Visibility = Visibility.Collapsed;
        ApplyAuthAvailabilityUi();
    }

    private void AgreementLink_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not HyperlinkButton { Tag: string id }) return;
        var account = App.Engine.AccountService;
        var document = _agreements?.Documents.FirstOrDefault(d => d.Id == id);
        var suffix = document != null && _agreementOrigin == account.GetServiceBaseUri()
            ? "?v=" + document.Hash : "";
        OpenUrlInSystemBrowser(account.ResolveServiceUri("/api/legal/" + id + suffix).AbsoluteUri);
    }

    private void RetryAgreements_Click(object sender, RoutedEventArgs e) => _ = LoadAgreementsAsync();

    private void OnAgreementsChanged() => DispatcherQueue.TryEnqueue(() =>
    {
        if (!IsLoaded || App.Engine.AccountService.IsLoggedIn) return;
        if (_inQrLoginFlow) BtnQrBack_Click(this, new RoutedEventArgs());
        _wizardStep = -1;
        UpdateWizardUiState(snapPanels: true);
        _ = LoadAgreementsAsync(true);
    });
}
