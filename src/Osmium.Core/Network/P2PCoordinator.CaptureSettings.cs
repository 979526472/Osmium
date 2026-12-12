using Osmium.Core.Interop;
using Osmium.Core.Models;

namespace Osmium.Core.Network;

public sealed partial class P2PCoordinator
{
    private OsmiumHostConfig CreateHostCaptureConfig(OsmiumSettings settings, bool viewOnly, bool isWebClient)
    {
        bool allowInput = !viewOnly && settings.HostAllowInputControl && EffectiveAllowRemoteControl;
        var audioMode = isWebClient ? OsmiumHostAudioMode.Mixed : OsmiumHostAudioMode.Music;
        return new OsmiumHostConfig
        {
            DisplayIndex = settings.HostDisplayIndex,
            MaxWidth = settings.HostMaxWidth,
            MaxHeight = settings.HostMaxHeight,
            MaxFps = settings.HostLimitVideoRates ? settings.HostMaxFps : 0,
            MaxBitrateKbps = settings.HostLimitVideoRates ? settings.HostMaxBitrateKbps : 0,
            RelayMaxBitrateKbps = GetEffectiveRelayMaxBitrateKbps(),
            CodecPreference = (int)settings.HostCodec,
            EncoderPreference = (int)settings.HostEncoderMode,
            CaptureAudio = (int)(settings.HostCaptureAudio ? audioMode : OsmiumHostAudioMode.Disabled),
            AllowInputControl = allowInput ? 1 : 0,
            CaptureCursor = settings.HostCaptureCursor ? 1 : 0,
            AllowRemoteDriverMgmt = allowInput && settings.HostAllowRemoteDriverMgmt ? 1 : 0,
            RequireLocalDriverConfirm = settings.HostRequireDriverConfirm ? 1 : 0,
            WakeDisplayOnConnect = settings.HostWakeDisplayOnConnect ? 1 : 0,
            PreferredEncoderGpuId = string.IsNullOrWhiteSpace(settings.PreferredEncoderGpuId)
                ? null
                : settings.PreferredEncoderGpuId.Trim()
        };
    }

    private OsmiumClientConfig CreateClientConfig(string target, string title)
    {
        var settings = _settings.Settings;
        var profile = _settings.GetSessionProfile(target);
        int fpsPreference = profile is { Fps: not 0 } ? profile.Fps : settings.Fps;
        int localRefreshRate = 0;
        if (fpsPreference == OsmiumSettings.LocalDisplayFps)
        {
            var displays = new OsmiumDisplayInfo[16];
            NativeMethods.Osmium_EnumDisplays(displays, displays.Length);
            localRefreshRate = Array.Find(displays, display => display.IsPrimary != 0).RefreshRate;
        }

        int fps = OsmiumSettings.ResolveStreamFps(fpsPreference, localRefreshRate);
        int targetWidth = profile?.TargetWidth ?? settings.TargetWidth;
        int targetHeight = profile?.TargetHeight ?? settings.TargetHeight;
        bool enableYuv444 = profile?.EnableYuv444 ?? settings.EnableYuv444;
        int bitrateKbps = (profile?.AutoAdjustBitrate ?? settings.AutoAdjustBitrate)
            ? Math.Min(OsmiumSettings.GetDefaultBitrateKbps(targetWidth, targetHeight, fps, enableYuv444),
                settings.UnlockBitrate ? 500000 : 150000)
            : profile?.BitrateKbps > 0 ? profile.BitrateKbps : settings.BitrateKbps;
        string micId = profile?.LocalMicDeviceId ?? settings.PreferredLocalMicDeviceId;
        return new OsmiumClientConfig
        {
            WindowTitle = title,
            TargetWidth = targetWidth,
            TargetHeight = targetHeight,
            Fps = fps,
            BitrateKbps = bitrateKbps,
            WindowMode = (int)settings.WindowMode,
            CodecPreference = (int)settings.VideoCodec,
            DecoderPreference = (int)settings.VideoDecoderMode,
            CaptureSysKeysMode = (int)settings.CaptureSysKeys,
            EnableVsync = (profile?.EnableVsync ?? settings.EnableVsync) ? 1 : 0,
            EnableHdr = (profile?.EnableHdr ?? settings.EnableHdr) ? 1 : 0,
            EnableYuv444 = enableYuv444 ? 1 : 0,
            AbsoluteMouseMode = settings.AbsoluteMouseMode ? 1 : 0,
            MouseMode = (int)(profile?.MouseMode ?? settings.PreferredMouseMode),
            AbsoluteTouchMode = settings.AbsoluteTouchMode ? 1 : 0,
            SwapMouseButtons = settings.SwapMouseButtons ? 1 : 0,
            ReverseScrollDirection = settings.ReverseScrollDirection ? 1 : 0,
            MultiController = settings.MultiController ? 1 : 0,
            SwapFaceButtons = settings.SwapFaceButtons ? 1 : 0,
            GamepadMouse = settings.GamepadMouse ? 1 : 0,
            BackgroundGamepad = settings.BackgroundGamepad ? 1 : 0,
            MuteOnFocusLoss = settings.MuteOnFocusLoss ? 1 : 0,
            KeepAwake = settings.KeepAwake ? 1 : 0,
            EnableVirtualSpeaker = (profile?.VirtualSpeaker ?? settings.MuteHostSpeakers) ? 1 : 0,
            EnableVirtualMic = profile?.VirtualMic == true ? 1 : 0,
            LocalMicDeviceId = string.IsNullOrWhiteSpace(micId) ? null : micId,
            PreferredDecoderGpuId = string.IsNullOrWhiteSpace(settings.PreferredDecoderGpuId)
                ? null
                : settings.PreferredDecoderGpuId.Trim()
        };
    }
}
