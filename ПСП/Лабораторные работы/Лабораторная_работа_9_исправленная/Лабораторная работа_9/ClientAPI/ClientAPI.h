#pragma once
#define _WINSOCK_DEPRECATED_NO_WARNINGS
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <string>
#include <stdexcept>
#include <cstddef>

#pragma comment(lib, "WS2_32.lib")

// API клиента параллельного сервера ConcurrentServer.
// Спецификация протокола: PROTOCOL.md (задание 1, раздел 7.10.3).
namespace ClientAPI {

extern const char* DEFAULT_CALLSIGN;      // "Hello"
extern const unsigned short DEFAULT_PORT; // 2000

// Ошибка вызова API / системы.
class ApiError : public std::runtime_error {
public:
    explicit ApiError(const std::string& message) : std::runtime_error(message) {}
};

// Протокольная ошибка сервера (ErrorInquiry, TimeOut, обрыв соединения).
class ServerError : public ApiError {
public:
    explicit ServerError(const std::string& message) : ApiError(message) {}
};

// Расшифровка кода ошибки Winsock2.
std::string ErrorText(int code);
std::string FormatError(const std::string& prefix, int code);

// Инициализация / завершение работы Winsock2.
void Initialize();
void Cleanup();

// Задание 2 (доработка GetServer из работы № 4, примечание 7.5.5).
// Неблокирующий поиск сервера по позывному через широковещательные адреса.
// timeoutMs  - максимальное время поиска;
// cancel     - необязательный флаг досрочного прерывания;
// возвращает true, если найден сервер с совпадающим позывным.
bool GetServer(const char* callsign, unsigned short port, SOCKADDR_IN& serverAddr,
    DWORD timeoutMs = 2000, const volatile bool* cancel = nullptr);

// Поиск сервера по символическому (DNS/NetBIOS) имени.
// Возвращает false, если по этому адресу сервер не ответил позывным.
bool GetServerByName(const char* hostName, unsigned short port, SOCKADDR_IN& serverAddr,
    const char* callsign = nullptr, DWORD timeoutMs = 2000);

// Подключение к найденному серверу с повторами (для режимов stop/wait).
SOCKET Connect(const SOCKADDR_IN& serverAddr, DWORD timeoutMs = 3000, int retries = 5);

// Обнаружение + подключение. Возвращает готовый TCP-сокет.
SOCKET DiscoverAndConnect(const char* callsign, unsigned short port,
    DWORD discoveryMs = 2000, DWORD connectTimeoutMs = 3000, int retries = 5,
    SOCKADDR_IN* found = nullptr);

// Установка таймаутов приёма/передачи на подключённом сокете.
void SetSocketTimeouts(SOCKET s, int timeoutMs);

// Отправка кода сервиса и чтение подтверждения. Возвращает имя сервиса.
// При ErrorInquiry / TimeOut выбрасывает ServerError.
std::string RequestService(SOCKET s, const char* serviceCode, int timeoutMs = 3000);

// Обмен данными сервиса echo (бинарно-безопасный).
void SendEcho(SOCKET s, const void* data, std::size_t len);
std::size_t ReceiveEcho(SOCKET s, void* buffer, std::size_t expected, int timeoutMs = 3000);

// Запросы сервисов time и rand.
std::string GetTime(SOCKET s, int timeoutMs = 3000);
int GetRand(SOCKET s, int timeoutMs = 3000);

// --- Функции для тестирования протокола (некорректное поведение клиента) ---

// Отправка произвольных байтов без проверки протокола.
void SendRaw(SOCKET s, const void* data, std::size_t len);

// Ожидание диагностического сообщения сервера без отправки данных
// (например, ErrorInquiry, если клиент молчит). Возвращает принятую строку
// (пустую, если сервер закрыл соединение молча).
std::string ReadDiagnostic(SOCKET s, int timeoutMs);

// Ожидание закрытия соединения сервером. Все пришедшие данные отбрасываются.
// true - сервер закрыл соединение в пределах timeoutMs.
bool WaitClosedByServer(SOCKET s, int timeoutMs);

// Корректное завершение сервиса (shutdown на запись) и закрытие сокета.
void Finish(SOCKET s);
void Close(SOCKET& s);

} // namespace ClientAPI
