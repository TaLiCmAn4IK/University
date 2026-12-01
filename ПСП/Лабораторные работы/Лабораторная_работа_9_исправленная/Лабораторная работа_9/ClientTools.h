#pragma once
#include "ClientAPI/ClientAPI.h"
#include <atomic>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <iostream>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

// Общая часть тестовых клиентов ClientEcho, ClientTime, ClientRand
// (лабораторная работа № 9, задание 3). Вся работа с сетью - через ClientAPI.

// ---------------------------------------------------------------------------
// Параметры командной строки
// ---------------------------------------------------------------------------

struct ClientOptions {
    std::string callsign = ClientAPI::DEFAULT_CALLSIGN;
    std::string host;               // пусто - поиск широковещательным позывным
    unsigned short port = ClientAPI::DEFAULT_PORT;
    int count = 5;
    int intervalMs = 200;
    int maxSeconds = 360;           // предел ожидания в режиме --timeout-test
    int parallel = 0;               // число одновременных клиентов
    DWORD discoveryMs = 2000;
    bool badRequest = false;
    bool silent = false;
    bool wrongSequence = false;
    bool timeoutTest = false;
    bool help = false;
};

inline void PrintClientUsage(const char* program) {
    std::cout << "Использование: " << program << " [опции]\n"
        << "  --call <позывной>   позывной сервера (по умолчанию Hello)\n"
        << "  --host <имя>        искать сервер по DNS/NetBIOS-имени, а не широковещательно\n"
        << "  --port <порт>       TCP/UDP-порт сервера (по умолчанию 2000)\n"
        << "  --count <N>         число запросов в обычном режиме (по умолчанию 5)\n"
        << "  --interval <мс>     пауза между запросами (по умолчанию 200)\n"
        << "Режимы тестирования (по умолчанию - корректный обмен):\n"
        << "  --bad               некорректный код запроса (ожидается ErrorInquiry)\n"
        << "  --silent            подключиться и молчать (ожидается ErrorInquiry через 5 с)\n"
        << "  --wrong-seq         после запуска сервиса отправить неверную последовательность\n"
        << "                      (ожидается закрытие соединения сервером; не для echo)\n"
        << "  --timeout-test      обмен до срабатывания таймера сервера (ожидается TimeOut)\n"
        << "  --max <сек>         предел ожидания для --timeout-test (по умолчанию 360)\n"
        << "  --parallel <N>      N клиентов одновременно, каждый выполняет обычный обмен\n"
        << "  --help              показать эту справку\n";
}

inline ClientOptions ParseClientOptions(int argc, char* argv[]) {
    ClientOptions opt;
    for (int i = 1; i < argc; ++i) {
        const std::string arg = argv[i];
        auto next = [&]() -> std::string {
            if (i + 1 >= argc) throw ClientAPI::ApiError("Не задано значение для " + arg);
            return argv[++i];
        };
        if (arg == "--call") opt.callsign = next();
        else if (arg == "--host") opt.host = next();
        else if (arg == "--port") opt.port = static_cast<unsigned short>(std::atoi(next().c_str()));
        else if (arg == "--count") opt.count = std::atoi(next().c_str());
        else if (arg == "--interval") opt.intervalMs = std::atoi(next().c_str());
        else if (arg == "--max") opt.maxSeconds = std::atoi(next().c_str());
        else if (arg == "--parallel") opt.parallel = std::atoi(next().c_str());
        else if (arg == "--bad") opt.badRequest = true;
        else if (arg == "--silent") opt.silent = true;
        else if (arg == "--wrong-seq") opt.wrongSequence = true;
        else if (arg == "--timeout-test") opt.timeoutTest = true;
        else if (arg == "--help" || arg == "-h") opt.help = true;
        else throw ClientAPI::ApiError("Неизвестная опция: " + arg);
    }
    if (opt.port == 0) throw ClientAPI::ApiError("Некорректный номер порта");
    if (opt.count < 1) opt.count = 1;
    if (opt.intervalMs < 0) opt.intervalMs = 0;
    if (opt.maxSeconds < 1) opt.maxSeconds = 1;
    if (opt.parallel < 0) opt.parallel = 0;
    const int modes = (opt.badRequest ? 1 : 0) + (opt.silent ? 1 : 0) +
        (opt.wrongSequence ? 1 : 0) + (opt.timeoutTest ? 1 : 0) + (opt.parallel > 0 ? 1 : 0);
    if (modes > 1) throw ClientAPI::ApiError("Можно указать только один режим тестирования");
    return opt;
}

// ---------------------------------------------------------------------------
// Вспомогательные средства
// ---------------------------------------------------------------------------

// Вывод из нескольких потоков без перемешивания строк.
inline void Log(const std::string& app, const std::string& text, bool error = false) {
    static std::mutex mutex;
    std::lock_guard<std::mutex> lock(mutex);
    (error ? std::cerr : std::cout) << "[" << app << "] " << text << std::endl;
}

// Закрытие сокета при любом выходе из области видимости (в т. ч. по исключению).
class SocketGuard {
public:
    explicit SocketGuard(SOCKET s) : s_(s) {}
    ~SocketGuard() { ClientAPI::Close(s_); }
    SocketGuard(const SocketGuard&) = delete;
    SocketGuard& operator=(const SocketGuard&) = delete;
    SOCKET get() const { return s_; }
private:
    SOCKET s_;
};

// WSAStartup / WSACleanup по принципу RAII.
class WinsockGuard {
public:
    WinsockGuard() { ClientAPI::Initialize(); }
    ~WinsockGuard() { ClientAPI::Cleanup(); }
    WinsockGuard(const WinsockGuard&) = delete;
    WinsockGuard& operator=(const WinsockGuard&) = delete;
};

inline bool Contains(const std::string& text, const char* what) {
    return text.find(what) != std::string::npos;
}

// ---------------------------------------------------------------------------
// Описание тестируемого сервиса
// ---------------------------------------------------------------------------

struct ServiceTest {
    const char* app;      // имя программы для вывода
    const char* service;  // код сервиса: echo / time / rand
    bool supportsWrongSequence;
    // Один обмен с сервисом. clientId - номер клиента (для --parallel),
    // n - номер обмена. Возвращает false, если ответ некорректен.
    // Протокольные ошибки сервера (TimeOut и др.) - исключение ServerError.
    std::function<bool(SOCKET s, int clientId, int n, bool verbose)> exchange;
};

// ---------------------------------------------------------------------------
// Сценарии тестирования
// ---------------------------------------------------------------------------

// Корректный обмен: count запросов, затем корректное завершение.
inline bool RunNormal(const ServiceTest& t, const ClientOptions& opt,
    const SOCKADDR_IN& server, int clientId, bool verbose) {
    const std::string app = clientId > 0
        ? std::string(t.app) + "#" + std::to_string(clientId) : std::string(t.app);
    try {
        SocketGuard s(ClientAPI::Connect(server, 3000, 5));
        const std::string name = ClientAPI::RequestService(s.get(), t.service);
        Log(app, "Сервис '" + name + "' запущен");
        for (int i = 1; i <= opt.count; ++i) {
            if (!t.exchange(s.get(), clientId, i, verbose)) return false;
            if (i < opt.count) Sleep(opt.intervalMs);
        }
        ClientAPI::Finish(s.get());
        return true;
    }
    catch (const std::exception& error) {
        Log(app, error.what(), true);
        return false;
    }
}

// Некорректный код запроса: сервер должен ответить ErrorInquiry.
inline bool RunBadRequestTest(const ServiceTest& t, const SOCKADDR_IN& server) {
    SocketGuard s(ClientAPI::Connect(server, 3000, 5));
    Log(t.app, "Некорректный запрос 'bogus'...");
    try {
        ClientAPI::RequestService(s.get(), "bogus");
    }
    catch (const ClientAPI::ServerError& error) {
        if (Contains(error.what(), "ErrorInquiry")) {
            Log(t.app, std::string("Получен ожидаемый отказ: ") + error.what());
            return true;
        }
        Log(t.app, std::string("Неожиданная ошибка сервера: ") + error.what(), true);
        return false;
    }
    Log(t.app, "Сервер принял некорректный запрос!", true);
    return false;
}

// Клиент молчит: через 5 с сервер должен ответить ErrorInquiry и разорвать соединение.
inline bool RunSilenceTest(const ServiceTest& t, const SOCKADDR_IN& server) {
    SocketGuard s(ClientAPI::Connect(server, 3000, 5));
    Log(t.app, "Подключение без запроса, ожидание реакции сервера (до 10 с)...");
    const ULONGLONG start = GetTickCount64();
    const std::string reply = ClientAPI::ReadDiagnostic(s.get(), 10000);
    const double seconds = static_cast<double>(GetTickCount64() - start) / 1000.0;
    std::ostringstream info;
    info.precision(1);
    info << std::fixed << "Через " << seconds << " с получено: '" << reply << "'";
    Log(t.app, info.str());
    if (reply == "ErrorInquiry") return true;
    Log(t.app, "Ожидался ответ ErrorInquiry", true);
    return false;
}

// Неверная последовательность внутри сервиса: сервер должен завершить сервис.
inline bool RunWrongSequenceTest(const ServiceTest& t, const SOCKADDR_IN& server) {
    if (!t.supportsWrongSequence) {
        Log(t.app, "Сервис echo принимает любые данные - тест неверной последовательности неприменим");
        return true;
    }
    SocketGuard s(ClientAPI::Connect(server, 3000, 5));
    const std::string name = ClientAPI::RequestService(s.get(), t.service);
    Log(t.app, "Сервис '" + name + "' запущен, корректный запрос...");
    if (!t.exchange(s.get(), 0, 1, true)) return false;

    const char wrong[] = "xxxx";
    Log(t.app, "Отправка неверной последовательности 'xxxx'...");
    ClientAPI::SendRaw(s.get(), wrong, sizeof(wrong));
    if (ClientAPI::WaitClosedByServer(s.get(), 5000)) {
        Log(t.app, "Сервер завершил сервис и закрыл соединение - ожидаемо");
        return true;
    }
    Log(t.app, "Сервер не закрыл соединение после неверной последовательности", true);
    return false;
}

// Обмен до срабатывания таймера сервера: ожидается TimeOut.
inline bool RunTimeoutTest(const ServiceTest& t, const ClientOptions& opt,
    const SOCKADDR_IN& server) {
    SocketGuard s(ClientAPI::Connect(server, 3000, 5));
    const std::string name = ClientAPI::RequestService(s.get(), t.service);
    Log(t.app, "Сервис '" + name + "' запущен, обмен до срабатывания таймера сервера...");

    const ULONGLONG start = GetTickCount64();
    const ULONGLONG deadline = start + static_cast<ULONGLONG>(opt.maxSeconds) * 1000ULL;
    int done = 0;
    for (int i = 1; GetTickCount64() < deadline; ++i) {
        try {
            if (!t.exchange(s.get(), 0, i, false)) return false;
            done = i;
            if (i % 50 == 0)
                Log(t.app, "Выполнено обменов: " + std::to_string(i));
        }
        catch (const ClientAPI::ServerError& error) {
            const unsigned long long seconds = (GetTickCount64() - start) / 1000ULL;
            Log(t.app, std::string(error.what()) + " (обменов: " + std::to_string(done) +
                ", время сервиса: " + std::to_string(seconds) + " с)");
            return Contains(error.what(), "TimeOut");
        }
        Sleep(opt.intervalMs);
    }
    Log(t.app, "TimeOut не получен за " + std::to_string(opt.maxSeconds) + " с", true);
    return false;
}

// Несколько клиентов одновременно (проверка параллельной работы сервера).
inline bool RunParallelTest(const ServiceTest& t, const ClientOptions& opt,
    const SOCKADDR_IN& server) {
    Log(t.app, "Запуск " + std::to_string(opt.parallel) + " клиентов одновременно...");
    std::atomic<int> passed{ 0 };
    std::vector<std::thread> threads;
    const ULONGLONG start = GetTickCount64();
    for (int id = 1; id <= opt.parallel; ++id) {
        threads.emplace_back([&, id]() {
            if (RunNormal(t, opt, server, id, false)) ++passed;
        });
    }
    for (auto& th : threads) th.join();
    const unsigned long long ms = GetTickCount64() - start;
    Log(t.app, "Успешно: " + std::to_string(passed.load()) + " из " +
        std::to_string(opt.parallel) + ", общее время " + std::to_string(ms) + " мс");
    return passed.load() == opt.parallel;
}

// ---------------------------------------------------------------------------
// Точка входа тестового клиента
// ---------------------------------------------------------------------------

inline int RunClient(int argc, char* argv[], const ServiceTest& t) {
    SetConsoleCP(65001);
    SetConsoleOutputCP(65001);

    try {
        const ClientOptions opt = ParseClientOptions(argc, argv);
        if (opt.help) {
            PrintClientUsage(argv[0]);
            return 0;
        }

        WinsockGuard winsock;

        SOCKADDR_IN server;
        std::memset(&server, 0, sizeof(server));
        bool found = false;
        if (opt.host.empty()) {
            found = ClientAPI::GetServer(opt.callsign.c_str(), opt.port, server, opt.discoveryMs);
            if (!found) throw ClientAPI::ApiError("Сервер с позывным '" + opt.callsign +
                "' не найден по широковещательному запросу");
        }
        else {
            found = ClientAPI::GetServerByName(opt.host.c_str(), opt.port, server,
                opt.callsign.c_str(), opt.discoveryMs);
            if (!found) throw ClientAPI::ApiError("Сервер '" + opt.host +
                "' не ответил позывным '" + opt.callsign + "'");
        }
        server.sin_port = htons(opt.port);
        Log(t.app, std::string("Сервер: ") + inet_ntoa(server.sin_addr) + ":" +
            std::to_string(ntohs(server.sin_port)));

        bool ok = false;
        if (opt.badRequest) ok = RunBadRequestTest(t, server);
        else if (opt.silent) ok = RunSilenceTest(t, server);
        else if (opt.wrongSequence) ok = RunWrongSequenceTest(t, server);
        else if (opt.timeoutTest) ok = RunTimeoutTest(t, opt, server);
        else if (opt.parallel > 0) ok = RunParallelTest(t, opt, server);
        else ok = RunNormal(t, opt, server, 0, true);

        Log(t.app, ok ? "тест пройден" : "тест не пройден", !ok);
        return ok ? 0 : 1;
    }
    catch (const std::exception& error) {
        Log(t.app, std::string("Ошибка: ") + error.what(), true);
        return 1;
    }
}
