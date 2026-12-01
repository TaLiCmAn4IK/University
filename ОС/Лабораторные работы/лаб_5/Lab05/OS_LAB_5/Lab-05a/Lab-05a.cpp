#include <windows.h>
#include <iostream>
#include <bitset>

using namespace std;

// Функция расчёта итогового числового базового приоритета потока в Windows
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

    int base = 8; // NORMAL_PRIORITY_CLASS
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
    DWORD threadId = GetCurrentThreadId();
    HANDLE hProcess = GetCurrentProcess();
    HANDLE hThread = GetCurrentThread();

    DWORD processPriorityClass = GetPriorityClass(hProcess);
    int threadPriority = GetThreadPriority(hThread);
    int numericPriority = GetNumericThreadPriority(processPriorityClass, threadPriority);

    DWORD_PTR processAffinityMask = 0;
    DWORD_PTR systemAffinityMask = 0;
    if (!GetProcessAffinityMask(hProcess, &processAffinityMask, &systemAffinityMask)) {
        cerr << "Ошибка получения маски родственности." << endl;
        return 1;
    }

    int availableProcessors = 0;
    for (DWORD_PTR mask = processAffinityMask; mask; mask >>= 1) {
        if (mask & 1) availableProcessors++;
    }

    DWORD currentProcessor = GetCurrentProcessorNumber();

    cout << "Process ID: " << processId << endl;
    cout << "Thread ID: " << threadId << endl;
    cout << "Process priority class: " << processPriorityClass << endl;
    cout << "Thread priority: " << threadPriority << endl;
    cout << "Numeric thread priority (Base): " << numericPriority << endl;
    cout << "Process affinity mask: " << bitset<32>(processAffinityMask) << endl;
    cout << "System affinity mask: " << bitset<32>(systemAffinityMask) << endl;
    cout << "Available processors: " << availableProcessors << endl;
    cout << "Current processor: " << currentProcessor << endl;

    return 0;
}
