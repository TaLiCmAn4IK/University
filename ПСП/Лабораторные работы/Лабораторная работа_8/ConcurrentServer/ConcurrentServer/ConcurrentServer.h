#pragma once
#define _WINSOCK_DEPRECATED_NO_WARNINGS
#include <winsock2.h>
#include <windows.h>
#include <iostream>
#include <string>
#include <list>
#include <ctime>

#pragma comment(lib, "WS2_32.lib")

// Коды команд управления сервером (Таблица 7.9.3, Задание 3)
enum TalkersCmd {
    START,
    STOP,
    EXIT,
    STATISTICS,
    WAIT,
    SHUTDOWN,
    GETCOMMAND
};

// Структура статистики работы сервера (Задание 25)
struct StatsInfo {
    volatile LONG TotalConnections = 0;
    volatile LONG ActiveConnections = 0;
    volatile LONG SuccessConnections = 0;
    volatile LONG FailedConnections = 0;
    volatile LONG TimeoutConnections = 0;
};

// Элемент списка подключений ListContact (Задание 2)
struct Contact {
    enum TE {               // Состояние подключения
        EMPTY,              // Пустой элемент
        ACCEPT,             // Подключен, ждет диспетчеризации
        CONTACT             // Обслуживается рабочим потоком
    } type;

    enum ST {               // Состояние обслуживающего потока
        WORK,               // Идет обмен данными
        ABORT,              // Аварийное завершение
        TIMEOUT,            // Истек таймер ожидания (Задание 20)
        FINISH              // Успешное завершение
    } sthread;

    SOCKET s;               // Дескриптор сокета клиента
    SOCKADDR_IN prms;       // Параметры адреса клиента
    int lprms;              // Длина структуры prms
    HANDLE hthread;         // Дескриптор обслуживающего потока
    HANDLE htimer;          // Дескриптор ожидающего таймера (Задание 20)
    HANDLE hAcceptServer;   // Дескриптор потока AcceptServer для APC (Задание 19)
    char msg[50];           // Буфер сообщения/кода запроса
    char srvname[15];       // Имя обслуживающего потока
    volatile LONG nApc;     // Количество ещё не выполненных APC
    bool timerClosed;       // Таймер закрыт, элемент можно удалять
    ULONGLONG acceptTime;    // Время подключения до первого запроса

    Contact(TE t = EMPTY, const char* namesrv = "") {
        memset(&prms, 0, sizeof(SOCKADDR_IN));
        lprms = sizeof(SOCKADDR_IN);
        type = t;
        strcpy_s(srvname, namesrv);
        msg[0] = 0x00;
        hthread = NULL;
        htimer = NULL;
        hAcceptServer = NULL;
        s = INVALID_SOCKET;
        sthread = WORK;
        nApc = 0;
        timerClosed = true;
        acceptTime = GetTickCount64();
    }

    void SetST(ST sth, const char* m = "") {
        if (InterlockedCompareExchange((volatile LONG*)&sthread, sth, WORK) != WORK) return;
        strcpy_s(msg, m);
    }
};

typedef std::list<Contact> ListContact;

// Расшифровка ошибок Winsock2 (Задание 5)
inline std::string GetErrorMsgText(int code) {
    switch (code) {
    case WSAEINTR: return "WSAEINTR: Работа функции прервана";
    case WSAEACCES: return "WSAEACCES: Разрешение отвергнуто";
    case WSAEFAULT: return "WSAEFAULT: Ошибочный адрес";
    case WSAEINVAL: return "WSAEINVAL: Ошибка в аргументе";
    case WSAEMFILE: return "WSAEMFILE: Слишком много открытых файлов";
    case WSAEWOULDBLOCK: return "WSAEWOULDBLOCK: Ресурс временно недоступен";
    case WSAEINPROGRESS: return "WSAEINPROGRESS: Операция в процессе развития";
    case WSAEALREADY: return "WSAEALREADY: Операция уже выполняется";
    case WSAENOTSOCK: return "WSAENOTSOCK: Сокет задан неправильно";
    case WSAEDESTADDRREQ: return "WSAEDESTADDRREQ: Требуется адрес расположения";
    case WSAEMSGSIZE: return "WSAEMSGSIZE: Сообщение слишком длинное";
    case WSAEPROTOTYPE: return "WSAEPROTOTYPE: Неправильный тип протокола для сокета";
    case WSAENOPROTOOPT: return "WSAENOPROTOOPT: Ошибка в опции протокола";
    case WSAEPROTONOSUPPORT: return "WSAEPROTONOSUPPORT: Протокол не поддерживается";
    case WSAESOCKTNOSUPPORT: return "WSAESOCKTNOSUPPORT: Тип сокета не поддерживается";
    case WSAEOPNOTSUPP: return "WSAEOPNOTSUPP: Операция не поддерживается";
    case WSAEPFNOSUPPORT: return "WSAEPFNOSUPPORT: Тип протоколов не поддерживается";
    case WSAEAFNOSUPPORT: return "WSAEAFNOSUPPORT: Тип адресов не поддерживается";
    case WSAEADDRINUSE: return "WSAEADDRINUSE: Адрес уже используется";
    case WSAEADDRNOTAVAIL: return "WSAEADDRNOTAVAIL: Запрошенный адрес не может быть использован";
    case WSAENETDOWN: return "WSAENETDOWN: Сеть отключена";
    case WSAENETUNREACH: return "WSAENETUNREACH: Сеть не достижима";
    case WSAENETRESET: return "WSAENETRESET: Сеть разорвала соединение";
    case WSAECONNABORTED: return "WSAECONNABORTED: Программный отказ связи";
    case WSAECONNRESET: return "WSAECONNRESET: Связь восстановлена партнером";
    case WSAENOBUFS: return "WSAENOBUFS: Не хватает памяти для буферов";
    case WSAEISCONN: return "WSAEISCONN: Сокет уже подключен";
    case WSAENOTCONN: return "WSAENOTCONN: Сокет не подключен";
    case WSAESHUTDOWN: return "WSAESHUTDOWN: Нельзя выполнить после завершения работы";
    case WSAETIMEDOUT: return "WSAETIMEDOUT: Закончился отведенный интервал времени";
    case WSAECONNREFUSED: return "WSAECONNREFUSED: Соединение отклонено";
    case WSAEHOSTDOWN: return "WSAEHOSTDOWN: Хост в неработоспособном состоянии";
    case WSAEHOSTUNREACH: return "WSAEHOSTUNREACH: Нет маршрута для хоста";
    case WSAEPROCLIM: return "WSAEPROCLIM: Слишком много процессов";
    case WSASYSNOTREADY: return "WSASYSNOTREADY: Сеть не доступна";
    case WSAVERNOTSUPPORTED: return "WSAVERNOTSUPPORTED: Данная версия недоступна";
    case WSANOTINITIALISED: return "WSANOTINITIALISED: Не выполнена инициализация WS2_32.DLL";
    case WSAEDISCON: return "WSAEDISCON: Выполняется отключение";
    case WSATYPE_NOT_FOUND: return "WSATYPE_NOT_FOUND: Класс не найден";
    case WSAHOST_NOT_FOUND: return "WSAHOST_NOT_FOUND: Хост не найден";
    case WSATRY_AGAIN: return "WSATRY_AGAIN: Неавторизованный хост не найден";
    case WSANO_RECOVERY: return "WSANO_RECOVERY: Неопределенная ошибка";
    case WSANO_DATA: return "WSANO_DATA: Нет записи требуемого типа";
    case WSASYSCALLFAILURE: return "WSASYSCALLFAILURE: Аварийное завершение системного вызова";
    default: return "Ошибка Winsock2: " + std::to_string(code);
    }
}

inline std::string SetErrorMsgText(std::string msgText, int code) {
    return msgText + " (" + GetErrorMsgText(code) + ")";
}
