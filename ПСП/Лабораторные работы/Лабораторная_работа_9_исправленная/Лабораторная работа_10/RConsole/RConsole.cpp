// Удалённая консоль параллельного сервера (лабораторная работа № 10, задание 2).
//
// Запуск:
//   RConsole [--server <компьютер>] [имя_канала] [команда ...]
//
//   --server <компьютер>  имя или IP-адрес компьютера с ConcurrentServer
//                         (по умолчанию "." - этот компьютер);
//   имя_канала            имя именованного канала сервера (по умолчанию Tube);
//   команда ...           пакетный режим: команды выполняются по очереди.
//                         Без команд - интерактивный режим.
#include "RConsoleAPI.h"
#include <iostream>
#include <string>
#include <vector>

namespace {

void PrintUsage() {
    std::cout << "Использование: RConsole [--server <компьютер>] [имя_канала] [команда ...]\n"
        << "  --server <компьютер>  компьютер с ConcurrentServer (по умолчанию '.' - этот)\n"
        << "  имя_канала            имя канала сервера (по умолчанию Tube)\n"
        << "  команда ...           пакетный режим; без команд - интерактивный\n";
}

void PrintBanner(const std::string& serverName, const std::string& pipeName) {
    std::cout << "=== RConsole ===\n"
        << "Канал: " << RConsoleAPI::PipePath(serverName, pipeName) << "\n"
        << "Команды: " << RConsoleAPI::AvailableCommands() << std::endl;
}

void PrintResult(const RConsoleAPI::CommandResult& result) {
    std::cout << "[" << result.command << "] -> " << result.reply << std::endl;
}

bool IsFinal(const RConsoleAPI::CommandResult& result) {
    return result.parsed == RConsoleAPI::Command::Exit ||
        result.parsed == RConsoleAPI::Command::Shutdown;
}

} // anonymous namespace

int main(int argc, char* argv[]) {
    SetConsoleCP(65001);
    SetConsoleOutputCP(65001);

    std::vector<std::string> args(argv + 1, argv + argc);
    std::string serverName = RConsoleAPI::LOCAL_SERVER;
    std::string pipeName = RConsoleAPI::DEFAULT_PIPE_NAME;

    std::size_t pos = 0;
    if (pos < args.size() && (args[pos] == "--help" || args[pos] == "-h")) {
        PrintUsage();
        return 0;
    }
    if (pos < args.size() && args[pos] == "--server") {
        if (pos + 1 >= args.size()) {
            std::cerr << "[RConsole] Не задано имя компьютера для --server" << std::endl;
            return 1;
        }
        serverName = args[pos + 1];
        pos += 2;
    }
    if (pos < args.size()) pipeName = args[pos++];
    const std::vector<std::string> batch(args.begin() + static_cast<std::ptrdiff_t>(pos), args.end());

    HANDLE pipe = INVALID_HANDLE_VALUE;
    try {
        pipe = RConsoleAPI::Connect(serverName, pipeName, 5000);
        PrintBanner(serverName, pipeName);

        bool finished = false;

        if (!batch.empty()) {
            // Пакетный режим: команды переданы аргументами командной строки.
            for (std::size_t i = 0; i < batch.size() && !finished; ++i) {
                const RConsoleAPI::CommandResult result = RConsoleAPI::Execute(pipe, batch[i]);
                PrintResult(result);
                finished = IsFinal(result);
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

                const RConsoleAPI::CommandResult result = RConsoleAPI::Execute(pipe, command);
                PrintResult(result);
                finished = IsFinal(result);
            }
        }

        RConsoleAPI::Disconnect(pipe);
        return 0;
    }
    catch (const std::exception& error) {
        std::cerr << "[RConsole] Ошибка: " << error.what() << std::endl;
        RConsoleAPI::Disconnect(pipe);
        return 1;
    }
}
