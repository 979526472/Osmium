using Osmium.App.Helpers;

static void Check(bool ok, string message)
{
    if (!ok) throw new InvalidOperationException(message);
}

static RemoteCursorImage Make(int width, int height, int hotX, int hotY, Func<int, int, byte> alpha)
{
    int stride = RemoteCursorImage.Stride(width);
    int plane = stride * height;
    var buffer = new byte[plane + 4 * width * height];
    for (int y = 0; y < height; y++)
    for (int x = 0; x < width; x++)
    {
        byte a = alpha(x, y);
        int i = plane + (y * width + x) * 4;
        buffer[i] = a == 0 ? (byte)255 : (byte)20; // hidden blue must not leak
        buffer[i + 1] = 60;
        buffer[i + 2] = 240;
        buffer[i + 3] = a;
        if (a == 0) buffer[y * stride + x / 8] |= (byte)(0x80 >> (x % 8));
    }
    return new(32512, width, height, hotX, hotY, true, buffer);
}

var solid = new RemoteCursorRaster(Make(128, 128, 64, 64, (_, _) => 255));
Check(solid.DisplaySize(120) == (30, 30), "125 percent DPI");
Check(solid.DisplaySize(192) == (48, 48), "200 percent DPI");
Check(solid.DisplaySize(0) == (24, 24), "DPI fallback");
var padded = Make(128, 128, 53, 31, (x, y) => (byte)(x >= 40 && x < 72 && y >= 24 && y < 56 ? 255 : 0));
var icon = new RemoteCursorRaster(padded);
Check(icon.InkWidth == 32 && icon.InkHeight == 32, "transparent padding");
Check(icon.DisplaySize(120) == (120, 120), "30 physical pixels on 125 percent");
Check(icon.DisplaySize(192) == (128, 128), "no enlargement for 200 percent");
var recorded = new RemoteCursorRaster(Make(128, 128, 7, 7, (x, y) => (byte)(x < 78 && y < 114 ? 255 : 0)));
Check(recorded.DisplaySize(120) == (34, 34), "recorded 78x114 ink at 125 percent");
var desktop = new RemoteCursorRaster(Make(80, 80, 79, 0, (_, _) => 255));
var desktopSize = desktop.DisplaySize(192);
var action = desktop.Render(desktopSize.Width, desktopSize.Height, out _);
Check(desktopSize == (48, 48) && action.HotX == 47 && action.HotY == 0, "top-right hotspot at 200 percent");
Console.WriteLine("Desktop, 128x128 recorded geometry, mixed DPI and padding passed");

var edge = Make(2, 1, 1, 0, (x, _) => x == 0 ? (byte)128 : (byte)0);
var raster = new RemoteCursorRaster(edge);
Check(ReferenceEquals(edge, raster.Render(2, 1, out _)), "alpha at 1:1");
var small = raster.Render(1, 1, out string filter);
Check(filter == "area" && small.Pixels.AsSpan(4).SequenceEqual(new byte[] { 20, 60, 240, 64 }), "area BGRA");
var large = raster.Render(4, 1, out filter);
Check(filter == "linear" && large.Pixels[7] == 128 && large.Pixels[11] == 96 &&
      large.Pixels[15] == 32 && large.Pixels[19] == 0, "2x interpolation");
Check(large.Pixels[12] == 20 && large.Pixels[14] == 240 && large.Pixels[0] == 16, "halo or mask");
var diagonal = Make(32, 32, 2, 2, (x, y) => (byte)(x <= y ? 255 : 0));
var smooth = new RemoteCursorRaster(diagonal).Render(32, 32, out filter);
var outline = new RemoteCursorRaster(smooth);
Check(filter == "contour" && outline.PartialAlpha > 0 && outline.Render(32, 32, out _) == smooth, "edge coverage");
var mixed = Make(32, 32, 2, 2, (x, y) => (byte)(x == 28 && y == 29 ? 80 : x <= y ? 255 : 0));
var result = new RemoteCursorRaster(mixed).Render(32, 32, out filter);
Check(filter == "contour" && result.Pixels[128 + (29 * 32 + 28) * 4 + 3] == 80 &&
      result.Pixels[128 + (8 * 32 + 8) * 4 + 3] == 223, "mixed binary and alpha edges");
var rect = icon.Render(128, 128, out _);
Check(rect.Pixels[2048 + (24 * 128 + 55) * 4 + 3] == 255, "straight edge");
Console.WriteLine($"Alpha and 2x interpolation passed. Fractional pixels on 1:1 diagonal = {outline.PartialAlpha}");

var mono = new RemoteCursorImage(32515, 2, 1, 1, 0, false, [192, 0, 0, 0, 64, 0, 0, 0]);
Check(new RemoteCursorRaster(mono).Render(4, 1, out _).Pixels.AsSpan().SequenceEqual(
    new byte[] { 240, 0, 0, 0, 48, 0, 0, 0 }), "inversion");
var masked = new RemoteCursorImage(47125, 2, 1, 1, 0, true, [192, 0, 0, 0, 0, 0, 0, 0, 255, 33, 1, 0]);
var xor = new RemoteCursorRaster(masked).Render(4, 1, out filter);
Check(filter == "xor" && xor.Pixels[0] == 240 && xor.Pixels[12] == 255 && xor.Pixels[17] == 33 &&
      xor.Pixels[19] == 0, "colour XOR");
Check(RemoteCursorImage.GetBitmapMaskLength(512, 1, 512, 0, true, 2112) == 0, "invalid hotspot");
Check(RemoteCursorImage.GetBitmapMaskLength(513, 1, 0, 0, true, 2120) == 0, "invalid size");
Check(RemoteCursorImage.GetBitmapMaskLength(32, 32, 0, 0, true, 4223) == 0, "invalid payload");
Console.WriteLine("Colour and mono XOR, malformed bitmap and hotspot checks passed");

int count = 0;
foreach (int size in new[] { 1, 2, 7, 31, 32, 33, 40, 48, 64, 128, 512 })
{
    var image = Make(size, size, size - 1, size - 1, (x, y) => (byte)((x + y) % 2 == 0 ? 255 : 128));
    var source = new RemoteCursorRaster(image);
    foreach (int target in new[] { 1, 2, 13, 31, 32, 33, 48, 64, 97, 512 })
    {
        var frame = source.Render(target, target, out _);
        int offset = RemoteCursorImage.GetBitmapMaskLength(target, target, frame.HotX, frame.HotY, true, frame.Pixels.Length);
        Check(offset != 0, "dimensions or hotspot out of bounds");
        for (int i = offset; i < frame.Pixels.Length; i += 4)
            Check(frame.Pixels[i] == 20 && frame.Pixels[i + 2] == 240 && frame.Pixels[i + 3] >= 128, "colour drift");
        count++;
    }
}
Console.WriteLine($"{count} size and hotspot combinations passed");
