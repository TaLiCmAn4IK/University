#include <iostream>
#include <conio.h>
#include "HT.h"

int main(int argc, char* argv[])
{
    if (argc < 2) {
        std::cout << "Usage: OS11_START <filename>\n";
        return 1;
    }

    const char* fileName = argv[1];

    // Открываем в режиме сервера (isStartServer = true)
    HT::HTHANDLE* ht = HT::Open(fileName, true);
    if (!ht) {
        std::cerr << "Error starting HT-Storage: cannot open " << fileName << "\n";
        return 1;
    }

    std::cout << "HT-Storage Start filename=" << ht->FileName
        << ", snapshotinterval=" << ht->SecSnapshotInterval
        << ", capacity=" << ht->Capacity
        << ", maxkeylength=" << ht->MaxKeyLength
        << ", maxdatalength=" << ht->MaxPayloadLength << "\n";

    std::cout << "Press any key to snap and stop HT-Storage...\n";
    _getch();

    HT::Snap(ht);
    HT::Close(ht);

    std::cout << "HT-Storage stopped.\n";
    return 0;
}