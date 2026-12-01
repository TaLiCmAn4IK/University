#pragma once
#include <Windows.h>
#include <time.h>

#ifdef OS11_HTAPI_EXPORTS
#define HTAPI __declspec(dllexport)
#else
#define HTAPI __declspec(dllimport)
#endif

namespace HT
{
    struct HTAPI HTHANDLE
    {
        HTHANDLE();
        HTHANDLE(int Capacity, int SecSnapshotInterval,
            int MaxKeyLength, int MaxPayloadLength,
            const char FileName[512]);

        int    Capacity;
        int    SecSnapshotInterval;
        int    MaxKeyLength;
        int    MaxPayloadLength;
        char   FileName[512];
        HANDLE File;
        HANDLE FileMapping;
        HANDLE ServerStatusMapping; // Хэндл памяти для проверки жизни сервера
        LPVOID Addr;
        char   LastErrorMessage[512];
        time_t lastsnaptime;

        HANDLE        Mutex;
        HANDLE        SnapshotThread;
        volatile bool StopSnapshot;
    };

    struct HTAPI Element
    {
        Element();
        Element(const void* key, int keylength);
        Element(const void* key, int keylength,
            const void* payload, int payloadlength);
        Element(Element* oldelement,
            const void* newpayload, int newpayloadlength);

        const void* key;
        int         keylength;
        const void* payload;
        int         payloadlength;
    };

    HTAPI HTHANDLE* Create(int Capacity, int SecSnapshotInterval,
        int MaxKeyLength, int MaxPayloadLength,
        const char FileName[512]);

    HTAPI HTHANDLE* Open(const char FileName[512], bool isStartServer = false);

    HTAPI BOOL Snap(const HTHANDLE* hthandle);
    HTAPI BOOL Close(HTHANDLE* hthandle);
    HTAPI BOOL Insert(const HTHANDLE* hthandle, const Element* element);
    HTAPI BOOL Delete(const HTHANDLE* hthandle, const Element* element);
    HTAPI Element* Get(const HTHANDLE* hthandle, const Element* element);
    HTAPI BOOL Update(const HTHANDLE* hthandle, const Element* oldelement,
        const void* newpayload, int newpayloadlength);
    HTAPI char* GetLastError(HTHANDLE* ht);
    HTAPI void print(const Element* element);
}