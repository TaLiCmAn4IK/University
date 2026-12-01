#pragma once
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iostream>
#include <string>
#include <stdexcept>

#pragma comment(lib, "ws2_32.lib")

inline std::string GetErrorMsgText(int code) {
    std::string msgText;
    switch (code) {
    case WSAEINTR: return "Работа функции прервана";
    case WSAEACCES: return "Разрешение отвергнуто";
    case WSAEFAULT: return "Ошибочный адрес";
    case WSAEINVAL: return "Ошибка в аргументе";
    case WSAEMFILE: return "Открыто слишком много файлов";
    case WSAEWOULDBLOCK: return "Ресурс временно недоступен";
    case WSAEINPROGRESS: return "Операция в процессе";
    case WSAEALREADY: return "Операция уже выполняется";
    case WSAENOTSOCK: return "Сокет задан неправильно";
    case WSAEDESTADDRREQ: return "Требуется адрес расположения";
    case WSAEMSGSIZE: return "Сообщение слишком длинное";
    case WSAEPROTOTYPE: return "Неправильный тип протокола для сокета";
    case WSAENOPROTOOPT: return "Ошибка в опции протокола";
    case WSAEPROTONOSUPPORT: return "Протокол не поддерживается";
    case WSAESOCKTNOSUPPORT: return "Тип сокета не поддерживается";
    case WSAEOPNOTSUPP: return "Операция не поддерживается";
    case WSAEPFNOSUPPORT: return "Тип протоколов не поддерживается";
    case WSAEAFNOSUPPORT: return "Тип адресов не поддерживается протоколом";
    case WSAEADDRINUSE: return "Адрес уже используется";
    case WSAEADDRNOTAVAIL: return "Запрошенный адрес не может быть использован";
    case WSAENETDOWN: return "Сеть отключена";
    case WSAENETUNREACH: return "Сеть не достижима";
    case WSAENETRESET: return "Сеть разорвала соединение";
    case WSAECONNABORTED: return "Программный отказ связи";
    case WSAECONNRESET: return "Связь не восстановлена";
    case WSAENOBUFS: return "Не хватает памяти для буферов";
    case WSAEISCONN: return "Сокет уже подключен";
    case WSAENOTCONN: return "Сокет не подключен";
    case WSAESHUTDOWN: return "Нельзя выполнить send: сокет завершил работу";
    case WSAETIMEDOUT: return "Закончился отведенный интервал времени";
    case WSAECONNREFUSED: return "Соединение отклонено";
    case WSAEHOSTDOWN: return "Хост в неработоспособном состоянии";
    case WSAEHOSTUNREACH: return "Нет маршрута для хоста";
    case WSAEPROCLIM: return "Слишком много процессов";
    case WSASYSNOTREADY: return "Сеть не доступна";
    case WSAVERNOTSUPPORTED: return "Данная версия недоступна";
    case WSANOTINITIALISED: return "Не выполнена инициализация WS2_32.dll";
    case WSAEDISCON: return "Выполняется отключение";
    case WSATYPE_NOT_FOUND: return "Класс не найден";
    case WSAHOST_NOT_FOUND: return "Хост не найден";
    case WSATRY_AGAIN: return "Неавторизованный хост не найден";
    case WSANO_RECOVERY: return "Неопределенная ошибка";
    case WSANO_DATA: return "Нет записи запрошенного типа";
    case WSASYSCALLFAILURE: return "Аварийное завершение системного вызова";
    default: return "Unknown error (" + std::to_string(code) + ")";
    }
}

inline std::string SetErrorMsgText(const std::string& msgText, int code) {
    return msgText + " : " + GetErrorMsgText(code);
}

inline void ErrorHandler(const std::string& msg) {
    int err = WSAGetLastError();
    std::cerr << "Error: " << SetErrorMsgText(msg, err) << std::endl;
    throw std::runtime_error(msg);
}

inline void InitWinsock() {
    WSADATA wsaData;
    if (WSAStartup(MAKEWORD(2, 2), &wsaData) != 0) {
        throw std::runtime_error("Winsock init failed");
    }
}

inline void CleanupWinsock() {
    WSACleanup();
}