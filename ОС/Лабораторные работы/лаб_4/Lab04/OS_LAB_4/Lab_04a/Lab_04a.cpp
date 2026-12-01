#include <windows.h>
#include <iostream>
#include <string>
#include <thread>
#include <chrono>
#include <cstdlib>
#include <ctime>

using namespace std;

DWORD WINAPI Lab_04x(LPVOID lpParam)
{
    int N = *reinterpret_cast<int*>(lpParam);
    char usernameBuffer[256];
    DWORD len = GetEnvironmentVariableA("USERNAME", usernameBuffer, sizeof(usernameBuffer));

    string username = (len > 0) ? string(usernameBuffer) : "User-c1b0e351";

    int fio_codes[] = { 143, 174, 226, 224, 165, 161, 170, 174, 32, 130, 160, 164, 168, 172, 32, 144, 227, 225, 171, 160, 173, 174, 162, 168, 231 };
    size_t fio_len = 25;
    size_t name_len = username.length();

    DWORD pid = GetCurrentProcessId();
    DWORD tid = GetCurrentThreadId();

    for (int i = 0; i < N; ++i)
    {
        char user_letter = username[i % name_len];
        char fio_letter = (char)fio_codes[i % fio_len];

        printf("PID: %lu - TID: %lu - \x88\xe2\xa5\xe0\xa0\xe6\xa8\xef: %d - \x81\xe3\xaa\xa2\xa0: %c - %c\n",
            pid, tid, i + 1, user_letter, fio_letter);

        this_thread::sleep_for(chrono::milliseconds(350 + rand() % 101));
    }

    printf("==> \x8f\xae\xe2\xae\xaa (TID: %lu) \xa7\xa0\xa2\xa5\xe0\xe8\xa8\xab %d \xa8\xe2\xa5\xe0\xa0\xe6\xa8\xa9.\n", tid, N);
    return 0;
}

int main()
{
    srand((unsigned int)time(nullptr));

    int N_main = 100;
    int N_thread1 = 55;
    int N_thread2 = 130;

    DWORD threadId1, threadId2;

    HANDLE hThread1 = CreateThread(nullptr, 0, Lab_04x, &N_thread1, 0, &threadId1);
    HANDLE hThread2 = CreateThread(nullptr, 0, Lab_04x, &N_thread2, 0, &threadId2);

    if (hThread1 == nullptr || hThread2 == nullptr) {
        if (hThread1) CloseHandle(hThread1);
        if (hThread2) CloseHandle(hThread2);
        return 1;
    }

    Lab_04x(&N_main);

    printf("==> \x83\xab\xa0\xa2\xad\xeb\xa9 \xaf\xae\xe2\xae\xaa \xae\xa6\xa8\xa4\xa0\xa5\xe2 \xa7\xa0\xa2\xa5\xe0\xe8\xa5\xad\xa8\xef \xa4\xae\xe7\xa5\xe0\xad\xa8\xe5 \xaf\xae\xe2\xae\xaa\xae\xa2...\n");

    HANDLE threads[] = { hThread1, hThread2 };
    WaitForMultipleObjects(2, threads, TRUE, INFINITE);

    printf("==> \x82\xe1\xa5 \xaf\xae\xe2\xae\xaa\xa8 \xa7\xa0\xa2\xa5\xe0\xe8\xa8\xab\xa8 \xe0\xa0\xa1\xae\xe2\xe3.\n");

    CloseHandle(hThread1);
    CloseHandle(hThread2);

    return 0;
}
