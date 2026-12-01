#pragma once
#include "ClientAPI/ClientAPI.h"
#include <iostream>
#include <cstdlib>
#include <cstring>
#include <string>

// Общие параметры командной строки тестовых клиентов.
struct ClientOptions {
    std::string callsign = ClientAPI::DEFAULT_CALLSIGN;
    unsigned short port = ClientAPI::DEFAULT_PORT;
    int count = 5;
    int intervalMs = 200;
    DWORD discoveryMs = 2000;
    bool badRequest = false;
    bool timeoutTest = false;
    bool help = false;
};

inline void PrintClientUsage(const char* program) {
    std::cout << "Использование: " << program << " [опции]\n"
        << "  --call <позывной>   позывной сервера (по умолчанию Hello)\n"
        << "  --port <порт>       TCP/UDP-порт сервера (по умолчанию 2000)\n"
        << "  --count <N>         число успешных запросов (по умолчанию 5)\n"
        << "  --interval <мс>     пауза между запросами (по умолчанию 200)\n"
        << "  --bad               отправить некорректный код запроса\n"
        << "  --timeout-test      обмен до срабатывания таймера сервера\n"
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
        else if (arg == "--port") opt.port = static_cast<unsigned short>(std::atoi(next().c_str()));
        else if (arg == "--count") opt.count = std::atoi(next().c_str());
        else if (arg == "--interval") opt.intervalMs = std::atoi(next().c_str());
        else if (arg == "--bad") opt.badRequest = true;
        else if (arg == "--timeout-test") opt.timeoutTest = true;
        else if (arg == "--help" || arg == "-h") opt.help = true;
        else throw ClientAPI::ApiError("Неизвестная опция: " + arg);
    }
    if (opt.port == 0) throw ClientAPI::ApiError("Некорректный номер порта");
    if (opt.count < 1) opt.count = 1;
    if (opt.intervalMs < 0) opt.intervalMs = 0;
    return opt;
}

// Обработка некорректного запроса: сервер должен ответить ErrorInquiry.
inline bool RunBadRequestTest(SOCKET s, const char* appName) {
    std::cout << "[" << appName << "] Некорректный запрос 'bogus'..." << std::endl;
    try {
        ClientAPI::RequestService(s, "bogus");
    }
    catch (const ClientAPI::ServerError& error) {
        const std::string text = error.what();
        if (text.find("ErrorInquiry") != std::string::npos) {
            std::cout << "[" << appName << "] Получен ожидаемый отказ: " << text << std::endl;
            return true;
        }
        std::cerr << "[" << appName << "] Неожиданная ошибка сервера: " << text << std::endl;
        return false;
    }
    std::cerr << "[" << appName << "] Сервер принял некорректный запрос!" << std::endl;
    return false;
}
