#pragma once

#include "OsmiumCommon.h"
#include <atomic>

namespace osmium
{
    class HostVideoProgress
    {
    public:
        struct Sample
        {
            const char* name;
            uint64_t elapsedMs;
        };

        class Scope
        {
        public:
            Scope(HostVideoProgress& progress, const char* name)
                : m_Progress(progress), m_Previous(progress.m_Name.load(std::memory_order_relaxed)),
                  m_Start(progress.m_StartMs.load(std::memory_order_relaxed))
            {
                progress.Set(name);
            }

            ~Scope()
            {
                m_Progress.Set(m_Previous, m_Start);
            }

            Scope(const Scope&) = delete;
            Scope& operator=(const Scope&) = delete;

        private:
            HostVideoProgress& m_Progress;
            const char* m_Previous;
            uint64_t m_Start;
        };

        Sample Read(uint64_t nowMs) const
        {
            const auto start = m_StartMs.load(std::memory_order_acquire);
            const auto name = m_Name.load(std::memory_order_acquire);
            if (!name || !start || start > nowMs || start != m_StartMs.load(std::memory_order_acquire))
                return {"idle", 0};
            return {name, nowMs - start};
        }

        void Set(const char* name, uint64_t startMs = NowMillis())
        {
            m_StartMs.store(0, std::memory_order_relaxed);
            m_Name.store(name, std::memory_order_release);
            m_StartMs.store(startMs, std::memory_order_release);
        }

    private:
        std::atomic<const char*> m_Name{nullptr};
        std::atomic<uint64_t> m_StartMs{0};
    };
}
