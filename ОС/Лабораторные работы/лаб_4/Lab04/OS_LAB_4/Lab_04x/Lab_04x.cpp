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

int main(int argc, char* argv[])
{
    if (argc < 2) {
        printf("\x88\xe1\xaf\xae\xab\xec\xa7\xae\xa2\xa0\xad\xa8\xa5: Lab_04x <\xaa\xae\xab\xa8\xe7\xa5\xe1\xe2\xa2\xae_\xa8\xe2\xa5\xe0\xa0\xe6\xa8\xa9>\n");
        return 1;
    }

    int N = atoi(argv[1]);
    if (N <= 0) {
        return 1;
    }

    Lab_04x(&N);

    return 0;
}
