#include <windows.h>
#include <tlhelp32.h>
#include <iostream>

int main() {
    HANDLE processSnapshot = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (processSnapshot == INVALID_HANDLE_VALUE) {
        std::cerr << "[MONITOR-ERROR]: System snapshot generation failed." << std::endl;
        return 1;
    }

    PROCESSENTRY32W processInfo;
    processInfo.dwSize = sizeof(PROCESSENTRY32W);

    if (Process32FirstW(processSnapshot, &processInfo)) {
        do {
            std::wcout << L"Executable: " << processInfo.szExeFile
                << L" | Current PID: " << processInfo.th32ProcessID
                << L" | Parent PID: " << processInfo.th32ParentProcessID
                << L"\n";
        } while (Process32NextW(processSnapshot, &processInfo));
    }
    else {
        std::cerr << "[MONITOR-ERROR]: Data stream extraction failed." << std::endl;
    }

    CloseHandle(processSnapshot);
    return 0;
}
