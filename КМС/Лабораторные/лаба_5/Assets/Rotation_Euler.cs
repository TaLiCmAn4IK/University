using UnityEngine;

public class Rotation_Euler : MonoBehaviour
{
    // Скорости вращения вокруг осей X и Z (градусов в секунду)
    public float speedX = 60f;
    public float speedZ = 45f;

    void Update()
    {
        // Вращение через eulerAngles — зависит от порядка предыдущих поворотов
        Vector3 angles = transform.eulerAngles;
        angles.x += speedX * Time.deltaTime;
        angles.z += speedZ * Time.deltaTime;
        transform.eulerAngles = angles;
    }
}