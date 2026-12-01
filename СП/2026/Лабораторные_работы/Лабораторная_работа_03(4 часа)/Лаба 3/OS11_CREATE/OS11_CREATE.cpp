#include <iostream>
#include <cstdlib>
#include "HT.h"

int main(int argc, char* argv[])
{
    if (argc < 6) {
        std::cout << "Usage: OS11_CREATE <filename> <snapshotinterval> <capacity> <maxkeylength> <maxdatalength>\n";
        return 1;
    }

    const char* fileName = argv[1];
    int snapshotInterval = std::atoi(argv[2]);
    int capacity = std::atoi(argv[3]);
    int maxKeyLength = std::atoi(argv[4]);
    int maxDataLength = std::atoi(argv[5]);

    HT::HTHANDLE* ht = HT::Create(capacity, snapshotInterval, maxKeyLength, maxDataLength, fileName);
    if (!ht) {
        std::cerr << "Error creating HT-Storage: " << fileName << "\n";
        return 1;
    }

    std::cout << "HT-Storage Created filename=" << ht->FileName
        << ", snapshotinterval=" << ht->SecSnapshotInterval
        << ", capacity=" << ht->Capacity
        << ", maxkeylength=" << ht->MaxKeyLength
        << ", maxdatalength=" << ht->MaxPayloadLength << "\n";

    HT::Close(ht);
    return 0;
}