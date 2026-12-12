using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using Osmium.Core.Models;
using Osmium.Core.Network;
using Osmium.Core.Services;
using Osmium.Update;

namespace Osmium.App.Services;

internal enum StartupUpdateResult { Legacy, Checked, HandedOff, RecoveryFailed }

internal static partial class StartupWindowsUpdate
{
    private static readonly TimeSpan RetryDelay = TimeSpan.FromMinutes(10);
    private static readonly string Root = Path.TrimEndingDirectorySeparator(AppContext.BaseDirectory);
    private static readonly string Updater = Path.Combine(Root, "updater", "Osmium.Updater.exe");
    private static string ArchitectureName => RuntimeInformation.ProcessArchitecture == Architecture.Arm64 ? "arm64" : "x64";

    public static string? StartupFailure { get; private set; }

    public static bool HasSignedUpdater
    {
        get
        {
            try
            {
                if (!File.Exists(Updater) || !ReleaseIndex.IsConfigured) return false;
                ReleaseIndex.RequirePlainPath(Updater);
                return WindowsUpdateLocation.IsProtectedInstall(Root) || !WindowsUpdateLocation.OwnsSystemService(Root);
            }
            catch (Exception error)
            {
                StartupFailure = $"{error.GetType().Name} (0x{error.HResult:X8})";
                return false;
            }
        }
    }

    public static StartupUpdateResult Check(bool launchAtStartup, bool skipUpdate)
    {
        if (WindowsUpdateLocation.IsInstalling(Root)) return StartupUpdateResult.HandedOff;

        try
        {
            if (WindowsUpdateLocation.RequiresRecovery(Root))
            {
                StartUpdaterAsync("--launch", launchAtStartup, CancellationToken.None).GetAwaiter().GetResult();
                return StartupUpdateResult.HandedOff;
            }

            return CheckForRelease(launchAtStartup, skipUpdate);
        }
        catch (Exception error)
        {
            StartupFailure = $"{error.GetType().Name} (0x{error.HResult:X8})";
            if (WindowsUpdateLocation.IsInstalling(Root)) return StartupUpdateResult.HandedOff;
            return WindowsUpdateLocation.RequiresRecovery(Root)
                ? StartupUpdateResult.RecoveryFailed
                : StartupUpdateResult.Legacy;
        }
    }

    private static StartupUpdateResult CheckForRelease(bool launchAtStartup, bool skipUpdate)
    {
        string state = ReleaseIndex.StateDirectory(Root);
        if (WindowsUpdateLocation.IsLocked(UpdateHandoff.LockPath(state))) return StartupUpdateResult.HandedOff;

        if (skipUpdate) return StartupUpdateResult.Checked;
        if (!HasSignedUpdater) return StartupUpdateResult.Legacy;
        Uri origin = AccountService.ResolveServiceBaseUri(ReadSignalingServer(Root));
        if (origin.Scheme != Uri.UriSchemeHttps) return StartupUpdateResult.Legacy;
        string arch = ArchitectureName;
        string pending = UpdateHandoff.PendingPath(state);
        ReleaseIndex.RequirePlainPath(pending);
        if (File.Exists(pending))
        {
            var age = DateTime.UtcNow - File.GetLastWriteTimeUtc(pending);
            if (age >= TimeSpan.Zero && age < RetryDelay &&
                ReadPending(state, arch, origin) is { } previous && IsNewerRelease(previous, arch))
                return StartupUpdateResult.Legacy;
        }

        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(5));
        UpdateEnvelope? envelope;
        try { envelope = CheckSignedReleaseAsync(origin, arch, deadline.Token).GetAwaiter().GetResult(); }
        catch (NotSupportedException) { return StartupUpdateResult.Legacy; }
        catch (Exception error) when (error is HttpRequestException or IOException or OperationCanceledException or CryptographicException or JsonException or FormatException or InvalidDataException)
        {
            envelope = ReadPending(state, arch, origin);
            if (envelope == null) return StartupUpdateResult.Checked;
        }
        if (envelope == null)
        {
            if (File.Exists(pending)) File.Delete(pending);
            return StartupUpdateResult.Checked;
        }

        if (!IsNewerRelease(envelope, arch)) return StartupUpdateResult.Checked;
        UpdateHandoff.SaveAsync(state, new PendingUpdate(origin.GetLeftPart(UriPartial.Authority), envelope),
            CancellationToken.None).GetAwaiter().GetResult();
        StartUpdaterAsync("--update", launchAtStartup, CancellationToken.None).GetAwaiter().GetResult();
        return StartupUpdateResult.HandedOff;
    }

    public static async Task<RemoteUpdateStatus> TryStartRemoteUpdateAsync(Uri origin,
        Func<bool, RemoteUpdateStatus?> getBlockedStatus, bool launchAtStartup, CancellationToken token)
    {
        if (!HasSignedUpdater || origin.Scheme != Uri.UriSchemeHttps) return RemoteUpdateStatus.Unavailable;
        ReleaseIndex.RequirePlainPath(Updater);
        if (WindowsUpdateLocation.IsInstalling(Root)) return RemoteUpdateStatus.Busy;

        string arch = ArchitectureName;
        var envelope = await CheckSignedReleaseAsync(origin, arch, token);
        if (getBlockedStatus(false) is { } blocked) return blocked;
        if (envelope == null || !IsNewerRelease(envelope, arch)) return RemoteUpdateStatus.Current;

        string state = ReleaseIndex.StateDirectory(Root);
        string gate = UpdateHandoff.LockPath(state);
        ReleaseIndex.RequirePlainPath(gate);
        Directory.CreateDirectory(state);
        FileStream lease;
        try { lease = File.Open(gate, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
        catch (IOException) { return RemoteUpdateStatus.Busy; }
        using (lease)
        {
            string authority = origin.GetLeftPart(UriPartial.Authority);
            var previous = ReadPending(state, arch, origin);
            if (getBlockedStatus(false) is { } beforeSave) return beforeSave;
            await UpdateHandoff.SaveAsync(state, new PendingUpdate(authority, envelope), token);
            bool started = false;
            try
            {
                token.ThrowIfCancellationRequested();
                if (getBlockedStatus(false) is { } beforeStart) return beforeStart;
                if (WindowsUpdateLocation.IsInstalling(Root)) return RemoteUpdateStatus.Busy;
                var result = await StartUpdaterAsync("--update", launchAtStartup, token, () => getBlockedStatus(true));
                started = result == RemoteUpdateStatus.Started;
                return result;
            }
            finally
            {
                if (!started)
                {
                    if (previous == null) File.Delete(UpdateHandoff.PendingPath(state));
                    else await UpdateHandoff.SaveAsync(state, new PendingUpdate(authority, previous), CancellationToken.None);
                }
            }
        }
    }

    private static async Task<UpdateEnvelope?> CheckSignedReleaseAsync(Uri origin, string arch, CancellationToken token)
    {
        using var client = new HttpClient(new HttpClientHandler
        {
            AllowAutoRedirect = false,
            Proxy = LocalProxyPolicy.Instance
        });
        try
        {
            return await new UpdateDownloadClient(client).CheckAsync(origin, arch, AppVersionInfo.Current, token)
                .ConfigureAwait(false);
        }
        catch (HttpRequestException error) when (error.StatusCode == System.Net.HttpStatusCode.UpgradeRequired)
        {
            await DiscardPendingOfferAsync(origin, arch).ConfigureAwait(false);
            throw new NotSupportedException("A full Windows package is required.", error);
        }
    }

    private static byte[] OfferIdentity(string state, Uri origin, string arch, UpdateEnvelope? offer)
    {
        // An exclusive reader can also prevent checking the signature. Bind that
        // rejection to the current cache file, never to future downloads.
        var file = new FileInfo(UpdateHandoff.PendingPath(state));
        var id = offer?.Signature ?? $"{file.CreationTimeUtc.Ticks}:{file.LastWriteTimeUtc.Ticks}:{file.Length}";
        return SHA256.HashData(System.Text.Encoding.UTF8.GetBytes($"{origin.GetLeftPart(UriPartial.Authority)}|{arch}|{id}"));
    }

    private static async Task DiscardPendingOfferAsync(Uri origin, string arch)
    {
        string state = ReleaseIndex.StateDirectory(Root);
        string pending = UpdateHandoff.PendingPath(state);
        if (!File.Exists(pending)) return;
        try
        {
            string gate = UpdateHandoff.LockPath(state);
            ReleaseIndex.RequirePlainPath(gate);
            using var lease = File.Open(gate, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            if (WindowsUpdateLocation.IsInstalling(Root) || WindowsUpdateLocation.RequiresRecovery(Root)) return;
            UpdateEnvelope? offer = null;
            try
            {
                offer = ReadPending(state, arch, origin, propagateIo: true);
                if (offer == null) return;
                File.Delete(pending);
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException)
            {
                await ReleaseIndex.WriteAtomicAsync(pending + ".rejected", OfferIdentity(state, origin, arch, offer),
                    CancellationToken.None).ConfigureAwait(false);
            }
        }
        // A busy updater or failed cleanup must not turn a 426 into an offline retry.
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { }
    }

    private static bool IsNewerRelease(UpdateEnvelope envelope, string arch)
    {
        var release = ReleaseIndex.Verify(envelope, arch);
        return AppVersionInfo.ParseFourPart(AppVersionInfo.Current) is { } installed &&
            Version.Parse(release.Version) > installed;
    }

    private static UpdateEnvelope? ReadPending(string state, string arch, Uri origin, bool propagateIo = false)
    {
        try
        {
            var pending = UpdateHandoff.ReadAsync(state, CancellationToken.None).GetAwaiter().GetResult();
            if (pending?.Envelope == null || !string.Equals(pending.Origin, origin.GetLeftPart(UriPartial.Authority),
                StringComparison.OrdinalIgnoreCase)) return null;
            _ = ReleaseIndex.Verify(pending.Envelope, arch);
            var rejected = UpdateHandoff.PendingPath(state) + ".rejected";
            if (File.Exists(rejected))
            {
                ReleaseIndex.RequirePlainPath(rejected);
                using var input = File.OpenRead(rejected);
                Span<byte> digest = stackalloc byte[SHA256.HashSizeInBytes];
                input.ReadExactly(digest);
                if (digest.SequenceEqual(OfferIdentity(state, origin, arch, pending.Envelope)) ||
                    digest.SequenceEqual(OfferIdentity(state, origin, arch, null))) return null;
            }
            return pending.Envelope;
        }
        catch (Exception error) when (error is CryptographicException or JsonException or FormatException or InvalidDataException ||
            (!propagateIo && error is IOException or UnauthorizedAccessException)) { return null; }
    }

    private static string ReadSignalingServer(string root)
    {
        string data = File.Exists(Path.Combine(root, "portable.dat")) ? Path.Combine(root, "OsmiumData") :
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Osmium");
        string file = Path.Combine(data, "settings.json");
        try
        {
            if (File.Exists(file) && new FileInfo(file).Length <= 4 * 1024 * 1024)
            {
                using var input = File.OpenRead(file);
                using var settings = JsonDocument.Parse(input);
                if (settings.RootElement.TryGetProperty("signalingServerOverride", out var value) &&
                    value.ValueKind == JsonValueKind.String && value.GetString() is { Length: > 0 } url)
                    return url;
            }
        }
        catch (Exception error) when (error is IOException or JsonException or InvalidOperationException) { }
        return OsmiumSettings.FixedSignalingServerUrl;
    }
}
