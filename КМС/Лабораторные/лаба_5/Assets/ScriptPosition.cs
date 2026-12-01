using UnityEngine;

public class ScriptPosition : MonoBehaviour
{
    // Скорость перемещения (единиц в секунду)
    public float speedX = 5f;
    public float speedY = 2f;
    public float speedZ = 1f;

    void Update()
    {
        // Перемещение по X (вправо), Y (вверх), Z (вперёд)
        // Умножение на Time.deltaTime делает движение независимым от FPS
        transform.position += new Vector3(
            speedX * Time.deltaTime,
            speedY * Time.deltaTime,
            speedZ * Time.deltaTime
        );
    }
}