#include <iostream>
#include <ctime>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <Windows.h>
#include "HT.h"

int main(int argc, char* argv[])
{
    if (argc < 2) {
        std::cout << "Usage: OS11_04 <filename>\n";
        return 1;
    }

    std::srand(static_cast<unsigned int>(std::time(nullptr)) ^ GetCurrentProcessId());

    HT::HTHANDLE* ht = HT::Open(argv[1], false);
    if (!ht) {
        std::cerr << "[OS11_04] Cannot connect to HT-Storage (is OS11_START running?)\n";
        return 1;
    }

    std::cout << "[OS11_04] Connected to " << argv[1] << ". Updating every 1 sec (Ctrl+C to stop)...\n";

    while (true) {

        int* status = (int*)MapViewOfFile(ht->ServerStatusMapping, FILE_MAP_READ, 0, 0, sizeof(int));
        if (status == nullptr || *status != 1) {
            std::cout << "[OS11_04] сервер закрыт\n";
            if (status) UnmapViewOfFile(status);
            break;
        }
        UnmapViewOfFile(status);


        char keyBuf[4];
        int keyNum = std::rand() % 50;
        std::snprintf(keyBuf, sizeof(keyBuf), "k%02d", keyNum);

        HT::Element query(keyBuf, 3);
        HT::Element* found = HT::Get(ht, &query);

        if (found) {
            int currentVal = 0;
            if (found->payload && found->payloadlength == sizeof(int)) {
                std::memcpy(&currentVal, found->payload, sizeof(int));
            }
            int newVal = currentVal + 1;

            if (HT::Update(ht, found, &newVal, sizeof(int))) {
                std::cout << "[OS11_04] UPDATE OK   | key=" << keyBuf
                    << " | " << currentVal << " -> " << newVal << "\n";
            }
            else {
                std::cout << "[OS11_04] UPDATE FAIL | key=" << keyBuf
                    << " | " << HT::GetLastError(ht) << "\n";
            }

            std::free(const_cast<void*>(found->key));
            std::free(const_cast<void*>(found->payload));
            delete found;
        }
        else {
            std::cout << "[OS11_04] GET FAIL    | key=" << keyBuf
                << " | " << HT::GetLastError(ht) << "\n";
        }

        Sleep(1000);
    }

    HT::Close(ht);
    return 0;
}