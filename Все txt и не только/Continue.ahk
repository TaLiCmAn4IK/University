#Requires AutoHotkey v2.0

; Горячая клавиша: Ctrl+Alt+V
^!v::
{
    ; 1. Открыть нейросеть (Ctrl+I)
    Send "^i"
    Sleep 300

    ; 2. Вставить текст из буфера обмена (Ctrl+V)
    Send "^v"
    Sleep 150

    ; 3. Отправить запрос (Enter)
    Send "{Enter}"
    Sleep 200

    ; 4. Закрыть панель нейросети (Ctrl+B)
    Send "^b"
}
return