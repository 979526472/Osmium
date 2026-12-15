#include "MobileCrypto.h"
#include "OsmiumMobileApi.h"

#include <mbedtls/ssl.h>
#include <mbedtls/x509_crt.h>
#include <mbedtls/platform_util.h>
#include <algorithm>
#include <array>
#include <cstring>
#include <memory>
#include <new>

namespace
{
    constexpr size_t Capacity = 65536;
    const char* protocols[] = {"osmium-lan/1", nullptr};
    constexpr int suites[] = {MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
                              MBEDTLS_TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384, 0};

    int Random(void*, unsigned char* bytes, size_t count)
    {
        return osmium::mobile::RandomBytes(bytes, count) ? 0 : -1;
    }

    int Verify(void*, mbedtls_x509_crt* certificate, int depth, uint32_t* flags)
    {
        if (depth != 0 || certificate->raw.len > 2048 ||
            !OsmiumMobile_CheckLanCertificate(certificate->raw.p, static_cast<int>(certificate->raw.len)))
            return MBEDTLS_ERR_X509_CERT_VERIFY_FAILED;
        *flags &= ~MBEDTLS_X509_BADCERT_NOT_TRUSTED;
        return 0;
    }

    struct LanTls
    {
        mbedtls_ssl_config config;
        mbedtls_ssl_context ssl;
        mbedtls_x509_crt cert;
        mbedtls_pk_context key;
        std::array<uint8_t, Capacity> input, output;
        size_t inputSize = 0, inputOffset = 0, outputSize = 0;
        bool ready = false;

        LanTls()
        {
            mbedtls_ssl_config_init(&config);
            mbedtls_ssl_init(&ssl);
            mbedtls_x509_crt_init(&cert);
            mbedtls_pk_init(&key);
        }

        ~LanTls()
        {
            mbedtls_ssl_free(&ssl);
            mbedtls_ssl_config_free(&config);
            mbedtls_x509_crt_free(&cert);
            mbedtls_pk_free(&key);
        }

        static int Send(void* context, const unsigned char* data, size_t length)
        {
            auto& self = *static_cast<LanTls*>(context);
            if (length > Capacity - self.outputSize) return MBEDTLS_ERR_SSL_BUFFER_TOO_SMALL;
            std::memcpy(self.output.data() + self.outputSize, data, length);
            self.outputSize += length;
            return static_cast<int>(length);
        }

        static int Receive(void* context, unsigned char* data, size_t length)
        {
            auto& self = *static_cast<LanTls*>(context);
            size_t count = std::min(length, self.inputSize - self.inputOffset);
            if (!count) return MBEDTLS_ERR_SSL_WANT_READ;
            std::memcpy(data, self.input.data() + self.inputOffset, count);
            self.inputOffset += count;
            return static_cast<int>(count);
        }

        bool Init(uint8_t* bytes, size_t length)
        {
            size_t der = (static_cast<size_t>(bytes[0]) << 8) | bytes[1];
            if (!der || der > 2048 || der + 3 >= length || bytes[length - 1] != 0 ||
                mbedtls_x509_crt_parse_der(&cert, bytes + 2, der) ||
                mbedtls_pk_parse_key(&key, bytes + 2 + der, length - 2 - der, nullptr, 0, Random, nullptr) ||
                mbedtls_pk_check_pair(&cert.pk, &key, Random, nullptr) ||
                mbedtls_ssl_config_defaults(&config, MBEDTLS_SSL_IS_SERVER, MBEDTLS_SSL_TRANSPORT_STREAM,
                                            MBEDTLS_SSL_PRESET_DEFAULT)) return false;

            mbedtls_ssl_conf_min_tls_version(&config, MBEDTLS_SSL_VERSION_TLS1_2);
            mbedtls_ssl_conf_max_tls_version(&config, MBEDTLS_SSL_VERSION_TLS1_2);
            mbedtls_ssl_conf_ciphersuites(&config, suites);
            mbedtls_ssl_conf_rng(&config, Random, nullptr);
            mbedtls_ssl_conf_authmode(&config, MBEDTLS_SSL_VERIFY_REQUIRED);
            mbedtls_ssl_conf_ca_chain(&config, &cert, nullptr);
            mbedtls_ssl_conf_cert_req_ca_list(&config, MBEDTLS_SSL_CERT_REQ_CA_LIST_DISABLED);
            mbedtls_ssl_conf_verify(&config, Verify, nullptr);
            if (mbedtls_ssl_conf_alpn_protocols(&config, protocols) ||
                mbedtls_ssl_conf_own_cert(&config, &cert, &key) || mbedtls_ssl_setup(&ssl, &config)) return false;
            mbedtls_ssl_set_bio(&ssl, this, Send, Receive, nullptr);
            return true;
        }
    };
}

extern "C" OSMIUM_MOBILE_API void* OsmiumLan_TlsCreate(uint8_t* bytes, int32_t length)
{
    if (!bytes || length < 4 || length > 4097) return nullptr;
    std::unique_ptr<LanTls> session(new (std::nothrow) LanTls());
    const bool ok = session && session->Init(bytes, length);
    mbedtls_platform_zeroize(bytes, length);
    return ok ? session.release() : nullptr;
}

extern "C" OSMIUM_MOBILE_API void OsmiumLan_TlsFree(void* handle)
{
    delete static_cast<LanTls*>(handle);
}

extern "C" OSMIUM_MOBILE_API int32_t OsmiumLan_TlsFeed(void* handle, const uint8_t* data, int32_t length)
{
    auto* tls = static_cast<LanTls*>(handle);
    if (!tls || !data || length <= 0 || static_cast<size_t>(length) > Capacity ||
        tls->inputOffset != tls->inputSize) return -1;
    std::memcpy(tls->input.data(), data, length);
    tls->inputOffset = 0;
    tls->inputSize = length;
    return length;
}

extern "C" OSMIUM_MOBILE_API int32_t OsmiumLan_TlsDrain(void* handle, uint8_t* data, int32_t capacity)
{
    auto* tls = static_cast<LanTls*>(handle);
    if (!tls || !data || capacity < 0 || static_cast<size_t>(capacity) < tls->outputSize) return -1;
    const auto size = tls->outputSize;
    std::memcpy(data, tls->output.data(), size);
    tls->outputSize = 0;
    return static_cast<int>(size);
}

extern "C" OSMIUM_MOBILE_API int32_t OsmiumLan_TlsHandshake(void* handle, uint8_t* peer, int32_t capacity)
{
    auto* tls = static_cast<LanTls*>(handle);
    if (!tls || !peer || capacity <= 0 || tls->ready) return -1;
    const int result = mbedtls_ssl_handshake(&tls->ssl);
    if (result == MBEDTLS_ERR_SSL_WANT_READ) return 0;
    if (result != 0 || mbedtls_ssl_get_verify_result(&tls->ssl) != 0) return -1;
    const char* alpn = mbedtls_ssl_get_alpn_protocol(&tls->ssl);
    const auto* cert = mbedtls_ssl_get_peer_cert(&tls->ssl);
    if (!alpn || std::strcmp(alpn, protocols[0]) != 0 || !cert || cert->next ||
        !cert->raw.len || cert->raw.len > static_cast<size_t>(capacity)) return -1;
    std::memcpy(peer, cert->raw.p, cert->raw.len);
    tls->ready = true;
    return static_cast<int>(cert->raw.len);
}

extern "C" OSMIUM_MOBILE_API int32_t OsmiumLan_TlsRead(void* handle, uint8_t* data, int32_t capacity)
{
    auto* tls = static_cast<LanTls*>(handle);
    if (!tls || !tls->ready || !data || capacity <= 0) return -1;
    const int result = mbedtls_ssl_read(&tls->ssl, data, capacity);
    if (result == MBEDTLS_ERR_SSL_WANT_READ) return 0;
    return result > 0 ? result : -1;
}

extern "C" OSMIUM_MOBILE_API int32_t OsmiumLan_TlsWrite(void* handle, const uint8_t* data, int32_t length)
{
    auto* tls = static_cast<LanTls*>(handle);
    if (!tls || !tls->ready || !data || length <= 0 || length > 131) return -1;
    return mbedtls_ssl_write(&tls->ssl, data, length);
}
