using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml.Media.Imaging;
using Osmium.Core.Network;
using Windows.Graphics.Imaging;
using Windows.Storage;

namespace Osmium.App.Services;

internal sealed record WindowBackground(WriteableBitmap Bitmap, BackgroundPalette Palette);

internal sealed class WindowBackgroundStore(string dataDirectory)
{
    private const int MaxBytes = 64 * 1024 * 1024;
    private readonly string _path = Path.Combine(dataDirectory, "window-background.img");
    private static readonly HttpClient Client = new(new HttpClientHandler
    {
        UseCookies = false,
        MaxAutomaticRedirections = 4,
        Proxy = LocalProxyPolicy.Instance
    });

    public bool Exists => File.Exists(_path);

    public static bool IsImageAddress(string text) =>
        Uri.TryCreate(text.Trim(), UriKind.Absolute, out var address) &&
        (address.Scheme is "http" or "https") && address.Host.Length != 0 && address.UserInfo.Length == 0;

    public Task<WindowBackground> LoadAsync(CancellationToken token) => DecodeAsync(_path, token);

    public void Remove() => File.Delete(_path);

    public async Task<WindowBackground> ImportAsync(string source, bool fromUrl, CancellationToken token)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(token);
        if (fromUrl)
        {
            if (!IsImageAddress(source)) throw new InvalidDataException();
            timeout.CancelAfter(TimeSpan.FromSeconds(30));
        }

        string staging = $"{_path}.{Guid.NewGuid():N}.tmp";
        try
        {
            await using (Stream input = fromUrl
                ? await Client.GetStreamAsync(new Uri(source.Trim()), timeout.Token)
                : File.OpenRead(source))
            await using (var output = new FileStream(staging, FileMode.CreateNew, FileAccess.Write,
                             FileShare.None, 65536, FileOptions.Asynchronous))
            {
                var buffer = new byte[65536];
                int count;
                while ((count = await input.ReadAsync(buffer, timeout.Token)) > 0)
                {
                    if (output.Position + count > MaxBytes) throw new InvalidDataException();
                    await output.WriteAsync(buffer.AsMemory(0, count), timeout.Token);
                }
            }

            var background = await DecodeAsync(staging, token);
            token.ThrowIfCancellationRequested();
            File.Move(staging, _path, overwrite: true);
            return background;
        }
        finally
        {
            if (File.Exists(staging)) File.Delete(staging);
        }
    }

    private static async Task<WindowBackground> DecodeAsync(string path, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        var file = await StorageFile.GetFileFromPathAsync(path);
        using var stream = await file.OpenReadAsync();
        if (stream.Size is 0 or > MaxBytes) throw new InvalidDataException();
        var decoder = await BitmapDecoder.CreateAsync(stream);
        uint width = decoder.PixelWidth, height = decoder.PixelHeight;
        if (width == 0 || height == 0 || Math.Max(width, height) > 32768 ||
            (ulong)width * height > 100_000_000) throw new InvalidDataException();

        double scale = Math.Min(1, Math.Min(4096.0 / Math.Max(width, height),
            Math.Sqrt(9_000_000.0 / ((double)width * height))));
        var transform = new BitmapTransform
        {
            ScaledWidth = Math.Max(1u, (uint)Math.Round(width * scale)),
            ScaledHeight = Math.Max(1u, (uint)Math.Round(height * scale)),
            InterpolationMode = BitmapInterpolationMode.Fant
        };
        using var bitmap = await decoder.GetSoftwareBitmapAsync(
            BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, transform,
            ExifOrientationMode.RespectExifOrientation, ColorManagementMode.ColorManageToSRgb);
        token.ThrowIfCancellationRequested();
        int w = bitmap.PixelWidth, h = bitmap.PixelHeight;
        var pixels = new byte[checked(w * h * 4)];
        bitmap.CopyToBuffer(pixels.AsBuffer());
        var palette = await Task.Run(() => BackgroundPalette.Analyze(pixels, w, h), token);
        token.ThrowIfCancellationRequested();
        var display = new WriteableBitmap(w, h);
        using var target = display.PixelBuffer.AsStream();
        target.Write(pixels);
        display.Invalidate();
        return new WindowBackground(display, palette);
    }
}
