#include "ConcurrentServer.h"
#include <vector>

int port = 2000;
int uport = 2000;
std::string dllName = "ServiceLibrary";
std::string pipeName = "Tube";
std::string callsign = "Hello";
int timerMinutes = 3;

ListContact contacts;
CRITICAL_SECTION scListContact;
HANDLE hClientConnectedEvent = NULL;
HANDLE hAcceptServer = NULL;
StatsInfo stats;
bool serverFailed = false;

typedef HANDLE(*SSS_FUNC)(char*, LPVOID);
SSS_FUNC ts = NULL;

std::string GetCurrentTimeStr() {
    time_t now = time(0);
    tm ltm;
    localtime_s(&ltm, &now);
    std::vector<char> buf(64, 0);
    strftime(buf.data(), buf.size(), "%d.%m.%Y %H:%M:%S", &ltm);
    return std::string(buf.data());
}

VOID CALLBACK ASStartMessage(ULONG_PTR pPrm) {
    Contact* c = (Contact*)pPrm;
    std::cout << "[APC Start] Сервис '" << c->srvname << "' запущен для клиента "
        << inet_ntoa(c->prms.sin_addr) << " в " << GetCurrentTimeStr() << std::endl;
    InterlockedDecrement(&c->nApc);
}

VOID CALLBACK ASFinishMessage(ULONG_PTR pPrm) {
    Contact* c = (Contact*)pPrm;
    if (c->htimer != NULL) {
        CancelWaitableTimer(c->htimer);
    }
    std::cout << "[APC Finish] Сервис '" << c->srvname << "' завершен для клиента "
        << inet_ntoa(c->prms.sin_addr) << " в " << GetCurrentTimeStr() << std::endl;
    InterlockedDecrement(&c->nApc);
}

VOID CALLBACK TimerAPCProc(LPVOID lpArg, DWORD dwTimerLowValue, DWORD dwTimerHighValue) {
    Contact* c = (Contact*)lpArg;
    if (c != NULL && c->sthread == Contact::WORK) {
        std::cout << "[Timer Alert] Превышено время (" << timerMinutes << " мин) для клиента "
            << inet_ntoa(c->prms.sin_addr) << ". Принудительное завершение!" << std::endl;
        c->SetST(Contact::TIMEOUT, "Timeout");
    }
}

bool AcceptCycle(int squirt, SOCKET* s) {
    bool rc = false;
    Contact c(Contact::ACCEPT, "EchoServer");
    c.hAcceptServer = hAcceptServer;

    while (squirt-- > 0 && !rc) {
        if ((c.s = accept(*s, (sockaddr*)&c.prms, &c.lprms)) == INVALID_SOCKET) {
            if (WSAGetLastError() != WSAEWOULDBLOCK) {
                throw SetErrorMsgText("accept:", WSAGetLastError());
            }
        }
        else {
            rc = true;
            EnterCriticalSection(&scListContact);
            contacts.push_front(c);
            InterlockedIncrement(&stats.TotalConnections);
            InterlockedIncrement(&stats.ActiveConnections);
            LeaveCriticalSection(&scListContact);

            SetEvent(hClientConnectedEvent);
        }
    }
    return rc;
}

void CommandsCycle(volatile TalkersCmd& cmd, SOCKET* s) {
    int squirt = 0;

    while (cmd != EXIT) {
        switch (cmd) {
        case START:
            cmd = GETCOMMAND;
            if (squirt == 0) {
                if ((*s = socket(AF_INET, SOCK_STREAM, NULL)) == INVALID_SOCKET)
                    throw SetErrorMsgText("socket:", WSAGetLastError());

                BOOL reuse = TRUE;
                if (setsockopt(*s, SOL_SOCKET, SO_REUSEADDR, (char*)&reuse, sizeof(reuse)) == SOCKET_ERROR)
                    throw SetErrorMsgText("setsockopt:", WSAGetLastError());

                SOCKADDR_IN serv;
                serv.sin_family = AF_INET;
                serv.sin_port = htons(port);
                serv.sin_addr.s_addr = INADDR_ANY;

                if (bind(*s, (LPSOCKADDR)&serv, sizeof(serv)) == SOCKET_ERROR)
                    throw SetErrorMsgText("bind:", WSAGetLastError());

                if (listen(*s, SOMAXCONN) == SOCKET_ERROR)
                    throw SetErrorMsgText("listen:", WSAGetLastError());

                u_long nonblk = 1;
                if (ioctlsocket(*s, FIONBIO, &nonblk) == SOCKET_ERROR)
                    throw SetErrorMsgText("ioctlsocket:", WSAGetLastError());

                squirt = 10;
                std::cout << "[AcceptServer] Переход в состояние START (порт " << port << ")" << std::endl;
            }
            break;

        case STOP:
            cmd = GETCOMMAND;
            if (squirt != 0) {
                squirt = 0;
                closesocket(*s);
                *s = INVALID_SOCKET;
                std::cout << "[AcceptServer] Переход в состояние STOP" << std::endl;
            }
            break;

        case WAIT:
            cmd = GETCOMMAND;
            squirt = 0;
            if (*s != INVALID_SOCKET) {
                closesocket(*s);
                *s = INVALID_SOCKET;
            }
            std::cout << "[AcceptServer] Режим WAIT: ожидание обслуживания клиентов..." << std::endl;
            while (stats.ActiveConnections > 0 && cmd == GETCOMMAND) {
                SleepEx(100, TRUE);
            }
            if (cmd == GETCOMMAND) cmd = START;
            break;

        case SHUTDOWN:
            squirt = 0;
            if (*s != INVALID_SOCKET) {
                closesocket(*s);
                *s = INVALID_SOCKET;
            }
            std::cout << "[AcceptServer] Режим SHUTDOWN: ожидание клиентов перед выходом..." << std::endl;
            while (stats.ActiveConnections > 0) {
                SleepEx(100, TRUE);
            }
            cmd = EXIT;
            break;

        default:
            break;
        }

        if (squirt > 0) {
            if (!AcceptCycle(squirt, s)) {
                SleepEx(100, TRUE);
            }
        }
        else {
            SleepEx(100, TRUE);
        }
    }

    if (*s != INVALID_SOCKET) closesocket(*s);
}

DWORD WINAPI AcceptServer(LPVOID pPrm) {
    volatile TalkersCmd* command = (volatile TalkersCmd*)pPrm;
    SOCKET sServer = INVALID_SOCKET;
    try {
        CommandsCycle(*command, &sServer);
    }
    catch (std::string err) {
        std::cerr << "[AcceptServer Error] " << err << std::endl;
        if (sServer != INVALID_SOCKET) closesocket(sServer);
        serverFailed = true;
        *command = EXIT;
    }

    EnterCriticalSection(&scListContact);
    for (auto it = contacts.begin(); it != contacts.end(); ++it) {
        if (it->sthread == Contact::WORK) {
            it->SetST(Contact::ABORT, "Сервер завершает работу");
            it->type = Contact::CONTACT;
            shutdown(it->s, SD_BOTH);
        }
    }
    LeaveCriticalSection(&scListContact);
    SetEvent(hClientConnectedEvent);
    while (stats.ActiveConnections > 0) SleepEx(50, TRUE);
    std::cout << "[AcceptServer] Завершен." << std::endl;
    ExitThread(0);
}

DWORD WINAPI DispatchServer(LPVOID pPrm) {
    volatile TalkersCmd* command = (volatile TalkersCmd*)pPrm;

    while (*command != EXIT || stats.ActiveConnections > 0) {
        WaitForSingleObjectEx(hClientConnectedEvent, 50, TRUE);
        EnterCriticalSection(&scListContact);

        for (auto it = contacts.begin(); it != contacts.end(); ++it) {
            if (it->type == Contact::ACCEPT && *command != EXIT) {
                bool received = false;
                int length = (int)strlen(it->msg);
                while (length < (int)sizeof(it->msg) - 1) {
                    char ch;
                    int libuf = recv(it->s, &ch, 1, 0);
                    if (libuf == SOCKET_ERROR) {
                        if (WSAGetLastError() != WSAEWOULDBLOCK)
                            it->SetST(Contact::ABORT, "Ошибка recv");
                        break;
                    }
                    if (libuf == 0) {
                        it->SetST(Contact::ABORT, "Разрыв до запроса");
                        break;
                    }
                    if (ch == '\0') { received = true; break; }
                    it->msg[length++] = ch;
                    it->msg[length] = '\0';
                }

                if (!received && it->sthread == Contact::WORK &&
                    (length == sizeof(it->msg) - 1 || GetTickCount64() - it->acceptTime >= 5000)) {
                    send(it->s, "ErrorInquiry", 13, 0);
                    it->SetST(Contact::ABORT, "Ошибка запроса");
                }

                if (received && it->sthread == Contact::WORK) {
                    if (strcmp(it->msg, "echo") && strcmp(it->msg, "time") && strcmp(it->msg, "rand")) {
                        send(it->s, "ErrorInquiry", 13, 0);
                        it->SetST(Contact::ABORT, "ErrorInquiry");
                    }
                    else {
                        strcpy_s(it->srvname, sizeof(it->srvname), it->msg);
                        it->htimer = CreateWaitableTimer(NULL, TRUE, NULL);
                        if (it->htimer != NULL) {
                            it->timerClosed = false;
                            it->hthread = ts(it->msg, (LPVOID)&(*it));
                        }
                        if (it->hthread != NULL) {
                            it->type = Contact::CONTACT;
                            LARGE_INTEGER liDueTime;
                            liDueTime.QuadPart = -600000000LL * timerMinutes;
                            if (!SetWaitableTimer(it->htimer, &liDueTime, 0, TimerAPCProc, (LPVOID)&(*it), FALSE)) {
                                it->SetST(Contact::ABORT, "Ошибка таймера");
                                shutdown(it->s, SD_BOTH);
                            }
                            InterlockedIncrement(&it->nApc);
                            if (!QueueUserAPC(ASStartMessage, it->hAcceptServer, (ULONG_PTR)&(*it)))
                                InterlockedDecrement(&it->nApc);
                            if (send(it->s, it->srvname, (int)strlen(it->srvname) + 1, 0) == SOCKET_ERROR) {
                                it->SetST(Contact::ABORT, "Ошибка send");
                                shutdown(it->s, SD_BOTH);
                            }
                            ResumeThread(it->hthread);
                        }
                        else {
                            send(it->s, "ErrorInquiry", 13, 0);
                            it->SetST(Contact::ABORT, "Ошибка сервиса");
                        }
                    }
                }
                if (it->sthread != Contact::WORK) it->type = Contact::CONTACT;
            }

            bool threadEnded = it->hthread == NULL || WaitForSingleObject(it->hthread, 0) == WAIT_OBJECT_0;
            if (it->sthread != Contact::WORK && threadEnded && it->nApc == 0 && it->htimer != NULL) {
                CancelWaitableTimer(it->htimer);
                CloseHandle(it->htimer);
                it->htimer = NULL;
            }
        }
        LeaveCriticalSection(&scListContact);

        // Выполняем оставшиеся APC таймеров до удаления элементов списка.
        while (SleepEx(0, TRUE) == WAIT_IO_COMPLETION) {}
        EnterCriticalSection(&scListContact);
        for (auto it = contacts.begin(); it != contacts.end(); ++it)
            if (it->sthread != Contact::WORK && it->htimer == NULL) it->timerClosed = true;
        LeaveCriticalSection(&scListContact);
    }
    std::cout << "[DispatchServer] Завершен." << std::endl;
    ExitThread(0);
}

DWORD WINAPI GarbageCleaner(LPVOID pPrm) {
    volatile TalkersCmd* command = (volatile TalkersCmd*)pPrm;

    while (*command != EXIT || stats.ActiveConnections > 0) {
        EnterCriticalSection(&scListContact);

        for (auto it = contacts.begin(); it != contacts.end(); ) {
            bool threadEnded = it->hthread == NULL || WaitForSingleObject(it->hthread, 0) == WAIT_OBJECT_0;
            if (it->sthread != Contact::WORK && threadEnded && it->nApc == 0 && it->timerClosed) {
                if (it->sthread == Contact::FINISH) {
                    InterlockedIncrement(&stats.SuccessConnections);
                }
                else if (it->sthread == Contact::TIMEOUT) {
                    InterlockedIncrement(&stats.TimeoutConnections);
                }
                else {
                    InterlockedIncrement(&stats.FailedConnections);
                }
                InterlockedDecrement(&stats.ActiveConnections);

                if (it->s != INVALID_SOCKET) closesocket(it->s);
                if (it->hthread != NULL) CloseHandle(it->hthread);
                if (it->htimer != NULL) CloseHandle(it->htimer);

                it = contacts.erase(it);
            }
            else {
                ++it;
            }
        }

        LeaveCriticalSection(&scListContact);
        Sleep(200);
    }

    std::cout << "[GarbageCleaner] Завершен." << std::endl;
    ExitThread(0);
}

DWORD WINAPI ConsolePipe(LPVOID pPrm) {
    volatile TalkersCmd* command = (volatile TalkersCmd*)pPrm;
    std::string fullPipeName = "\\\\.\\pipe\\" + pipeName;
    HANDLE hPipe = INVALID_HANDLE_VALUE;
    bool finished = false;

    while (*command != EXIT && !finished) {
        hPipe = CreateNamedPipeA(
            fullPipeName.c_str(),
            PIPE_ACCESS_DUPLEX,
            PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT,
            1, 1024, 1024, 500, NULL
        );

        if (hPipe == INVALID_HANDLE_VALUE) {
            Sleep(500);
            continue;
        }

        if (ConnectNamedPipe(hPipe, NULL) || GetLastError() == ERROR_PIPE_CONNECTED) {
            std::vector<char> rbuf(128, 0);
            DWORD dwRead = 0, dwWritten = 0;

            while (*command != EXIT && ReadFile(hPipe, rbuf.data(), (DWORD)rbuf.size() - 1, &dwRead, NULL) && dwRead > 0) {
                std::string cmdStr(rbuf.data(), dwRead);
                while (!cmdStr.empty() && cmdStr.back() == '\0') {
                    cmdStr.pop_back();
                }
                std::string reply = cmdStr;

                while (*command != GETCOMMAND && *command != EXIT) Sleep(10);
                if (*command == EXIT) break;

                if (cmdStr == "start") *command = START;
                else if (cmdStr == "stop") *command = STOP;
                else if (cmdStr == "exit") *command = EXIT;
                else if (cmdStr == "wait") *command = WAIT;
                else if (cmdStr == "shutdown") *command = SHUTDOWN;
                else if (cmdStr == "statistics") {
                    EnterCriticalSection(&scListContact);
                    reply = "Всего подключений: " + std::to_string(stats.TotalConnections) +
                        "\nАктивных: " + std::to_string(stats.ActiveConnections) +
                        "\nУспешных: " + std::to_string(stats.SuccessConnections) +
                        "\nПо таймауту: " + std::to_string(stats.TimeoutConnections) +
                        "\nОтказов/аварийных: " + std::to_string(stats.FailedConnections);
                    LeaveCriticalSection(&scListContact);
                }
                else {
                    reply = "nocmd";
                }

                WriteFile(hPipe, reply.c_str(), (DWORD)reply.length() + 1, &dwWritten, NULL);
                if (cmdStr == "exit" || cmdStr == "shutdown") {
                    FlushFileBuffers(hPipe);
                    finished = true;
                    break;
                }
                std::fill(rbuf.begin(), rbuf.end(), 0);
            }
            DisconnectNamedPipe(hPipe);
        }
        CloseHandle(hPipe);
    }

    std::cout << "[ConsolePipe] Завершен." << std::endl;
    ExitThread(0);
}

DWORD WINAPI ResponseServer(LPVOID pPrm) {
    volatile TalkersCmd* command = (volatile TalkersCmd*)pPrm;
    SOCKET sUdp = socket(AF_INET, SOCK_DGRAM, NULL);
    if (sUdp == INVALID_SOCKET) ExitThread(0);

    SOCKADDR_IN serv;
    serv.sin_family = AF_INET;
    serv.sin_port = htons(uport);
    serv.sin_addr.s_addr = INADDR_ANY;

    if (bind(sUdp, (LPSOCKADDR)&serv, sizeof(serv)) == SOCKET_ERROR) {
        closesocket(sUdp);
        ExitThread(0);
    }

    u_long nonblk = 1;
    ioctlsocket(sUdp, FIONBIO, &nonblk);

    std::vector<char> ibuf(128, 0);
    SOCKADDR_IN clnt;
    int lc = sizeof(clnt);

    while (*command != EXIT) {
        std::fill(ibuf.begin(), ibuf.end(), 0);
        int lb = recvfrom(sUdp, ibuf.data(), (int)ibuf.size() - 1, 0, (sockaddr*)&clnt, &lc);
        if (lb > 0 && strcmp(ibuf.data(), callsign.c_str()) == 0) {
            sendto(sUdp, callsign.c_str(), (int)callsign.length() + 1, 0, (sockaddr*)&clnt, lc);
        }
        else {
            Sleep(100);
        }
    }

    closesocket(sUdp);
    std::cout << "[ResponseServer] Завершен." << std::endl;
    ExitThread(0);
}

int main(int argc, char* argv[]) {
    SetConsoleCP(65001);
    SetConsoleOutputCP(65001);

    if (argc > 1) port = atoi(*(argv + 1));
    if (argc > 2) dllName = *(argv + 2);
    if (argc > 3) pipeName = *(argv + 3);
    if (argc > 4) callsign = *(argv + 4);
    if (argc > 5) timerMinutes = atoi(*(argv + 5));

    if (port < 1 || port > 65535 || timerMinutes < 1 || callsign.empty() || callsign.size() > 126) {
        std::cerr << "Неверный порт, таймер или позывной." << std::endl;
        return 1;
    }

    uport = port;
    std::cout << "=== ConcurrentServer ===" << std::endl;
    std::cout << "Порт: " << port << " | DLL: " << dllName
        << " | Pipe: " << pipeName << " | Позывной: " << callsign
        << " | Таймер: " << timerMinutes << " мин" << std::endl;

    WSADATA wsaData;
    HMODULE hDll = NULL;
    volatile TalkersCmd cmd = START;

    InitializeCriticalSection(&scListContact);
    hClientConnectedEvent = CreateEvent(NULL, FALSE, FALSE, NULL);

    try {
        if (WSAStartup(MAKEWORD(2, 0), &wsaData) != 0)
            throw SetErrorMsgText("WSAStartup:", WSAGetLastError());

        hDll = LoadLibraryA(dllName.c_str());
        if (hDll == NULL) throw "Не удалось загрузить библиотеку " + dllName;

        ts = (SSS_FUNC)GetProcAddress(hDll, "SSS");
        if (ts == NULL) throw std::string("Не удалось импортировать функцию SSS");

        hAcceptServer = CreateThread(NULL, NULL, AcceptServer, (LPVOID)&cmd, CREATE_SUSPENDED, NULL);
        HANDLE hDispatchServer = CreateThread(NULL, NULL, DispatchServer, (LPVOID)&cmd, NULL, NULL);
        HANDLE hGarbageCleaner = CreateThread(NULL, NULL, GarbageCleaner, (LPVOID)&cmd, NULL, NULL);
        HANDLE hConsolePipe = CreateThread(NULL, NULL, ConsolePipe, (LPVOID)&cmd, NULL, NULL);
        HANDLE hResponseServer = CreateThread(NULL, NULL, ResponseServer, (LPVOID)&cmd, NULL, NULL);

        if (hAcceptServer) SetThreadPriority(hAcceptServer, THREAD_PRIORITY_HIGHEST);
        if (hDispatchServer) SetThreadPriority(hDispatchServer, THREAD_PRIORITY_ABOVE_NORMAL);
        if (hResponseServer) SetThreadPriority(hResponseServer, THREAD_PRIORITY_ABOVE_NORMAL);
        if (hConsolePipe) SetThreadPriority(hConsolePipe, THREAD_PRIORITY_NORMAL);
        if (hGarbageCleaner) SetThreadPriority(hGarbageCleaner, THREAD_PRIORITY_BELOW_NORMAL);
        if (hAcceptServer) ResumeThread(hAcceptServer);

        std::cout << "Сервер запущен. Команды вводятся в RConsole: start, stop, wait, statistics, shutdown, exit" << std::endl;
        WaitForSingleObject(hAcceptServer, INFINITE);
        if (serverFailed && hConsolePipe) CancelSynchronousIo(hConsolePipe);

        std::vector<HANDLE> threads = { hAcceptServer, hDispatchServer, hGarbageCleaner, hConsolePipe, hResponseServer };
        WaitForMultipleObjects((DWORD)threads.size(), threads.data(), TRUE, INFINITE);

        for (HANDLE h : threads) {
            if (h != NULL) CloseHandle(h);
        }
        FreeLibrary(hDll);
        WSACleanup();
    }
    catch (std::string errorMsgText) {
        std::cerr << "[Main Error] " << errorMsgText << std::endl;
    }

    CloseHandle(hClientConnectedEvent);
    DeleteCriticalSection(&scListContact);
    std::cout << "Работа сервера завершена." << std::endl;
    return 0;
}

