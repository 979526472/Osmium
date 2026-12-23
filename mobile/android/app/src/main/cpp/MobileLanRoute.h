#pragma once

#include <cstdint>

namespace osmium::mobile
{
    struct LanRoute
    {
        uint32_t local = 0;
        uint32_t mask = 0;
        uint64_t network = 0;

        static LanRoute Find(uint32_t local);
        bool Reaches(uint32_t peer) const;
        bool Bind(int socket) const;
    };
}
