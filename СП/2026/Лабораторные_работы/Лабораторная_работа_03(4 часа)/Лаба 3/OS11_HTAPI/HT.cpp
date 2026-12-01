#define OS11_HTAPI_EXPORTS
#include "HT.h"
#include <iostream>
#include <cstring>
#include <cstdlib>
#include <cstdio>

namespace HT
{
    struct HTFileHeader
    {
        int    Capacity;
        int    SecSnapshotInterval;
        int    MaxKeyLength;
        int    MaxPayloadLength;
        char   FileName[512];
        time_t lastsnaptime;
    };

    enum : char { SLOT_EMPTY = 0, SLOT_OCCUPIED = 1, SLOT_DELETED = 2 };

    static void MakeIpcName(const char* fileName, const char* prefix, char* outName, size_t maxLen)
    {
        const char* base = strrchr(fileName, '\\');
        if (!base) base = strrchr(fileName, '/');
        base = base ? (base + 1) : fileName;
        snprintf(outName, maxLen, "Local\\%s_%s", prefix, base);
        for (size_t i = 6; outName[i] != '\0'; ++i) {
            if (outName[i] == '\\' || outName[i] == '/' || outName[i] == ':')
                outName[i] = '_';
        }
    }

    static int SlotSize(int maxKeyLen, int maxPayloadLen)
    {
        return (int)(sizeof(char) + sizeof(int) + maxKeyLen + sizeof(int) + maxPayloadLen);
    }

    static char* GetSlot(const HTHANDLE* ht, int i)
    {
        return static_cast<char*>(ht->Addr) + sizeof(HTFileHeader) + (size_t)i * SlotSize(ht->MaxKeyLength, ht->MaxPayloadLength);
    }

    static int Hash(const void* key, int keylength, int capacity)
    {
        const unsigned char* p = static_cast<const unsigned char*>(key);
        unsigned int h = 5381;
        for (int i = 0; i < keylength; i++) h = ((h << 5) + h) + p[i];
        return static_cast<int>(h % static_cast<unsigned int>(capacity));
    }

    static void SetError(HTHANDLE* ht, const char* msg)
    {
        if (ht) strncpy_s(ht->LastErrorMessage, 512, msg, _TRUNCATE);
    }

    static void LockHT(const HTHANDLE* ht)
    {
        if (ht && ht->Mutex) WaitForSingleObject(ht->Mutex, INFINITE);
    }

    static void UnlockHT(const HTHANDLE* ht)
    {
        if (ht && ht->Mutex) ReleaseMutex(ht->Mutex);
    }

    static int FindSlot(const HTHANDLE* ht, const void* key, int keylength)
    {
        int hash = Hash(key, keylength, ht->Capacity);
        for (int i = 0; i < ht->Capacity; i++) {
            int   idx = (hash + i) % ht->Capacity;
            char* slot = GetSlot(ht, idx);
            char  status = slot[0];
            if (status == SLOT_EMPTY) return -1;
            if (status == SLOT_OCCUPIED) {
                int klen;
                memcpy(&klen, slot + 1, sizeof(int));
                if (klen == keylength && memcmp(slot + 1 + sizeof(int), key, keylength) == 0) return idx;
            }
        }
        return -1;
    }

    static DWORD WINAPI SnapshotThreadProc(LPVOID param)
    {
        HTHANDLE* ht = static_cast<HTHANDLE*>(param);
        int elapsed = 0;
        int interval = ht->SecSnapshotInterval * 1000;
        while (!ht->StopSnapshot) {
            Sleep(200);
            elapsed += 200;
            if (elapsed >= interval) {
                elapsed = 0;
                if (!ht->StopSnapshot) Snap(ht);
            }
        }
        return 0;
    }

    static void StartSnapshotThread(HTHANDLE* ht)
    {
        if (ht->SecSnapshotInterval > 0) {
            ht->StopSnapshot = false;
            ht->SnapshotThread = CreateThread(NULL, 0, SnapshotThreadProc, ht, 0, NULL);
        }
    }

    static void StopSnapshotThread(HTHANDLE* ht)
    {
        if (ht->SnapshotThread) {
            ht->StopSnapshot = true;
            WaitForSingleObject(ht->SnapshotThread, INFINITE);
            CloseHandle(ht->SnapshotThread);
            ht->SnapshotThread = NULL;
        }
    }

    HTHANDLE::HTHANDLE()
        : Capacity(0), SecSnapshotInterval(0), MaxKeyLength(0), MaxPayloadLength(0),
        File(NULL), FileMapping(NULL), ServerStatusMapping(NULL), Addr(NULL), lastsnaptime(0),
        Mutex(NULL), SnapshotThread(NULL), StopSnapshot(false)
    {
        FileName[0] = '\0';
        LastErrorMessage[0] = '\0';
    }

    HTHANDLE::HTHANDLE(int _Capacity, int _SecSnapshotInterval,
        int _MaxKeyLength, int _MaxPayloadLength, const char _FileName[512])
        : Capacity(_Capacity), SecSnapshotInterval(_SecSnapshotInterval),
        MaxKeyLength(_MaxKeyLength), MaxPayloadLength(_MaxPayloadLength),
        File(NULL), FileMapping(NULL), ServerStatusMapping(NULL), Addr(NULL), lastsnaptime(0),
        Mutex(NULL), SnapshotThread(NULL), StopSnapshot(false)
    {
        strncpy_s(FileName, 512, _FileName, _TRUNCATE);
        LastErrorMessage[0] = '\0';
    }

    Element::Element() : key(nullptr), keylength(0), payload(nullptr), payloadlength(0) {}
    Element::Element(const void* _key, int _keylength) : key(_key), keylength(_keylength), payload(nullptr), payloadlength(0) {}
    Element::Element(const void* _key, int _keylength, const void* _payload, int _payloadlength)
        : key(_key), keylength(_keylength), payload(_payload), payloadlength(_payloadlength) {}
    Element::Element(Element* old, const void* newpayload, int newpayloadlength)
        : key(old->key), keylength(old->keylength), payload(newpayload), payloadlength(newpayloadlength) {}

    HTHANDLE* Create(int Capacity, int SecSnapshotInterval, int MaxKeyLength, int MaxPayloadLength, const char FileName[512])
    {
        HTHANDLE* ht = new HTHANDLE(Capacity, SecSnapshotInterval, MaxKeyLength, MaxPayloadLength, FileName);

        DWORD slotBytes = static_cast<DWORD>(Capacity) * static_cast<DWORD>(SlotSize(MaxKeyLength, MaxPayloadLength));
        DWORD totalSize = static_cast<DWORD>(sizeof(HTFileHeader)) + slotBytes;

        ht->File = CreateFileA(FileName, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
            NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
        if (ht->File == INVALID_HANDLE_VALUE) { delete ht; return nullptr; }

        SetFilePointer(ht->File, totalSize, NULL, FILE_BEGIN);
        SetEndOfFile(ht->File);

        char mapName[256], mutexName[256];
        MakeIpcName(FileName, "HTMap", mapName, sizeof(mapName));
        MakeIpcName(FileName, "HTMutex", mutexName, sizeof(mutexName));

        ht->Mutex = CreateMutexA(NULL, FALSE, mutexName);
        ht->FileMapping = CreateFileMappingA(ht->File, NULL, PAGE_READWRITE, 0, totalSize, mapName);

        if (!ht->FileMapping) {
            if (ht->Mutex) CloseHandle(ht->Mutex);
            CloseHandle(ht->File);
            delete ht;
            return nullptr;
        }

        ht->Addr = MapViewOfFile(ht->FileMapping, FILE_MAP_ALL_ACCESS, 0, 0, 0);
        if (!ht->Addr) {
            CloseHandle(ht->FileMapping);
            if (ht->Mutex) CloseHandle(ht->Mutex);
            CloseHandle(ht->File);
            delete ht;
            return nullptr;
        }

        HTFileHeader* hdr = static_cast<HTFileHeader*>(ht->Addr);
        hdr->Capacity = Capacity;
        hdr->SecSnapshotInterval = SecSnapshotInterval;
        hdr->MaxKeyLength = MaxKeyLength;
        hdr->MaxPayloadLength = MaxPayloadLength;
        hdr->lastsnaptime = time(NULL);
        strncpy_s(hdr->FileName, 512, FileName, _TRUNCATE);

        char* dataStart = static_cast<char*>(ht->Addr) + sizeof(HTFileHeader);
        memset(dataStart, 0, slotBytes);

        FlushViewOfFile(ht->Addr, totalSize);
        FlushFileBuffers(ht->File);

        return ht;
    }

    HTHANDLE* Open(const char FileName[512], bool isStartServer)
    {
        HTHANDLE* ht = new HTHANDLE();
        strncpy_s(ht->FileName, 512, FileName, _TRUNCATE);

        char mapName[256], mutexName[256], statusName[256];
        MakeIpcName(FileName, "HTMap", mapName, sizeof(mapName));
        MakeIpcName(FileName, "HTMutex", mutexName, sizeof(mutexName));
        MakeIpcName(FileName, "HTStatus", statusName, sizeof(statusName));

        ht->Mutex = CreateMutexA(NULL, FALSE, mutexName);

        if (isStartServer) {
            ht->File = CreateFileA(FileName, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
            if (ht->File == INVALID_HANDLE_VALUE) {
                if (ht->Mutex) CloseHandle(ht->Mutex);
                delete ht;
                return nullptr;
            }

            DWORD fileSize = GetFileSize(ht->File, NULL);
            ht->FileMapping = CreateFileMappingA(ht->File, NULL, PAGE_READWRITE, 0, fileSize, mapName);
            if (!ht->FileMapping) {
                CloseHandle(ht->File);
                if (ht->Mutex) CloseHandle(ht->Mutex);
                delete ht;
                return nullptr;
            }

            ht->ServerStatusMapping = CreateFileMappingA(INVALID_HANDLE_VALUE, NULL, PAGE_READWRITE, 0, sizeof(int), statusName);
            if (ht->ServerStatusMapping) {
                int* status = (int*)MapViewOfFile(ht->ServerStatusMapping, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(int));
                if (status) {
                    *status = 1;
                    UnmapViewOfFile(status);
                }
            }
        }
        else {
            ht->FileMapping = OpenFileMappingA(FILE_MAP_ALL_ACCESS, FALSE, mapName);
            if (!ht->FileMapping) {
                if (ht->Mutex) CloseHandle(ht->Mutex);
                delete ht;
                return nullptr;
            }

            ht->ServerStatusMapping = OpenFileMappingA(FILE_MAP_READ, FALSE, statusName);
            if (!ht->ServerStatusMapping) {
                CloseHandle(ht->FileMapping);
                if (ht->Mutex) CloseHandle(ht->Mutex);
                delete ht;
                return nullptr;
            }
        }

        ht->Addr = MapViewOfFile(ht->FileMapping, FILE_MAP_ALL_ACCESS, 0, 0, 0);
        if (!ht->Addr) {
            CloseHandle(ht->FileMapping);
            if (ht->File) CloseHandle(ht->File);
            if (ht->Mutex) CloseHandle(ht->Mutex);
            if (ht->ServerStatusMapping) CloseHandle(ht->ServerStatusMapping);
            delete ht;
            return nullptr;
        }

        const HTFileHeader* hdr = static_cast<const HTFileHeader*>(ht->Addr);
        ht->Capacity = hdr->Capacity;
        ht->SecSnapshotInterval = hdr->SecSnapshotInterval;
        ht->MaxKeyLength = hdr->MaxKeyLength;
        ht->MaxPayloadLength = hdr->MaxPayloadLength;
        ht->lastsnaptime = hdr->lastsnaptime;

        if (isStartServer) StartSnapshotThread(ht);

        return ht;
    }

    BOOL Snap(const HTHANDLE* hthandle)
    {
        if (!hthandle || !hthandle->Addr) return FALSE;
        HTHANDLE* ht = const_cast<HTHANDLE*>(hthandle);
        LockHT(ht);

        time_t now = time(NULL);
        static_cast<HTFileHeader*>(ht->Addr)->lastsnaptime = now;
        ht->lastsnaptime = now;

        DWORD total = static_cast<DWORD>(sizeof(HTFileHeader)) +
            static_cast<DWORD>(ht->Capacity) * static_cast<DWORD>(SlotSize(ht->MaxKeyLength, ht->MaxPayloadLength));

        BOOL ok = FlushViewOfFile(ht->Addr, total);
        if (ht->File) ok = ok && FlushFileBuffers(ht->File);
        if (!ok) SetError(ht, "Snap: flush failed");

        UnlockHT(ht);
        return ok;
    }

    BOOL Close(HTHANDLE* hthandle)
    {
        if (!hthandle) return FALSE;

        if (hthandle->SnapshotThread) {
            StopSnapshotThread(hthandle);
            Snap(hthandle);
        }

        if (hthandle->Addr) { UnmapViewOfFile(hthandle->Addr); hthandle->Addr = NULL; }
        if (hthandle->FileMapping) { CloseHandle(hthandle->FileMapping); hthandle->FileMapping = NULL; }
        if (hthandle->File) { CloseHandle(hthandle->File); hthandle->File = NULL; }
        if (hthandle->Mutex) { CloseHandle(hthandle->Mutex); hthandle->Mutex = NULL; }


        if (hthandle->ServerStatusMapping) {
            int* status = (int*)MapViewOfFile(hthandle->ServerStatusMapping, FILE_MAP_ALL_ACCESS, 0, 0, sizeof(int));
            if (status) {
                *status = 0;
                UnmapViewOfFile(status);
            }
            CloseHandle(hthandle->ServerStatusMapping);
            hthandle->ServerStatusMapping = NULL;
        }

        delete hthandle;
        return TRUE;
    }

    BOOL Insert(const HTHANDLE* hthandle, const Element* element)
    {
        if (!hthandle || !hthandle->Addr || !element) return FALSE;
        HTHANDLE* ht = const_cast<HTHANDLE*>(hthandle);
        LockHT(ht);

        if (element->keylength > ht->MaxKeyLength || element->payloadlength > ht->MaxPayloadLength) {
            SetError(ht, "Insert: key or payload exceeds maximum allowed length");
            UnlockHT(ht);
            return FALSE;
        }

        int hash = Hash(element->key, element->keylength, ht->Capacity);
        int insertIdx = -1;

        for (int i = 0; i < ht->Capacity; i++) {
            int   idx = (hash + i) % ht->Capacity;
            char* slot = GetSlot(ht, idx);
            char  status = slot[0];

            if (status == SLOT_DELETED) {
                if (insertIdx == -1) insertIdx = idx;
                continue;
            }
            if (status == SLOT_EMPTY) {
                if (insertIdx == -1) insertIdx = idx;
                break;
            }
            int klen;
            memcpy(&klen, slot + 1, sizeof(int));
            if (klen == element->keylength && memcmp(slot + 1 + sizeof(int), element->key, element->keylength) == 0) {
                SetError(ht, "Insert: key already exists");
                UnlockHT(ht);
                return FALSE;
            }
        }

        if (insertIdx == -1) {
            SetError(ht, "Insert: hash table is full");
            UnlockHT(ht);
            return FALSE;
        }

        char* slot = GetSlot(ht, insertIdx);
        slot[0] = SLOT_OCCUPIED;
        memcpy(slot + 1, &element->keylength, sizeof(int));
        memcpy(slot + 1 + sizeof(int), element->key, element->keylength);
        memcpy(slot + 1 + sizeof(int) + ht->MaxKeyLength, &element->payloadlength, sizeof(int));
        if (element->payload && element->payloadlength > 0)
            memcpy(slot + 1 + sizeof(int) + ht->MaxKeyLength + sizeof(int), element->payload, element->payloadlength);

        UnlockHT(ht);
        return TRUE;
    }

    BOOL Delete(const HTHANDLE* hthandle, const Element* element)
    {
        if (!hthandle || !hthandle->Addr || !element) return FALSE;
        HTHANDLE* ht = const_cast<HTHANDLE*>(hthandle);
        LockHT(ht);

        int idx = FindSlot(ht, element->key, element->keylength);
        if (idx == -1) {
            SetError(ht, "Delete: key not found");
            UnlockHT(ht);
            return FALSE;
        }
        GetSlot(ht, idx)[0] = SLOT_DELETED;
        UnlockHT(ht);
        return TRUE;
    }

    Element* Get(const HTHANDLE* hthandle, const Element* element)
    {
        if (!hthandle || !hthandle->Addr || !element) return nullptr;
        HTHANDLE* ht = const_cast<HTHANDLE*>(hthandle);
        LockHT(ht);

        int idx = FindSlot(ht, element->key, element->keylength);
        if (idx == -1) {
            SetError(ht, "Get: key not found");
            UnlockHT(ht);
            return nullptr;
        }

        char* slot = GetSlot(ht, idx);
        int klen;
        memcpy(&klen, slot + 1, sizeof(int));
        void* keyCopy = malloc(klen);
        memcpy(keyCopy, slot + 1 + sizeof(int), klen);

        int plen;
        memcpy(&plen, slot + 1 + sizeof(int) + ht->MaxKeyLength, sizeof(int));
        void* payloadCopy = nullptr;
        if (plen > 0) {
            payloadCopy = malloc(plen);
            memcpy(payloadCopy, slot + 1 + sizeof(int) + ht->MaxKeyLength + sizeof(int), plen);
        }
        UnlockHT(ht);
        return new Element(keyCopy, klen, payloadCopy, plen);
    }

    BOOL Update(const HTHANDLE* hthandle, const Element* oldelement, const void* newpayload, int newpayloadlength)
    {
        if (!hthandle || !hthandle->Addr || !oldelement) return FALSE;
        HTHANDLE* ht = const_cast<HTHANDLE*>(hthandle);
        LockHT(ht);

        if (newpayloadlength > ht->MaxPayloadLength) {
            SetError(ht, "Update: new payload exceeds maximum allowed length");
            UnlockHT(ht);
            return FALSE;
        }

        int idx = FindSlot(ht, oldelement->key, oldelement->keylength);
        if (idx == -1) {
            SetError(ht, "Update: key not found");
            UnlockHT(ht);
            return FALSE;
        }

        char* slot = GetSlot(ht, idx);
        memcpy(slot + 1 + sizeof(int) + ht->MaxKeyLength, &newpayloadlength, sizeof(int));
        memcpy(slot + 1 + sizeof(int) + ht->MaxKeyLength + sizeof(int), newpayload, newpayloadlength);

        UnlockHT(ht);
        return TRUE;
    }

    char* GetLastError(HTHANDLE* ht)
    {
        if (!ht) return nullptr;
        return ht->LastErrorMessage;
    }

    void print(const Element* element)
    {
        if (!element) { std::cout << "  [null element]\n"; return; }
        std::cout << "  Key    [" << element->keylength << "]: ";
        std::cout.write(static_cast<const char*>(element->key), element->keylength);
        std::cout << "\n  Value  [" << element->payloadlength << "]: ";
        if (element->payload && element->payloadlength > 0) {
            if (element->payloadlength == sizeof(int)) {
                int val = 0;
                memcpy(&val, element->payload, sizeof(int));
                std::cout << val;
            }
            else {
                std::cout.write(static_cast<const char*>(element->payload), element->payloadlength);
            }
        }
        std::cout << "\n";
    }
}