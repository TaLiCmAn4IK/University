#include <windows.h>
#include <iostream>
#include <vector>
#include <string>

int main(int argc, char* argv[]) {
    if (argc < 5) {
        std::cout << "Usage: Lab-03d-server <K_Processes> <M> <L> <R>" << std::endl;
        return 1;
    }

    int processesK = std::stoi(argv[1]);
    int numberM = std::stoi(argv[2]);
    int globalL = std::stoi(argv[3]);
    int globalR = std::stoi(argv[4]);

    std::cout << "Number M: " << numberM << std::endl;
    std::cout << "Range: [" << globalL << ", " << globalR << "]" << std::endl;
    std::cout << "Processes Count K: " << processesK << std::endl;

    LARGE_INTEGER frequency, startTime, endTime;
    QueryPerformanceFrequency(&frequency);
    QueryPerformanceCounter(&startTime);

    char currentPath[MAX_PATH];
    GetModuleFileNameA(NULL, currentPath, MAX_PATH);
    std::string pathStr(currentPath);
    std::string dirPath = pathStr.substr(0, pathStr.find_last_of("\\/ ") + 1);
    std::string clientExe = dirPath + "Lab-03d-client.exe";

    std::vector<HANDLE> hReadPipes(processesK);
    std::vector<PROCESS_INFORMATION> piList(processesK);

    int totalElements = globalR - globalL + 1;
    int baseSize = totalElements / processesK;
    int remainder = totalElements % processesK;

    int currentL = globalL;
    for (int i = 0; i < processesK; ++i) {
        int currentSize = baseSize;
        if (i == 1) {
            currentSize += remainder;
        }
        int currentR = currentL + currentSize - 1;

        HANDLE hRead, hWrite;
        SECURITY_ATTRIBUTES sa = { sizeof(SECURITY_ATTRIBUTES), NULL, TRUE };
        CreatePipe(&hRead, &hWrite, &sa, 0);
        SetHandleInformation(hRead, HANDLE_FLAG_INHERIT, 0);
        hReadPipes[i] = hRead;

        STARTUPINFOA si;
        ZeroMemory(&si, sizeof(si));
        si.cb = sizeof(si);
        si.dwFlags |= STARTF_USESTDHANDLES;
        si.hStdOutput = hWrite;
        si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
        si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);

        std::string cmd = clientExe + " " + std::to_string(numberM) + " " + std::to_string(currentL) + " " + std::to_string(currentR);
        char cmdArgs[MAX_PATH];
        strcpy_s(cmdArgs, cmd.c_str());

        CreateProcessA(NULL, cmdArgs, NULL, NULL, TRUE, CREATE_NO_WINDOW, NULL, NULL, &si, &piList[i]);
        CloseHandle(hWrite);

        currentL = currentR + 1;
    }

    std::vector<int> allCoprimeNumbers;
    for (int i = 0; i < processesK; ++i) {
        WaitForSingleObject(piList[i].hProcess, INFINITE);

        int clientCount = 0;
        DWORD bytesRead;
        if (ReadFile(hReadPipes[i], &clientCount, sizeof(clientCount), &bytesRead, NULL) && clientCount > 0) {
            std::vector<int> buffer(clientCount);
            if (ReadFile(hReadPipes[i], buffer.data(), clientCount * sizeof(int), &bytesRead, NULL)) {
                allCoprimeNumbers.insert(allCoprimeNumbers.end(), buffer.begin(), buffer.end());
            }
        }
        CloseHandle(hReadPipes[i]);
        CloseHandle(piList[i].hProcess);
        CloseHandle(piList[i].hThread);
    }

    QueryPerformanceCounter(&endTime);
    double elapsedTime = static_cast<double>(endTime.QuadPart - startTime.QuadPart) / frequency.QuadPart;

    std::cout << "Total coprime numbers found: " << allCoprimeNumbers.size() << std::endl;
    std::cout << "Coprime numbers list: ";
    for (int val : allCoprimeNumbers) {
        std::cout << val << " ";
    }
    std::cout << std::endl;
    std::cout << "Execution time: " << elapsedTime << " seconds." << std::endl;

    return 0;
}
