namespace Osmium.App.Helpers;

internal sealed record RemoteCursorImage(int ShapeId, int Width, int Height, int HotX, int HotY,
    bool HasColor, byte[] Pixels)
{
    internal const int MaxSide = 512;

    internal static int Stride(int width) => ((width + 31) / 32) * 4;

    public static int GetBitmapMaskLength(int width, int height, int hotX, int hotY, bool hasColor, int length)
    {
        if (width is <= 0 or > MaxSide || height is <= 0 or > MaxSide ||
            (uint)hotX >= (uint)width || (uint)hotY >= (uint)height) return 0;
        int maskBytes = Stride(width) * height * (hasColor ? 1 : 2);
        return maskBytes + (hasColor ? width * height * 4 : 0) == length ? maskBytes : 0;
    }
}
