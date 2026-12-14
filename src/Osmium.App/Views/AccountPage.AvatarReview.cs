using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;

namespace Osmium.App.Views;

public sealed partial class AccountPage
{
    private DispatcherTimer? _avatarTimer;
    private string? _pendingAvatar;
    private bool _checkingAvatar;
    private long _nextReviewCheck;

    private void UpdateAvatarReview()
    {
        var account = App.Engine.AccountService;
        var review = account.IsLoggedIn ? account.AvatarReview : null;
        if (review?.Pending != true)
        {
            bool finished = _pendingAvatar != null && _pendingAvatar == review?.Id;
            StopAvatarReview();
            if (finished)
            {
                var (severity, key) = review!.State switch
                {
                    "approved" => (InfoBarSeverity.Success, "Acc_AvatarReviewApproved"),
                    "rejected" => (InfoBarSeverity.Warning, "Acc_AvatarReviewRejected"),
                    _ => (InfoBarSeverity.Warning, "Acc_AvatarReviewUnavailable")
                };
                ShowStatus(severity, LocalizationService.GetString(key));
            }
            return;
        }

        if (!IsLoaded) return;
        ProfileAvatarFrame.Width = ProfileAvatarFrame.Height = 62;
        ProfileAvatarFrame.CornerRadius = new CornerRadius(31);
        AvatarEllipse.Width = AvatarEllipse.Height = 60;
        AvatarReviewTitle.Text = LocalizationService.GetString("Acc_AvatarReviewPending");
        AvatarReviewShade.Visibility = Visibility.Visible;
        AvatarReviewTime.Text = review.Elapsed.ToString(@"mm\:ss");
        if (_pendingAvatar == review.Id) return;
        _pendingAvatar = review.Id;
        _nextReviewCheck = Environment.TickCount64 + 15000;
        if (_avatarTimer == null)
        {
            _avatarTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            _avatarTimer.Tick += AvatarReviewTick;
        }
        _avatarTimer.Start();
    }

    private async void AvatarReviewTick(object? sender, object args)
    {
        UpdateAvatarReview();
        if (_pendingAvatar == null || _checkingAvatar || Environment.TickCount64 < _nextReviewCheck) return;
        _checkingAvatar = true;
        _nextReviewCheck = Environment.TickCount64 + 15000;
        try
        {
            await App.Engine.AccountService.GetAccountStatusAsync();
        }
        finally
        {
            _checkingAvatar = false;
        }
    }

    private void StopAvatarReview()
    {
        _avatarTimer?.Stop();
        _pendingAvatar = null;
        AvatarReviewShade.Visibility = Visibility.Collapsed;
        ProfileAvatarFrame.Width = ProfileAvatarFrame.Height = 38;
        ProfileAvatarFrame.CornerRadius = new CornerRadius(19);
        AvatarEllipse.Width = AvatarEllipse.Height = 36;
    }
}
