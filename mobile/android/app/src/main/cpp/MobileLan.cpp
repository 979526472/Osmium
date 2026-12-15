#include "OsmiumMobileApi.h"
#include "MobileTransport.h"

#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <mbedtls/ecp.h>
#include <mbedtls/pk.h>
#include <mbedtls/x509_crt.h>

#include <cstring>
#include <ctime>
#include <memory>

namespace
{
    using namespace osmium::mobile;

    int Random(void*, unsigned char* bytes, size_t length)
    {
        return RandomBytes(bytes, length) ? 0 : -1;
    }

    struct CertificateWriter
    {
        mbedtls_x509write_cert value;
        CertificateWriter() { mbedtls_x509write_crt_init(&value); }
        ~CertificateWriter() { mbedtls_x509write_crt_free(&value); }
    };
}

extern "C" int32_t OsmiumMobile_LanInterfaces(uint8_t* output, int32_t capacity)
{
    if (!output || capacity < 8) return 0;
    ifaddrs* list = nullptr;
    if (getifaddrs(&list) != 0) return 0;
    int count = 0;
    for (auto* item = list; item && count < capacity / 8 && count < 16; item = item->ifa_next)
    {
        if (!item->ifa_addr || !item->ifa_netmask || !item->ifa_name || item->ifa_addr->sa_family != AF_INET ||
            (item->ifa_flags & IFF_UP) == 0 || (item->ifa_flags & (IFF_LOOPBACK | IFF_POINTOPOINT)) != 0 ||
            osmium::natpunch::IsLocalProxyAdapterText(item->ifa_name) ||
            osmium::natpunch::IsVirtualMeshInterfaceName(item->ifa_name)) continue;
        const auto address = reinterpret_cast<sockaddr_in*>(item->ifa_addr)->sin_addr.s_addr;
        const auto mask = reinterpret_cast<sockaddr_in*>(item->ifa_netmask)->sin_addr.s_addr;
        if (osmium::natpunch::ClassifyIPv4(ntohl(address)) != osmium::natpunch::IPv4Class::Lan ||
            !mask || mask == INADDR_NONE) continue;
        std::memcpy(output + count * 8, &address, 4);
        std::memcpy(output + count * 8 + 4, &mask, 4);
        ++count;
    }
    freeifaddrs(list);
    return count;
}

extern "C" int32_t OsmiumMobile_GenerateLanIdentity(uint8_t* output, int32_t capacity)
{
    if (!output || capacity < 4096) return 0;
    EcdhKeyPair pair;
    if (!GenerateEcdhP256KeyPair(pair)) return 0;
    auto* key = static_cast<mbedtls_pk_context*>(pair.opaquePk);
    CertificateWriter writer;
    auto* cert = &writer.value;
    mbedtls_x509write_crt_set_version(cert, MBEDTLS_X509_CRT_VERSION_3);
    mbedtls_x509write_crt_set_md_alg(cert, MBEDTLS_MD_SHA256);
    mbedtls_x509write_crt_set_subject_key(cert, key);
    mbedtls_x509write_crt_set_issuer_key(cert, key);
#if defined(__ANDROID__) || defined(OSMIUM_IOS_CLIENT) || defined(OSMIUM_OHOS_CLIENT)
    constexpr auto name = "CN=Osmium Mobile LAN";
#else
    constexpr auto name = "CN=Osmium LAN";
#endif
    unsigned char serial[16];
    if (!RandomBytes(serial, sizeof(serial))) return 0;
    serial[0] = (serial[0] & 0x7f) | 1;
    const auto yesterday = std::time(nullptr) - 86400;
    std::tm date{};
    char start[16]{}, end[16]{};
    if (!gmtime_r(&yesterday, &date) || !std::strftime(start, sizeof(start), "%Y%m%d%H%M%S", &date)) return 0;
    date.tm_year += 10;
    if (date.tm_mon == 1 && date.tm_mday == 29) date.tm_mday = 28;
    if (!std::strftime(end, sizeof(end), "%Y%m%d%H%M%S", &date) ||
        mbedtls_x509write_crt_set_serial_raw(cert, serial, sizeof(serial)) != 0 ||
        mbedtls_x509write_crt_set_subject_name(cert, name) != 0 ||
        mbedtls_x509write_crt_set_issuer_name(cert, name) != 0 ||
        mbedtls_x509write_crt_set_validity(cert, start, end) != 0 ||
        mbedtls_x509write_crt_set_basic_constraints(cert, 0, -1) != 0 ||
        mbedtls_x509write_crt_set_key_usage(cert, MBEDTLS_X509_KU_DIGITAL_SIGNATURE) != 0) return 0;
    unsigned char der[2048];
    const int length = mbedtls_x509write_crt_der(cert, der, sizeof(der), Random, nullptr);
    if (length <= 0) return 0;
    output[0] = static_cast<uint8_t>(length >> 8);
    output[1] = static_cast<uint8_t>(length);
    std::memcpy(output + 2, der + sizeof(der) - length, length);
    auto* pem = output + 2 + length;
    if (mbedtls_pk_write_key_pem(key, pem, capacity - 2 - length) != 0) return 0;
    return 2 + length + static_cast<int32_t>(std::strlen(reinterpret_cast<char*>(pem)));
}

extern "C" int32_t OsmiumMobile_CheckLanCertificate(const uint8_t* der, int32_t length)
{
    if (!der || length <= 0 || length > 2048) return 0;
    mbedtls_x509_crt cert;
    mbedtls_x509_crt_init(&cert);
    bool valid = mbedtls_x509_crt_parse_der(&cert, der, length) == 0 &&
        mbedtls_pk_can_do(&cert.pk, MBEDTLS_PK_ECDSA) &&
        mbedtls_ecp_keypair_get_group_id(mbedtls_pk_ec(cert.pk)) == MBEDTLS_ECP_DP_SECP256R1;
    mbedtls_x509_crt_free(&cert);
    return valid ? 1 : 0;
}

extern "C" void* OsmiumMobile_CreateLanTransport(uint32_t address, uint16_t* port)
{
    if (!port) return nullptr;
    auto transport = std::make_unique<osmium::mobile::MobileTransport>();
    if (!transport->InitializeLan(address, *port)) return nullptr;
    return transport.release();
}

extern "C" int32_t OsmiumMobile_ConnectLanTransport(void* transport, uint32_t address, uint16_t port,
                                                   const uint8_t* key)
{
    return transport && static_cast<osmium::mobile::MobileTransport*>(transport)->ConnectLanPeer(address, port, key);
}
