using System.Runtime.InteropServices;
using Microsoft.UI.Input;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Osmium.App.Helpers;

internal static class Win32CursorHelper
{
    private const int IdcArrow = 32512;
    private const uint DibRgbColors = 0;
    private const uint BiRgb = 0;
    private static readonly Guid InputCursorStaticsInteropId = new("ac6f5065-90c4-46ce-beb7-05e138e54117");

    public static void DestroyCursorHandle(IntPtr hCursor)
    {
        if (hCursor == IntPtr.Zero) return;
        if (IsCurrentCursor(hCursor))
            PInvoke.SetCursor((HCURSOR)LoadCursorW(IntPtr.Zero, (IntPtr)IdcArrow));
        DestroyCursor(hCursor);
    }

    public static bool IsCurrentCursor(IntPtr cursor) => (IntPtr)PInvoke.GetCursor() == cursor;

    public static unsafe InputCursor? CreateInputCursor(IntPtr cursor)
    {
        if (cursor == IntPtr.Zero) return null;
        IntPtr result = IntPtr.Zero;
        try
        {
            using var factory = WinRT.ActivationFactory.Get("Microsoft.UI.Input.InputCursor", InputCursorStaticsInteropId);
            var vtable = *(void***)factory.ThisPtr;
            var createFromHCursor = (delegate* unmanaged[Stdcall]<IntPtr, IntPtr, IntPtr*, int>)vtable[6];
            int hr = createFromHCursor(factory.ThisPtr, cursor, &result);
            return hr >= 0 && result != IntPtr.Zero ? WinRT.MarshalInterface<InputCursor>.FromAbi(result) : null;
        }
        catch (Exception ex) when (ex is COMException or InvalidCastException or NotSupportedException)
        {
            return null;
        }
        finally
        {
            if (result != IntPtr.Zero) Marshal.Release(result);
        }
    }

    public static int CursorSizeForDpi(uint dpi)
    {
        if (dpi == 0) dpi = 96;
        int size = PInvoke.GetSystemMetricsForDpi(SYSTEM_METRICS_INDEX.SM_CXCURSOR, dpi);
        return size > 0 ? size : (int)Math.Round(32.0 * dpi / 96);
    }

    public static unsafe IntPtr CreateBitmapCursor(ReadOnlySpan<byte> pixels, int width, int height,
        int hotX, int hotY, bool hasColor)
    {
        int maskLength = RemoteCursorImage.GetBitmapMaskLength(width, height, hotX, hotY, hasColor, pixels.Length);
        if (maskLength == 0) return IntPtr.Zero;

        var maskInfo = new BitmapInfo1Bpp
        {
            bmiHeader = new BitmapInfoHeader
            {
                biSize = (uint)sizeof(BitmapInfoHeader),
                biWidth = width,
                biHeight = hasColor ? -height : -height * 2,
                biPlanes = 1,
                biBitCount = 1,
                biCompression = BiRgb
            },
            color1 = 0x00FFFFFFu
        };
        void* maskBits = null;
        IntPtr mask = (IntPtr)PInvoke.CreateDIBSection(default, (BITMAPINFO*)&maskInfo, (DIB_USAGE)DibRgbColors,
            &maskBits, default, 0);
        if (mask == IntPtr.Zero || maskBits == null)
        {
            if (mask != IntPtr.Zero) DeleteObject(mask);
            return IntPtr.Zero;
        }

        IntPtr color = IntPtr.Zero;
        try
        {
            pixels[..maskLength].CopyTo(new Span<byte>(maskBits, maskLength));
            if (hasColor)
            {
                var header = new BitmapInfoHeader
                {
                    biSize = (uint)sizeof(BitmapInfoHeader),
                    biWidth = width,
                    biHeight = -height,
                    biPlanes = 1,
                    biBitCount = 32,
                    biCompression = BiRgb
                };
                color = CreateDIBSection(IntPtr.Zero, ref header, DibRgbColors, out IntPtr bits, IntPtr.Zero, 0);
                if (color == IntPtr.Zero || bits == IntPtr.Zero) return IntPtr.Zero;
                pixels[maskLength..].CopyTo(new Span<byte>((void*)bits, pixels.Length - maskLength));
            }

            var info = new IconInfo
            {
                xHotspot = (uint)hotX,
                yHotspot = (uint)hotY,
                hbmMask = mask,
                hbmColor = color
            };
            return CreateIconIndirect(ref info);
        }
        finally
        {
            if (color != IntPtr.Zero) DeleteObject(color);
            DeleteObject(mask);
        }
    }

    public static unsafe IntPtr CreateMirroredSystemArrowHCursor()
    {
        IntPtr srcArrow = LoadCursorW(IntPtr.Zero, (IntPtr)IdcArrow);
        if (srcArrow == IntPtr.Zero) return IntPtr.Zero;
        if (!GetIconInfo(srcArrow, out var ii)) return IntPtr.Zero;

        IntPtr hdc = IntPtr.Zero;
        IntPtr newMask = IntPtr.Zero;
        IntPtr newColor = IntPtr.Zero;

        try
        {
            if (ii.hbmMask == IntPtr.Zero ||
                GetObjectBitmap(ii.hbmMask, Marshal.SizeOf<NativeBitmap>(), out var bmMask) <= 0)
            {
                return IntPtr.Zero;
            }

            int w = bmMask.bmWidth;
            int maskH = Math.Abs(bmMask.bmHeight);
            int colorH = 0;

            if (ii.hbmColor != IntPtr.Zero)
            {
                if (GetObjectBitmap(ii.hbmColor, Marshal.SizeOf<NativeBitmap>(), out var bmColor) <= 0)
                {
                    return IntPtr.Zero;
                }

                w = bmColor.bmWidth;
                colorH = Math.Abs(bmColor.bmHeight);
            }

            if (w <= 0 || maskH <= 0 || w > 256 || maskH > 512)
            {
                return IntPtr.Zero;
            }

            hdc = GetDC(IntPtr.Zero);
            if (hdc == IntPtr.Zero) return IntPtr.Zero;

            newMask = FlipMonochromeMask(hdc, ii.hbmMask, w, maskH);
            if (newMask == IntPtr.Zero) return IntPtr.Zero;

            if (ii.hbmColor != IntPtr.Zero)
            {
                if (colorH <= 0 || colorH > 256) return IntPtr.Zero;
                newColor = FlipColorBitmap32(hdc, ii.hbmColor, w, colorH);
                if (newColor == IntPtr.Zero) return IntPtr.Zero;
            }

            var outInfo = new IconInfo
            {
                fIcon = 0,
                xHotspot = (uint)Math.Clamp(w - 1 - (int)ii.xHotspot, 0, w - 1),
                yHotspot = ii.yHotspot,
                hbmMask = newMask,
                hbmColor = newColor
            };
            return CreateIconIndirect(ref outInfo);
        }
        finally
        {
            if (newColor != IntPtr.Zero) DeleteObject(newColor);
            if (newMask != IntPtr.Zero) DeleteObject(newMask);
            if (hdc != IntPtr.Zero) ReleaseDC(IntPtr.Zero, hdc);
            if (ii.hbmColor != IntPtr.Zero) DeleteObject(ii.hbmColor);
            if (ii.hbmMask != IntPtr.Zero) DeleteObject(ii.hbmMask);
        }
    }

    private static unsafe IntPtr FlipMonochromeMask(IntPtr hdc, IntPtr hSrcMask, int w, int h)
    {
        int dibStride = ((w + 31) / 32) * 4;
        int ddbStride = ((w + 15) / 16) * 2;
        byte[] srcBits = new byte[dibStride * h];
        byte[] dstBits = new byte[ddbStride * h];

        var bmi = new BitmapInfo1Bpp
        {
            bmiHeader = new BitmapInfoHeader
            {
                biSize = (uint)Marshal.SizeOf<BitmapInfoHeader>(),
                biWidth = w,
                biHeight = -h,
                biPlanes = 1,
                biBitCount = 1,
                biCompression = BiRgb
            },
            color0 = 0x00000000u,
            color1 = 0x00FFFFFFu
        };

        fixed (byte* pSrc = srcBits)
        {
            if (GetDIBits1Bpp(hdc, hSrcMask, 0, (uint)h, (IntPtr)pSrc, ref bmi, DibRgbColors) == 0)
            {
                return IntPtr.Zero;
            }
        }

        for (int y = 0; y < h; y++)
        {
            int srcRow = y * dibStride;
            int dstRow = y * ddbStride;
            for (int x = 0; x < w; x++)
            {
                int sx = w - 1 - x;
                int bit = (srcBits[srcRow + (sx >> 3)] >> (7 - (sx & 7))) & 1;
                if (bit != 0)
                {
                    dstBits[dstRow + (x >> 3)] |= (byte)(1 << (7 - (x & 7)));
                }
            }
        }

        fixed (byte* pDst = dstBits)
        {
            return CreateBitmap(w, h, 1, 1, (IntPtr)pDst);
        }
    }

    private static unsafe IntPtr FlipColorBitmap32(IntPtr hdc, IntPtr hSrcColor, int w, int h)
    {
        var bmi = new BitmapInfoHeader
        {
            biSize = (uint)Marshal.SizeOf<BitmapInfoHeader>(),
            biWidth = w,
            biHeight = -h,
            biPlanes = 1,
            biBitCount = 32,
            biCompression = BiRgb
        };

        uint[] srcPixels = new uint[w * h];
        fixed (uint* pSrc = srcPixels)
        {
            if (GetDIBits32(hdc, hSrcColor, 0, (uint)h, (IntPtr)pSrc, ref bmi, DibRgbColors) == 0)
            {
                return IntPtr.Zero;
            }
        }

        IntPtr hDst = CreateDIBSection(hdc, ref bmi, DibRgbColors, out IntPtr dstBitsPtr, IntPtr.Zero, 0);
        if (hDst == IntPtr.Zero || dstBitsPtr == IntPtr.Zero)
        {
            if (hDst != IntPtr.Zero) DeleteObject(hDst);
            return IntPtr.Zero;
        }

        uint* dstPixels = (uint*)dstBitsPtr;
        for (int y = 0; y < h; y++)
        {
            int rowOffset = y * w;
            for (int x = 0; x < w; x++)
            {
                dstPixels[rowOffset + x] = srcPixels[rowOffset + (w - 1 - x)];
            }
        }

        return hDst;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct IconInfo
    {
        public int fIcon;
        public uint xHotspot;
        public uint yHotspot;
        public IntPtr hbmMask;
        public IntPtr hbmColor;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeBitmap
    {
        public int bmType;
        public int bmWidth;
        public int bmHeight;
        public int bmWidthBytes;
        public ushort bmPlanes;
        public ushort bmBitsPixel;
        public IntPtr bmBits;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BitmapInfoHeader
    {
        public uint biSize;
        public int biWidth;
        public int biHeight;
        public ushort biPlanes;
        public ushort biBitCount;
        public uint biCompression;
        public uint biSizeImage;
        public int biXPelsPerMeter;
        public int biYPelsPerMeter;
        public uint biClrUsed;
        public uint biClrImportant;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct BitmapInfo1Bpp
    {
        public BitmapInfoHeader bmiHeader;
        public uint color0;
        public uint color1;
    }

    private static unsafe IntPtr LoadCursorW(IntPtr hInstance, IntPtr lpCursorName) =>
        (IntPtr)PInvoke.LoadCursorW((HINSTANCE)hInstance, new PCWSTR((char*)lpCursorName));

    private static unsafe bool GetIconInfo(IntPtr hIcon, out IconInfo piconinfo)
    {
        piconinfo = default;
        fixed (IconInfo* pPiconinfo = &piconinfo)
        {
            return PInvoke.GetIconInfo((HICON)hIcon, (ICONINFO*)pPiconinfo);
        }
    }

    private static unsafe IntPtr CreateIconIndirect(ref IconInfo piconinfo)
    {
        fixed (IconInfo* pPiconinfo = &piconinfo)
        {
            return (IntPtr)PInvoke.CreateIconIndirect((ICONINFO*)pPiconinfo);
        }
    }

    private static bool DestroyCursor(IntPtr hCursor) => PInvoke.DestroyCursor((HCURSOR)hCursor);

    private static IntPtr GetDC(IntPtr hWnd) => (IntPtr)PInvoke.GetDC((HWND)hWnd);

    private static int ReleaseDC(IntPtr hWnd, IntPtr hDC) => PInvoke.ReleaseDC((HWND)hWnd, (HDC)hDC);

    private static unsafe int GetObjectBitmap(IntPtr hObject, int cbBuffer, out NativeBitmap lpvObject)
    {
        lpvObject = default;
        fixed (NativeBitmap* pLpvObject = &lpvObject)
        {
            return PInvoke.GetObjectW((HGDIOBJ)hObject, cbBuffer, (void*)pLpvObject);
        }
    }

    private static unsafe int GetDIBits1Bpp(
        IntPtr hdc,
        IntPtr hbm,
        uint start,
        uint cLines,
        IntPtr lpvBits,
        ref BitmapInfo1Bpp lpbmi,
        uint usage)
    {
        fixed (BitmapInfo1Bpp* pLpbmi = &lpbmi)
        {
            return PInvoke.GetDIBits((HDC)hdc, (HBITMAP)hbm, start, cLines, (void*)lpvBits, (BITMAPINFO*)pLpbmi, (DIB_USAGE)usage);
        }
    }

    private static unsafe int GetDIBits32(
        IntPtr hdc,
        IntPtr hbm,
        uint start,
        uint cLines,
        IntPtr lpvBits,
        ref BitmapInfoHeader lpbmi,
        uint usage)
    {
        fixed (BitmapInfoHeader* pLpbmi = &lpbmi)
        {
            return PInvoke.GetDIBits((HDC)hdc, (HBITMAP)hbm, start, cLines, (void*)lpvBits, (BITMAPINFO*)pLpbmi, (DIB_USAGE)usage);
        }
    }

    private static unsafe IntPtr CreateBitmap(int nWidth, int nHeight, uint nPlanes, uint nBitCount, IntPtr lpBits) =>
        (IntPtr)PInvoke.CreateBitmap(nWidth, nHeight, nPlanes, nBitCount, (void*)lpBits);

    private static unsafe IntPtr CreateDIBSection(
        IntPtr hdc,
        ref BitmapInfoHeader pbmi,
        uint usage,
        out IntPtr ppvBits,
        IntPtr hSection,
        uint offset)
    {
        ppvBits = default;
        fixed (BitmapInfoHeader* pPbmi = &pbmi)
        fixed (IntPtr* pPpvBits = &ppvBits)
        {
            return (IntPtr)PInvoke.CreateDIBSection(
                (HDC)hdc, (BITMAPINFO*)pPbmi, (DIB_USAGE)usage, (void**)pPpvBits, (HANDLE)hSection, offset);
        }
    }

    private static bool DeleteObject(IntPtr ho) => PInvoke.DeleteObject((HGDIOBJ)ho);
}
