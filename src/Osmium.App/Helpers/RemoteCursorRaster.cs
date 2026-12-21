namespace Osmium.App.Helpers;

// The wire raster can be a padded hardware texture. Measure coverage independently
// from its allocation, and never use the video scale as a second DPI multiplier.
internal sealed class RemoteCursorRaster
{
    private readonly RemoteCursorImage _image;
    private readonly byte[]? _color;
    private readonly int _plane;
    private int Width => _image.Width;
    private int Height => _image.Height;
    private bool HasColor => _image.HasColor;
    private byte[] Pixels => _image.Pixels;
    private static int Stride(int width) => RemoteCursorImage.Stride(width);

    public int InkWidth { get; }
    public int InkHeight { get; }
    public int PartialAlpha { get; }
    public string Format => _color == null ? "xor" : PartialAlpha > 0 ? "alpha" : "binary";

    public RemoteCursorRaster(RemoteCursorImage image)
    {
        _image = image;
        int stride = Stride(Width);
        _plane = stride * Height;
        if (RemoteCursorImage.GetBitmapMaskLength(Width, Height, image.HotX, image.HotY,
            HasColor, Pixels.Length) == 0) throw new ArgumentException(nameof(image));

        // A single nonzero alpha switches the whole Win32 colour cursor to source-over.
        bool alpha = false;
        if (HasColor)
            for (int i = _plane + 3; i < Pixels.Length && !alpha; i += 4) alpha = Pixels[i] != 0;

        int left = Width, top = Height, right = -1, bottom = -1;
        bool invert = false;
        var color = alpha ? Pixels : new byte[_plane + Width * Height * 4];
        for (int y = 0; y < Height; y++)
        for (int x = 0; x < Width; x++)
        {
            int i = _plane + (y * Width + x) * 4;
            if (alpha)
            {
                if (Pixels[i + 3] == 0) continue;
                if (Pixels[i + 3] < 255) PartialAlpha++;
            }
            else
            {
                int index = y * stride + x / 8;
                int bit = 0x80 >> (x % 8);
                bool and = (Pixels[index] & bit) != 0;
                bool xor = HasColor ? (Pixels[i] | Pixels[i + 1] | Pixels[i + 2]) != 0
                                    : (Pixels[_plane + index] & bit) != 0;
                if (and && !xor) continue;
                invert |= and;
                if (HasColor) Pixels.AsSpan(i, 3).CopyTo(color.AsSpan(i));
                else if (xor) color[i] = color[i + 1] = color[i + 2] = 255;
                color[i + 3] = 255;
            }
            left = Math.Min(left, x);
            top = Math.Min(top, y);
            right = Math.Max(right, x);
            bottom = Math.Max(bottom, y);
        }
        InkWidth = Math.Max(0, right - left + 1);
        InkHeight = Math.Max(0, bottom - top + 1);
        // XOR depends on the live desktop. Converting it to a colour would lose inversion.
        _color = invert ? null : color;
    }

    // Private artwork is already rasterized. Give it the same physical size
    // across windowed/full-screen video on this monitor. A standard 32-DIP
    // cursor canvas normally includes padding. Limit the artwork itself to
    // 24 DIPs and preserve small shapes, transparent borders and hot spots.
    public (int Width, int Height) DisplaySize(uint dpi)
    {
        int ink = Math.Max(InkWidth, InkHeight);
        int limit = (int)Math.Clamp(Math.Round((dpi == 0 ? 96 : dpi) * (24.0 / 96)), 1, RemoteCursorImage.MaxSide);
        if (ink <= limit) return (Width, Height);
        double scale = (double)limit / ink;
        return (Math.Max(1, (int)Math.Round(Width * scale)), Math.Max(1, (int)Math.Round(Height * scale)));
    }

    public RemoteCursorImage Render(int width, int height, out string filter)
    {
        if (width is <= 0 or > RemoteCursorImage.MaxSide || height is <= 0 or > RemoteCursorImage.MaxSide)
            throw new ArgumentOutOfRangeException();
        bool native = width == Width && height == Height;
        if (native && (_color == null || !HasColor || InkWidth == 0))
        {
            filter = "native";
            return _image;
        }

        int plane = Stride(width) * height;
        bool color = HasColor || _color != null;
        var result = new byte[color ? plane + width * height * 4 : plane * 2];
        if (_color == null)
        {
            filter = "xor";
            ResizeMasked(width, height, result, plane);
        }
        else if (native)
        {
            if (!SmoothBinaryContour(_color, result))
            {
                filter = "native";
                return _image;
            }
            filter = "contour";
        }
        else
        {
            filter = width > Width || height > Height ? "linear" : "area";
            ResizeColor(_color, width, height, result, plane);
        }

        return new RemoteCursorImage(_image.ShapeId, width, height, MapHotspot(_image.HotX, Width, width),
            MapHotspot(_image.HotY, Height, height), color, result);
    }

    private static int MapHotspot(int value, int from, int to) =>
        to >= from ? (value * to + from / 2) / from : MapPixelCenter(value, from, to);

    private static int MapPixelCenter(int value, int from, int to) => (2 * value + 1) * to / (2 * from);

    // At 1:1, binary silhouettes have no fractional coverage. A 45-degree edge
    // cuts off a triangle of area 1/8. Leave straight edges, thin strokes and
    // already antialiased artwork alone.
    private bool SmoothBinaryContour(byte[] color, byte[] dst)
    {
        bool changed = false;
        int stride = Stride(Width), row = Width * 4;
        for (int y = 0; y < Height; y++)
        for (int x = 0; x < Width; x++)
        {
            int i = _plane + (y * Width + x) * 4;
            color.AsSpan(i, 4).CopyTo(dst.AsSpan(i));
            if (x > 0 && x + 1 < Width && y > 0 && y + 1 < Height &&
                color[i + 3] is 0 or 255 &&
                Math.Abs(color[i - 4 + 3] - color[i + 4 + 3]) == 255 &&
                Math.Abs(color[i - row + 3] - color[i + row + 3]) == 255)
            {
                int dx = color[i - 4 + 3] != 0 ? -4 : 4;
                int dy = color[i - row + 3] != 0 ? -row : row;
                if (color[i + dx + dy + 3] == 255 && color[i - dx - dy + 3] == 0 &&
                    color[i + dx - dy + 3] is 0 or 255 && color[i - dx + dy + 3] is 0 or 255)
                {
                    if (color[i + 3] == 0)
                        for (int c = 0; c < 3; c++)
                            dst[i + c] = (byte)((color[i + dx + c] + color[i + dy + c] + 1) / 2);
                    changed = true;
                    dst[i + 3] = color[i + 3] == 0 ? (byte)32 : (byte)223;
                }
            }
            if (dst[i + 3] == 0) dst[y * stride + x / 8] |= (byte)(0x80 >> (x % 8));
        }
        return changed;
    }

    // In units of 1/(2*target), integrate a destination pixel when shrinking
    // and one source pixel when enlarging. The latter is linear interpolation
    // between source pixel centres even for an exact 2x scale.
    private readonly record struct Footprint(int Start, int End, int Step)
    {
        public int First => Start / Step;
        public int Last => (End - 1) / Step;
        public int Weight(int i) => Math.Min(End, (i + 1) * Step) - Math.Max(Start, i * Step);

        public static Footprint At(int index, int source, int target)
        {
            int centre = (index * 2 + 1) * source;
            int radius = Math.Max(source, target);
            return new(Math.Max(0, centre - radius), Math.Min(2 * source * target, centre + radius), 2 * target);
        }
    }

    private void ResizeColor(byte[] color, int width, int height, byte[] dst, int targetMask)
    {
        int stride = Stride(width);
        Span<Footprint> columns = stackalloc Footprint[width];
        for (int x = 0; x < width; x++) columns[x] = Footprint.At(x, Width, width);
        for (int y = 0; y < height; y++)
        {
            var rows = Footprint.At(y, Height, height);
            for (int x = 0; x < width; x++)
            {
                var cols = columns[x];
                long b = 0, g = 0, r = 0, a = 0;
                for (int sy = rows.First; sy <= rows.Last; sy++)
                for (int sx = cols.First; sx <= cols.Last; sx++)
                {
                    int i = _plane + (sy * Width + sx) * 4;
                    long coverage = color[i + 3] * rows.Weight(sy) * cols.Weight(sx);
                    a += coverage;
                    b += color[i] * coverage;
                    g += color[i + 1] * coverage;
                    r += color[i + 2] * coverage;
                }
                int area = (cols.End - cols.Start) * (rows.End - rows.Start);
                int pos = targetMask + (y * width + x) * 4;
                dst[pos + 3] = (byte)((a + area / 2) / area);
                if (dst[pos + 3] == 0)
                {
                    dst[y * stride + x / 8] |= (byte)(0x80 >> (x % 8));
                    continue;
                }
                // Only the accumulator is premultiplied. CreateIconIndirect
                // receives straight BGRA, including on semitransparent edges.
                dst[pos] = (byte)((b + a / 2) / a);
                dst[pos + 1] = (byte)((g + a / 2) / a);
                dst[pos + 2] = (byte)((r + a / 2) / a);
            }
        }
    }

    private static (int First, int End) SampleRange(int index, int source, int target)
    {
        if (source > target)
            return (index * source / target, ((index + 1) * source + target - 1) / target);
        int nearest = MapPixelCenter(index, target, source);
        return (nearest, nearest + 1);
    }

    private void ResizeMasked(int width, int height, byte[] dst, int targetPlane)
    {
        int stride = Stride(Width), targetStride = Stride(width), sourcePlane = stride * Height;
        for (int y = 0; y < height; y++)
        for (int x = 0; x < width; x++)
        {
            var (firstX, endX) = SampleRange(x, Width, width);
            double cx = (x + 0.5) * Width / width;
            var (firstY, endY) = SampleRange(y, Height, height);
            double cy = (y + 0.5) * Height / height;
            double nearest = double.MaxValue;
            int index = y * targetStride + x / 8;
            byte bit = (byte)(0x80 >> (x % 8));
            dst[index] |= bit;
            for (int sy = firstY; sy < endY; sy++)
            for (int sx = firstX; sx < endX; sx++)
            {
                int src = sy * stride + sx / 8;
                int srcBit = 0x80 >> (sx % 8);
                bool andSet = (Pixels[src] & srcBit) != 0;
                int pixel = sourcePlane + (sy * Width + sx) * 4;
                bool xorSet = HasColor
                    ? (Pixels[pixel] | Pixels[pixel + 1] | Pixels[pixel + 2]) != 0
                    : (Pixels[sourcePlane + src] & srcBit) != 0;
                if (andSet && !xorSet) continue;
                double dx = sx + 0.5 - cx, dy = sy + 0.5 - cy;
                double distance = dx * dx + dy * dy;
                if (distance >= nearest) continue;
                nearest = distance;
                dst[index] = (byte)((dst[index] & ~bit) | (andSet ? bit : 0));
                if (HasColor)
                    Pixels.AsSpan(pixel, 4).CopyTo(dst.AsSpan(targetPlane + (y * width + x) * 4));
                else
                    dst[targetPlane + index] = (byte)((dst[targetPlane + index] & ~bit) | (xorSet ? bit : 0));
            }
        }
    }
}
