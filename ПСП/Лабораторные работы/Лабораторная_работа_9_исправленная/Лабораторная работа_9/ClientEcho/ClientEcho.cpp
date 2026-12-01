// Клиент сервиса echo (лабораторная работа № 9, задание 3).
#include "../ClientTools.h"
#include <string>
#include <vector>

namespace {

// Один обмен: отправить сообщение и сверить эхо.
bool EchoExchange(SOCKET s, int clientId, int n, bool verbose) {
    const std::string app = clientId > 0 ? "ClientEcho#" + std::to_string(clientId) : "ClientEcho";
    // Длина сообщений различна (в т. ч. короче 8 байт), чтобы проверить
    // распознавание кадра TimeOut при коротком ответе.
    const std::string message = (n % 3 == 0) ? "M" + std::to_string(n)
        : "Message #" + std::to_string(n) + " from client " + std::to_string(clientId);

    ClientAPI::SendEcho(s, message.data(), message.size());
    std::vector<char> answer(message.size(), 0);
    ClientAPI::ReceiveEcho(s, answer.data(), message.size(), 5000);
    const std::string echo(answer.begin(), answer.end());
    if (echo != message) {
        Log(app, "Эхо не совпало: '" + echo + "' вместо '" + message + "'", true);
        return false;
    }
    if (verbose) Log(app, "Эхо: " + echo);
    return true;
}

} // anonymous namespace

int main(int argc, char* argv[]) {
    const ServiceTest test{ "ClientEcho", "echo", false, EchoExchange };
    return RunClient(argc, argv, test);
}
