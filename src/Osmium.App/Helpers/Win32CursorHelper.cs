using System.Runtime.InteropServices;
using Microsoft.UI.Input;
using Windows.Win32;
using Windows.Win32.Foundation;
using Windows.Win32.Graphics.Gdi;
using Windows.Win32.UI.WindowsAndMessaging;

namespace Osmium.App.Helpers;

internal static partial class Win32CursorHelper
{
    private const int IdcArrow = 32512;
    private const uint DibRgbColors = 0;
    private const uint BiRgb = 0;
    private const uint CursorCreationScalingNone = 1;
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
            // The remote raster and hotspot are already in physical pixels.
            // Keep other cursors on this UI thread under the user's system policy.
            if (!OperatingSystem.IsWindowsVersionAtLeast(10, 0, 22000))
                return CreateIconIndirect(ref info);

            uint previous = SetThreadCursorCreationScaling(CursorCreationScalingNone);
            try
            {
                return CreateIconIndirect(ref info);
            }
            finally
            {
                SetThreadCursorCreationScaling(previous);
            }
        }
        finally
        {
            if (color != IntPtr.Zero) DeleteObject(color);
            DeleteObject(mask);
        }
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

    private static unsafe IntPtr CreateIconIndirect(ref IconInfo piconinfo)
    {
        fixed (IconInfo* pPiconinfo = &piconinfo)
        {
            return (IntPtr)PInvoke.CreateIconIndirect((ICONINFO*)pPiconinfo);
        }
    }

    [LibraryImport("user32.dll")]
    private static partial uint SetThreadCursorCreationScaling(uint cursorDpi);

    private static bool DestroyCursor(IntPtr hCursor) => PInvoke.DestroyCursor((HCURSOR)hCursor);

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
