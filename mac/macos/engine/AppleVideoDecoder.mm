#include "AppleVideoDecoder.h"

#include "MobileTransport.h"
#include "OsmiumMobileApi.h"

#include <android/log.h>
#include <TargetConditionals.h>
#import <CoreImage/CoreImage.h>

#include <algorithm>
#include <cstring>
#include <map>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "OsmiumVideoDec", __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, "OsmiumVideoDec", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "OsmiumVideoDec", __VA_ARGS__)

namespace osmium::mobile
{
    // -----------------------------------------------------------------------
    // Frame sinks
    // -----------------------------------------------------------------------
    AppleFrameSink::~AppleFrameSink()
    {
        if (m_Latest) CVPixelBufferRelease(m_Latest);
    }

    void AppleFrameSink::Present(CVPixelBufferRef pb)
    {
        if (!pb) return;
        CVPixelBufferRetain(pb);
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (m_Latest) CVPixelBufferRelease(m_Latest);
        m_Latest = pb;
        if (m_Fn) m_Fn(m_Ctx);
    }

    CVPixelBufferRef AppleFrameSink::CopyLatest()
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (!m_Latest) return nullptr;
        CVPixelBufferRetain(m_Latest);
        return m_Latest;
    }

    void AppleFrameSink::Detach()
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        m_Fn = nullptr;
        m_Ctx = nullptr;
    }

    namespace
    {
        std::mutex g_SinkMutex;
        int64_t g_NextSinkId = 1;
        std::map<int64_t, std::shared_ptr<AppleFrameSink>> g_Sinks;

        constexpr uint8_t kH264Sps = 7, kH264Pps = 8, kH264Aud = 9;
        constexpr uint8_t kHevcVps = 32, kHevcSps = 33, kHevcPps = 34, kHevcAud = 35;
        constexpr uint8_t kObuSequenceHeader = 1, kObuTemporalDelimiter = 2, kObuPadding = 15;

        uint8_t H264Type(const uint8_t* p) { return p[0] & 0x1F; }
        uint8_t HevcType(const uint8_t* p) { return (p[0] >> 1) & 0x3F; }
        uint8_t ObuType(const uint8_t* p) { return (p[0] >> 3) & 0x0F; }

        CMVideoCodecType CodecTypeFromId(uint8_t codecId)
        {
            switch (static_cast<proto::VideoCodecId>(codecId))
            {
                case proto::VideoCodecId::HEVC: return kCMVideoCodecType_HEVC;
                case proto::VideoCodecId::AV1: return 'av01';
                default: return kCMVideoCodecType_H264;
            }
        }

        // ---- AV1 sequence header → av1C (ISO/IEC 14496-15 style AV1 codec config) ----
        class BitReader
        {
        public:
            BitReader(const uint8_t* d, size_t n) : m_D(d), m_N(n) {}
            uint32_t Bits(int count)
            {
                uint32_t v = 0;
                for (int i = 0; i < count; ++i)
                {
                    v <<= 1;
                    if (m_Pos < m_N * 8)
                    {
                        v |= (m_D[m_Pos >> 3] >> (7 - (m_Pos & 7))) & 1U;
                    }
                    else
                    {
                        m_Overrun = true;
                    }
                    ++m_Pos;
                }
                return v;
            }
            bool Bit() { return Bits(1) != 0; }
            void Uvlc()
            {
                int zeros = 0;
                while (!m_Overrun && !Bit()) ++zeros;
                if (zeros < 32) Bits(zeros);
            }
            bool Overrun() const { return m_Overrun; }

        private:
            const uint8_t* m_D;
            size_t m_N;
            size_t m_Pos = 0;
            bool m_Overrun = false;
        };

        // Returns the OBU payload range (after header/extension/size field).
        bool ObuPayload(const uint8_t* obu, size_t size, const uint8_t*& payload, size_t& payloadSize)
        {
            if (size < 1) return false;
            const bool hasExt = (obu[0] & 0x04) != 0;
            const bool hasSize = (obu[0] & 0x02) != 0;
            size_t pos = 1 + (hasExt ? 1 : 0);
            if (pos > size) return false;
            size_t len = size - pos;
            if (hasSize)
            {
                uint64_t v = 0;
                for (int i = 0; i < 8; ++i)
                {
                    if (pos >= size) return false;
                    const uint8_t b = obu[pos++];
                    v |= static_cast<uint64_t>(b & 0x7F) << (i * 7);
                    if ((b & 0x80) == 0) break;
                }
                if (v > size - pos) return false;
                len = static_cast<size_t>(v);
            }
            payload = obu + pos;
            payloadSize = len;
            return true;
        }

        bool BuildAv1C(const uint8_t* obu, size_t obuSize, std::vector<uint8_t>& out)
        {
            const uint8_t* p = nullptr;
            size_t n = 0;
            if (!ObuPayload(obu, obuSize, p, n)) return false;
            BitReader br(p, n);
            const uint32_t profile = br.Bits(3);
            br.Bit(); // still_picture
            const bool reduced = br.Bit();
            uint32_t level0 = 0, tier0 = 0;
            if (reduced)
            {
                level0 = br.Bits(5);
            }
            else
            {
                bool decoderModelInfo = false;
                uint32_t bufferDelayLen = 0;
                if (br.Bit()) // timing_info_present_flag
                {
                    br.Bits(32);
                    br.Bits(32);
                    if (br.Bit()) br.Uvlc(); // equal_picture_interval
                    decoderModelInfo = br.Bit();
                    if (decoderModelInfo)
                    {
                        bufferDelayLen = br.Bits(5) + 1;
                        br.Bits(32);
                        br.Bits(5);
                        br.Bits(5);
                    }
                }
                const bool initialDisplayDelay = br.Bit();
                const uint32_t opCount = br.Bits(5) + 1;
                for (uint32_t i = 0; i < opCount; ++i)
                {
                    br.Bits(12); // operating_point_idc
                    const uint32_t level = br.Bits(5);
                    uint32_t tier = 0;
                    if (level > 7) tier = br.Bits(1);
                    if (decoderModelInfo && br.Bit())
                    {
                        br.Bits(static_cast<int>(bufferDelayLen));
                        br.Bits(static_cast<int>(bufferDelayLen));
                        br.Bit();
                    }
                    if (initialDisplayDelay && br.Bit()) br.Bits(4);
                    if (i == 0)
                    {
                        level0 = level;
                        tier0 = tier;
                    }
                }
            }
            const int wBits = static_cast<int>(br.Bits(4)) + 1;
            const int hBits = static_cast<int>(br.Bits(4)) + 1;
            br.Bits(wBits);
            br.Bits(hBits);
            if (!reduced && br.Bit()) // frame_id_numbers_present_flag
            {
                br.Bits(4);
                br.Bits(3);
            }
            br.Bit(); // use_128x128_superblock
            br.Bit(); // enable_filter_intra
            br.Bit(); // enable_intra_edge_filter
            bool orderHint = false;
            if (!reduced)
            {
                br.Bit(); // interintra
                br.Bit(); // masked_compound
                br.Bit(); // warped_motion
                br.Bit(); // dual_filter
                orderHint = br.Bit();
                if (orderHint)
                {
                    br.Bit(); // jnt_comp
                    br.Bit(); // ref_frame_mvs
                }
                uint32_t forceScreenContent = 2;
                if (!br.Bit()) forceScreenContent = br.Bits(1);
                if (forceScreenContent > 0 && !br.Bit()) br.Bits(1);
                if (orderHint) br.Bits(3);
            }
            br.Bit(); // enable_superres
            br.Bit(); // enable_cdef
            br.Bit(); // enable_restoration
            // color_config
            const bool highBitdepth = br.Bit();
            bool twelveBit = false;
            if (profile == 2 && highBitdepth) twelveBit = br.Bit();
            bool mono = false;
            if (profile != 1) mono = br.Bit();
            uint32_t cp = 2, tc = 2, mc = 2;
            if (br.Bit())
            {
                cp = br.Bits(8);
                tc = br.Bits(8);
                mc = br.Bits(8);
            }
            uint32_t ssx = 1, ssy = 1, chromaPos = 0;
            if (mono)
            {
                br.Bit();
            }
            else if (cp == 1 && tc == 13 && mc == 0)
            {
                ssx = ssy = 0;
            }
            else
            {
                br.Bit(); // color_range
                if (profile == 0)
                {
                    ssx = ssy = 1;
                }
                else if (profile == 1)
                {
                    ssx = ssy = 0;
                }
                else if (twelveBit)
                {
                    ssx = br.Bits(1);
                    ssy = ssx ? br.Bits(1) : 0;
                }
                else
                {
                    ssx = 1;
                    ssy = 0;
                }
                if (ssx && ssy) chromaPos = br.Bits(2);
            }
            if (br.Overrun()) return false;

            out.clear();
            out.push_back(0x81);
            out.push_back(static_cast<uint8_t>((profile << 5) | (level0 & 0x1F)));
            out.push_back(static_cast<uint8_t>((tier0 << 7) | ((highBitdepth ? 1 : 0) << 6) |
                                               ((twelveBit ? 1 : 0) << 5) | ((mono ? 1 : 0) << 4) |
                                               (ssx << 3) | (ssy << 2) | (chromaPos & 3)));
            out.push_back(0x00);
            out.insert(out.end(), obu, obu + obuSize);
            return true;
        }
    }

    std::shared_ptr<AppleFrameSink> AcquireAppleFrameSink(int64_t id)
    {
        if (id <= 0) return nullptr;
        std::lock_guard<std::mutex> lock(g_SinkMutex);
        auto it = g_Sinks.find(id);
        return it == g_Sinks.end() ? nullptr : it->second;
    }

    // -----------------------------------------------------------------------
    // Bitstream splitting
    // -----------------------------------------------------------------------
    void AppleVideoDecoder::SplitAnnexB(const uint8_t* data, size_t size, std::vector<Nal>& out)
    {
        out.clear();
        size_t i = 0;
        size_t start = SIZE_MAX;
        while (i + 3 <= size)
        {
            if (data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1)
            {
                if (start != SIZE_MAX)
                {
                    size_t end = i;
                    while (end > start && data[end - 1] == 0) --end; // trailing zero of 4-byte code
                    if (end > start) out.push_back({data + start, end - start});
                }
                i += 3;
                start = i;
                continue;
            }
            ++i;
        }
        if (start != SIZE_MAX && start < size)
        {
            out.push_back({data + start, size - start});
        }
        else if (start == SIZE_MAX && size > 0)
        {
            // No start codes: treat the payload as a single NAL unit.
            out.push_back({data, size});
        }
    }

    void AppleVideoDecoder::SplitObus(const uint8_t* data, size_t size, std::vector<Nal>& out)
    {
        out.clear();
        size_t pos = 0;
        while (pos < size)
        {
            const uint8_t* obu = data + pos;
            const size_t remain = size - pos;
            const uint8_t* payload = nullptr;
            size_t payloadSize = 0;
            if (!ObuPayload(obu, remain, payload, payloadSize)) break;
            const size_t total = static_cast<size_t>(payload - obu) + payloadSize;
            out.push_back({obu, total});
            if ((obu[0] & 0x02) == 0) break; // no size field: OBU runs to the end
            pos += total;
        }
    }

    // -----------------------------------------------------------------------
    // Decoder
    // -----------------------------------------------------------------------
    AppleVideoDecoder::~AppleVideoDecoder()
    {
        Release();
    }

    void AppleVideoDecoder::SetSurface(std::shared_ptr<AppleFrameSink> sink)
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        if (m_Sink == sink && !m_SurfaceStale.load(std::memory_order_acquire)) return;
        m_Sink = std::move(sink);
        m_HasSurface.store(m_Sink != nullptr, std::memory_order_release);
        m_SurfaceStale.store(false, std::memory_order_release);
        m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
    }

    void AppleVideoDecoder::Release()
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        DestroySessionLocked();
        m_Sink.reset();
        m_HasSurface.store(false, std::memory_order_release);
    }

    void AppleVideoDecoder::DestroySessionLocked()
    {
        if (m_Session)
        {
            VTDecompressionSessionWaitForAsynchronousFrames(m_Session);
            VTDecompressionSessionInvalidate(m_Session);
            CFRelease(m_Session);
            m_Session = nullptr;
        }
        if (m_Format)
        {
            CFRelease(m_Format);
            m_Format = nullptr;
        }
        if (m_HdrOutputPool)
        {
            CVPixelBufferPoolRelease(m_HdrOutputPool);
            m_HdrOutputPool = nullptr;
        }
        m_ParamSets.clear();
        m_CodecId.store(0, std::memory_order_relaxed);
        m_ConsecutiveErrors = 0;
        m_IsHdr = false;
    }

    void AppleVideoDecoder::RecoverCodec(bool hardRebuild)
    {
        std::lock_guard<std::mutex> lock(m_Mutex);
        m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
        if (hardRebuild) DestroySessionLocked();
    }

    uint32_t AppleVideoDecoder::DrainPendingOutput(uint32_t& outDecodeTimeUs, uint64_t* outRenderedCaptureUs)
    {
        outDecodeTimeUs = 0;
        if (outRenderedCaptureUs) *outRenderedCaptureUs = 0;
        return 0;
    }

    bool AppleVideoDecoder::BuildFormatLocked(
        uint8_t codecId, const std::vector<Nal>& units, uint16_t width, uint16_t height, bool isHdr)
    {
        std::vector<std::vector<uint8_t>> sets;
        const auto codec = static_cast<proto::VideoCodecId>(codecId);
        if (codec == proto::VideoCodecId::H264)
        {
            for (const auto& u : units)
            {
                const uint8_t t = H264Type(u.data);
                if (t == kH264Sps || t == kH264Pps) sets.emplace_back(u.data, u.data + u.size);
            }
        }
        else if (codec == proto::VideoCodecId::HEVC)
        {
            for (const auto& u : units)
            {
                if (u.size < 2) continue;
                const uint8_t t = HevcType(u.data);
                if (t == kHevcVps || t == kHevcSps || t == kHevcPps) sets.emplace_back(u.data, u.data + u.size);
            }
        }
        else
        {
            for (const auto& u : units)
            {
                if (ObuType(u.data) == kObuSequenceHeader) sets.emplace_back(u.data, u.data + u.size);
            }
        }
        if (sets.empty()) return m_Format != nullptr && m_IsHdr == isHdr; // no new parameter sets: keep current format
        if (m_Format && sets == m_ParamSets && m_IsHdr == isHdr) return true;

        CMVideoFormatDescriptionRef fmt = nullptr;
        OSStatus st = noErr;
        if (codec == proto::VideoCodecId::H264 || codec == proto::VideoCodecId::HEVC)
        {
            // VideoToolbox wants the sets ordered VPS, SPS, PPS.
            std::stable_sort(sets.begin(), sets.end(), [codec](const auto& a, const auto& b) {
                auto rank = [codec](const std::vector<uint8_t>& s) {
                    const uint8_t t = codec == proto::VideoCodecId::H264 ? H264Type(s.data()) : HevcType(s.data());
                    if (t == kHevcVps) return 0;
                    if (t == kH264Sps || t == kHevcSps) return 1;
                    return 2;
                };
                return rank(a) < rank(b);
            });
            std::vector<const uint8_t*> ptrs;
            std::vector<size_t> sizes;
            for (const auto& s : sets)
            {
                ptrs.push_back(s.data());
                sizes.push_back(s.size());
            }
            if (codec == proto::VideoCodecId::H264)
            {
                st = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                    kCFAllocatorDefault, ptrs.size(), ptrs.data(), sizes.data(), 4, &fmt);
            }
            else
            {
                CFDictionaryRef ext = nullptr;
                if (isHdr)
                {
                    const void* extKeys[] = {
                        kCMFormatDescriptionExtension_ColorPrimaries,
                        kCMFormatDescriptionExtension_TransferFunction,
                        kCMFormatDescriptionExtension_YCbCrMatrix,
                    };
                    const void* extValues[] = {
                        kCMFormatDescriptionColorPrimaries_ITU_R_2020,
                        kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
                        kCMFormatDescriptionYCbCrMatrix_ITU_R_2020,
                    };
                    ext = CFDictionaryCreate(kCFAllocatorDefault, extKeys, extValues, 3,
                                             &kCFTypeDictionaryKeyCallBacks,
                                             &kCFTypeDictionaryValueCallBacks);
                }
                st = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                    kCFAllocatorDefault, ptrs.size(), ptrs.data(), sizes.data(), 4, ext, &fmt);
                if (ext) CFRelease(ext);
            }
        }
        else
        {
            std::vector<uint8_t> av1c;
            if (!BuildAv1C(sets.front().data(), sets.front().size(), av1c))
            {
                LOGW("AV1 sequence header could not be parsed");
                return false;
            }
            CFDataRef av1cData = CFDataCreate(kCFAllocatorDefault, av1c.data(), static_cast<CFIndex>(av1c.size()));
            const void* atomKeys[] = {CFSTR("av1C")};
            const void* atomValues[] = {av1cData};
            CFDictionaryRef atoms = CFDictionaryCreate(kCFAllocatorDefault, atomKeys, atomValues, 1,
                                                       &kCFTypeDictionaryKeyCallBacks,
                                                       &kCFTypeDictionaryValueCallBacks);
            const void* extKeys[] = {
                kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms,
                kCMFormatDescriptionExtension_ColorPrimaries,
                kCMFormatDescriptionExtension_TransferFunction,
                kCMFormatDescriptionExtension_YCbCrMatrix,
            };
            const void* extValues[] = {
                atoms,
                kCMFormatDescriptionColorPrimaries_ITU_R_2020,
                kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ,
                kCMFormatDescriptionYCbCrMatrix_ITU_R_2020,
            };
            CFDictionaryRef ext = CFDictionaryCreate(kCFAllocatorDefault, extKeys, extValues, isHdr ? 4 : 1,
                                                     &kCFTypeDictionaryKeyCallBacks,
                                                     &kCFTypeDictionaryValueCallBacks);
            st = CMVideoFormatDescriptionCreate(kCFAllocatorDefault, CodecTypeFromId(codecId), width, height, ext,
                                                &fmt);
            CFRelease(ext);
            CFRelease(atoms);
            CFRelease(av1cData);
        }
        if (st != noErr || !fmt)
        {
            LOGW("CMVideoFormatDescription create failed (%d, codec=%u)", static_cast<int>(st), codecId);
            return false;
        }

        // Same stream, new parameter sets: keep the session if it accepts the format and HDR state matches.
        if (m_Session && m_IsHdr == isHdr && VTDecompressionSessionCanAcceptFormatDescription(m_Session, fmt))
        {
            if (m_Format) CFRelease(m_Format);
            m_Format = fmt;
            m_ParamSets = std::move(sets);
            return true;
        }

        DestroySessionLocked();
        m_Format = fmt;
        m_ParamSets = std::move(sets);
        m_IsHdr = isHdr;
        return true;
    }

    bool AppleVideoDecoder::EnsureSessionLocked(const AssembledVideoFrame& frame, const std::vector<Nal>& units)
    {
        const bool isHdr = (frame.colorFlags & proto::kVideoFlagHdr) != 0;
        if (!frame.isKeyFrame &&
            (!m_Session || m_CodecId.load(std::memory_order_relaxed) != frame.codecId || m_IsHdr != isHdr))
            return false;
        if (m_Session && (m_CodecId.load(std::memory_order_relaxed) != frame.codecId || m_IsHdr != isHdr))
        {
            DestroySessionLocked();
        }
        if (frame.isKeyFrame || !m_Format)
        {
            if (!BuildFormatLocked(frame.codecId, units, frame.width, frame.height, isHdr)) return false;
        }
        if (m_Session) return true;
        if (!m_Format) return false;

#if TARGET_OS_OSX
        const CMVideoCodecType codecType = CodecTypeFromId(frame.codecId);
        if (codecType == 'av01')
        {
            if (__builtin_available(macOS 11.0, *))
            {
                VTRegisterSupplementalVideoDecoderIfAvailable(codecType);
            }
        }
#endif

        CFDictionaryRef spec = nullptr;
        if (__builtin_available(iOS 17.0, *))
        {
            const void* specKeys[] = {kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder};
            const void* specValues[] = {kCFBooleanTrue};
            spec = CFDictionaryCreate(kCFAllocatorDefault, specKeys, specValues, 1,
                                      &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
        }

        int32_t pixelFormat = isHdr ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA;
        CFNumberRef pf = CFNumberCreate(kCFAllocatorDefault, kCFNumberSInt32Type, &pixelFormat);
        CFDictionaryRef ioSurface = CFDictionaryCreate(kCFAllocatorDefault, nullptr, nullptr, 0,
                                                       &kCFTypeDictionaryKeyCallBacks,
                                                       &kCFTypeDictionaryValueCallBacks);
        const void* attrKeys[] = {kCVPixelBufferPixelFormatTypeKey, kCVPixelBufferIOSurfacePropertiesKey,
                                  kCVPixelBufferMetalCompatibilityKey};
        const void* attrValues[] = {pf, ioSurface, kCFBooleanTrue};
        CFDictionaryRef attrs = CFDictionaryCreate(kCFAllocatorDefault, attrKeys, attrValues, 3,
                                                   &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);

        VTDecompressionOutputCallbackRecord cb{};
        cb.decompressionOutputCallback = &AppleVideoDecoder::OnDecoded;
        cb.decompressionOutputRefCon = this;
        const OSStatus st = VTDecompressionSessionCreate(kCFAllocatorDefault, m_Format, spec, attrs, &cb, &m_Session);
        CFRelease(attrs);
        CFRelease(ioSurface);
        CFRelease(pf);
        if (spec) CFRelease(spec);
        if (st != noErr || !m_Session)
        {
#if defined(OSMIUM_IOS_CLIENT)
            if ((frame.colorFlags & proto::kVideoFlagYuv444) != 0 &&
                (st == kVTVideoDecoderUnsupportedDataFormatErr || st == kVTCouldNotFindVideoDecoderErr ||
                 st == kVTVideoDecoderMalfunctionErr))
                m_Yuv444DecodeFailed = true;
#endif
            LOGE("VTDecompressionSessionCreate failed (%d, codec=%u)", static_cast<int>(st), frame.codecId);
            m_Session = nullptr;
            return false;
        }
        VTSessionSetProperty(m_Session, kVTDecompressionPropertyKey_RealTime, kCFBooleanTrue);
        m_CodecId.store(frame.codecId, std::memory_order_relaxed);
        m_IsHdr = isHdr;
        m_ConsecutiveErrors = 0;
        LOGI("VideoToolbox session started: codec=%u %ux%u hdr=%d",
             frame.codecId, frame.width, frame.height, isHdr ? 1 : 0);
        return true;
    }

    CMBlockBufferRef AppleVideoDecoder::BuildSampleLocked(uint8_t codecId, std::vector<Nal>& units) const
    {
        const auto codec = static_cast<proto::VideoCodecId>(codecId);
        const auto ignored = [codec](const Nal& u)
        {
            if (!u.size) return true;
            if (codec == proto::VideoCodecId::AV1)
            {
                const auto t = ObuType(u.data);
                return t == kObuTemporalDelimiter || t == kObuPadding;
            }
            if (codec == proto::VideoCodecId::H264)
            {
                const auto t = H264Type(u.data);
                return t == kH264Sps || t == kH264Pps || t == kH264Aud;
            }
            const auto t = HevcType(u.data);
            return t == kHevcVps || t == kHevcSps || t == kHevcPps || t == kHevcAud;
        };
        units.erase(std::remove_if(units.begin(), units.end(), ignored), units.end());
        if (units.empty()) return nullptr;

        const size_t prefix = codec == proto::VideoCodecId::AV1 ? 0 : 4;
        size_t bytes = 0;
        for (const auto& unit : units)
        {
            if (unit.size > UINT32_MAX || bytes > SIZE_MAX - prefix ||
                unit.size > SIZE_MAX - bytes - prefix) return nullptr;
            bytes += prefix + unit.size;
        }

        CMBlockBufferRef block = nullptr;
        const auto status = CMBlockBufferCreateWithMemoryBlock(kCFAllocatorDefault, nullptr, bytes,
            kCFAllocatorDefault, nullptr, 0, bytes, kCMBlockBufferAssureMemoryNowFlag, &block);
        char* memory = nullptr;
        size_t contiguous = 0;
        if (status != noErr || !block ||
            CMBlockBufferGetDataPointer(block, 0, &contiguous, nullptr, &memory) != noErr ||
            !memory || contiguous < bytes)
        {
            if (block) CFRelease(block);
            return nullptr;
        }

        auto* cursor = reinterpret_cast<uint8_t*>(memory);
        for (const auto& unit : units)
        {
            if (prefix)
            {
                const auto len = static_cast<uint32_t>(unit.size);
                *cursor++ = static_cast<uint8_t>(len >> 24);
                *cursor++ = static_cast<uint8_t>(len >> 16);
                *cursor++ = static_cast<uint8_t>(len >> 8);
                *cursor++ = static_cast<uint8_t>(len);
            }
            std::memcpy(cursor, unit.data, unit.size);
            cursor += unit.size;
        }
        return block;
    }

    CVPixelBufferRef AppleVideoDecoder::ToneMapHdr(CVPixelBufferRef source)
    {
        @autoreleasepool
        {
            const size_t width = CVPixelBufferGetWidth(source);
            const size_t height = CVPixelBufferGetHeight(source);
            if (m_HdrOutputPool && (width != m_HdrOutputWidth || height != m_HdrOutputHeight))
            {
                CVPixelBufferPoolRelease(m_HdrOutputPool);
                m_HdrOutputPool = nullptr;
            }
            if (!m_HdrOutputPool)
            {
                NSDictionary* attrs = @{
                    (__bridge NSString*)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
                    (__bridge NSString*)kCVPixelBufferWidthKey: @(width),
                    (__bridge NSString*)kCVPixelBufferHeightKey: @(height),
                    (__bridge NSString*)kCVPixelBufferIOSurfacePropertiesKey: @{},
                    (__bridge NSString*)kCVPixelBufferMetalCompatibilityKey: @YES,
                };
                const auto status = CVPixelBufferPoolCreate(kCFAllocatorDefault, nullptr,
                    (__bridge CFDictionaryRef)attrs, &m_HdrOutputPool);
                if (status != kCVReturnSuccess)
                {
                    LOGE("HDR output pool creation failed (%d)", status);
                    return nullptr;
                }
                m_HdrOutputWidth = width;
                m_HdrOutputHeight = height;
            }
            CVPixelBufferRef output = nullptr;
            const auto status = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, m_HdrOutputPool, &output);
            if (status != kCVReturnSuccess)
            {
                LOGE("HDR output allocation failed (%d)", status);
                return nullptr;
            }

            // Flutter samples BGRA without honoring HDR transfer or gamut metadata.
            static CIContext* const context = [CIContext contextWithOptions:@{kCIContextCacheIntermediates: @NO}];
            static id const pq = CFBridgingRelease(CGColorSpaceCreateWithName(kCGColorSpaceITUR_2100_PQ));
            static id const srgb = CFBridgingRelease(CGColorSpaceCreateWithName(kCGColorSpaceSRGB));
            CVBufferSetAttachment(source, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_2020,
                                  kCVAttachmentMode_ShouldPropagate);
            CIImage* image = [CIImage imageWithCVPixelBuffer:source
                options:@{kCIImageColorSpace: pq, kCIImageToneMapHDRtoSDR: @YES}];
            [context render:image toCVPixelBuffer:output bounds:CGRectMake(0, 0, width, height)
                  colorSpace:(__bridge CGColorSpaceRef)srgb];
            return output;
        }
    }

    void AppleVideoDecoder::OnDecoded(void* refCon, void* frameRefCon, OSStatus status, VTDecodeInfoFlags /*flags*/,
                                      CVImageBufferRef image, CMTime pts, CMTime /*duration*/)
    {
        auto* self = static_cast<AppleVideoDecoder*>(refCon);
        auto* outPts = static_cast<uint64_t*>(frameRefCon);
#if defined(OSMIUM_IOS_CLIENT)
        if (self && status != noErr) self->m_DecodeOutputStatus = status;
#endif
        if (status != noErr || !image || !self) return;
        if (self->m_Sink)
        {
            if (self->m_IsHdr)
            {
                CVPixelBufferRef output = self->ToneMapHdr(image);
                if (!output) return;
                self->m_Sink->Present(output);
                CVPixelBufferRelease(output);
            }
            else
            {
                self->m_Sink->Present(image);
            }
        }
        self->m_FramesOut++;
        if (outPts && CMTIME_IS_NUMERIC(pts) && pts.value > 0)
        {
            *outPts = static_cast<uint64_t>(pts.value);
        }
    }

    uint32_t AppleVideoDecoder::DecodeAndRender(
        const AssembledVideoFrame& frame,
        uint32_t& outDecodeTimeUs,
        bool /*hasBacklog*/,
        uint64_t* outRenderedCaptureUs)
    {
        outDecodeTimeUs = 0;
        if (outRenderedCaptureUs) *outRenderedCaptureUs = 0;
        if (frame.payload.empty()) return 0;

        std::lock_guard<std::mutex> lock(m_Mutex);
        if (!m_Sink) return 0;

        if (m_WaitForKeyFrame.load(std::memory_order_relaxed) && !frame.isKeyFrame) return 0;

        std::vector<Nal> units;
        if (static_cast<proto::VideoCodecId>(frame.codecId) == proto::VideoCodecId::AV1)
        {
            SplitObus(frame.payload.data(), frame.payload.size(), units);
        }
        else
        {
            SplitAnnexB(frame.payload.data(), frame.payload.size(), units);
        }
        if (units.empty()) return 0;

        if (!EnsureSessionLocked(frame, units))
        {
            m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
            return 0;
        }
        m_WaitForKeyFrame.store(false, std::memory_order_relaxed);
        m_Width.store(frame.width, std::memory_order_relaxed);
        m_Height.store(frame.height, std::memory_order_relaxed);

        CMBlockBufferRef block = BuildSampleLocked(frame.codecId, units);
        if (!block) return 0;

        CMSampleTimingInfo timing{};
        timing.duration = kCMTimeInvalid;
        timing.decodeTimeStamp = kCMTimeInvalid;
        timing.presentationTimeStamp = CMTimeMake(static_cast<int64_t>(frame.captureTimeUs), 1000000);
        const size_t sampleSize = CMBlockBufferGetDataLength(block);
        CMSampleBufferRef sb = nullptr;
        OSStatus st = CMSampleBufferCreateReady(kCFAllocatorDefault, block, m_Format, 1, 1, &timing, 1, &sampleSize, &sb);
        CFRelease(block);
        if (st != noErr || !sb) return 0;

        const uint64_t t0 = MobileTransport::NowMicros();
        uint64_t renderedPts = 0;
        m_FramesOut = 0;
#if defined(OSMIUM_IOS_CLIENT)
        m_DecodeOutputStatus = noErr;
#endif
        VTDecodeInfoFlags info = 0;
        // No asynchronous flag: the output callback runs before DecodeFrame returns.
        st = VTDecompressionSessionDecodeFrame(m_Session, sb, kVTDecodeFrame_1xRealTimePlayback, &renderedPts, &info);
        CFRelease(sb);

#if defined(OSMIUM_IOS_CLIENT)
        if (st == noErr && m_FramesOut == 0) st = m_DecodeOutputStatus;
        if ((frame.colorFlags & proto::kVideoFlagYuv444) != 0 &&
            (st == kVTVideoDecoderUnsupportedDataFormatErr ||
             (frame.isKeyFrame && (st == kVTVideoDecoderBadDataErr || st == kVTVideoDecoderMalfunctionErr))))
            m_Yuv444DecodeFailed = true;
#endif
        if (st != noErr)
        {
            ++m_ConsecutiveErrors;
            LOGW("VTDecompressionSessionDecodeFrame failed (%d, streak=%u)", static_cast<int>(st), m_ConsecutiveErrors);
            // Invalid sessions (sleep/wake, GPU switch) or a wedged decoder: rebuild at the next keyframe.
            if (st == kVTInvalidSessionErr || st == kVTVideoDecoderMalfunctionErr || m_ConsecutiveErrors >= 4)
            {
                DestroySessionLocked();
            }
            m_WaitForKeyFrame.store(true, std::memory_order_relaxed);
            return 0;
        }
        m_ConsecutiveErrors = 0;
        if (m_FramesOut == 0) return 0;

        outDecodeTimeUs = static_cast<uint32_t>(MobileTransport::NowMicros() - t0);
        if (outRenderedCaptureUs) *outRenderedCaptureUs = renderedPts > 0 ? renderedPts : frame.captureTimeUs;
        return m_FramesOut;
    }
}

// ---------------------------------------------------------------------------
// C ABI for the Swift plugin (Flutter external texture)
// ---------------------------------------------------------------------------
extern "C"
{
    OSMIUM_MOBILE_API int64_t OsmiumMac_CreateFrameSink(void* ctx, void (*frameReady)(void*))
    {
        using namespace osmium::mobile;
        auto sink = std::make_shared<AppleFrameSink>(ctx, frameReady);
        std::lock_guard<std::mutex> lock(g_SinkMutex);
        const int64_t id = g_NextSinkId++;
        g_Sinks[id] = std::move(sink);
        return id;
    }

    OSMIUM_MOBILE_API void OsmiumMac_DestroyFrameSink(int64_t id)
    {
        using namespace osmium::mobile;
        std::shared_ptr<AppleFrameSink> sink;
        {
            std::lock_guard<std::mutex> lock(g_SinkMutex);
            auto it = g_Sinks.find(id);
            if (it == g_Sinks.end()) return;
            sink = std::move(it->second);
            g_Sinks.erase(it);
        }
        // The decoder may still hold a reference; make sure it can no longer
        // reach the (soon released) Swift texture object.
        sink->Detach();
    }

    OSMIUM_MOBILE_API CVPixelBufferRef OsmiumMac_CopyPixelBuffer(int64_t id)
    {
        auto sink = osmium::mobile::AcquireAppleFrameSink(id);
        return sink ? sink->CopyLatest() : nullptr;
    }

    OSMIUM_MOBILE_API int32_t OsmiumMac_IsHardwareDecodeSupported(int32_t codecId)
    {
        const CMVideoCodecType t = osmium::mobile::CodecTypeFromId(static_cast<uint8_t>(codecId));
#if TARGET_OS_OSX
        if (t == 'av01')
        {
            if (__builtin_available(macOS 11.0, *))
            {
                VTRegisterSupplementalVideoDecoderIfAvailable(t);
            }
        }
#endif
        return VTIsHardwareDecodeSupported(t) ? 1 : 0;
    }
}
