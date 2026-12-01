#pragma once
#include <windows.h>
#include <string>
#include <stdexcept>

// API клиентской части консоли управления ConcurrentServer.
// Спецификация протокола: PROTOCOL.md (задание 1, раздел 7.11.3).
namespace RConsoleAPI {

const char* const DEFAULT_PIPE_NAME = "Tube";
const char* const LOCAL_SERVER = ".";   // имя локального компьютера в пути канала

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

// Полное имя канала: \\<serverName>\pipe\<pipeName>.
std::string PipePath(const std::string& serverName, const std::string& pipeName);

// Расшифровка кода ошибки Windows для сообщений API.
std::string ErrorText(DWORD code);

// Подключение к каналу \\<serverName>\pipe\<pipeName> с повторами,
// пока сервер не создаст канал. serverName = "." - локальный компьютер,
// иначе - имя или IP-адрес удалённого компьютера с ConcurrentServer.
HANDLE Connect(const std::string& serverName, const std::string& pipeName,
    DWORD timeoutMs = 5000);

// Подключение к серверу на локальном компьютере.
HANDLE Connect(const std::string& pipeName = DEFAULT_PIPE_NAME, DWORD timeoutMs = 5000);

// Отправка команды и приём ответа с ограничением времени ожидания.
// Send возвращает false, если канал закрыт сервером.
// Receive возвращает пустую строку, если канал закрыт сервером;
// при истечении timeoutMs выбрасывает ConsoleError.
bool Send(HANDLE pipe, const std::string& command, DWORD timeoutMs = 3000);
std::string Receive(HANDLE pipe, DWORD timeoutMs = 3000);

struct CommandResult {
    std::string command;
    std::string reply;
    Command parsed = Command::Invalid;
    bool ok = false;
};

CommandResult Execute(HANDLE pipe, const std::string& command, DWORD timeoutMs = 5000);
void Disconnect(HANDLE pipe);

} // namespace RConsoleAPI
