#include "ClientAPI.h"

#include <algorithm>
#include <cstring>
#include <vector>

namespace ClientAPI {

const char* DEFAULT_CALLSIGN = "Hello";
const unsigned short DEFAULT_PORT = 2000;

std::string ErrorText(int code) {
    switch (code) {
    case WSAEINTR: return "WSAEINTR: работа прервана";
    case WSAEACCES: return "WSAEACCES: разрешение отвергнуто";
    case WSAEFAULT: return "WSAEFAULT: ошибочный адрес";
    case WSAEINVAL: return "WSAEINVAL: ошибка в аргументе";
    case WSAEMFILE: return "WSAEMFILE: слишком много открытых файлов";
    case WSAEWOULDBLOCK: return "WSAEWOULDBLOCK: ресурс временно недоступен";
    case WSAEINPROGRESS: return "WSAEINPROGRESS: операция в процессе развития";
    case WSAEALREADY: return "WSAEALREADY: операция уже выполняется";
    case WSAENOTSOCK: return "WSAENOTSOCK: сокет задан неправильно";
    case WSAEMSGSIZE: return "WSAEMSGSIZE: сообщение слишком длинное";
    case WSAENOPROTOOPT: return "WSAENOPROTOOPT: ошибка в опции протокола";
    case WSAEADDRINUSE: return "WSAEADDRINUSE: адрес уже используется";
    case WSAENETDOWN: return "WSAENETDOWN: сеть отключена";
    case WSAENETUNREACH: return "WSAENETUNREACH: сеть недостижима";
    case WSAENETRESET: return "WSAENETRESET: сеть разорвала соединение";
    case WSAECONNABORTED: return "WSAECONNABORTED: программный отказ связи";
    case WSAECONNRESET: return "WSAECONNRESET: связь разорвана партнёром";
    case WSAENOBUFS: return "WSAENOBUFS: не хватает памяти для буферов";
    case WSAEISCONN: return "WSAEISCONN: сокет уже подключён";
    case WSAENOTCONN: return "WSAENOTCONN: сокет не подключён";
    case WSAESHUTDOWN: return "WSAESHUTDOWN: нельзя выполнить после завершения работы";
    case WSAETIMEDOUT: return "WSAETIMEDOUT: закончился интервал ожидания";
    case WSAECONNREFUSED: return "WSAECONNREFUSED: соединение отклонено";
    case WSAEHOSTDOWN: return "WSAEHOSTDOWN: хост неработоспособен";
    case WSAEHOSTUNREACH: return "WSAEHOSTUNREACH: нет маршрута к хосту";
    case WSASYSNOTREADY: return "WSASYSNOTREADY: сеть недоступна";
    case WSAVERNOTSUPPORTED: return "WSAVERNOTSUPPORTED: версия недоступна";
    case WSANOTINITIALISED: return "WSANOTINITIALISED: не выполнена инициализация Winsock2";
    case WSAHOST_NOT_FOUND: return "WSAHOST_NOT_FOUND: хост не найден";
    case WSATRY_AGAIN: return "WSATRY_AGAIN: хост не найден (попробуйте позже)";
    case WSANO_DATA: return "WSANO_DATA: нет записи требуемого типа";
    default: return "Ошибка Winsock2: " + std::to_string(code);
    }
}

std::string FormatError(const std::string& prefix, int code) {
    return prefix + " (" + ErrorText(code) + ")";
}

void Initialize() {
    WSADATA data;
    int rc = WSAStartup(MAKEWORD(2, 0), &data);
    if (rc != 0) throw ApiError(FormatError("WSAStartup:", rc));
}

void Cleanup() {
    WSACleanup();
}


// ---------------------------------------------------------------------------
// Вспомогательные функции
// ---------------------------------------------------------------------------

namespace {

const char TIMEOUT_FRAME[] = "TimeOut";        // передаётся с завершающим \0 (8 байт)
const std::size_t TIMEOUT_FRAME_LEN = sizeof(TIMEOUT_FRAME);
const char ERROR_FRAME[] = "ErrorInquiry";     // 12 символов, \0 может отсутствовать

// Отправка позывного на общий и на все интерфейсные широковещательные адреса.
void BroadcastCallsign(SOCKET s, const char* callsign, unsigned short port) {
    const int len = static_cast<int>(std::strlen(callsign)) + 1;

    SOCKADDR_IN remote;
    std::memset(&remote, 0, sizeof(remote));
    remote.sin_family = AF_INET;
    remote.sin_port = htons(port);
    remote.sin_addr.s_addr = INADDR_BROADCAST;
    sendto(s, callsign, len, 0, reinterpret_cast<sockaddr*>(&remote), sizeof(remote));

    INTERFACE_INFO interfaces[32] = {};
    DWORD dwSize = 0;
    if (WSAIoctl(s, SIO_GET_INTERFACE_LIST, nullptr, 0, interfaces,
        sizeof(interfaces), &dwSize, nullptr, nullptr) == 0) {
        const int count = static_cast<int>(dwSize / sizeof(INTERFACE_INFO));
        for (int i = 0; i < count; ++i) {
            if (!(interfaces[i].iiFlags & IFF_UP) ||
                !(interfaces[i].iiFlags & IFF_BROADCAST)) continue;
            const u_long address = interfaces[i].iiAddress.AddressIn.sin_addr.s_addr;
            const u_long mask = interfaces[i].iiNetmask.AddressIn.sin_addr.s_addr;
            remote.sin_addr.s_addr = address | ~mask;
            sendto(s, callsign, len, 0, reinterpret_cast<sockaddr*>(&remote), sizeof(remote));
        }
    }
}

// Ожидание правильного отклика в неблокирующем режиме.
bool WaitForCallsign(SOCKET s, const char* callsign, SOCKADDR_IN& from,
    DWORD timeoutMs, const volatile bool* cancel) {
    const ULONGLONG deadline = GetTickCount64() + timeoutMs;
    std::vector<char> buf(256, 0);

    while (GetTickCount64() < deadline) {
        if (cancel != nullptr && *cancel) return false;

        SOCKADDR_IN peer;
        std::memset(&peer, 0, sizeof(peer));
        int flen = sizeof(peer);
        const int n = recvfrom(s, buf.data(), static_cast<int>(buf.size()) - 1, 0,
            reinterpret_cast<sockaddr*>(&peer), &flen);

        if (n > 0) {
            buf[n] = '\0';
            if (std::strcmp(buf.data(), callsign) == 0) {
                from = peer;
                from.sin_family = AF_INET;
                return true;
            }
            // Чужой отклик игнорируется, ожидание продолжается.
            continue;
        }
        if (n == SOCKET_ERROR) {
            const int err = WSAGetLastError();
            // WSAECONNRESET: в Windows так приходит ICMP «порт недоступен»
            // после sendto на хост без сервера; WSAEMSGSIZE: слишком длинная
            // чужая дейтаграмма. Это не ошибка поиска - продолжаем ждать.
            if (err == WSAEWOULDBLOCK || err == WSAECONNRESET || err == WSAEMSGSIZE) {
                SleepEx(10, TRUE); // APC-очередь продолжает работать
                continue;
            }
            throw ApiError(FormatError("recvfrom:", err));
        }
    }
    return false;
}

void SetNonBlocking(SOCKET s, u_long mode) {
    if (ioctlsocket(s, FIONBIO, &mode) == SOCKET_ERROR)
        throw ApiError(FormatError("ioctlsocket:", WSAGetLastError()));
}

void SendAll(SOCKET s, const char* data, std::size_t len, const char* what) {
    std::size_t sent = 0;
    while (sent < len) {
        const int rc = send(s, data + sent, static_cast<int>(len - sent), 0);
        if (rc <= 0) throw ApiError(FormatError(what, WSAGetLastError()));
        sent += static_cast<std::size_t>(rc);
    }
}

// Оставшееся до крайнего срока время, мс (0 - срок истёк).
long RemainingMs(ULONGLONG deadline) {
    const ULONGLONG now = GetTickCount64();
    return now >= deadline ? 0L : static_cast<long>(deadline - now);
}

// Ожидание готовности сокета к чтению не дольше timeoutMs.
// Благодаря этому параметр timeoutMs функций API действительно соблюдается
// (не зависит от SO_RCVTIMEO, установленного при подключении).
bool WaitReadable(SOCKET s, long timeoutMs) {
    fd_set readSet;
    FD_ZERO(&readSet);
    FD_SET(s, &readSet);
    timeval tv;
    tv.tv_sec = timeoutMs / 1000;
    tv.tv_usec = (timeoutMs % 1000) * 1000;
    const int rc = select(0, &readSet, nullptr, nullptr, &tv);
    if (rc == SOCKET_ERROR) throw ApiError(FormatError("select:", WSAGetLastError()));
    return rc > 0;
}

// Подсмотреть (без извлечения из буфера) до len байт, ожидая не дольше timeoutMs.
// Возвращает число доступных байт (0 - данных нет или соединение закрыто).
std::size_t PeekBytes(SOCKET s, char* buffer, std::size_t len, long timeoutMs) {
    const ULONGLONG deadline = GetTickCount64() + static_cast<ULONGLONG>(timeoutMs);
    int rc = 0;
    do {
        if (!WaitReadable(s, RemainingMs(deadline))) break;
        rc = recv(s, buffer, static_cast<int>(len), MSG_PEEK);
        if (rc <= 0) return 0;
        if (static_cast<std::size_t>(rc) >= len) break;
        SleepEx(5, TRUE); // часть кадра ещё в пути
    } while (RemainingMs(deadline) > 0);
    return rc > 0 ? static_cast<std::size_t>(rc) : 0;
}

// Извлечь из буфера ровно len байт, которые уже были подсмотрены.
void DiscardBytes(SOCKET s, std::size_t len) {
    std::vector<char> tmp(len);
    std::size_t total = 0;
    while (total < len) {
        const int rc = recv(s, tmp.data() + total, static_cast<int>(len - total), 0);
        if (rc <= 0) return;
        total += static_cast<std::size_t>(rc);
    }
}

// Если принятые байты являются началом кадра TimeOut\0, проверить, не пришло ли
// его продолжение. Нужно, когда ожидаемый ответ короче 8 байт: иначе часть кадра
// TimeOut была бы ошибочно принята за данные сервиса.
void CheckTimeoutTail(SOCKET s, const char* received, std::size_t len) {
    if (len == 0 || len >= TIMEOUT_FRAME_LEN) return;
    if (std::memcmp(received, TIMEOUT_FRAME, len) != 0) return;

    const std::size_t rest = TIMEOUT_FRAME_LEN - len;
    char tail[TIMEOUT_FRAME_LEN] = {};
    if (PeekBytes(s, tail, rest, 300) == rest &&
        std::memcmp(tail, TIMEOUT_FRAME + len, rest) == 0) {
        DiscardBytes(s, rest);
        throw ServerError("TimeOut: превышено максимальное время работы сервиса");
    }
}

// Чтение ровно len байт не дольше timeoutMs.
std::size_t ReceiveExact(SOCKET s, char* buffer, std::size_t len, int timeoutMs) {
    const ULONGLONG deadline = GetTickCount64() + static_cast<ULONGLONG>(timeoutMs);
    std::size_t total = 0;
    while (total < len) {
        if (!WaitReadable(s, RemainingMs(deadline)))
            throw ApiError("Таймаут ожидания ответа сервера");
        const int rc = recv(s, buffer + total, static_cast<int>(len - total), 0);
        if (rc == 0) {
            // Сервер может закрыть соединение, отправив диагностический кадр
            // вместо ожидаемых данных (например, TimeOut\0).
            if (total >= TIMEOUT_FRAME_LEN && std::memcmp(buffer, TIMEOUT_FRAME, TIMEOUT_FRAME_LEN) == 0)
                throw ServerError("TimeOut: превышено максимальное время работы сервиса");
            if (total >= 12 && std::memcmp(buffer, ERROR_FRAME, 12) == 0)
                throw ServerError("ErrorInquiry: неверный запрос");
            throw ServerError("Сервер разорвал соединение");
        }
        if (rc == SOCKET_ERROR) {
            const int err = WSAGetLastError();
            if (err == WSAEINTR) continue;
            if (err == WSAETIMEDOUT) throw ApiError("Таймаут приёма ответа сервера");
            throw ApiError(FormatError("recv:", err));
        }
        total += static_cast<std::size_t>(rc);
    }
    return total;
}

// Чтение нуль-терминированной строки не дольше timeoutMs.
// Если сервер отправил ErrorInquiry без завершающего нуля и закрыл сокет,
// функция возвращает собранную строку - вызывающий код её распознаёт.
std::string ReceiveString(SOCKET s, std::size_t maxLen, int timeoutMs) {
    const ULONGLONG deadline = GetTickCount64() + static_cast<ULONGLONG>(timeoutMs);
    std::string result;
    while (result.size() < maxLen) {
        if (!WaitReadable(s, RemainingMs(deadline)))
            throw ApiError("Таймаут ожидания строкового ответа сервера");
        char ch = 0;
        const int rc = recv(s, &ch, 1, 0);
        if (rc == 0) return result; // сервер закрыл соединение
        if (rc == SOCKET_ERROR) {
            const int err = WSAGetLastError();
            if (err == WSAEINTR) continue;
            if (err == WSAECONNRESET) return result;
            if (err == WSAETIMEDOUT) throw ApiError("Таймаут приёма строкового ответа");
            throw ApiError(FormatError("recv:", err));
        }
        if (ch == '\0') return result;
        result.push_back(ch);
    }
    throw ServerError("Слишком длинный ответ сервера");
}

void CheckProtocolError(const std::string& reply) {
    if (reply == ERROR_FRAME) throw ServerError("ErrorInquiry: неверный запрос");
    if (reply == TIMEOUT_FRAME) throw ServerError("TimeOut: превышено максимальное время работы сервиса");
}

} // anonymous namespace

// ---------------------------------------------------------------------------
// Обнаружение сервера
// ---------------------------------------------------------------------------

bool GetServer(const char* callsign, unsigned short port, SOCKADDR_IN& serverAddr,
    DWORD timeoutMs, const volatile bool* cancel) {
    if (callsign == nullptr || callsign[0] == '\0')
        throw ApiError("Позывной сервера не задан");

    SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (s == INVALID_SOCKET) throw ApiError(FormatError("socket:", WSAGetLastError()));

    bool found = false;
    try {
        int broadcast = 1;
        if (setsockopt(s, SOL_SOCKET, SO_BROADCAST,
            reinterpret_cast<const char*>(&broadcast), sizeof(broadcast)) == SOCKET_ERROR)
            throw ApiError(FormatError("setsockopt(SO_BROADCAST):", WSAGetLastError()));

        // Устранение недостатка функции GetServer из работы № 4 (п. 7.5.5):
        // сокет переводится в неблокирующий режим (раздел 6.9 пособия).
        SetNonBlocking(s, 1);

        BroadcastCallsign(s, callsign, port);
        found = WaitForCallsign(s, callsign, serverAddr, timeoutMs, cancel);
    }
    catch (...) {
        closesocket(s);
        throw;
    }
    closesocket(s);
    return found;
}

bool GetServerByName(const char* hostName, unsigned short port, SOCKADDR_IN& serverAddr,
    const char* callsign, DWORD timeoutMs) {
    if (hostName == nullptr || hostName[0] == '\0')
        throw ApiError("Имя сервера не задано");

    hostent* host = gethostbyname(hostName);
    if (host == nullptr || host->h_addr_list[0] == nullptr)
        throw ApiError(FormatError("gethostbyname:", WSAGetLastError()));

    SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (s == INVALID_SOCKET) throw ApiError(FormatError("socket:", WSAGetLastError()));

    bool found = false;
    try {
        SetNonBlocking(s, 1);

        SOCKADDR_IN remote;
        std::memset(&remote, 0, sizeof(remote));
        remote.sin_family = AF_INET;
        remote.sin_port = htons(port);
        std::memcpy(&remote.sin_addr.s_addr, host->h_addr_list[0], sizeof(u_long));

        const char* call = (callsign != nullptr) ? callsign : DEFAULT_CALLSIGN;
        const int len = static_cast<int>(std::strlen(call)) + 1;
        if (sendto(s, call, len, 0, reinterpret_cast<sockaddr*>(&remote),
            sizeof(remote)) == SOCKET_ERROR)
            throw ApiError(FormatError("sendto:", WSAGetLastError()));

        found = WaitForCallsign(s, call, serverAddr, timeoutMs, nullptr);
        if (found) serverAddr.sin_port = htons(port);
    }
    catch (...) {
        closesocket(s);
        throw;
    }
    closesocket(s);
    return found;
}

// ---------------------------------------------------------------------------
// Подключение
// ---------------------------------------------------------------------------

void SetSocketTimeouts(SOCKET s, int timeoutMs) {
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO,
        reinterpret_cast<const char*>(&timeoutMs), sizeof(timeoutMs));
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO,
        reinterpret_cast<const char*>(&timeoutMs), sizeof(timeoutMs));
}

SOCKET Connect(const SOCKADDR_IN& serverAddr, DWORD timeoutMs, int retries) {
    const int attempts = std::max(1, retries);
    for (int attempt = 1; attempt <= attempts; ++attempt) {
        SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
        if (s == INVALID_SOCKET)
            throw ApiError(FormatError("socket:", WSAGetLastError()));

        SetSocketTimeouts(s, static_cast<int>(timeoutMs));
        if (connect(s, reinterpret_cast<const sockaddr*>(&serverAddr),
            sizeof(serverAddr)) == 0)
            return s;

        const int err = WSAGetLastError();
        closesocket(s);
        if ((err == WSAECONNREFUSED || err == WSAETIMEDOUT ||
            err == WSAEHOSTUNREACH || err == WSAENETUNREACH) && attempt < attempts) {
            Sleep(300);
            continue;
        }
        throw ApiError("Не удалось подключиться к серверу: " + ErrorText(err));
    }
    throw ApiError("Не удалось подключиться к серверу");
}

SOCKET DiscoverAndConnect(const char* callsign, unsigned short port,
    DWORD discoveryMs, DWORD connectTimeoutMs, int retries, SOCKADDR_IN* found) {
    SOCKADDR_IN serverAddr;
    std::memset(&serverAddr, 0, sizeof(serverAddr));
    if (!GetServer(callsign, port, serverAddr, discoveryMs))
        throw ApiError("Сервер с позывным '" + std::string(callsign) +
            "' не найден по широковещательному запросу");
    serverAddr.sin_port = htons(port);
    if (found != nullptr) *found = serverAddr;
    return Connect(serverAddr, connectTimeoutMs, retries);
}

// ---------------------------------------------------------------------------
// Обмен по протоколу сервисов
// ---------------------------------------------------------------------------

std::string RequestService(SOCKET s, const char* serviceCode, int timeoutMs) {
    if (serviceCode == nullptr || serviceCode[0] == '\0')
        throw ApiError("Код сервиса не задан");
    SendAll(s, serviceCode, std::strlen(serviceCode) + 1, "send(запрос):");
    std::string greeting = ReceiveString(s, 64, timeoutMs);
    CheckProtocolError(greeting);
    if (greeting.empty()) throw ServerError("Сервер не подтвердил запрос");
    if (greeting != serviceCode)
        throw ServerError("Сервер вернул неизвестное подтверждение: " + greeting);
    return greeting;
}

void SendEcho(SOCKET s, const void* data, std::size_t len) {
    if (len == 0) return;
    SendAll(s, static_cast<const char*>(data), len, "send(echo):");
}

std::size_t ReceiveEcho(SOCKET s, void* buffer, std::size_t expected, int timeoutMs) {
    if (expected == 0) return 0;
    char* out = static_cast<char*>(buffer);
    ReceiveExact(s, out, expected, timeoutMs);
    if (expected >= TIMEOUT_FRAME_LEN && std::memcmp(out, TIMEOUT_FRAME, TIMEOUT_FRAME_LEN) == 0)
        throw ServerError("TimeOut: превышено максимальное время работы сервиса");
    CheckTimeoutTail(s, out, expected); // ответ короче 8 байт
    return expected;
}

std::string GetTime(SOCKET s, int timeoutMs) {
    const char request[] = "time";
    SendAll(s, request, sizeof(request), "send(time):");
    const std::string reply = ReceiveString(s, 64, timeoutMs);
    CheckProtocolError(reply);
    if (reply.empty()) throw ServerError("Сервер разорвал соединение");
    return reply;
}

int GetRand(SOCKET s, int timeoutMs) {
    const char request[] = "rand";
    SendAll(s, request, sizeof(request), "send(rand):");

    char raw[4] = {};
    ReceiveExact(s, raw, sizeof(raw), timeoutMs);
    // Если 4 байта совпали с "Time", продолжение кадра TimeOut\0 только
    // подсматривается: при настоящем случайном числе поток не сбивается.
    CheckTimeoutTail(s, raw, sizeof(raw));

    int value = 0;
    std::memcpy(&value, raw, sizeof(value)); // формат Intel (little-endian)
    return value;
}

// ---------------------------------------------------------------------------
// Функции для тестирования протокола
// ---------------------------------------------------------------------------

void SendRaw(SOCKET s, const void* data, std::size_t len) {
    if (len == 0) return;
    SendAll(s, static_cast<const char*>(data), len, "send(raw):");
}

std::string ReadDiagnostic(SOCKET s, int timeoutMs) {
    return ReceiveString(s, 64, timeoutMs);
}

bool WaitClosedByServer(SOCKET s, int timeoutMs) {
    const ULONGLONG deadline = GetTickCount64() + static_cast<ULONGLONG>(timeoutMs);
    char buf[256];
    while (true) {
        if (!WaitReadable(s, RemainingMs(deadline))) return false;
        const int rc = recv(s, buf, sizeof(buf), 0);
        if (rc == 0) return true;
        if (rc == SOCKET_ERROR) {
            const int err = WSAGetLastError();
            if (err == WSAECONNRESET || err == WSAECONNABORTED) return true;
            if (err == WSAEINTR) continue;
            throw ApiError(FormatError("recv:", err));
        }
        // пришедшие данные отбрасываются
    }
}

void Finish(SOCKET s) {
    if (s != INVALID_SOCKET) shutdown(s, SD_SEND);
}

void Close(SOCKET& s) {
    if (s != INVALID_SOCKET) {
        closesocket(s);
        s = INVALID_SOCKET;
    }
}

} // namespace ClientAPI
