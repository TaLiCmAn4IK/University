#define _CRT_SECURE_NO_WARNINGS
#include <iostream>
#include <cstdlib>
#include <windows.h>

int main(int argc, char* argv[]) {
    int iterations = 0;

    if (argc > 1) {
        iterations = std::atoi(argv[1]);
    }
    else {
        const char* env = std::getenv("ITER_NUM");
        if (env) {
            iterations = std::atoi(env);
        }
    }

    if (iterations <= 0) {
        std::cerr << "[CRITICAL ERROR]: Iteration parameter is missing or invalid." << std::endl;
        ExitProcess(1);
    }

    DWORD pid = GetCurrentProcessId();
    std::cout << "[START] Total execution steps: " << iterations << std::endl;

    for (int i = 1; i <= iterations; ++i) {
        std::cout << "Step #" << i << " | Active PID: " << pid << std::endl;
        Sleep(500);
    }

    return 0;
}
