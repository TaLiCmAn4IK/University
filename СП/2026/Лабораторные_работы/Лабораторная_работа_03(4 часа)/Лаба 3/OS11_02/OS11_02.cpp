#include <iostream>
#include <ctime>
#include <cstdio>
#include <Windows.h>
#include "HT.h"

int main(int argc, char* argv[])
{
    if (argc < 2) {
        std::cout << "Usage: OS11_02 <filename>\n";
        return 1;
    }

    std::srand(static_cast<unsigned int>(std::time(nullptr)) ^ GetCurrentProcessId());

    HT::HTHANDLE* ht = HT::Open(argv[1], false);
    if (!ht) {
        std::cerr << "[OS11_02] Cannot connect to HT-Storage (is OS11_START running?)\n";
        return 1;
    }

    std::cout << "[OS11_02] Connected to " << argv[1] << ". Inserting every 1 sec (Ctrl+C to stop)...\n";

    while (true) {
        int* status = (int*)MapViewOfFile(ht->ServerStatusMapping, FILE_MAP_READ, 0, 0, sizeof(int));
        if (status == nullptr || *status != 1) {
            std::cout << "[OS11_02] сервер закрыт\n";
            if (status) UnmapViewOfFile(status);
        }
        UnmapViewOfFile(status);
   

        char keyBuf[4];
        int keyNum = std::rand() % 50;
        std::snprintf(keyBuf, sizeof(keyBuf), "k%02d", keyNum);

        int payloadVal = 0;
        HT::Element el(keyBuf, 3, &payloadVal, sizeof(int));

        if (HT::Insert(ht, &el)) {
            std::cout << "[OS11_02] INSERT OK   | key=" << keyBuf << " | val=0\n";
        }
        else {
            std::cout << "[OS11_02] INSERT FAIL | key=" << keyBuf << " | " << HT::GetLastError(ht) << "\n";
        }

        Sleep(1000);
    }

    HT::Close(ht);
    return 0;
}