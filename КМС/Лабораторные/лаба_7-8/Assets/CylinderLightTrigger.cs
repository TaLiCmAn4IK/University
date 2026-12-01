using UnityEngine;

public class CylinderLightTrigger : MonoBehaviour
{
    [Header("Ссылки на объекты")]
    // Ссылка на сам цилиндр
    public Transform cylinder;
    // Ссылки на три источника света
    public Light point1;
    public Light point2;
    public Light point3;

    [Header("Настройки")]
    public float rotationSpeed = 45f;      // Скорость вращения цилиндра
    public float maxIntensity = 20f;       // Максимальная яркость света
    public float fadeSpeed = 2f;           // Скорость изменения яркости

    private bool isPlayerInside = false;

    void Update()
    {
        // Если игрок (или робот) находится внутри триггера
        if (isPlayerInside)
        {
            // 1. Плавно увеличиваем яркость от текущей до максимальной
            if (point1 != null) point1.intensity = Mathf.MoveTowards(point1.intensity, maxIntensity, fadeSpeed * Time.deltaTime);
            if (point2 != null) point2.intensity = Mathf.MoveTowards(point2.intensity, maxIntensity, fadeSpeed * Time.deltaTime);
            if (point3 != null) point3.intensity = Mathf.MoveTowards(point3.intensity, maxIntensity, fadeSpeed * Time.deltaTime);

            // 2. Вращаем цилиндр вокруг его оси Y
            if (cylinder != null)
            {
                cylinder.Rotate(Vector3.up * rotationSpeed * Time.deltaTime, Space.World);
            }
        }
        else
        {
            // Когда никто не в триггере, плавно гасим свет обратно до 0
            if (point1 != null) point1.intensity = Mathf.MoveTowards(point1.intensity, 0f, fadeSpeed * Time.deltaTime);
            if (point2 != null) point2.intensity = Mathf.MoveTowards(point2.intensity, 0f, fadeSpeed * Time.deltaTime);
            if (point3 != null) point3.intensity = Mathf.MoveTowards(point3.intensity, 0f, fadeSpeed * Time.deltaTime);
        }
    }

    private void OnTriggerEnter(Collider other)
    {
        // Срабатывает на любого из двух персонажей (Player или robot)
        if (other.CompareTag("Player") || other.gameObject.name == "Player" || other.gameObject.name == "robot")
        {
            isPlayerInside = true;
        }
    }

    private void OnTriggerExit(Collider other)
    {
        if (other.CompareTag("Player") || other.gameObject.name == "Player" || other.gameObject.name == "robot")
        {
            isPlayerInside = false;
        }
    }
}
