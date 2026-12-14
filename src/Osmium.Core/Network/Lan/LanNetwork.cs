using System.Buffers.Binary;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace Osmium.Core.Network;

internal static class LanNetwork
{
    private const int MaxAddresses = 16;

    internal readonly record struct Interface(IPAddress Address, IPAddress Broadcast, uint Network, uint Mask, int Index)
    {
        public void Bind(Socket socket)
        {
            const SocketOptionName unicastInterface = (SocketOptionName)31;
            if (Index > 0 && OperatingSystem.IsWindows())
                socket.SetSocketOption(SocketOptionLevel.IP, unicastInterface, IPAddress.HostToNetworkOrder(Index));
            socket.Bind(new IPEndPoint(Address, 0));
        }

        public bool Reaches(IPAddress peer)
        {
            if (!IsPrivate(peer) || peer.Equals(Address) || peer.Equals(Broadcast)) return false;
            uint value = ToNumber(peer);
            return (value & Mask) == Network && (value != Network || Mask == 0xFFFFFFFE);
        }
    }

    public static bool TryParseAddress(string text, out IPAddress address)
    {
        string value = text.Trim();
        if (value.Length <= 15 && IPAddress.TryParse(value, out var parsed) &&
            IsPrivate(parsed) && value == parsed.ToString())
        {
            address = parsed;
            return true;
        }

        address = IPAddress.None;
        return false;
    }

    public static Interface[] GetInterfaces()
    {
        NetworkInterface[] adapters;
        try { adapters = NetworkInterface.GetAllNetworkInterfaces(); }
        catch (NetworkInformationException) { return []; }

        var addresses = new List<Interface>();
        foreach (var adapter in adapters)
        {
            if (adapter.OperationalStatus != OperationalStatus.Up ||
                adapter.NetworkInterfaceType is NetworkInterfaceType.Loopback or NetworkInterfaceType.Tunnel)
                continue;

            UnicastIPAddressInformationCollection unicast;
            int index;
            try
            {
                var properties = adapter.GetIPProperties();
                unicast = properties.UnicastAddresses;
                index = adapter.Supports(NetworkInterfaceComponent.IPv4) ? properties.GetIPv4Properties()?.Index ?? 0 : 0;
            }
            catch (NetworkInformationException) { continue; }

            foreach (var entry in unicast)
            {
                if (!IsPrivate(entry.Address) || entry.PrefixLength is < 1 or > 31) continue;
                uint mask = uint.MaxValue << (32 - entry.PrefixLength);
                uint network = ToNumber(entry.Address) & mask;
                var broadcast = entry.PrefixLength == 31 ? IPAddress.None : FromNumber(network | ~mask);
                addresses.Add(new Interface(entry.Address, broadcast, network, mask, index));
                if (addresses.Count == MaxAddresses) return addresses.ToArray();
            }
        }

        return addresses.ToArray();
    }

    public static bool IsPrivate(IPAddress address)
    {
        if (address.AddressFamily != AddressFamily.InterNetwork) return false;
        uint ip = ToNumber(address);
        return (ip >> 24) == 10 || (ip >> 20) == 0xAC1 || (ip >> 16) == 0xC0A8;
    }

    public static uint ToNumber(IPAddress address)
    {
        Span<byte> bytes = stackalloc byte[4];
        address.TryWriteBytes(bytes, out _);
        return BinaryPrimitives.ReadUInt32BigEndian(bytes);
    }

    private static IPAddress FromNumber(uint value)
    {
        Span<byte> bytes = stackalloc byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(bytes, value);
        return new IPAddress(bytes);
    }
}
