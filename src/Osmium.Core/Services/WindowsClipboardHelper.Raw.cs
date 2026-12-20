using System.Buffers.Binary;
using System.Globalization;
using System.Net.Mime;
using System.Runtime.InteropServices;
using System.Text;
using Windows.Graphics.Imaging;
using Windows.Win32;

namespace Osmium.Core.Services;

public static partial class WindowsClipboardHelper
{
    private const uint CfBitmap = 2;
    private const uint CfTiff = 6;
    private const string RegisteredFormat = "win32:registered:";
    private const string Png = "image/png";
    private const string Tiff = "image/tiff";
    private const string Gif = "image/gif";
    private static readonly Dictionary<string, int> BitmapPriority = new(StringComparer.OrdinalIgnoreCase)
    {
        [Png] = 1, ["image/jpeg"] = 2, [Gif] = 3, [Tiff] = 4,
        [ClipboardRaw.WinDibV5] = 5, [ClipboardRaw.WinDib] = 6,
        ["image/bmp"] = 7, ["image/x-bmp"] = 7, ["image/x-ms-bmp"] = 7
    };
    private static readonly HashSet<string> ClipboardControlFormats = new(StringComparer.OrdinalIgnoreCase)
    {
        "FileGroupDescriptor", "FileGroupDescriptorW", "FileContents", "FileName", "FileNameW",
        "Shell IDList Array", "Shell Object Offsets", "FileNameMap", "FileNameMapW",
        "Preferred DropEffect", "Performed DropEffect", "Logical Performed DropEffect", "Paste Succeeded",
        "Ole Private Data", "DataObject", "Link Source", "Link Source Descriptor",
        "UniformResourceLocator", "UniformResourceLocatorW", "ExcludeClipboardContentFromMonitorProcessing",
        "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard", "Osmium Remote Clipboard",
    };
    private static readonly UTF8Encoding RawUtf8 = new(false, true);
    private static readonly (string Mime, string Id, string? Name)[] RawAliases =
    [
        (Png, ClipboardRaw.WinPng, "PNG"),
        ("image/jpeg", ClipboardRaw.WinJpeg, "JFIF"),
        ("image/gif", ClipboardRaw.WinGif, "GIF"),
        ("image/tiff", ClipboardRaw.WinTiff, null),
        ("image/tiff", ClipboardRaw.WinNamedTiff, "TIFF"),
        ("text/rtf", ClipboardRaw.WinRtf, "Rich Text Format"),
    ];

    internal static bool HasImageClipboardFormats() =>
        IsClipboardFormatAvailable(CfDib) || IsClipboardFormatAvailable(CfDibV5) ||
        IsClipboardFormatAvailable(CfTiff) || RawAliases.Any(format =>
            ClipboardRaw.IsImage(format.Mime) &&
            (IsClipboardFormatAvailable(RegisterClipboardFormatW(format.Mime)) ||
             format.Name != null && IsClipboardFormatAvailable(RegisterClipboardFormatW(format.Name))));

    internal static unsafe byte[]? ReadRawClipboardPacket(uint expectedSequence, bool includeImages, long limit, out bool oversized,
        bool requireImage = false)
    {
        oversized = false;
        var formats = new List<ClipboardRawFormat>();
        var representations = new List<byte[]>();
        int bodySize = 0;
        bool overLimit = false;
        bool oversizedImage = false;
        bool tooManyFormats = false;
        var images = new List<(string Id, byte[] Data)>();
        int fallbackIndex = -1;
        if (!TryOpenClipboardWithRetry()) return null;
        try
        {
            if (GetSequenceNumber() != expectedSequence || HasRemoteOrigin()) return null;
            var available = new List<(uint Native, string Id, string? NativeAlias)>();
            for (uint native = EnumerateRawClipboardFormat(0); native != 0; native = EnumerateRawClipboardFormat(native))
            {
                // CF_BITMAP exposes a GDI handle. Both bitmap byte formats can be read from the clipboard.
                if (native == CfBitmap) continue;
                string? name = GetRawFormatName(native);
                var mapped = Array.Find(RawAliases, entry => entry.Name == null ? native == CfTiff :
                    entry.Name.Equals(name, StringComparison.OrdinalIgnoreCase));
                string? id = native switch
                {
                    CfUnicodeText => ClipboardRaw.WinText,
                    CfDib => ClipboardRaw.WinDib,
                    CfDibV5 => ClipboardRaw.WinDibV5,
                    _ when string.Equals(name, "BMP", StringComparison.OrdinalIgnoreCase) => "image/bmp",
                    _ when native == CfHtml => ClipboardRaw.WinHtml,
                    _ => mapped.Mime ?? RegisteredClipboardId(name),
                };
                if (id != null && (includeImages || !ClipboardRaw.IsImage(id)))
                    available.Add((native, id, mapped.Id));
            }

            var originals = available.ToLookup(item => item.Id, StringComparer.OrdinalIgnoreCase);
            var seen = new HashSet<string>(StringComparer.Ordinal);
            // Reserve text and rich formats first, then send one original image
            // rather than its aliases and synthesized clipboard bitmaps.
            foreach (var (native, id, alias) in available.OrderBy(item => BitmapPriority.GetValueOrDefault(item.Id)))
            {
                bool isBitmap = BitmapPriority.ContainsKey(id);
                bool checkFrames = CanHaveMultipleFrames(id);
                if (isBitmap && fallbackIndex >= 0 && !checkFrames) continue;
                if (checkFrames && images.Any(image => image.Id.Equals(id, StringComparison.OrdinalIgnoreCase))) continue;
                string nativeId = alias != null && originals[id].Skip(1).Any() ? alias : id;
                if (!isBitmap && !seen.Add(nativeId)) continue;
                IntPtr data = GetClipboardData(native);
                if (data == IntPtr.Zero) continue;
                nuint length = GlobalSize(data);
                if (length == 0) continue;
                bool compress = isBitmap && IsUncompressed(id);
                if (length > (nuint)(compress || checkFrames ? WindowsClipboardSync.MaxContentBytes : limit - bodySize))
                {
                    if (isBitmap && !checkFrames)
                    {
                        oversizedImage = true;
                        continue;
                    }
                    overLimit = true;
                    break;
                }
                IntPtr pointer = GlobalLock(data);
                if (pointer == IntPtr.Zero) continue;
                try
                {
                    var bytes = new ReadOnlySpan<byte>(pointer.ToPointer(), (int)length);
                    if (isBitmap)
                    {
                        if (fallbackIndex < 0 && (compress || bytes.Length <= limit - bodySize))
                            fallbackIndex = images.Count;
                        images.Add((id, bytes.ToArray()));
                        continue;
                    }
                    if (!AddRepresentation(nativeId, bytes)) break;
                    if (id == ClipboardRaw.WinText && !originals.Contains(ClipboardRaw.PlainText) && !originals.Contains("text/plain"))
                    {
                        var chars = MemoryMarshal.Cast<byte, char>(bytes);
                        int end = chars.IndexOf('\0');
                        if (end > 0)
                        {
                            try
                            {
                                chars = chars[..end];
                                int size = RawUtf8.GetByteCount(chars);
                                if (!CanAdd(size)) break;
                                var text = new byte[size];
                                RawUtf8.GetBytes(chars, text);
                                AddBytes(ClipboardRaw.PlainText, text);
                            }
                            catch (EncoderFallbackException)
                            {
                                // The original Unicode representation is still available.
                            }
                        }
                    }
                    if (id == ClipboardRaw.WinHtml && !originals.Contains(ClipboardRaw.Html) &&
                        !originals.Contains("text/html;charset=utf-8"))
                    {
                        int start = ReadHtmlOffset(bytes, "StartFragment:"u8);
                        int end = ReadHtmlOffset(bytes, "EndFragment:"u8);
                        if (start >= 0 && end > start && end <= bytes.Length &&
                            !AddRepresentation(ClipboardRaw.Html, bytes[start..end])) break;
                    }
                }
                finally
                {
                    GlobalUnlock(data);
                }
            }
        }
        finally
        {
            CloseClipboard();
        }

        if (GetSequenceNumber() != expectedSequence) return null;
        if (!overLimit && !tooManyFormats && images.Count != 0)
        {
            // A small PNG or DIB can be a single-page preview. Check the original
            // outside the clipboard lock, even if it exceeds the negotiated budget.
            var fallback = images[Math.Max(0, fallbackIndex)];
            var image = images.Count == 1 ? fallback : images.FirstOrDefault(HasMultipleFrames, fallback);
            var (id, data) = PortableBitmap(image.Id, image.Data, limit - bodySize);
            if (GetSequenceNumber() != expectedSequence) return null;
            if (CanAdd(data.Length)) AddBytes(id, data);
        }
        oversized = overLimit || images.Count == 0 && oversizedImage;
        if (oversized || tooManyFormats || formats.Count == 0 ||
            requireImage && !formats.Any(format => ClipboardRaw.IsImage(format.Id))) return null;

        byte[] metadata = ClipboardRaw.EncodeManifest(formats);
        if (metadata.Length > ClipboardRaw.MaxMetadataBytes) return null;
        byte[] packet = ClipboardRaw.AllocatePacket(ClipboardSessionIdentity.Stamp(expectedSequence), metadata, bodySize);
        int offset = ClipboardRaw.MinPacketHeaderBytes + metadata.Length;
        foreach (byte[] representation in representations)
        {
            representation.CopyTo(packet, offset);
            offset += representation.Length;
        }
        return packet;

        bool CanAdd(int size)
        {
            if (size > limit - bodySize) overLimit = true;
            tooManyFormats = formats.Count >= ClipboardRaw.MaxFormats;
            return !overLimit && !tooManyFormats;
        }

        bool AddRepresentation(string id, ReadOnlySpan<byte> bytes)
        {
            if (!CanAdd(bytes.Length)) return false;
            AddBytes(id, bytes.ToArray());
            return true;
        }

        void AddBytes(string id, byte[] bytes)
        {
            formats.Add(new ClipboardRawFormat(id, bytes.Length));
            representations.Add(bytes);
            bodySize += bytes.Length;
        }
    }

    private static bool IsUncompressed(string id) => BitmapPriority[id] >= BitmapPriority[ClipboardRaw.WinDibV5];

    private static bool CanHaveMultipleFrames(string id) =>
        id.Equals(Gif, StringComparison.OrdinalIgnoreCase) || id.Equals(Tiff, StringComparison.OrdinalIgnoreCase);

    private static bool HasMultipleFrames((string Id, byte[] Data) image)
    {
        if (!CanHaveMultipleFrames(image.Id)) return false;
        try
        {
            using var input = new MemoryStream(image.Data).AsRandomAccessStream();
            var codec = image.Id.Equals(Gif, StringComparison.OrdinalIgnoreCase)
                ? BitmapDecoder.GifDecoderId : BitmapDecoder.TiffDecoderId;
            return BitmapDecoder.CreateAsync(codec, input).AsTask().GetAwaiter().GetResult().FrameCount > 1;
        }
        catch (Exception)
        {
            return false;
        }
    }

    private static (string, byte[]) PortableBitmap(string id, byte[] data, long remaining)
    {
        if (!IsUncompressed(id)) return (id, data);
        var bmp = id is ClipboardRaw.WinDib or ClipboardRaw.WinDibV5
            ? BuildClipboardBmp(data, WindowsClipboardSync.MaxContentBytes) : data;
        if (bmp != null)
        {
            if (ConvertBitmap(bmp, "image/bmp", toPng: true) is { } png &&
                png.Length < bmp.Length && png.Length <= remaining) return (Png, png);
            if (bmp.Length <= remaining) return ("image/bmp", bmp);
        }
        return (id, data);
    }

    private static byte[]? ConvertBitmap(byte[] bytes, string mime, bool toPng)
    {
        // Run the system codecs outside the clipboard lock. Bound decoded pixels
        // separately from the negotiated limit on transmitted representations.
        try
        {
            using var input = new MemoryStream(bytes).AsRandomAccessStream();
            var codec = mime.ToLowerInvariant() switch
            {
                Png => BitmapDecoder.PngDecoderId,
                "image/jpeg" => BitmapDecoder.JpegDecoderId,
                Tiff => BitmapDecoder.TiffDecoderId,
                Gif => BitmapDecoder.GifDecoderId,
                _ => BitmapDecoder.BmpDecoderId
            };
            var decoder = BitmapDecoder.CreateAsync(codec, input).AsTask().GetAwaiter().GetResult();
            if ((ulong)decoder.PixelWidth * decoder.PixelHeight > WindowsClipboardSync.MaxContentBytes / 4) return null;
            using var pixels = decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Straight)
                .AsTask().GetAwaiter().GetResult();
            using var output = new MemoryStream();
            using var stream = output.AsRandomAccessStream();
            var encoder = BitmapEncoder.CreateAsync(toPng ? BitmapEncoder.PngEncoderId : BitmapEncoder.BmpEncoderId,
                stream).AsTask().GetAwaiter().GetResult();
            encoder.SetSoftwareBitmap(pixels);
            encoder.FlushAsync().AsTask().GetAwaiter().GetResult();
            return output.ToArray();
        }
        catch (Exception)
        {
            // Preserve the original representation if the codec cannot convert it.
            return null;
        }
    }

    private static byte[]? CompatibleBitmap(ClipboardRawBundle bundle)
    {
        if (bundle.Formats.Any(f => f.Id is ClipboardRaw.WinDib or ClipboardRaw.WinDibV5)) return null;
        int offset = 0;
        foreach (var entry in bundle.Formats)
        {
            var mime = Array.Find(RawAliases, alias => alias.Id == entry.Id).Mime ?? entry.Id;
            if (BitmapPriority.ContainsKey(mime))
                return ConvertBitmap(bundle.Body.Slice(offset, entry.Size).ToArray(), mime, toPng: false);
            offset += entry.Size;
        }
        return null;
    }

    private static bool IsSafeRawMime(string id)
    {
        if (id.Length is 0 or > ClipboardRaw.MaxFormatBytes || id.Any(char.IsControl) ||
            Encoding.UTF8.GetByteCount(id) > ClipboardRaw.MaxFormatBytes || !id.Contains('/')) return false;
        try
        {
            string mediaType = new ContentType(id).MediaType.ToLowerInvariant();
            return !mediaType.StartsWith("application/x-osmium-", StringComparison.Ordinal) && mediaType is not
                ("text/uri-list" or "text/x-moz-url" or "text/x-moz-url-data" or "application/x-qt-windows-mime" or
                 "application/x-gnome-copied-files" or
                 "application/x-kde-cutselection" or "application/x-kde4-urilist" or "application/x-moz-file" or
                 "application/x-java-file-list" or "application/vnd.portal.filetransfer" or "application/vnd.portal.files" or
                 "application/x-file-promise" or "application/x-file-list" or "application/x-ole-object" or
                 "application/x-windows-file-drop");
        }
        catch (FormatException)
        {
            return false;
        }
    }

    private static string? RegisteredClipboardId(string? name)
    {
        if (name == null) return null;
        if (IsSafeRawMime(name)) return name;
        return CanShareRegisteredFormat(name) ? RegisteredFormat + name : null;
    }

    private static bool CanShareRegisteredFormat(string name) =>
        !string.IsNullOrWhiteSpace(name) && !name.Any(char.IsControl) && !name.Contains('/') &&
        !ClipboardControlFormats.Contains(name.Trim()) &&
        Encoding.UTF8.GetByteCount(name) <= ClipboardRaw.MaxFormatBytes - RegisteredFormat.Length;

    private static uint EnumerateRawClipboardFormat(uint previous) => PInvoke.EnumClipboardFormats(previous);

    private static unsafe string? GetRawFormatName(uint format)
    {
        if (format < 0xC000) return null;
        Span<char> buffer = stackalloc char[256];
        fixed (char* pointer = buffer)
        {
            int count = PInvoke.GetClipboardFormatNameW(format, new Windows.Win32.Foundation.PWSTR(pointer), buffer.Length);
            return count > 0 ? new string(buffer[..count]) : null;
        }
    }

    private static uint ResolveRawClipboardFormat(string id) => id switch
    {
        ClipboardRaw.WinText => CfUnicodeText,
        ClipboardRaw.WinHtml => CfHtml,
        ClipboardRaw.WinDib => CfDib,
        ClipboardRaw.WinDibV5 => CfDibV5,
        _ => ResolveRegisteredRawFormat(id),
    };

    private static uint ResolveRegisteredRawFormat(string id)
    {
        foreach (var alias in RawAliases)
            if (alias.Id == id) return alias.Name == null ? CfTiff : RegisterClipboardFormatW(alias.Name);
        if (id.StartsWith(RegisteredFormat, StringComparison.Ordinal))
        {
            string name = id[RegisteredFormat.Length..];
            return CanShareRegisteredFormat(name) ? RegisterClipboardFormatW(name) : 0;
        }
        return IsSafeRawMime(id) ? RegisterClipboardFormatW(id) : 0;
    }

    internal static ClipboardWriteResult WriteRawClipboard(ClipboardRawBundle bundle, uint expectedSequence, bool includeImages,
        Action<uint> onWritten, Func<bool> stillCurrent)
    {
        var bmp = includeImages ? CompatibleBitmap(bundle) : null;
        if (CfRemoteClipboard == 0 || !TryOpenClipboardForWrite(out IntPtr owner)) return ClipboardWriteResult.Unavailable;
        var writes = new List<(uint Format, IntPtr Handle)>();
        var usedFormats = new HashSet<uint>();
        try
        {
            if (GetSequenceNumber() != expectedSequence || HasSameOrNewerClipboardCopyLocked(bundle.Stamp.Span))
                return ClipboardWriteResult.Superseded;

            ReadOnlyMemory<byte> portableText = default;
            ReadOnlyMemory<byte> portableHtml = default;
            var compatibleAliases = new List<(string Mime, ReadOnlyMemory<byte> Bytes)>();
            int offset = 0;
            foreach (var entry in bundle.Formats)
            {
                var representation = bundle.Body.Slice(offset, entry.Size);
                offset += entry.Size;
                if ((!includeImages && ClipboardRaw.IsImage(entry.Id)) || !IsValidRawNativeBytes(entry.Id, representation.Span))
                    continue;
                uint format = ResolveRawClipboardFormat(entry.Id);
                if (format == 0 || usedFormats.Contains(format)) continue;
                if (!Prepare(format, representation.Span)) return ClipboardWriteResult.Unavailable;

                compatibleAliases.Add((entry.Id, representation));
                if (portableText.IsEmpty && entry.Id is ClipboardRaw.PlainText or "text/plain")
                    portableText = representation;
                if (portableHtml.IsEmpty && entry.Id is ClipboardRaw.Html or "text/html;charset=utf-8")
                    portableHtml = representation;
            }
            if (writes.Count == 0) return ClipboardWriteResult.Unavailable;
            foreach (var (mime, bytes) in compatibleAliases)
            foreach (var alias in RawAliases)
            {
                if (!string.Equals(mime, alias.Mime, StringComparison.OrdinalIgnoreCase)) continue;
                uint native = alias.Name == null ? CfTiff : RegisterClipboardFormatW(alias.Name);
                if (native != 0 && !usedFormats.Contains(native) && !Prepare(native, bytes.Span)) return ClipboardWriteResult.Unavailable;
            }
            // Some paste targets only request CF_DIB (BMP without its 14-byte file header).
            if (bmp is { Length: > 14 } && !Prepare(CfDib, bmp.AsSpan(14))) return ClipboardWriteResult.Unavailable;
            if (!portableText.IsEmpty && !usedFormats.Contains(CfUnicodeText))
            {
                try
                {
                    byte[] unicode = Encoding.Unicode.GetBytes(RawUtf8.GetString(portableText.Span) + "\0");
                    if (!Prepare(CfUnicodeText, unicode)) return ClipboardWriteResult.Unavailable;
                }
                catch (DecoderFallbackException)
                {
                    // The registered MIME representation still contains the original bytes.
                }
            }
            if (!portableHtml.IsEmpty && CfHtml != 0 && !usedFormats.Contains(CfHtml) &&
                !Prepare(CfHtml, BuildRawCfHtml(portableHtml.Span))) return ClipboardWriteResult.Unavailable;
            if (!Prepare(CfRemoteClipboard, bundle.Stamp.Span)) return ClipboardWriteResult.Unavailable;
            if (!stillCurrent()) return ClipboardWriteResult.Superseded;
            if (!EmptyClipboard()) return ClipboardWriteResult.Unavailable;
            // Install the origin tag before any content so listeners never relay a partial remote write.
            if (!Set(writes.Count - 1)) return ClipboardWriteResult.Unavailable;
            for (int index = 0; index < writes.Count - 1; index++)
                if (!Set(index))
                {
                    EmptyClipboard();
                    return ClipboardWriteResult.Unavailable;
                }
            onWritten(GetSequenceNumber());
            return ClipboardWriteResult.Written;
        }
        finally
        {
            CloseClipboard();
            DestroyWindow(owner);
            foreach (var (_, handle) in writes)
                if (handle != IntPtr.Zero) GlobalFree(handle);
        }

        bool Prepare(uint format, ReadOnlySpan<byte> bytes)
        {
            if (!usedFormats.Add(format)) return false;
            IntPtr handle = AllocateClipboardData(bytes);
            if (handle == IntPtr.Zero) return false;
            writes.Add((format, handle));
            return true;
        }

        bool Set(int index)
        {
            var (format, handle) = writes[index];
            if (SetClipboardData(format, handle) == IntPtr.Zero) return false;
            writes[index] = (format, IntPtr.Zero);
            return true;
        }
    }

    internal static bool HasSameOrNewerClipboardCopy(ReadOnlySpan<byte> stamp)
    {
        if (!TryOpenClipboardWithRetry()) return false;
        try { return HasSameOrNewerClipboardCopyLocked(stamp); }
        finally { CloseClipboard(); }
    }

    private static bool HasSameOrNewerClipboardCopyLocked(ReadOnlySpan<byte> stamp)
    {
        if (stamp.Length != ClipboardRaw.StampBytes ||
            !TryReadFormatLocked(CfRemoteClipboard, ClipboardRaw.StampBytes, out var marker) ||
            marker.Length != ClipboardRaw.StampBytes ||
            !marker.AsSpan(8, 16).SequenceEqual(stamp.Slice(8, 16))) return false;

        ulong currentId = BinaryPrimitives.ReadUInt64LittleEndian(marker.AsSpan(24));
        ulong incomingId = BinaryPrimitives.ReadUInt64LittleEndian(stamp[24..]);
        long currentTime = BinaryPrimitives.ReadInt64LittleEndian(marker);
        long incomingTime = BinaryPrimitives.ReadInt64LittleEndian(stamp);
        return currentId == incomingId || currentTime > incomingTime ||
            (currentTime == incomingTime && currentId > incomingId);
    }

    internal static void ClearRemoteClipboard(Guid source, uint expectedSequence)
    {
        if (!HasRemoteOrigin() || !TryOpenClipboardForWrite(out IntPtr owner)) return;
        try
        {
            if (GetSequenceNumber() == expectedSequence &&
                TryReadFormatLocked(CfRemoteClipboard, ClipboardRaw.StampBytes, out var marker) &&
                ClipboardSessionIdentity.IsFrom(marker, source))
                EmptyClipboard();
        }
        finally
        {
            CloseClipboard();
            DestroyWindow(owner);
        }
    }

    private static bool IsValidRawNativeBytes(string id, ReadOnlySpan<byte> bytes) => id switch
    {
        ClipboardRaw.WinText => (bytes.Length & 1) == 0 && MemoryMarshal.Cast<byte, char>(bytes).Contains('\0'),
        ClipboardRaw.WinDib => bytes.Length >= 40,
        ClipboardRaw.WinDibV5 => bytes.Length >= 124,
        _ => !bytes.IsEmpty
    };

    private static byte[]? BuildClipboardBmp(ReadOnlySpan<byte> dib, long remaining)
    {
        const int fileHeader = 14;
        if (dib.Length < 40 || dib.Length > remaining - fileHeader) return null;
        int header = BinaryPrimitives.ReadInt32LittleEndian(dib);
        int width = BinaryPrimitives.ReadInt32LittleEndian(dib[4..]);
        long height = BinaryPrimitives.ReadInt32LittleEndian(dib[8..]);
        int planes = BinaryPrimitives.ReadUInt16LittleEndian(dib[12..]);
        int bits = BinaryPrimitives.ReadUInt16LittleEndian(dib[14..]);
        int compression = BinaryPrimitives.ReadInt32LittleEndian(dib[16..]);
        long colors = BinaryPrimitives.ReadUInt32LittleEndian(dib[32..]);
        if (header is not (40 or 52 or 56 or 108 or 124) || header > dib.Length ||
            width <= 0 || height == 0 || planes != 1 || bits is not (1 or 4 or 8 or 16 or 24 or 32) ||
            compression != 0 && !(compression == 3 && bits is 16 or 32)) return null;

        // Packed DIBs can put a color profile before the pixels, unlike BMP files.
        if (header == 124 && BinaryPrimitives.ReadUInt32LittleEndian(dib[116..]) != 0) return null;

        // BITMAPINFOHEADER stores BI_BITFIELDS masks before the palette. Later
        // headers include the masks (including alpha) in the header itself.
        if (bits <= 8 && colors == 0) colors = 1 << bits;
        long offset = header + (header == 40 && compression == 3 ? 12 : 0) + colors * 4;
        long stride = ((long)width * bits + 31) / 32 * 4;
        if (offset > dib.Length || Math.Abs(height) > (dib.Length - offset) / stride) return null;

        var bmp = new byte[fileHeader + dib.Length];
        "BM"u8.CopyTo(bmp);
        BinaryPrimitives.WriteInt32LittleEndian(bmp.AsSpan(2), bmp.Length);
        BinaryPrimitives.WriteInt32LittleEndian(bmp.AsSpan(10), fileHeader + (int)offset);
        dib.CopyTo(bmp.AsSpan(fileHeader));
        return bmp;
    }

    private static byte[] BuildRawCfHtml(ReadOnlySpan<byte> fragment)
    {
        const string header = "Version:1.0\r\nStartHTML:{0:D10}\r\nEndHTML:{1:D10}\r\nStartFragment:{2:D10}\r\nEndFragment:{3:D10}\r\n";
        ReadOnlySpan<byte> prefix = "<html><body><!--StartFragment-->"u8;
        ReadOnlySpan<byte> suffix = "<!--EndFragment--></body></html>"u8;
        int startHtml = string.Format(CultureInfo.InvariantCulture, header, 0, 0, 0, 0).Length;
        int startFragment = startHtml + prefix.Length;
        int endFragment = startFragment + fragment.Length;
        var result = new byte[endFragment + suffix.Length + 1];
        var formatted = string.Format(CultureInfo.InvariantCulture, header, startHtml, result.Length - 1, startFragment, endFragment);
        Encoding.ASCII.GetBytes(formatted, result);
        prefix.CopyTo(result.AsSpan(startHtml));
        fragment.CopyTo(result.AsSpan(startFragment));
        suffix.CopyTo(result.AsSpan(endFragment));
        return result;
    }
}
