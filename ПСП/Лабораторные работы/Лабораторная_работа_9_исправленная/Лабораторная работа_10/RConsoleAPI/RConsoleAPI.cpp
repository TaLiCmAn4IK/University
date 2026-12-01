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

std::string PipePath(const std::string& serverName, const std::string& pipeName) {
    const std::string server = serverName.empty() ? std::string(LOCAL_SERVER) : serverName;
    return "\\\\" + server + "\\pipe\\" + pipeName;
}

std::string ErrorText(DWORD code) {
    switch (code) {
    case ERROR_FILE_NOT_FOUND: return "канал не найден (сервер не запущен?)";
    case ERROR_ACCESS_DENIED: return "доступ к каналу запрещён";
    case ERROR_BAD_NETPATH: return "сетевой путь не найден (неверное имя компьютера?)";
    case ERROR_BAD_NET_NAME: return "сетевое имя не найдено";
    case ERROR_LOGON_FAILURE: return "отказ в аутентификации на удалённом компьютере";
    case ERROR_PIPE_BUSY: return "канал занят другим клиентом";
    case ERROR_BROKEN_PIPE: return "канал закрыт сервером";
    case ERROR_NO_DATA: return "канал закрывается";
    case ERROR_PIPE_NOT_CONNECTED: return "канал не подключён";
    case WAIT_TIMEOUT: return "истекло время ожидания";
    default: return "код ошибки Windows " + std::to_string(code);
    }
}

namespace {

// Ввод/вывод с ограничением времени (канал открыт с FILE_FLAG_OVERLAPPED).
// Возвращает true при успехе; иначе false и код ошибки в error
// (ERROR_MORE_DATA - сообщение длиннее буфера, transferred содержит часть;
// WAIT_TIMEOUT - время истекло, операция отменена).
bool TimedIo(HANDLE pipe, bool write, void* buffer, DWORD length,
    DWORD& transferred, DWORD timeoutMs, DWORD& error) {
    transferred = 0;
    error = ERROR_SUCCESS;

    OVERLAPPED ov = {};
    ov.hEvent = CreateEventA(NULL, TRUE, FALSE, NULL);
    if (ov.hEvent == NULL) {
        error = GetLastError();
        return false;
    }

    const BOOL started = write
        ? WriteFile(pipe, buffer, length, NULL, &ov)
        : ReadFile(pipe, buffer, length, NULL, &ov);
    if (!started) {
        error = GetLastError();
        if (error == ERROR_IO_PENDING) {
            if (WaitForSingleObject(ov.hEvent, timeoutMs) == WAIT_TIMEOUT) {
                CancelIo(pipe);
                GetOverlappedResult(pipe, &ov, &transferred, TRUE);
                CloseHandle(ov.hEvent);
                transferred = 0;
                error = WAIT_TIMEOUT;
                return false;
            }
        }
        else if (error != ERROR_MORE_DATA) {
            CloseHandle(ov.hEvent);
            return false;
        }
    }

    const BOOL done = GetOverlappedResult(pipe, &ov, &transferred, FALSE);
    error = done ? ERROR_SUCCESS : GetLastError();
    CloseHandle(ov.hEvent);
    return done != FALSE;
}

} // anonymous namespace

HANDLE Connect(const std::string& serverName, const std::string& pipeName, DWORD timeoutMs) {
    const std::string fullName = PipePath(serverName, pipeName);
    const ULONGLONG deadline = GetTickCount64() + timeoutMs;

    while (GetTickCount64() < deadline) {
        HANDLE pipe = CreateFileA(
            fullName.c_str(),
            GENERIC_READ | GENERIC_WRITE,
            0,
            NULL,
            OPEN_EXISTING,
            FILE_FLAG_OVERLAPPED,   // нужен для ожидания ответа с таймаутом
            NULL);

        if (pipe != INVALID_HANDLE_VALUE) {
            DWORD mode = PIPE_READMODE_MESSAGE;
            if (!SetNamedPipeHandleState(pipe, &mode, NULL, NULL)) {
                const DWORD error = GetLastError();
                CloseHandle(pipe);
                throw ConsoleError("SetNamedPipeHandleState: " + ErrorText(error));
            }
            return pipe;
        }

        const DWORD error = GetLastError();
        if (error != ERROR_FILE_NOT_FOUND && error != ERROR_PIPE_BUSY)
            throw ConsoleError("CreateFile(" + fullName + "): " + ErrorText(error));

        if (error == ERROR_PIPE_BUSY)
            WaitNamedPipeA(fullName.c_str(), 200); // канал занят другим клиентом
        else
            Sleep(100);                            // сервер ещё не создал канал
    }
    throw ConsoleError("Не удалось подключиться к каналу " + fullName);
}

HANDLE Connect(const std::string& pipeName, DWORD timeoutMs) {
    return Connect(LOCAL_SERVER, pipeName, timeoutMs);
}

bool Send(HANDLE pipe, const std::string& command, DWORD timeoutMs) {
    std::string message = command;
    message.push_back('\0');
    DWORD written = 0;
    DWORD error = ERROR_SUCCESS;
    if (!TimedIo(pipe, true, &message[0], static_cast<DWORD>(message.size()),
        written, timeoutMs, error)) {
        if (error == ERROR_BROKEN_PIPE || error == ERROR_NO_DATA ||
            error == ERROR_PIPE_NOT_CONNECTED)
            return false;
        throw ConsoleError("WriteFile: " + ErrorText(error));
    }
    return true;
}

std::string Receive(HANDLE pipe, DWORD timeoutMs) {
    std::string reply;
    char buffer[4096];
    const ULONGLONG deadline = GetTickCount64() + timeoutMs;
    while (true) {
        const ULONGLONG now = GetTickCount64();
        const DWORD left = now >= deadline ? 0 : static_cast<DWORD>(deadline - now);
        DWORD read = 0;
        DWORD error = ERROR_SUCCESS;
        const bool ok = TimedIo(pipe, false, buffer, sizeof(buffer), read, left, error);
        reply.append(buffer, read);
        if (ok) break;
        if (error == ERROR_MORE_DATA) continue;   // длинное сообщение (statistics)
        if (error == ERROR_BROKEN_PIPE || error == ERROR_NO_DATA ||
            error == ERROR_PIPE_NOT_CONNECTED)
            break;                                // сервер закрыл канал
        if (error == WAIT_TIMEOUT)
            throw ConsoleError("Сервер не ответил за " + std::to_string(timeoutMs) + " мс");
        throw ConsoleError("ReadFile: " + ErrorText(error));
    }
    while (!reply.empty() && reply.back() == '\0') reply.pop_back();
    return reply;
}

CommandResult Execute(HANDLE pipe, const std::string& command, DWORD timeoutMs) {
    CommandResult result;
    result.command = command;
    result.parsed = ParseCommand(command);
    // Отправляем любую команду: некорректную сервер тоже должен диагностировать.
    if (!Send(pipe, command, timeoutMs)) {
        throw ConsoleError("Канал закрыт сервером при отправке команды " + command);
    }
    result.reply = Receive(pipe, timeoutMs);
    result.ok = result.parsed != Command::Invalid &&
        !result.reply.empty() && result.reply != "nocmd";
    return result;
}

void Disconnect(HANDLE pipe) {
    if (pipe != INVALID_HANDLE_VALUE) CloseHandle(pipe);
}

} // namespace RConsoleAPI
