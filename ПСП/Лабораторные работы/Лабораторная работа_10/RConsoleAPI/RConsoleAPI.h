#pragma once
#include <windows.h>
#include <string>
#include <stdexcept>

// API клиентской части консоли управления ConcurrentServer.
// Спецификация протокола: ПРОТОКОЛ.md (задание 1, раздел 7.11.3).
namespace RConsoleAPI {

const char* const DEFAULT_PIPE_NAME = "Tube";

class ConsoleError : public std::runtime_error {
public:
    explicit ConsoleError(const std::string& message) : std::runtime_error(message) {}
};

// Команды таблицы 7.9.3.
enum class Command {
    Start,
    Stop,
    Exit,
    Statistics,
    Wait,
    Shutdown,
    GetCommand,
    Invalid
};

Command ParseCommand(const std::string& text);
bool IsValidCommand(const std::string& text);
std::string CommandName(Command command);
std::string AvailableCommands();

// Подключение к каналу <> pipeName (повторы, пока сервер не создаст канал).
HANDLE Connect(const std::string& pipeName = DEFAULT_PIPE_NAME, DWORD timeoutMs = 5000);

// Отправка команды и приём ответа.
bool Send(HANDLE pipe, const std::string& command);
std::string Receive(HANDLE pipe, DWORD timeoutMs = 3000);

struct CommandResult {
    std::string command;
    std::string reply;
    Command parsed = Command::Invalid;
    bool ok = false;
};

CommandResult Execute(HANDLE pipe, const std::string& command);
void Disconnect(HANDLE pipe);

} // namespace RConsoleAPI
