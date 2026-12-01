// Клиент сервиса time (лабораторная работа № 9, задание 3).
#include "../ClientTools.h"
#include <algorithm>
#include <string>

namespace {

// Проверка формата dd.mm.yyyy/hh:mm:ss (допускаются числа без ведущих нулей).
bool IsTimeFormat(const std::string& text) {
    if (std::count(text.begin(), text.end(), '.') != 2) return false;
    if (std::count(text.begin(), text.end(), '/') != 1) return false;
    if (std::count(text.begin(), text.end(), ':') != 2) return false;
    return std::all_of(text.begin(), text.end(), [](char c) {
        return (c >= '0' && c <= '9') || c == '.' || c == '/' || c == ':';
    });
}

bool TimeExchange(SOCKET s, int clientId, int /*n*/, bool verbose) {
    const std::string app = clientId > 0 ? "ClientTime#" + std::to_string(clientId) : "ClientTime";
    const std::string now = ClientAPI::GetTime(s, 5000);
    if (!IsTimeFormat(now)) {
        Log(app, "Неожиданный формат ответа: '" + now + "'", true);
        return false;
    }
    if (verbose) Log(app, "Время сервера: " + now);
    return true;
}

} // anonymous namespace

int main(int argc, char* argv[]) {
    const ServiceTest test{ "ClientTime", "time", true, TimeExchange };
    return RunClient(argc, argv, test);
}
