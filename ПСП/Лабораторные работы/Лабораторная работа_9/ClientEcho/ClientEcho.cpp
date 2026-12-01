// Клиент сервиса echo (лабораторная работа № 9, задание 3).
#include "../ClientTools.h"
#include <iostream>
#include <string>
#include <vector>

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
        std::cout << "[ClientEcho] Сервер: " << inet_ntoa(found.sin_addr)
            << ":" << ntohs(found.sin_port) << std::endl;

        bool ok = true;
        if (opt.badRequest) {
            ok = RunBadRequestTest(s, "ClientEcho");
        }
        else {
            const std::string service = ClientAPI::RequestService(s, "echo");
            std::cout << "[ClientEcho] Сервис '" << service << "' запущен" << std::endl;

            if (opt.timeoutTest) {
                const ULONGLONG deadline = GetTickCount64() + 6 * 60 * 1000ULL;
                for (int i = 1; GetTickCount64() < deadline; ++i) {
                    const std::string message = "Timeout probe #" + std::to_string(i);
                    try {
                        ClientAPI::SendEcho(s, message.data(), message.size());
                        std::vector<char> answer(message.size() + 1, 0);
                        ClientAPI::ReceiveEcho(s, answer.data(), message.size(), 5000);
                        answer[message.size()] = '\0';
                        if (i % 20 == 0)
                            std::cout << "[ClientEcho] Ответов до таймаута: " << i << std::endl;
                    }
                    catch (const ClientAPI::ServerError& error) {
                        std::cout << "[ClientEcho] " << error.what() << std::endl;
                        ok = (std::string(error.what()).find("TimeOut") != std::string::npos);
                        break;
                    }
                    Sleep(opt.intervalMs);
                }
            }
            else {
                for (int i = 0; i < opt.count; ++i) {
                    const std::string message = "Msg #" + std::to_string(i + 1);
                    try {
                        ClientAPI::SendEcho(s, message.data(), message.size());
                        std::vector<char> answer(message.size() + 1, 0);
                        ClientAPI::ReceiveEcho(s, answer.data(), message.size(), 5000);
                        answer[message.size()] = '\0';
                        if (answer.data() != message) {
                            std::cerr << "[ClientEcho] Эхо не совпало: " << answer.data() << std::endl;
                            ok = false;
                            break;
                        }
                        std::cout << "[ClientEcho] " << answer.data() << std::endl;
                    }
                    catch (const ClientAPI::ServerError& error) {
                        std::cerr << "[ClientEcho] " << error.what() << std::endl;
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
        std::cout << "[ClientEcho] " << (ok ? "тест пройден" : "тест не пройден") << std::endl;
        return ok ? 0 : 1;
    }
    catch (const std::exception& error) {
        std::cerr << "[ClientEcho] Ошибка: " << error.what() << std::endl;
        return 1;
    }
}
