#include <Windows.h>
#include <iostream>
#include <string>
#include "HT.h"

void Assert(bool condition, const std::string& testName) {
    if (condition) {
        std::cout << "[УСПЕХ] " << testName << std::endl;
    }
    else {
        std::cout << "[ОШИБКА] " << testName << std::endl;
    }
}

int main()
{
    SetConsoleOutputCP(65001);
    SetConsoleCP(65001);

    const char* filePath = "C:\\Windows\\Temp\\HTtestcase.ht";
    HT::HTHANDLE* ht = HT::Create(3, 0, 10, 20, filePath);

    if (!ht || ht->File == INVALID_HANDLE_VALUE) {
        std::cout << "Критическая ошибка: не удалось создать хранилище." << std::endl;
        return 1;
    }

    std::cout << "=== [Задание 04] Автоматизированное тестирование Test Case HT API ===" << std::endl;

    bool t1_insert = HT::Insert(ht, new HT::Element("key1", 4, "data1", 5));
    HT::Element* t1_get = HT::Get(ht, new HT::Element("key1", 4));
    Assert(t1_insert && t1_get != nullptr, "Т1: Добавление и чтение существующего элемента");

    bool t2_duplicate = HT::Insert(ht, new HT::Element("key1", 4, "data2", 5));
    Assert(t2_duplicate == false, "Т2: Запрет на добавление дубликата ключа");

    HT::Element* t3_get = HT::Get(ht, new HT::Element("ghost", 5));
    Assert(t3_get == nullptr, "Т3: Поиск несуществующего ключа возвращает nullptr");

    bool t4_update = HT::Update(ht, new HT::Element("key1", 4), "new_data", 8);
    HT::Element* t4_get = HT::Get(ht, new HT::Element("key1", 4));
    Assert(t4_update && t4_get != nullptr && t4_get->payloadlength == 8, "Т4: Успешное обновление данных (Update)");

    bool t5_update_fail = HT::Update(ht, new HT::Element("ghost", 5), "none", 4);
    Assert(t5_update_fail == false, "Т5: Отказ при обновлении несуществующего ключа");

    bool t6_delete = HT::Delete(ht, new HT::Element("key1", 4));
    HT::Element* t6_get_after = HT::Get(ht, new HT::Element("key1", 4));
    Assert(t6_delete && t6_get_after == nullptr, "Т6: Удаление элемента стирает его из выборки");

    bool t7_delete_fail = HT::Delete(ht, new HT::Element("key1", 4));
    Assert(t7_delete_fail == false, "Т7: Повторное удаление элемента возвращает ошибку");

    bool t8_long_key = HT::Insert(ht, new HT::Element("very_long_key_123", 17, "data", 4));
    Assert(t8_long_key == false, "Т8: Отказ при превышении максимальной длины ключа");

    bool t9_long_payload = HT::Insert(ht, new HT::Element("key2", 4, "this_payload_is_too_long", 24));
    Assert(t9_long_payload == false, "Т9: Отказ при превышении максимальной длины данных");

    HT::Insert(ht, new HT::Element("k1", 2, "v1", 2));
    HT::Insert(ht, new HT::Element("k2", 2, "v2", 2));
    HT::Insert(ht, new HT::Element("k3", 2, "v3", 2));
    bool t10_overflow = HT::Insert(ht, new HT::Element("k4", 2, "v4", 2));
    Assert(t10_overflow == false, "Т10: Отказ при переполнении хранилища (Capacity = 3)");

    bool t11_snap = HT::Snap(ht);
    Assert(t11_snap == true, "Т11: Принудительное сохранение на диск (Snap)");

    HT::Close(ht);
    ht = HT::Open(filePath);
    HT::Element* t12_get = HT::Get(ht, new HT::Element("k1", 2));
    Assert(ht != nullptr && t12_get != nullptr, "Т12: Сохранение данных после Close и повторного Open");

    HT::Close(ht);
    std::cout << "\nВсе автоматические тест-кейсы выполнены." << std::endl;

    system("pause");
    return 0;
}