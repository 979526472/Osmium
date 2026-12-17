#pragma once

#include "OsmiumCommon.h"

namespace osmium
{
    class DisplayRecovery
    {
    public:
        struct Target
        {
            LUID adapter;
            UINT32 id;
            uint32_t slot;
            bool exclusive = false;
        };

        DisplayRecovery() = default;
        DisplayRecovery(const DisplayRecovery&) = delete;
        DisplayRecovery& operator=(const DisplayRecovery&) = delete;
        ~DisplayRecovery();

        bool Start();
        bool Arm(const Target& target);
        bool Alive() const;
        void Stop();
        static int Run(HANDLE pipe, HANDLE ready, HANDLE owner);

    private:
        HANDLE m_Pipe = nullptr;
        HANDLE m_Process = nullptr;
    };
}
