using Microsoft.Win32.SafeHandles;
using System.Text.Json;
using static Osmium.Core.Network.AuxTransferChannel;

namespace Osmium.Core.Services;

// Owns the captured file identities so new clipboard selections do not affect an accepted paste.
internal sealed class ClipboardFileSource(ClipboardFileOffer offer, SafeFileHandle?[] files) : IDisposable
{
    private int _references = 1;

    internal ClipboardFileOffer Offer { get; } = offer;

    internal static ClipboardFileSource Create(IReadOnlyList<string> paths, out byte[] manifestBytes)
    {
        var manifest = new FileBatchManifest();
        var handles = new List<SafeFileHandle?>();
        var roots = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var enumeration = new EnumerationOptions
        {
            IgnoreInaccessible = false,
            RecurseSubdirectories = false,
            AttributesToSkip = FileAttributes.ReparsePoint,
        };

        void Add(string path, string relative, bool directory)
        {
            if (handles.Count >= ClipboardFileOffer.MaxEntries)
                throw new IOException("The clipboard selection contains too many entries.");
            var handle = directory ? null : File.OpenHandle(path, FileMode.Open, FileAccess.Read,
                FileShare.ReadWrite | FileShare.Delete, FileOptions.RandomAccess);
            handles.Add(handle);
            manifest.Items.Add(new FileBatchItem
            {
                RelPath = relative,
                Size = handle == null ? 0 : RandomAccess.GetLength(handle),
                IsDirectory = directory,
                LastWriteTime = (handle == null ? Directory.GetLastWriteTimeUtc(path) :
                    File.GetLastWriteTimeUtc(handle)).ToFileTimeUtc(),
            });
        }

        try
        {
            foreach (string path in paths)
            {
                string fullPath = Path.GetFullPath(path);
                string leaf = Path.GetFileName(Path.TrimEndingDirectorySeparator(fullPath));
                if (string.IsNullOrEmpty(leaf)) throw new IOException("Clipboard file selection has no name.");
                var attributes = File.GetAttributes(fullPath);
                string root = MakeUniqueName(leaf, roots);
                manifest.Roots.Add(root);

                bool directory = attributes.HasFlag(FileAttributes.Directory);
                Add(fullPath, root, directory);
                if (!directory) continue;
                var pending = new Stack<(string Path, string Relative)>();
                pending.Push((fullPath, root));
                while (pending.TryPop(out var parent))
                {
                    foreach (var item in new DirectoryInfo(parent.Path).EnumerateFileSystemInfos("*", enumeration))
                    {
                        string relative = $"{parent.Relative}/{item.Name}";
                        bool childDirectory = item.Attributes.HasFlag(FileAttributes.Directory);
                        Add(item.FullName, relative, childDirectory);
                        if (childDirectory) pending.Push((item.FullName, relative));
                    }
                }
            }

            var offer = ClipboardFileOffer.Validate(manifest) ?? throw new IOException("Invalid clipboard file selection.");
            manifestBytes = JsonSerializer.SerializeToUtf8Bytes(manifest);
            if (manifestBytes.Length > MaxManifestBytes)
                throw new IOException("The clipboard file selection is too large.");
            return new ClipboardFileSource(offer, handles.ToArray());
        }
        catch
        {
            foreach (var handle in handles) handle?.Dispose();
            throw;
        }
    }

    internal ClipboardFileSource Retain()
    {
        Interlocked.Increment(ref _references);
        return this;
    }

    internal bool ContainsRange(int entry, long offset, int count) =>
        (uint)entry < (uint)files.Length && files[entry] != null && offset >= 0 && count > 0 &&
        offset <= Offer.Entries[entry].Size - count;

    internal void ReadRange(int entry, long offset, Span<byte> buffer)
    {
        while (!buffer.IsEmpty)
        {
            int read = RandomAccess.Read(files[entry]!, buffer, offset);
            if (read == 0) throw new EndOfStreamException("The source file changed during transfer.");
            offset += read;
            buffer = buffer[read..];
        }
    }

    public void Dispose()
    {
        if (Interlocked.Decrement(ref _references) != 0) return;
        foreach (var handle in files) handle?.Dispose();
    }
}
