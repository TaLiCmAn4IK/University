#include <windows.h>
#include <iostream>
#include <string>
#include <thread>
#include <chrono>
#include <cstdlib>

using namespace std;

DWORD WINAPI Lab_04x(LPVOID lpParam)
{
    int N = *reinterpret_cast<int*>(lpParam);
    char usernameBuffer[256];
    DWORD len = GetEnvironmentVariableA("USERNAME", usernameBuffer, sizeof(usernameBuffer));

    string username = (len > 0) ? string(usernameBuffer) : "User-c1b0e351";
    int fio_codes[] = { 143, 174, 226, 224, 165, 161, 170, 174, 32, 130, 160, 164, 168, 172, 32, 144, 227, 225, 171, 160, 173, 174, 162, 168, 231 };

    size_t name_len = username.length();
    size_t fio_len = 25;

    DWORD pid = GetCurrentProcessId();
    DWORD tid = GetCurrentThreadId();

    for (int i = 0; i < N; ++i)
    {
        char user_letter = username[i % name_len];
        char fio_letter = (char)fio_codes[i % fio_len];

        printf("PID: %lu - TID: %lu - \x88\xe2\xa5\xe0\xa0\xe6\xa8\xef: %d - \x81\xe3\xaa\xa2\xa0: %c - %c\n", pid, tid, i + 1, user_letter, fio_letter);

        this_thread::sleep_for(chrono::milliseconds(350 + rand() % 101));
    }
    return 0;
}

int main()
{
    int N_thread1 = 55;
    int N_thread2 = 130;
    int N_main = 100;

    DWORD threadId1, threadId2;

    HANDLE hThread1 = CreateThread(nullptr, 0, Lab_04x, &N_thread1, 0, &threadId1);
    HANDLE hThread2 = CreateThread(nullptr, 0, Lab_04x, &N_thread2, 0, &threadId2);

    if (hThread1 == nullptr || hThread2 == nullptr) {
        if (hThread1) CloseHandle(hThread1);
        if (hThread2) CloseHandle(hThread2);
        return 1;
    }

    char usernameBuffer[256];
    DWORD len = GetEnvironmentVariableA("USERNAME", usernameBuffer, sizeof(usernameBuffer));
    string username = (len > 0) ? string(usernameBuffer) : "User-c1b0e351";
    int fio_codes[] = { 143, 174, 226, 224, 165, 161, 170, 174, 32, 130, 160, 164, 168, 172, 32, 144, 227, 225, 171, 160, 173, 174, 162, 168, 231 };

    size_t name_len = username.length();
    size_t fio_len = 25;

    DWORD pid = GetCurrentProcessId();

    for (int i = 0; i < N_main; ++i)
    {
        char user_letter = username[i % name_len];
        char fio_letter = (char)fio_codes[i % fio_len];

        printf("PID: %lu - MAIN - \x88\xe2\xa5\xe0\xa0\xe6\xa8\xef: %d - \x81\xe3\xaa\xa2\xa0: %c - %c\n", pid, i + 1, user_letter, fio_letter);

        if (i + 1 == 30) {
            printf("--- \x8f\xe0\xa8\xae\xe1\xe2\xa0\xad\xae\xa2\xaa\xa0 \xaf\xa5\xe0\xa2\xae\xa3\xae \xaf\xae\xe2\xae\xaa\xa0 ---\n");
            SuspendThread(hThread1);
        }
        if (i + 1 == 70) {
            printf("--- \x82\xae\xa7\xae\xa1\xad\xae\xa2\xab\xa5\xad\xa8\xa5 \xaf\xa5\xe0\xa2\xae\xa3\xae \xaf\xae\xe2\xae\xaa\xa0 ---\n");
            ResumeThread(hThread1);
        }
        if (i + 1 == 40) {
            printf("--- \x8f\xe0\xa8\xae\xe1\xe2\xa0\xad\xae\xa2\xaa\xa0 \xa2\xe2\xae\xe0\xae\xa3\xae \xaf\xae\xe2\xae\xaa\xa0 ---\n");
            SuspendThread(hThread2);
        }

        this_thread::sleep_for(chrono::milliseconds(350 + rand() % 101));
    }

    printf("--- \x82\xae\xa7\xae\xa1\xad\xae\xa2\xab\xa5\xad\xa8\xa5 \xa2\xe2\xae\xe0\xae\xa3\xae \xaf\xae\xe2\xae\xaa\xa0 (MAIN \xa7\xa0\xa2\xa5\xe0\xe8\xa5\xad) ---\n");
    ResumeThread(hThread2);

    HANDLE threads[] = { hThread1, hThread2 };
    WaitForMultipleObjects(2, threads, TRUE, INFINITE);

    CloseHandle(hThread1);
    CloseHandle(hThread2);

    return 0;
}