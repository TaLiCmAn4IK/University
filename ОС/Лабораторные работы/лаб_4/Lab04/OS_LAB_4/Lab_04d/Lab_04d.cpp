#include <windows.h>
#include <tlhelp32.h>
#include <iostream>

using namespace std;

int main()
{
    DWORD currentPID = GetCurrentProcessId();
    cout << "PID: " << currentPID << endl;

    HANDLE hSnapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    if (hSnapshot == INVALID_HANDLE_VALUE) {
        return 1;
    }

    THREADENTRY32 te;
    te.dwSize = sizeof(THREADENTRY32);

    if (Thread32First(hSnapshot, &te)) {
        do {
            if (te.th32OwnerProcessID == currentPID) {
                cout << "Thread ID: " << te.th32ThreadID << endl;
            }
        } while (Thread32Next(hSnapshot, &te));
    }

    CloseHandle(hSnapshot);
    return 0;
}
