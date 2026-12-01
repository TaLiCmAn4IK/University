using UnityEngine;

public class Rotation_Rotate : MonoBehaviour
{
    // Скорость вращения вокруг оси Y (градусов в секунду)
    public float speedY = 90f;

    void Update()
    {
        // Вращение вокруг вертикальной оси Y с использованием метода Rotate()
        transform.Rotate(0f, speedY * Time.deltaTime, 0f);
    }
}