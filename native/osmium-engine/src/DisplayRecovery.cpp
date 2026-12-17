#include "DisplayRecovery.h"
#include "VirtualDisplayManager.h"
#include <memory>
#include <tlhelp32.h>

namespace osmium
{
    namespace
    {
        using Handle = std::unique_ptr<void, decltype(&CloseHandle)>;

        bool IsParent(HANDLE process)
        {
            const DWORD owner = GetProcessId(process);
            if (!owner || WaitForSingleObject(process, 0) != WAIT_TIMEOUT) return false;
            Handle snap(CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0), CloseHandle);
            if (snap.get() == INVALID_HANDLE_VALUE)
            {
                snap.release();
                return false;
            }
            PROCESSENTRY32W entry{};
            entry.dwSize = sizeof(entry);
            if (!Process32FirstW(snap.get(), &entry)) return false;
            while (entry.th32ProcessID != GetCurrentProcessId())
                if (!Process32NextW(snap.get(), &entry)) return false;
            if (entry.th32ParentProcessID != owner) return false;
            wchar_t parent[32768]{}, self[32768]{};
            DWORD parentLength = ARRAYSIZE(parent), selfLength = ARRAYSIZE(self);
            return QueryFullProcessImageNameW(process, 0, parent, &parentLength) &&
                QueryFullProcessImageNameW(GetCurrentProcess(), 0, self, &selfLength) &&
                _wcsicmp(parent, self) == 0;
        }
    }

    DisplayRecovery::~DisplayRecovery()
    {
        Stop();
    }

    bool DisplayRecovery::Start()
    {
        Stop();
        SECURITY_ATTRIBUTES security{sizeof(security), nullptr, TRUE};
        HANDLE read = nullptr, write = nullptr, owner = nullptr;
        if (!CreatePipe(&read, &write, &security, 0)) return false;
        Handle input(read, CloseHandle), output(write, CloseHandle);
        Handle ready(CreateEventW(&security, TRUE, FALSE, nullptr), CloseHandle);
        if (!ready || !SetHandleInformation(write, HANDLE_FLAG_INHERIT, 0) ||
            !DuplicateHandle(GetCurrentProcess(), GetCurrentProcess(), GetCurrentProcess(), &owner,
                             SYNCHRONIZE | PROCESS_QUERY_LIMITED_INFORMATION, TRUE, 0)) return false;
        Handle parent(owner, CloseHandle);
        HANDLE handles[]{read, ready.get(), owner};
        wchar_t exe[32768]{};
        const auto length = GetModuleFileNameW(nullptr, exe, ARRAYSIZE(exe));
        if (!length || length >= ARRAYSIZE(exe)) return false;
        std::wstring command = std::wstring(L"\"") + exe + L"\" --display-recovery";
        for (const auto h : handles)
            command += L" " + std::to_wstring(reinterpret_cast<uintptr_t>(h));
        STARTUPINFOEXW startup{};
        startup.StartupInfo.cb = sizeof(startup);
        SIZE_T size = 0;
        InitializeProcThreadAttributeList(nullptr, 1, 0, &size);
        std::vector<BYTE> storage(size);
        startup.lpAttributeList = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
        if (!InitializeProcThreadAttributeList(startup.lpAttributeList, 1, 0, &size)) return false;
        PROCESS_INFORMATION child{};
        const bool started = UpdateProcThreadAttribute(startup.lpAttributeList, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST,
                handles, sizeof(handles), nullptr, nullptr) &&
            CreateProcessW(exe, command.data(), nullptr, nullptr, TRUE,
                CREATE_NO_WINDOW | EXTENDED_STARTUPINFO_PRESENT, nullptr, nullptr, &startup.StartupInfo, &child);
        DeleteProcThreadAttributeList(startup.lpAttributeList);
        if (!started) return false;
        CloseHandle(child.hThread);
        Handle process(child.hProcess, CloseHandle);
        HANDLE wait[]{process.get(), ready.get()};
        if (WaitForMultipleObjects(2, wait, FALSE, 5000) != WAIT_OBJECT_0 + 1) return false;
        m_Process = process.release();
        m_Pipe = output.release();
        return true;
    }

    bool DisplayRecovery::Arm(const Target& target)
    {
        DWORD sent = 0;
        return Alive() && WriteFile(m_Pipe, &target, sizeof(target), &sent, nullptr) && sent == sizeof(target);
    }

    bool DisplayRecovery::Alive() const
    {
        return m_Process && WaitForSingleObject(m_Process, 0) == WAIT_TIMEOUT;
    }

    void DisplayRecovery::Stop()
    {
        if (m_Pipe)
        {
            const Target done{{}, 0, UINT32_MAX};
            DWORD sent = 0;
            WriteFile(m_Pipe, &done, sizeof(done), &sent, nullptr);
            CloseHandle(m_Pipe);
            m_Pipe = nullptr;
        }
        if (m_Process)
        {
            CloseHandle(m_Process);
            m_Process = nullptr;
        }
    }

    int DisplayRecovery::Run(HANDLE pipe, HANDLE ready, HANDLE owner)
    {
        if (GetFileType(pipe) != FILE_TYPE_PIPE || !IsParent(owner)) return 1;
        Handle input(pipe, CloseHandle), signal(ready, CloseHandle), parent(owner, CloseHandle);
        return VirtualDisplayManager::Instance().WatchMirroredDisplay(pipe, ready, owner);
    }
}

OSMIUM_API int32_t Osmium_RunDisplayRecovery(uintptr_t pipe, uintptr_t ready, uintptr_t owner)
{
    return osmium::DisplayRecovery::Run(reinterpret_cast<HANDLE>(pipe), reinterpret_cast<HANDLE>(ready),
                                      reinterpret_cast<HANDLE>(owner));
}
