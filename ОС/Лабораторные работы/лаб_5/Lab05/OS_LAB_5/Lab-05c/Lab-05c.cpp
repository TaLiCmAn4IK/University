#include <windows.h>
#include <iostream>
#include <string>
#include <ctime>

using namespace std;

CRITICAL_SECTION csConsole;

int GetNumericThreadPriority(DWORD priorityClass, int threadPriority) {
    if (priorityClass == REALTIME_PRIORITY_CLASS) {
        switch (threadPriority) {
        case THREAD_PRIORITY_IDLE: return 16;
        case THREAD_PRIORITY_LOWEST: return 22;
        case THREAD_PRIORITY_BELOW_NORMAL: return 23;
        case THREAD_PRIORITY_NORMAL: return 24;
        case THREAD_PRIORITY_ABOVE_NORMAL: return 25;
        case THREAD_PRIORITY_HIGHEST: return 26;
        case THREAD_PRIORITY_TIME_CRITICAL: return 31;
        default: return 24 + threadPriority;
        }
    }

    int base = 8;
    switch (priorityClass) {
    case IDLE_PRIORITY_CLASS: base = 4; break;
    case BELOW_NORMAL_PRIORITY_CLASS: base = 6; break;
    case NORMAL_PRIORITY_CLASS: base = 8; break;
    case ABOVE_NORMAL_PRIORITY_CLASS: base = 10; break;
    case HIGH_PRIORITY_CLASS: base = 13; break;
    }

    if (threadPriority == THREAD_PRIORITY_IDLE) return 1;
    if (threadPriority == THREAD_PRIORITY_TIME_CRITICAL) return 15;
    return base + threadPriority;
}

DWORD WINAPI ThreadFunc(LPVOID param) {
    int id = *reinterpret_cast<int*>(param);
    HANDLE hProcess = GetCurrentProcess();
    HANDLE hThread = GetCurrentThread();
    DWORD pid = GetCurrentProcessId();
    DWORD tid = GetCurrentThreadId();

    clock_t start = clock();

    for (int i = 1; i <= 1000000; i++) {
        if (i % 1000 == 0) {
            Sleep(200);

            DWORD procPrio = GetPriorityClass(hProcess);
            int thrPrio = GetThreadPriority(hThread);
            int numPrio = GetNumericThreadPriority(procPrio, thrPrio);
            DWORD cpu = GetCurrentProcessorNumber();

            EnterCriticalSection(&csConsole);
            cout << "Thread " << id
                << " | Iter: " << i
                << " | PID: " << pid
                << " | TID: " << tid
                << " | Prio: " << thrPrio << " (Base: " << numPrio << ")"
                << " | CPU: " << cpu << endl;
            LeaveCriticalSection(&csConsole);
        }
    }

    double elapsed = double(clock() - start) / CLOCKS_PER_SEC;

    EnterCriticalSection(&csConsole);
    cout << ">>> Thread " << id << " (TID: " << tid << ") finished in " << elapsed << " sec <<<" << endl;
    LeaveCriticalSection(&csConsole);

    return 0;
}

int main(int argc, char* argv[]) {
    if (argc < 5) {
        cerr << "Usage: Lab-05c.exe <P1_mask> <P2_procPrio> <P3_thr1Prio> <P4_thr2Prio>" << endl;
        cerr << "Example: Lab-05c.exe 0x3FF 0x20 0 0" << endl;
        return 1;
    }

    DWORD_PTR P1 = stoull(argv[1], nullptr, 0);
    DWORD P2 = stoul(argv[2], nullptr, 0);
    int P3 = stoi(argv[3]);
    int P4 = stoi(argv[4]);

    cout << "Processor affinity mask (P1): " << P1 << " (0x" << hex << P1 << dec << ")" << endl;
    cout << "Process priority class (P2): " << P2 << endl;
    cout << "Thread 1 priority (P3): " << P3 << endl;
    cout << "Thread 2 priority (P4): " << P4 << endl;
    cout << "--------------------------------------------------" << endl;

    InitializeCriticalSection(&csConsole);

    HANDLE hProcess = GetCurrentProcess();
    SetProcessAffinityMask(hProcess, P1);
    SetPriorityClass(hProcess, P2);

    int id1 = 1, id2 = 2;
    HANDLE hThread1 = CreateThread(nullptr, 0, ThreadFunc, &id1, CREATE_SUSPENDED, nullptr);
    HANDLE hThread2 = CreateThread(nullptr, 0, ThreadFunc, &id2, CREATE_SUSPENDED, nullptr);

    if (!hThread1 || !hThread2) {
        cerr << "Failed to create threads." << endl;
        return 1;
    }

    SetThreadPriority(hThread1, P3);
    SetThreadPriority(hThread2, P4);

    ResumeThread(hThread1);
    ResumeThread(hThread2);

    WaitForSingleObject(hThread1, INFINITE);
    WaitForSingleObject(hThread2, INFINITE);

    CloseHandle(hThread1);
    CloseHandle(hThread2);
    DeleteCriticalSection(&csConsole);

    cout << "Both threads finished." << endl;
    system("pause");
    return 0;
}
