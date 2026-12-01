#include <windows.h>
#include <iostream>
#include <vector>
#include <string>
#include <cmath>

using namespace std;

__declspec(thread) int* t_localBuffer = nullptr;
int* g_globalArray = nullptr;
int g_globalCount = 0;

struct ThreadArgs {
    int start;
    int end;
};

bool IsPrime(int num) {
    if (num < 2) return false;
    for (int i = 2; i <= sqrt(num); ++i) {
        if (num % i == 0) return false;
    }
    return true;
}

DWORD WINAPI L4Primes(LPVOID lpParam) {
    ThreadArgs* args = reinterpret_cast<ThreadArgs*>(lpParam);

    t_localBuffer = new int[args->end - args->start + 1];
    int localCount = 0;

    for (int i = args->start; i <= args->end; ++i) {
        if (IsPrime(i)) {
            t_localBuffer[localCount++] = i;
        }
    }

    for (int i = 0; i < localCount; ++i) {
        g_globalArray[g_globalCount++] = t_localBuffer[i];
    }

    delete[] t_localBuffer;
    delete args;
    return 0;
}

int main(int argc, char* argv[]) {
    if (argc < 4) {
        cout << "Usage: Lab-04p2 <threads> <start> <end>" << endl;
        return 1;
    }

    int numThreads = atoi(argv[1]);
    int rangeStart = atoi(argv[2]);
    int rangeEnd = atoi(argv[3]);

    if (numThreads <= 0 || rangeStart > rangeEnd) {
        return 1;
    }

    g_globalArray = new int[rangeEnd - rangeStart + 1];

    HANDLE* threads = new HANDLE[numThreads];
    int totalRange = rangeEnd - rangeStart + 1;
    int step = totalRange / numThreads;

    for (int i = 0; i < numThreads; ++i) {
        ThreadArgs* args = new ThreadArgs();
        args->start = rangeStart + i * step;
        args->end = (i == numThreads - 1) ? rangeEnd : (args->start + step - 1);

        threads[i] = CreateThread(nullptr, 0, L4Primes, args, 0, nullptr);
    }

    WaitForMultipleObjects(numThreads, threads, TRUE, INFINITE);

    for (int i = 0; i < g_globalCount - 1; ++i) {
        for (int j = 0; j < g_globalCount - i - 1; ++j) {
            if (g_globalArray[j] > g_globalArray[j + 1]) {
                int temp = g_globalArray[j];
                g_globalArray[j] = g_globalArray[j + 1];
                g_globalArray[j + 1] = temp;
            }
        }
    }

    for (int i = 0; i < g_globalCount; ++i) {
        cout << g_globalArray[i] << " ";
    }
    cout << endl;

    for (int i = 0; i < numThreads; ++i) {
        CloseHandle(threads[i]);
    }

    delete[] threads;
    delete[] g_globalArray;

    return 0;
}
