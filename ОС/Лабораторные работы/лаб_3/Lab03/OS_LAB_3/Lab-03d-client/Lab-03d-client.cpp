#include <windows.h>
#include <iostream>
#include <vector>
#include <string>

int computeGcd(int a, int b) {
    while (b != 0) {
        int temp = b;
        b = a % b;
        a = temp;
    }
    return a;
}

int main(int argc, char* argv[]) {
    if (argc < 4) {
        return 1;
    }

    int numberM = std::stoi(argv[1]);
    int lowerBound = std::stoi(argv[2]);
    int upperBound = std::stoi(argv[3]);

    std::vector<int> coprimeNumbers;
    for (int current = lowerBound; current <= upperBound; ++current) {
        if (computeGcd(current, numberM) == 1) {
            coprimeNumbers.push_back(current);
        }
    }

    HANDLE hStdoutPipe = GetStdHandle(STD_OUTPUT_HANDLE);
    if (hStdoutPipe == INVALID_HANDLE_VALUE) {
        return 1;
    }

    int totalCount = static_cast<int>(coprimeNumbers.size());
    DWORD bytesWritten;

    WriteFile(hStdoutPipe, &totalCount, sizeof(totalCount), &bytesWritten, NULL);

    if (totalCount > 0) {
        WriteFile(hStdoutPipe, coprimeNumbers.data(), totalCount * sizeof(int), &bytesWritten, NULL);
    }

    return 0;
}
