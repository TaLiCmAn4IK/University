// Удалённая консоль параллельного сервера (лабораторная работа № 10, задание 2).
#include "RConsoleAPI.h"
#include <iostream>
#include <string>

namespace {

void PrintBanner(const std::string& pipeName) {
    std::cout << "=== RConsole ===\n"
        << "Канал: \\\\.\\pipe\\" << pipeName << "\n"
        << "Команды: " << RConsoleAPI::AvailableCommands() << std::endl;
}

void PrintResult(const RConsoleAPI::CommandResult& result) {
    std::cout << "[" << result.command << "] -> " << result.reply << std::endl;
}

} // anonymous namespace

int main(int argc, char* argv[]) {
    SetConsoleCP(65001);
    SetConsoleOutputCP(65001);

    std::string pipeName = RConsoleAPI::DEFAULT_PIPE_NAME;
    if (argc > 1) pipeName = argv[1];

    try {
        HANDLE pipe = RConsoleAPI::Connect(pipeName, 5000);
        PrintBanner(pipeName);

        bool finished = false;

        // Пакетный режим: команды переданы аргументами командной строки.
        if (argc > 2) {
            for (int i = 2; i < argc && !finished; ++i) {
                const std::string command = argv[i];
                const RConsoleAPI::CommandResult result =
                    RConsoleAPI::Execute(pipe, command);
                PrintResult(result);
                if (result.parsed == RConsoleAPI::Command::Exit ||
                    result.parsed == RConsoleAPI::Command::Shutdown)
                    finished = true;
            }
        }
        else {
            // Интерактивный режим.
            std::cout << "Введите 'help' для справки, 'quit' для выхода." << std::endl;
            std::string command;
            while (!finished) {
                std::cout << "\nRConsole> ";
                if (!(std::cin >> command)) break;

                if (command == "quit") {
                    std::cout << "Выход из консоли (сервер продолжает работу)." << std::endl;
                    break;
                }
                if (command == "help") {
                    std::cout << "Команды: " << RConsoleAPI::AvailableCommands() << std::endl;
                    continue;
                }

                const RConsoleAPI::CommandResult result =
                    RConsoleAPI::Execute(pipe, command);
                PrintResult(result);
                if (result.parsed == RConsoleAPI::Command::Exit ||
                    result.parsed == RConsoleAPI::Command::Shutdown)
                    finished = true;
            }
        }

        RConsoleAPI::Disconnect(pipe);
        return 0;
    }
    catch (const std::exception& error) {
        std::cerr << "[RConsole] Ошибка: " << error.what() << std::endl;
        return 1;
    }
}
