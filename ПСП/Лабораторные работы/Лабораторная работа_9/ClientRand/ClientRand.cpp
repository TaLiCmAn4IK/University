// Клиент сервиса rand (лабораторная работа № 9, задание 3).
#include "../ClientTools.h"
#include <iostream>
#include <string>

int main(int argc, char* argv[]) {
    SetConsoleCP(65001);
    SetConsoleOutputCP(65001);

    try {
        const ClientOptions opt = ParseClientOptions(argc, argv);
        if (opt.help) {
            PrintClientUsage(argv[0]);
            return 0;
        }

        ClientAPI::Initialize();
        SOCKADDR_IN found;
        std::memset(&found, 0, sizeof(found));
        SOCKET s = ClientAPI::DiscoverAndConnect(opt.callsign.c_str(), opt.port,
            opt.discoveryMs, 3000, 5, &found);
        std::cout << "[ClientRand] Сервер: " << inet_ntoa(found.sin_addr)
            << ":" << ntohs(found.sin_port) << std::endl;

        bool ok = true;
        if (opt.badRequest) {
            ok = RunBadRequestTest(s, "ClientRand");
        }
        else {
            const std::string service = ClientAPI::RequestService(s, "rand");
            std::cout << "[ClientRand] Сервис '" << service << "' запущен" << std::endl;

            if (opt.timeoutTest) {
                const ULONGLONG deadline = GetTickCount64() + 6 * 60 * 1000ULL;
                for (int i = 1; GetTickCount64() < deadline; ++i) {
                    try {
                        const int value = ClientAPI::GetRand(s, 5000);
                        if (i % 20 == 0)
                            std::cout << "[ClientRand] Ответов до таймаута: " << i
                                << " (последнее число " << value << ")" << std::endl;
                    }
                    catch (const ClientAPI::ServerError& error) {
                        std::cout << "[ClientRand] " << error.what() << std::endl;
                        ok = (std::string(error.what()).find("TimeOut") != std::string::npos);
                        break;
                    }
                    Sleep(opt.intervalMs);
                }
            }
            else {
                for (int i = 0; i < opt.count; ++i) {
                    try {
                        const int value = ClientAPI::GetRand(s, 5000);
                        std::cout << "[ClientRand] Случайное число: " << value << std::endl;
                    }
                    catch (const ClientAPI::ServerError& error) {
                        std::cerr << "[ClientRand] " << error.what() << std::endl;
                        ok = false;
                        break;
                    }
                    if (i + 1 < opt.count) Sleep(opt.intervalMs);
                }
            }
            ClientAPI::Finish(s);
        }

        ClientAPI::Close(s);
        ClientAPI::Cleanup();
        std::cout << "[ClientRand] " << (ok ? "тест пройден" : "тест не пройден") << std::endl;
        return ok ? 0 : 1;
    }
    catch (const std::exception& error) {
        std::cerr << "[ClientRand] Ошибка: " << error.what() << std::endl;
        return 1;
    }
}
