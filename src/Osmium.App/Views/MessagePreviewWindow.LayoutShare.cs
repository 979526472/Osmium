using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Osmium.App.Services;
using Windows.Storage.Streams;

namespace Osmium.App.Views;

internal sealed partial class MessagePreviewWindow
{
    private async Task RenderLayoutShareAsync(MessageSender sender, string name, bool accepted, CancellationToken token)
    {
        var displayName = sender.Username ?? LocalizationService.GetString("MessageCenter_ShareSender");
        var avatar = new PersonPicture { Width = 48, Height = 48, DisplayName = displayName };
        var profile = new StackPanel
        {
            VerticalAlignment = VerticalAlignment.Center,
            Spacing = 3,
            Children =
            {
                new TextBlock
                {
                    Text = displayName, FontFamily = _font, FontWeight = FontWeights.SemiBold,
                    TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true
                },
                new TextBlock
                {
                    Text = sender.Email ?? LocalizationService.GetString("Acc_EmailUnbound"),
                    Style = (Style)Application.Current.Resources["OsmiumSecondaryTextStyle"],
                    TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true
                }
            }
        };
        Grid.SetColumn(profile, 1);
        _body.Children.Add(new Grid
        {
            ColumnDefinitions =
            {
                new ColumnDefinition { Width = GridLength.Auto },
                new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) }
            },
            ColumnSpacing = 12,
            Margin = new Thickness(0, 0, 0, 8),
            Children = { avatar, profile }
        });
        _body.Children.Add(new TextBlock
        {
            Text = LocalizationService.Format("MessageCenter_ShareBody", name), FontFamily = _font,
            TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true
        });
        _body.Children.Add(new TextBlock
        {
            Text = LocalizationService.GetString(accepted ? "MessageCenter_ShareAccepted" : "MessageCenter_ShareGuide"),
            FontFamily = _font, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true
        });

        if (sender.Avatar is not { Length: <= 92000 } data || !data.StartsWith("data:image/", StringComparison.Ordinal)) return;
        int comma = data.IndexOf(',');
        if (comma < 0 || data[..comma] is not ("data:image/png;base64" or "data:image/jpeg;base64" or "data:image/webp;base64")) return;
        try
        {
            byte[] bytes = Convert.FromBase64String(data[(comma + 1)..]);
            if (bytes.Length is < 16 or > 65536) return;
            using var input = new InMemoryRandomAccessStream();
            using var writer = new DataWriter(input);
            writer.WriteBytes(bytes);
            await writer.StoreAsync();
            writer.DetachStream();
            input.Seek(0);
            if (token.IsCancellationRequested) return;
            var image = new BitmapImage { DecodePixelWidth = 144, DecodePixelHeight = 144 };
            await image.SetSourceAsync(input);
            if (!token.IsCancellationRequested) avatar.ProfilePicture = image;
        }
        catch (Exception error) when (error is not OutOfMemoryException)
        {
            System.Diagnostics.Debug.WriteLine(error.GetType().Name);
        }
    }
}
