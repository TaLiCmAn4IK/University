#define _WINSOCK_DEPRECATED_NO_WARNINGS
#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iostream>
#include <string>

#pragma comment(lib, "WS2_32.lib")

bool GetServerByBroadcast(const char* callsign, short port, SOCKADDR_IN& serverAddr) {
    SOCKET sUdp = socket(AF_INET, SOCK_DGRAM, NULL);
    if (sUdp == INVALID_SOCKET) return false;
    int optval = 1;
    setsockopt(sUdp, SOL_SOCKET, SO_BROADCAST, (char*)&optval, sizeof(int));

    int timeout = 2000;
    setsockopt(sUdp, SOL_SOCKET, SO_RCVTIMEO, (char*)&timeout, sizeof(timeout));

    SOCKADDR_IN bcast;
    bcast.sin_family = AF_INET;
    bcast.sin_port = htons(port);
    bcast.sin_addr.s_addr = INADDR_BROADCAST;

    sendto(sUdp, callsign, (int)strlen(callsign) + 1, 0, (sockaddr*)&bcast, sizeof(bcast));

    // Ищем также в каждой подсети, чтобы виртуальный адаптер не мешал поиску.
    INTERFACE_INFO interfaces[32];
    DWORD size = 0;
    if (WSAIoctl(sUdp, SIO_GET_INTERFACE_LIST, NULL, 0, interfaces, sizeof(interfaces),
        &size, NULL, NULL) == 0) {
        int count = (int)(size / sizeof(INTERFACE_INFO));
        for (int i = 0; i < count; i++) {
            if (!(interfaces[i].iiFlags & IFF_UP) ||
                !(interfaces[i].iiFlags & IFF_BROADCAST)) continue;

            u_long address = interfaces[i].iiAddress.AddressIn.sin_addr.s_addr;
            u_long mask = interfaces[i].iiNetmask.AddressIn.sin_addr.s_addr;
            bcast.sin_addr.s_addr = address | ~mask;
            sendto(sUdp, callsign, (int)strlen(callsign) + 1, 0, (sockaddr*)&bcast, sizeof(bcast));
        }
    }

    char buf[64] = { 0 };
    int len = sizeof(serverAddr);
    int lb = recvfrom(sUdp, buf, sizeof(buf) - 1, 0, (sockaddr*)&serverAddr, &len);
    closesocket(sUdp);

    return (lb > 0 && strcmp(buf, callsign) == 0);
}

bool GetServerByDNS(const char* dnsName, short port, SOCKADDR_IN& serverAddr) {
    hostent* host = gethostbyname(dnsName);
    if (host == NULL) return false;
    serverAddr.sin_family = AF_INET;
    serverAddr.sin_port = htons(port);
    serverAddr.sin_addr.s_addr = *(u_long*)host->h_addr_list[0];
    return true;
}

int main() {
    SetConsoleCP(65001);
    SetConsoleOutputCP(65001);

    WSADATA wsaData;
    WSAStartup(MAKEWORD(2, 0), &wsaData);

    SOCKADDR_IN servAddr;
    int searchMode = 1;
    std::cout << "Способ поиска сервера (1 - по позывному UDP, 2 - по DNS-имени): ";
    std::cin >> searchMode;

    if (searchMode == 1) {
        std::string call = "Hello";
        std::cout << "Введите позывной (по умолчанию Hello): ";
        std::cin >> call;
        if (!GetServerByBroadcast(call.c_str(), 2000, servAddr)) {
            std::cout << "Сервер не найден по широковещанию!" << std::endl;
            WSACleanup();
            return 1;
        }
    }
    else {
        std::string dns;
        std::cout << "Введите DNS-имя сервера (например имя ПК или localhost): ";
        std::cin >> dns;
        if (!GetServerByDNS(dns.c_str(), 2000, servAddr)) {
            std::cout << "Не удалось разрешить DNS-имя!" << std::endl;
            WSACleanup();
            return 1;
        }
    }

    std::cout << "Сервер найден: " << inet_ntoa(servAddr.sin_addr) << ":" << ntohs(servAddr.sin_port) << std::endl;

    std::string mode;
    std::cout << "Выберите сервис (echo / time / rand): ";
    std::cin >> mode;

    SOCKET s = INVALID_SOCKET;
    std::cout << "Подключение к серверу (если сервер в режиме stop/wait, клиент будет ждать)..." << std::endl;
    while (true) {
        s = socket(AF_INET, SOCK_STREAM, NULL);
        if (s == INVALID_SOCKET) { WSACleanup(); return 1; }
        if (connect(s, (sockaddr*)&servAddr, sizeof(servAddr)) != SOCKET_ERROR) break;
        int error = WSAGetLastError();
        closesocket(s);
        if (error == WSAECONNREFUSED || error == WSAETIMEDOUT) {
            Sleep(1000);
            continue;
        }
        std::cout << "Ошибка подключения к серверу! Код: " << error << std::endl;
        WSACleanup();
        system("pause");
        return 1;
    }

    send(s, mode.c_str(), (int)mode.length() + 1, 0);

    char reply[256] = { 0 };
    int bytes = 0;
    while (bytes < sizeof(reply) - 1) {
        int size = recv(s, reply + bytes, 1, 0);
        if (size <= 0) { bytes = size; break; }
        if (reply[bytes++] == '\0') break;
    }
    if (bytes <= 0 || strcmp(reply, "ErrorInquiry") == 0) {
        std::cout << "Отказ сервера: " << (bytes > 0 ? reply : "Разрыв") << std::endl;
        closesocket(s);
        WSACleanup();
        system("pause");
        return 1;
    }

    std::cout << "Сервис '" << reply << "' запущен. Идет циклический обмен (до таймаута или остановки сервера)..." << std::endl;

    int counter = 1;
    int result = 1;
    while (true) {
        if (mode == "echo") {
            std::string msg = "Msg #" + std::to_string(counter++);
            if (send(s, msg.c_str(), (int)msg.length() + 1, 0) <= 0) break;
            memset(reply, 0, sizeof(reply));
            int r = recv(s, reply, (int)msg.length() + 1, MSG_WAITALL);
            if (r <= 0) {
                std::cout << "\n[Письмо от сервера]: Соединение закрыто сервером." << std::endl;
                break;
            }
            if (strcmp(reply, "TimeOut") == 0) {
                std::cout << "\n[Письмо от сервера]: Отключение по таймауту!" << std::endl;
                result = 0;
                break;
            }
            std::cout << "Ответ: " << reply << std::endl;
        }
        else if (mode == "time") {
            if (send(s, "time", 5, 0) <= 0) break;
            memset(reply, 0, sizeof(reply));
            int r = recv(s, reply, 20, MSG_WAITALL);
            if (r <= 0 || strcmp(reply, "TimeOut") == 0) {
                std::cout << "\n[Письмо от сервера]: " << (r > 0 ? "Отключение по таймауту!" : "Соединение разорвано!") << std::endl;
                if (r > 0) result = 0;
                break;
            }
            std::cout << "Время сервера: " << reply << std::endl;
        }
        else if (mode == "rand") {
            if (send(s, "rand", 5, 0) <= 0) break;
            int randNum = 0;
            int r = recv(s, (char*)&randNum, sizeof(randNum), MSG_WAITALL);
            if (r != sizeof(randNum)) {
                std::cout << "\n[Письмо от сервера]: Соединение разорвано сервером!" << std::endl;
                break;
            }
            if (memcmp(&randNum, "Time", 4) == 0) {
                memset(reply, 0, sizeof(reply));
                r = recv(s, reply, 4, MSG_WAITALL);
                if (r == 4 && memcmp(reply, "Out", 4) == 0) {
                    std::cout << "\n[Письмо от сервера]: Отключение по таймауту!" << std::endl;
                    result = 0;
                }
                break;
            }
            std::cout << "Случайное число: " << randNum << std::endl;
        }
        Sleep(2000);
    }

    closesocket(s);
    WSACleanup();
    system("pause");
    return result;
}
