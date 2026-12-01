// Клиент сервиса rand (лабораторная работа № 9, задание 3).
#include "../ClientTools.h"
#include <string>

namespace {

bool RandExchange(SOCKET s, int clientId, int /*n*/, bool verbose) {
    const std::string app = clientId > 0 ? "ClientRand#" + std::to_string(clientId) : "ClientRand";
    const int value = ClientAPI::GetRand(s, 5000);
    if (verbose) Log(app, "Случайное число: " + std::to_string(value));
    return true;
}

} // anonymous namespace

int main(int argc, char* argv[]) {
    const ServiceTest test{ "ClientRand", "rand", true, RandExchange };
    return RunClient(argc, argv, test);
}
