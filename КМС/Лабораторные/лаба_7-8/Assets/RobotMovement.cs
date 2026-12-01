using UnityEngine;

public class RobotMovement : MonoBehaviour
{
    // Скорость движения кубика
    public float speed = 5f;

    void Update()
    {
        Vector3 direction = Vector3.zero;

        // Настройка клавиш по заданию: E, R, T, Y
        if (Input.GetKey(KeyCode.E)) direction += Vector3.forward; // Вперед
        if (Input.GetKey(KeyCode.R)) direction += Vector3.back;    // Назад
        if (Input.GetKey(KeyCode.T)) direction += Vector3.left;    // Влево
        if (Input.GetKey(KeyCode.Y)) direction += Vector3.right;   // Вправо

        // Перемещаем кубик в пространстве
        transform.Translate(direction.normalized * speed * Time.deltaTime, Space.World);
    }
}
