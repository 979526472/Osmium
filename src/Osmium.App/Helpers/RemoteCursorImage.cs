using System.Numerics;

namespace Osmium.App.Helpers;

internal sealed record RemoteCursorImage(int ShapeId, int Width, int Height, int HotX, int HotY,
    bool HasColor, byte[] Pixels)
{
    private const int MaxSide = 512;

    private static int Stride(int width) => ((width + 31) / 32) * 4;

    public static int GetBitmapMaskLength(int width, int height, int hotX, int hotY, bool hasColor, int length)
    {
        if (width is <= 0 or > MaxSide || height is <= 0 or > MaxSide ||
            (uint)hotX >= (uint)width || (uint)hotY >= (uint)height) return 0;
        int maskBytes = Stride(width) * height * (hasColor ? 1 : 2);
        return maskBytes + (hasColor ? width * height * 4 : 0) == length ? maskBytes : 0;
    }

    public (int Width, int Height) DisplaySize(int cursorSize, double viewWidth, double viewHeight,
        int desktopWidth, int desktopHeight)
    {
        int side = Math.Max(Width, Height);
        if (side <= 0) return (0, 0);
        int limit = Math.Clamp(cursorSize, 1, MaxSide);
        double scale = desktopWidth > 0 && desktopHeight > 0 && viewWidth > 0 && viewHeight > 0
            ? Math.Min(viewWidth / desktopWidth, viewHeight / desktopHeight)
            : 1;
        double floor = Math.Min(side, Math.Min(32, limit));
        double target = Math.Clamp(Math.Round(side * scale), floor, limit);
        return (Math.Max(1, (int)Math.Round(Width * target / side)),
                Math.Max(1, (int)Math.Round(Height * target / side)));
    }

    public RemoteCursorImage Resize(int width, int height)
    {
        if (width == Width && height == Height) return this;
        int mask = GetBitmapMaskLength(Width, Height, HotX, HotY, HasColor, Pixels.Length);
        if (mask == 0 || width is <= 0 or > MaxSide || height is <= 0 or > MaxSide)
            throw new ArgumentException();

        int row = Stride(width);
        int plane = row * height;
        var result = new byte[HasColor ? plane + width * height * 4 : plane * 2];
        if (HasColor && HasAlpha(mask))
            ResizeColor(width, height, result, mask, plane);
        else
            ResizeMasked(width, height, result, plane);
        return new RemoteCursorImage(ShapeId, width, height, MapHotspot(HotX, Width, width),
            MapHotspot(HotY, Height, height), HasColor, result);
    }

    private static int MapHotspot(int value, int from, int to) =>
        Math.Min(to - 1, (value * to + from / 2) / from);

    private bool HasAlpha(int mask)
    {
        for (int offset = mask + 3; offset < Pixels.Length; offset += 4)
            if (Pixels[offset] != 0) return true;
        return false;
    }

    private static (double Center, int First, int End) SampleRange(int index, int source, int target,
        bool nearest = false)
    {
        double center = (index + 0.5) * source / target;
        if (source >= target)
            return (center, index * source / target, ((index + 1) * source + target - 1) / target);
        if (nearest) return (center, (int)center, (int)center + 1);
        return (center, Math.Max(0, (int)Math.Floor(center - 1.5)),
            Math.Min(source, (int)Math.Ceiling(center + 1.5)));
    }

    private static (float Sample, float Smooth, bool Adjacent) Weights(int index, double center, double step)
    {
        if (step >= 1)
        {
            float overlap = (float)Math.Max(0, Math.Min(center + step * 0.5, index + 1) -
                                              Math.Max(center - step * 0.5, index));
            return (overlap, overlap, true);
        }

        double d = Math.Abs(index + 0.5 - center);
        if (d >= 2) return default;
        double cubic = d <= 1
            ? 1 + d * d * (1.5 * d - 2.5)
            : -0.5 * (d - 1) * (d - 2) * (d - 2);
        double spline = d <= 1
            ? (4 + d * d * (3 * d - 6)) / 6
            : (2 - d) * (2 - d) * (2 - d) / 6;
        return ((float)cubic, (float)spline, d < 1);
    }

    private void ResizeColor(int width, int height, byte[] dst, int sourceMask, int targetMask)
    {
        double dx = (double)Width / width, dy = (double)Height / height;
        float sharpness = (float)Math.Clamp(3 * (1 - Math.Min(dx, dy)), 0, 1.5);
        int stride = Stride(width);
        for (int y = 0; y < height; y++)
        {
            var (cy, firstY, endY) = SampleRange(y, Height, height);
            for (int x = 0; x < width; x++)
            {
                var (cx, firstX, endX) = SampleRange(x, Width, width);
                var sum = Vector4.Zero;
                var low = new Vector4(255);
                var high = Vector4.Zero;
                float total = 0;
                for (int sy = firstY; sy < endY; sy++)
                {
                    var wy = Weights(sy, cy, dy);
                    for (int sx = firstX; sx < endX; sx++)
                    {
                        var wx = Weights(sx, cx, dx);
                        float weight = wy.Sample * wx.Sample;
                        weight += sharpness * (weight - wy.Smooth * wx.Smooth);
                        int offset = sourceMask + (sy * Width + sx) * 4;
                        var color = new Vector4(Pixels[offset], Pixels[offset + 1], Pixels[offset + 2], Pixels[offset + 3]);
                        color = Vector4.Min(color, new Vector4(color.W));
                        if (sharpness > 0 && wx.Adjacent && wy.Adjacent)
                        {
                            low = Vector4.Min(low, color);
                            high = Vector4.Max(high, color);
                        }
                        sum += color * weight;
                        total += weight;
                    }
                }
                var value = sum / total;
                if (sharpness > 0) value = Vector4.Clamp(value, low, high);
                value = Vector4.Clamp(value, Vector4.Zero, new Vector4(Math.Clamp(value.W, 0, 255)));
                int pos = targetMask + (y * width + x) * 4;
                dst[pos] = (byte)MathF.Round(value.X);
                dst[pos + 1] = (byte)MathF.Round(value.Y);
                dst[pos + 2] = (byte)MathF.Round(value.Z);
                dst[pos + 3] = (byte)MathF.Round(value.W);
                if (dst[pos + 3] == 0) dst[y * stride + x / 8] |= (byte)(0x80 >> (x % 8));
            }
        }
    }

    private void ResizeMasked(int width, int height, byte[] dst, int targetPlane)
    {
        int stride = Stride(Width), targetStride = Stride(width), sourcePlane = stride * Height;
        for (int y = 0; y < height; y++)
        for (int x = 0; x < width; x++)
        {
            var (cx, firstX, endX) = SampleRange(x, Width, width, nearest: true);
            var (cy, firstY, endY) = SampleRange(y, Height, height, nearest: true);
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
