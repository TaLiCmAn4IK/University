#include "RConsoleAPI.h"

#include <algorithm>

namespace RConsoleAPI {

Command ParseCommand(const std::string& text) {
    if (text == "start") return Command::Start;
    if (text == "stop") return Command::Stop;
    if (text == "exit") return Command::Exit;
    if (text == "statistics") return Command::Statistics;
    if (text == "wait") return Command::Wait;
    if (text == "shutdown") return Command::Shutdown;
    if (text == "getcomand") return Command::GetCommand;
    return Command::Invalid;
}

bool IsValidCommand(const std::string& text) {
    return ParseCommand(text) != Command::Invalid;
}

std::string CommandName(Command command) {
    switch (command) {
    case Command::Start: return "start";
    case Command::Stop: return "stop";
    case Command::Exit: return "exit";
    case Command::Statistics: return "statistics";
    case Command::Wait: return "wait";
    case Command::Shutdown: return "shutdown";
    case Command::GetCommand: return "getcomand";
    default: return "неизвестная команда";
    }
}

std::string AvailableCommands() {
    return "start, stop, wait, statistics, shutdown, exit, help, quit";
}

HANDLE Connect(const std::string& pipeName, DWORD timeoutMs) {
    const std::string fullName = "\\\\.\\pipe\\" + pipeName;
    const ULONGLONG deadline = GetTickCount64() + timeoutMs;

    while (GetTickCount64() < deadline) {
        HANDLE pipe = CreateFileA(
            fullName.c_str(),
            GENERIC_READ | GENERIC_WRITE,
            0,
            NULL,
            OPEN_EXISTING,
            0,
            NULL);

        if (pipe != INVALID_HANDLE_VALUE) {
            DWORD mode = PIPE_READMODE_MESSAGE;
            if (!SetNamedPipeHandleState(pipe, &mode, NULL, NULL)) {
                const DWORD error = GetLastError();
                CloseHandle(pipe);
                throw ConsoleError("SetNamedPipeHandleState: " + std::to_string(error));
            }
            return pipe;
        }

        const DWORD error = GetLastError();
        if (error != ERROR_FILE_NOT_FOUND && error != ERROR_PIPE_BUSY)
            throw ConsoleError("CreateFile: " + std::to_string(error));

        if (error == ERROR_PIPE_BUSY)
            WaitNamedPipeA(fullName.c_str(), 200); // канал занят другим клиентом
        else
            Sleep(100);                            // сервер ещё не создал канал
    }
    throw ConsoleError("Не удалось подключиться к каналу " + fullName);
}

bool Send(HANDLE pipe, const std::string& command) {
    DWORD written = 0;
    if (!WriteFile(pipe, command.c_str(), static_cast<DWORD>(command.length()) + 1,
        &written, NULL)) {
        const DWORD error = GetLastError();
        if (error == ERROR_BROKEN_PIPE || error == ERROR_NO_DATA)
            return false;
        throw ConsoleError("WriteFile: " + std::to_string(error));
    }
    return true;
}

std::string Receive(HANDLE pipe, DWORD timeoutMs) {
    (void)timeoutMs; // синхронное чтение сообщения; сервер отвечает сразу
    char buffer[4096] = {};
    DWORD read = 0;
    if (!ReadFile(pipe, buffer, sizeof(buffer) - 1, &read, NULL)) {
        const DWORD error = GetLastError();
        if (error == ERROR_BROKEN_PIPE || error == ERROR_NO_DATA) return std::string();
        throw ConsoleError("ReadFile: " + std::to_string(error));
    }
    std::string reply(buffer, read);
    while (!reply.empty() && reply.back() == '\0') reply.pop_back();
    return reply;
}

CommandResult Execute(HANDLE pipe, const std::string& command) {
    CommandResult result;
    result.command = command;
    result.parsed = ParseCommand(command);
    // Отправляем любую команду: некорректную сервер тоже должен диагностировать.
    if (!Send(pipe, command)) {
        throw ConsoleError("Канал закрыт сервером при отправке команды " + command);
    }
    result.reply = Receive(pipe);
    result.ok = result.parsed != Command::Invalid &&
        !result.reply.empty() && result.reply != "nocmd";
    return result;
}

void Disconnect(HANDLE pipe) {
    if (pipe != INVALID_HANDLE_VALUE) CloseHandle(pipe);
}

} // namespace RConsoleAPI
