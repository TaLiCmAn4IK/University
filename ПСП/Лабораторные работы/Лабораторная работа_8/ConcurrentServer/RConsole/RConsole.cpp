#include <windows.h>
#include <iostream>
#include <string>

int main(int argc, char* argv[]) {
    SetConsoleCP(65001);
    SetConsoleOutputCP(65001);
    std::string pipeName = "Tube";
    if (argc > 1) pipeName = argv[1];

    std::string fullPipeName = "\\\\.\\pipe\\" + pipeName;
    HANDLE hPipe = CreateFileA(
        fullPipeName.c_str(),
        GENERIC_READ | GENERIC_WRITE,
        0, NULL, OPEN_EXISTING, 0, NULL
    );

    if (hPipe == INVALID_HANDLE_VALUE) {
        std::cerr << "Не удалось подключиться к каналу сервера: " << fullPipeName << std::endl;
        return 1;
    }

    DWORD dwMode = PIPE_READMODE_MESSAGE;
    SetNamedPipeHandleState(hPipe, &dwMode, NULL, NULL);

    std::cout << "Подключено к RConsole. Команды: start, stop, wait, statistics, shutdown, exit" << std::endl;
    std::string cmd;
    char rbuf[1024];
    DWORD dwWritten = 0, dwRead = 0;

    while (true) {
        std::cout << "\nRConsole> ";
        if (!(std::cin >> cmd)) break;

        if (!WriteFile(hPipe, cmd.c_str(), (DWORD)cmd.length() + 1, &dwWritten, NULL)) {
            std::cout << "Канал закрыт сервером." << std::endl;
            break;
        }

        memset(rbuf, 0, sizeof(rbuf));
        if (ReadFile(hPipe, rbuf, sizeof(rbuf) - 1, &dwRead, NULL) && dwRead > 0) {
            std::cout << "Ответ сервера:\n" << rbuf << std::endl;
        }

        // По требованиям п. 19 и п. 24 при shutdown и exit консоль закрывается
        if (cmd == "shutdown" || cmd == "exit") {
            std::cout << "Консоль управления завершает работу и становится недоступной." << std::endl;
            break;
        }
    }

    CloseHandle(hPipe);
    system("pause");
    return 0;
}
