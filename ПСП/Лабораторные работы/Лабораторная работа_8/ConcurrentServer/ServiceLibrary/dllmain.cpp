#define _WINSOCK_DEPRECATED_NO_WARNINGS
#include <winsock2.h>
#include <windows.h>
#include <iostream>
#include <ctime>
#include <cstdlib>

#pragma comment(lib, "WS2_32.lib")

struct Contact {
    enum TE { EMPTY, ACCEPT, CONTACT } type;
    enum ST { WORK, ABORT, TIMEOUT, FINISH } sthread;

    SOCKET s;
    SOCKADDR_IN prms;
    int lprms;
    HANDLE hthread;
    HANDLE htimer;
    HANDLE hAcceptServer;
    char msg[50];
    char srvname[15];
    volatile LONG nApc;
    bool timerClosed;
    ULONGLONG acceptTime;

    void SetST(ST sth, const char* m = "") {
        if (InterlockedCompareExchange((volatile LONG*)&sthread, sth, WORK) != WORK) return;
        strcpy_s(msg, m);
    }
};

VOID CALLBACK ASFinishMessage(ULONG_PTR pPrm) {
    Contact* c = (Contact*)pPrm;
    if (c->htimer != NULL) CancelWaitableTimer(c->htimer);
    std::cout << "[ServiceLibrary] Завершен сервис '" << c->srvname << "'" << std::endl;
    InterlockedDecrement(&c->nApc);
}

void FinishService(Contact* contact) {
    if (contact->sthread == Contact::TIMEOUT) {
        int timeout = 3000;
        setsockopt(contact->s, SOL_SOCKET, SO_RCVTIMEO, (char*)&timeout, sizeof(timeout));
        send(contact->s, "TimeOut", 8, 0);
        shutdown(contact->s, SD_SEND);
        // Даём клиенту прочитать уведомление и закрыть соединение.
        char buf[1024];
        ULONGLONG end = GetTickCount64() + 3000;
        while (GetTickCount64() < end && recv(contact->s, buf, sizeof(buf), 0) > 0) {}
    }
    if (contact->hAcceptServer != NULL) {
        InterlockedIncrement(&contact->nApc);
        if (!QueueUserAPC(ASFinishMessage, contact->hAcceptServer, (ULONG_PTR)contact))
            InterlockedDecrement(&contact->nApc);
    }
}

DWORD WINAPI EchoServer(LPVOID pPrm) {
    Contact* contact = (Contact*)pPrm;
    u_long blk = 0;
    ioctlsocket(contact->s, FIONBIO, &blk);
    int timeout = 500;
    setsockopt(contact->s, SOL_SOCKET, SO_RCVTIMEO, (char*)&timeout, sizeof(timeout));
    setsockopt(contact->s, SOL_SOCKET, SO_SNDTIMEO, (char*)&timeout, sizeof(timeout));

    char buf[1024];
    while (contact->sthread == Contact::WORK) {
        memset(buf, 0, sizeof(buf));
        int bytesRecv = recv(contact->s, buf, sizeof(buf) - 1, 0);
        if (contact->sthread != Contact::WORK) break;
        if (bytesRecv == SOCKET_ERROR) {
            if (WSAGetLastError() == WSAETIMEDOUT) continue;
            contact->SetST(Contact::ABORT, "Аварийный разрыв");
            break;
        }
        if (bytesRecv == 0) {
            contact->SetST(Contact::FINISH, "");
            break;
        }
        int sent = 0;
        while (sent < bytesRecv) {
            int size = send(contact->s, buf + sent, bytesRecv - sent, 0);
            if (size <= 0) {
                contact->SetST(Contact::ABORT, "Ошибка send");
                break;
            }
            sent += size;
        }
        if (sent != bytesRecv) break;
    }
    FinishService(contact);
    ExitThread(0);
}

DWORD WINAPI TimeServer(LPVOID pPrm) {
    Contact* contact = (Contact*)pPrm;
    u_long blk = 0;
    ioctlsocket(contact->s, FIONBIO, &blk);
    int timeout = 500;
    setsockopt(contact->s, SOL_SOCKET, SO_RCVTIMEO, (char*)&timeout, sizeof(timeout));
    setsockopt(contact->s, SOL_SOCKET, SO_SNDTIMEO, (char*)&timeout, sizeof(timeout));

    char buf[1024];
    while (contact->sthread == Contact::WORK) {
        memset(buf, 0, sizeof(buf));
        int bytesRecv = 0;
        while (bytesRecv < sizeof(buf) - 1 && contact->sthread == Contact::WORK) {
            int size = recv(contact->s, buf + bytesRecv, 1, 0);
            if (size == SOCKET_ERROR && WSAGetLastError() == WSAETIMEDOUT) continue;
            if (size <= 0) { bytesRecv = size; break; }
            if (buf[bytesRecv++] == '\0') break;
        }
        if (contact->sthread != Contact::WORK) break;
        if (bytesRecv == SOCKET_ERROR) {
            contact->SetST(Contact::ABORT, "Аварийный разрыв");
            break;
        }
        if (bytesRecv == 0 || strcmp(buf, "time") != 0) {
            contact->SetST(Contact::FINISH, "");
            break;
        }

        time_t now = time(0);
        tm ltm;
        localtime_s(&ltm, &now);
        char timeStr[64];
        strftime(timeStr, sizeof(timeStr), "%d.%m.%Y/%H:%M:%S", &ltm);

        if (send(contact->s, timeStr, (int)strlen(timeStr) + 1, 0) == SOCKET_ERROR) {
            contact->SetST(Contact::ABORT, "Ошибка send");
            break;
        }
    }
    FinishService(contact);
    ExitThread(0);
}

DWORD WINAPI RandServer(LPVOID pPrm) {
    Contact* contact = (Contact*)pPrm;
    u_long blk = 0;
    ioctlsocket(contact->s, FIONBIO, &blk);
    int timeout = 500;
    setsockopt(contact->s, SOL_SOCKET, SO_RCVTIMEO, (char*)&timeout, sizeof(timeout));
    setsockopt(contact->s, SOL_SOCKET, SO_SNDTIMEO, (char*)&timeout, sizeof(timeout));
    srand((unsigned int)time(NULL) + GetCurrentThreadId());

    char buf[1024];
    while (contact->sthread == Contact::WORK) {
        memset(buf, 0, sizeof(buf));
        int bytesRecv = 0;
        while (bytesRecv < sizeof(buf) - 1 && contact->sthread == Contact::WORK) {
            int size = recv(contact->s, buf + bytesRecv, 1, 0);
            if (size == SOCKET_ERROR && WSAGetLastError() == WSAETIMEDOUT) continue;
            if (size <= 0) { bytesRecv = size; break; }
            if (buf[bytesRecv++] == '\0') break;
        }
        if (contact->sthread != Contact::WORK) break;
        if (bytesRecv == SOCKET_ERROR) {
            contact->SetST(Contact::ABORT, "Аварийный разрыв");
            break;
        }
        if (bytesRecv == 0 || strcmp(buf, "rand") != 0) {
            contact->SetST(Contact::FINISH, "");
            break;
        }

        int randVal = rand();
        if (send(contact->s, (char*)&randVal, sizeof(randVal), 0) == SOCKET_ERROR) {
            contact->SetST(Contact::ABORT, "Ошибка send");
            break;
        }
    }
    FinishService(contact);
    ExitThread(0);
}

struct __TableEntry {
    char __Id[15];
    LPTHREAD_START_ROUTINE __Fn;
};

#define BEGIN_TABLESERVICE __TableEntry __TableService[] = {
#define ENTRYSERVICE(s,t) {s,t}
#define END_TABLESERVICE };
#define TABLESERVICE_ID(i) __TableService[i].__Id
#define TABLESERVICE_FN(i) __TableService[i].__Fn
#define SIZETABLE (sizeof(__TableService)/sizeof(__TableEntry))

BEGIN_TABLESERVICE
ENTRYSERVICE("echo", EchoServer),
ENTRYSERVICE("time", TimeServer),
ENTRYSERVICE("rand", RandServer)
END_TABLESERVICE;

extern "C" __declspec(dllexport) HANDLE SSS(char* id, LPVOID prm) {
    HANDLE rc = NULL;
    int i = 0;
    while (i < SIZETABLE && strcmp(TABLESERVICE_ID(i), id) != 0) {
        i++;
    }
    if (i < SIZETABLE) {
        rc = CreateThread(NULL, NULL, TABLESERVICE_FN(i), prm, CREATE_SUSPENDED, NULL);
        if (rc != NULL) SetThreadPriority(rc, THREAD_PRIORITY_NORMAL);
    }
    return rc;
}

BOOL APIENTRY DllMain(HMODULE hModule, DWORD ul_reason_for_call, LPVOID lpReserved) {
    return TRUE;
}
