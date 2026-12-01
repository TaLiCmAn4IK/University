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

    SetEnvironmentVariableA("ITER_NUM", "40");

    char firstApp[MAX_PATH];
    strcpy_s(firstApp, exePath.c_str());
    if (!CreateProcessA(firstApp, NULL, NULL, NULL, FALSE, CREATE_NEW_CONSOLE, NULL, NULL, &si[0], &pi[0])) {
        std::cout << "[ORCHESTRATOR-B]: Launching process 1 failed." << std::endl;
        pi[0].hProcess = NULL;
    }

    std::string cmdArgs1 = exePath + " 50";
    char secondCmd[MAX_PATH];
    strcpy_s(secondCmd, cmdArgs1.c_str());
    if (!CreateProcessA(NULL, secondCmd, NULL, NULL, FALSE, CREATE_NEW_CONSOLE, NULL, NULL, &si[1], &pi[1])) {
        std::cout << "[ORCHESTRATOR-B]: Launching process 2 failed." << std::endl;
        pi[1].hProcess = NULL;
    }

    char envBlock[] = "ITER_NUM=30\0";
    char thirdApp[MAX_PATH];
    strcpy_s(thirdApp, exePath.c_str());
    if (!CreateProcessA(thirdApp, NULL, NULL, NULL, FALSE, CREATE_NEW_CONSOLE, envBlock, NULL, &si[2], &pi[2])) {
        std::cout << "[ORCHESTRATOR-B]: Launching process 3 failed." << std::endl;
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

    std::cout << "[STATUS-B]: All child processes finished." << std::endl;
    return 0;
}
