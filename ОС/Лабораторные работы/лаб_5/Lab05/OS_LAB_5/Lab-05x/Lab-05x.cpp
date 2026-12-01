#include <windows.h>
#include <iostream>
#include <thread>
#include <chrono>
#include <ctime>

using namespace std;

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

int main() {
    setlocale(LC_ALL, "Russian");

    DWORD processId = GetCurrentProcessId();
    HANDLE hProcess = GetCurrentProcess();
    HANDLE hThread = GetCurrentThread();

    clock_t startTime = clock();

    for (int i = 1; i <= 1000000; i++) {
        if (i % 1000 == 0) {
            DWORD threadId = GetCurrentThreadId();
            DWORD processPriorityClass = GetPriorityClass(hProcess);
            int threadPriority = GetThreadPriority(hThread);
            int numericPriority = GetNumericThreadPriority(processPriorityClass, threadPriority);
            DWORD currentProcessor = GetCurrentProcessorNumber();

            cout << "Iteration: " << i << endl;
            cout << "Process ID: " << processId << endl;
            cout << "Thread ID: " << threadId << endl;
            cout << "Process priority class: " << processPriorityClass << endl;
            cout << "Thread priority: " << threadPriority << endl;
            cout << "Numeric thread priority: " << numericPriority << endl;
            cout << "Current processor: " << currentProcessor << endl;
            cout << "-----------------------------" << endl;

            this_thread::sleep_for(chrono::milliseconds(200));
        }
    }

    clock_t endTime = clock();
    double elapsed = double(endTime - startTime) / CLOCKS_PER_SEC;
    cout << "Elapsed time: " << elapsed << " seconds" << endl;

    system("pause");
    return 0;
}
