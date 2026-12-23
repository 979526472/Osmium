#include "MobileLanRoute.h"
#include "OsmiumMobileApi.h"
#include "OsmiumNatPunch.h"

#include <algorithm>
#include <atomic>
#include <arpa/inet.h>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <ifaddrs.h>
#include <memory>
#include <net/if.h>
#include <netinet/in.h>
#include <sys/uio.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

#if defined(__ANDROID__)
#include <android/multinetwork.h>
#include <jni.h>
#include <mutex>
#include <unordered_map>
#elif defined(OSMIUM_OHOS_CLIENT)
#include <network/netmanager/net_connection.h>
#endif

namespace
{
    std::atomic<bool> bypassLocalProxy{true};

    struct Socket
    {
        explicit Socket(int descriptor) : fd(descriptor) {}
        ~Socket() { if (fd >= 0) ::close(fd); }
        Socket(const Socket&) = delete;
        Socket& operator=(const Socket&) = delete;
        const int fd;
    };

#if defined(__ANDROID__)
    std::mutex networkMutex;
    std::unordered_map<uint32_t, net_handle_t> networks;
#endif

    uint64_t NetworkFor(uint32_t local, const char* name)
    {
#if defined(__ANDROID__)
        std::lock_guard lock(networkMutex);
        const auto it = networks.find(local);
        return it == networks.end() ? 0 : it->second;
#elif defined(OSMIUM_OHOS_CLIENT)
        NetConn_NetHandleList nets{};
        if (OH_NetConn_GetAllNets(&nets) != 0) return 0;
        auto props = std::make_unique<NetConn_ConnectionProperties>();
        for (int i = 0; i < nets.netHandleListSize && i < NETCONN_MAX_NET_SIZE; ++i)
        {
            auto& handle = nets.netHandles[i];
            NetConn_NetCapabilities caps{};
            if (handle.netId <= 0 || OH_NetConn_GetNetCapabilities(&handle, &caps) != 0) continue;
            bool physical = false;
            bool vpn = false;
            for (int j = 0; j < caps.bearerTypesSize && j < NETCONN_MAX_BEARER_TYPE_SIZE; ++j)
            {
                const auto type = caps.bearerTypes[j];
                physical |= type == NETCONN_BEARER_WIFI || type == NETCONN_BEARER_ETHERNET;
                vpn |= type == NETCONN_BEARER_VPN;
            }
            if (physical && !vpn && OH_NetConn_GetConnectionProperties(&handle, props.get()) == 0 &&
                std::strncmp(props->ifaceName, name, sizeof(props->ifaceName)) == 0)
                return static_cast<uint64_t>(handle.netId);
        }
        return 0;
#elif defined(OSMIUM_IOS_CLIENT)
        if (std::strncmp(name, "en", 2) && std::strncmp(name, "bridge", 6)) return 0;
        return if_nametoindex(name);
#endif
    }

    bool TransferSocket(int fd, const char* path)
    {
        sockaddr_un address{};
        if (!path || path[0] != '/' || std::strlen(path) >= sizeof(address.sun_path)) return false;
        address.sun_family = AF_UNIX;
#if defined(__APPLE__)
        address.sun_len = sizeof(address);
#endif
        std::memcpy(address.sun_path, path, std::strlen(path) + 1);
        Socket channel(::socket(AF_UNIX, SOCK_STREAM, 0));
        if (channel.fd < 0 || ::connect(channel.fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) != 0)
            return false;
        char byte = 1;
        iovec data{&byte, 1};
        alignas(cmsghdr) char control[CMSG_SPACE(sizeof(int))]{};
        msghdr message{};
        message.msg_iov = &data;
        message.msg_iovlen = 1;
        message.msg_control = control;
        message.msg_controllen = sizeof(control);
        auto* header = CMSG_FIRSTHDR(&message);
        header->cmsg_level = SOL_SOCKET;
        header->cmsg_type = SCM_RIGHTS;
        header->cmsg_len = CMSG_LEN(sizeof(int));
        std::memcpy(CMSG_DATA(header), &fd, sizeof(fd));
#if defined(__APPLE__)
        int enabled = 1;
        ::setsockopt(channel.fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof(enabled));
        return ::sendmsg(channel.fd, &message, 0) == 1;
#else
        return ::sendmsg(channel.fd, &message, MSG_NOSIGNAL) == 1;
#endif
    }
}

#if defined(__ANDROID__)
extern "C" JNIEXPORT void JNICALL
Java_com_osmium_osmium_1mobile_LanNetworks_nativeUpdate(JNIEnv* env, jobject, jlong handle, jintArray addresses)
{
    jint values[16]{};
    const auto count = std::min<jsize>(env->GetArrayLength(addresses), 16);
    if (count) env->GetIntArrayRegion(addresses, 0, count, values);
    if (env->ExceptionCheck()) return;
    std::lock_guard lock(networkMutex);
    if (!handle)
    {
        networks.clear();
        return;
    }
    const auto network = static_cast<net_handle_t>(handle);
    std::erase_if(networks, [network](const auto& entry) { return entry.second == network; });
    for (int i = 0; i < count; ++i) networks[static_cast<uint32_t>(values[i])] = network;
}
#endif

namespace osmium::mobile
{
    LanRoute LanRoute::Find(uint32_t local)
    {
        if (natpunch::ClassifyIPv4(local) != natpunch::IPv4Class::Lan ||
            !OsmiumMobile_NeedsLanRoute(local)) return {};
        ifaddrs* list = nullptr;
        if (getifaddrs(&list) != 0) return {};
        const std::unique_ptr<ifaddrs, decltype(&freeifaddrs)> holder(list, freeifaddrs);
        for (auto* item = list; item; item = item->ifa_next)
        {
            if (!item->ifa_addr || !item->ifa_netmask || !item->ifa_name || item->ifa_addr->sa_family != AF_INET ||
                (item->ifa_flags & (IFF_UP | IFF_LOOPBACK | IFF_POINTOPOINT)) != IFF_UP ||
                reinterpret_cast<sockaddr_in*>(item->ifa_addr)->sin_addr.s_addr != htonl(local) ||
                natpunch::IsVirtualMeshInterfaceName(item->ifa_name) ||
                natpunch::IsLocalProxyAdapterText(item->ifa_name)) continue;
            const auto mask = ntohl(reinterpret_cast<sockaddr_in*>(item->ifa_netmask)->sin_addr.s_addr);
            if (!mask || mask == 0xffffffffu || (~mask & (~mask + 1)) != 0) continue;
            const auto network = NetworkFor(local, item->ifa_name);
            if (network) return {local, mask, network};
        }
        return {};
    }

    bool LanRoute::Reaches(uint32_t peer) const
    {
        return network && peer != local && natpunch::ClassifyIPv4(peer) == natpunch::IPv4Class::Lan &&
            (peer & mask) == (local & mask) &&
            (mask == 0xfffffffeu || (peer != (local & mask) && peer != (local | ~mask)));
    }

    bool LanRoute::Bind(int socket) const
    {
        if (!network) return false;
#if defined(__ANDROID__)
        return android_setsocknetwork(network, socket) == 0;
#elif defined(OSMIUM_OHOS_CLIENT)
        NetConn_NetHandle handle{static_cast<int32_t>(network)};
        return OH_NetConn_BindSocket(socket, &handle) == 0;
#elif defined(OSMIUM_IOS_CLIENT)
        const auto index = static_cast<unsigned int>(network);
        return ::setsockopt(socket, IPPROTO_IP, IP_BOUND_IF, &index, sizeof(index)) == 0;
#endif
    }
}

extern "C" void OsmiumMobile_SetLanProxyBypass(int32_t enabled)
{
    bypassLocalProxy.store(enabled != 0, std::memory_order_relaxed);
}

extern "C" int32_t OsmiumMobile_NeedsLanRoute(uint32_t local)
{
    if (!bypassLocalProxy.load(std::memory_order_relaxed)) return 0;
#if defined(__ANDROID__)
    return NetworkFor(local, nullptr) != 0;
#else
    ifaddrs* list = nullptr;
    if (getifaddrs(&list) != 0) return 0;
    const std::unique_ptr<ifaddrs, decltype(&freeifaddrs)> holder(list, freeifaddrs);
    for (auto* item = list; item; item = item->ifa_next)
    {
        if (!(item->ifa_flags & IFF_UP) || !item->ifa_name) continue;
        if ((item->ifa_flags & IFF_POINTOPOINT) ||
            osmium::natpunch::IsVirtualMeshInterfaceName(item->ifa_name) ||
            osmium::natpunch::IsLocalProxyAdapterText(item->ifa_name)) return 1;
    }
    return 0;
#endif
}

extern "C" int32_t OsmiumMobile_BindLanDatagram(int32_t fd, uint32_t local)
{
    int type = 0;
    socklen_t size = sizeof(type);
    if (fd < 0 || ::getsockopt(fd, SOL_SOCKET, SO_TYPE, &type, &size) != 0 || type != SOCK_DGRAM) return 0;
    sockaddr_in source{};
    size = sizeof(source);
    if (::getsockname(fd, reinterpret_cast<sockaddr*>(&source), &size) != 0 ||
        source.sin_family != AF_INET || source.sin_addr.s_addr != htonl(local)) return 0;
    return osmium::mobile::LanRoute::Find(local).Bind(fd) ? 1 : 0;
}

extern "C" int32_t OsmiumMobile_OpenLanTcp(uint32_t local, uint32_t peer, uint16_t port,
                                         int32_t timeoutMs, const char* path)
{
    const auto route = osmium::mobile::LanRoute::Find(local);
    if (!route.network) return 0;
    if (!route.Reaches(peer) || port < 1024 || timeoutMs <= 0) return -EINVAL;
    Socket socket(::socket(AF_INET, SOCK_STREAM, 0));
    if (socket.fd < 0 || !route.Bind(socket.fd)) return 0;
    sockaddr_in address{};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(local);
    if (::bind(socket.fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) != 0) return -errno;
    if (::fcntl(socket.fd, F_SETFL, O_NONBLOCK) != 0) return -errno;
    address.sin_addr.s_addr = htonl(peer);
    address.sin_port = htons(port);
    if (::connect(socket.fd, reinterpret_cast<sockaddr*>(&address), sizeof(address)) != 0)
    {
        if (errno != EINPROGRESS) return -errno;
        pollfd pollSocket{socket.fd, POLLOUT, 0};
        using namespace std::chrono;
        const auto end = steady_clock::now() + milliseconds(timeoutMs);
        while (true)
        {
            const auto remaining = duration_cast<milliseconds>(end - steady_clock::now()).count();
            if (remaining <= 0) return -ETIMEDOUT;
            const int result = ::poll(&pollSocket, 1, static_cast<int>(remaining));
            if (result > 0) break;
            if (result == 0) return -ETIMEDOUT;
            if (errno != EINTR) return -errno;
        }
        int error = 0;
        socklen_t size = sizeof(error);
        if (::getsockopt(socket.fd, SOL_SOCKET, SO_ERROR, &error, &size) != 0) return -errno;
        if (error != 0) return -error;
    }
    return TransferSocket(socket.fd, path) ? 1 : 0;
}
