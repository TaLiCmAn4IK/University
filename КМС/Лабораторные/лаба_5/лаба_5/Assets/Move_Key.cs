using UnityEngine;

public class Move_Key : MonoBehaviour
{
    // Скорость перемещения (единиц в секунду)
    public float speed = 5f;

    void Update()
    {
        // Вектор направления перемещения
        Vector3 dir = Vector3.zero;

        // --- Ось Y: вверх/вниз (W/S) ---
        if (Input.GetKey(KeyCode.W)) dir.y += 1f;  // вверх
        if (Input.GetKey(KeyCode.S)) dir.y -= 1f;  // вниз

        // --- Ось X: влево/вправо (A/D) ---
        if (Input.GetKey(KeyCode.A)) dir.x -= 1f;  // влево
        if (Input.GetKey(KeyCode.D)) dir.x += 1f;  // вправо

        // --- Ось Z: приближение/отдаление (Q/E) ---
        if (Input.GetKey(KeyCode.Q)) dir.z += 1f;  // приближение
        if (Input.GetKey(KeyCode.E)) dir.z -= 1f;  // отдаление

        // Применяем перемещение
        transform.Translate(dir.normalized * speed * Time.deltaTime);
    }
}