#include <windows.h>
#include <iostream>
#include <string>

int main() {
    STARTUPINFOA si[3];
    PROCESS_INFORMATION pi[3];
    ZeroMemory(&si, sizeof(si));
    ZeroMemory(&pi, sizeof(pi));

    for (int i = 0; i < 3; ++i) {
        si[i].cb = sizeof(si[i]);
    }

    char currentPath[MAX_PATH];
    GetModuleFileNameA(NULL, currentPath, MAX_PATH);
    std::string pathStr(currentPath);
    std::string dirPath = pathStr.substr(0, pathStr.find_last_of("\\/ ") + 1);
    std::string exePath = dirPath + "Lab-03x.exe";

    if (!CreateProcessA(
        "Lab-03x.exe 50",
        NULL,
        NULL, NULL, FALSE, CREATE_NEW_CONSOLE, NULL, NULL,
        &si[0], &pi[0]))
    {
        std::cout << "[ORCHESTRATOR]: First process creation failed (Expected behavior)." << std::endl;
        pi[0].hProcess = NULL;
    }

    std::string cmd2 = "Lab-03x.exe 50";
    char cmdArgs2[MAX_PATH];
    strcpy_s(cmdArgs2, cmd2.c_str());
    if (!CreateProcessA(
        NULL,
        cmdArgs2,
        NULL, NULL, FALSE, CREATE_NEW_CONSOLE, NULL, NULL,
        &si[1], &pi[1]))
    {
        std::cout << "[ORCHESTRATOR]: Second process creation failed." << std::endl;
        pi[1].hProcess = NULL;
    }

    std::string cmd3 = "Lab-03x.exe 50";
    char cmdArgs3[MAX_PATH];
    strcpy_s(cmdArgs3, cmd3.c_str());
    if (!CreateProcessA(
        exePath.c_str(),
        cmdArgs3,
        NULL, NULL, FALSE, CREATE_NEW_CONSOLE, NULL, NULL,
        &si[2], &pi[2]))
    {
        std::cout << "[ORCHESTRATOR]: Third process creation failed." << std::endl;
        pi[2].hProcess = NULL;
    }

    HANDLE handles[3];
    int count = 0;
    for (int i = 0; i < 3; ++i) {
        if (pi[i].hProcess) {
            handles[count++] = pi[i].hProcess;
        }
    }

    if (count > 0) {
        WaitForMultipleObjects(count, handles, TRUE, INFINITE);
    }

    for (int i = 0; i < 3; ++i) {
        if (pi[i].hProcess) CloseHandle(pi[i].hProcess);
        if (pi[i].hThread) CloseHandle(pi[i].hThread);
    }

    std::cout << "[STATUS]: All active child processes finished execution." << std::endl;
    return 0;
}
