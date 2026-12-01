using UnityEngine;

public class DoubleDoorTrigger : MonoBehaviour
{
    [Header("Настройки ворот")]
    public Transform leftDoor;
    public Transform rightDoor;
    public Vector3 leftOpenOffset = new Vector3(0, 0, -2f);
    public Vector3 rightOpenOffset = new Vector3(0, 0, 2f);
    public float openSpeed = 3f;

    [Header("Настройки полета куба (Пункт 21-22)")]
    // Ссылка на плоский продолговатый куб над цилиндром
    public Transform flyingCube;
    // Скорость вращения
    public float flyRotateSpeed = 90f;
    // Направление и скорость полета (например, медленно вверх и вперед по оси Z)
    public Vector3 flyDirection = new Vector3(0, 0.5f, 1f);

    private Vector3 leftClosedPos;
    private Vector3 rightClosedPos;
    private Vector3 leftOpenPos;
    private Vector3 rightOpenPos;

    private bool isPlayerInside = false;
    private bool isRobotInside = false;

    void Start()
    {
        if (leftDoor != null)
        {
            leftClosedPos = leftDoor.position;
            leftOpenPos = leftClosedPos + leftOpenOffset;
        }

        if (rightDoor != null)
        {
            rightClosedPos = rightDoor.position;
            rightOpenPos = rightClosedPos + rightOpenOffset;
        }
    }

    void Update()
    {
        // 1. ЛОГИКА ВОРОТ (для Игрока)
        if (leftDoor != null && rightDoor != null)
        {
            Vector3 targetLeft = isPlayerInside ? leftOpenPos : leftClosedPos;
            Vector3 targetRight = isPlayerInside ? rightOpenPos : rightClosedPos;

            leftDoor.position = Vector3.Lerp(leftDoor.position, targetLeft, Time.deltaTime * openSpeed);
            rightDoor.position = Vector3.Lerp(rightDoor.position, targetRight, Time.deltaTime * openSpeed);
        }

        // 2. ЛОГИКА КУБА (Пункт 22: выполняется непрерывно, пока robot в триггере)
        if (isRobotInside && flyingCube != null)
        {
            // Вращаем куб вокруг своей оси Y
            flyingCube.Rotate(Vector3.up * flyRotateSpeed * Time.deltaTime);
            // Двигаем его вперед/вверх над сценой
            flyingCube.Translate(flyDirection * Time.deltaTime, Space.World);
        }
    }

    // Срабатывает при входе в триггер
    private void OnTriggerEnter(Collider other)
    {
        // Если зашел обычный игрок — открываем ворота
        if (other.CompareTag("Player") || other.gameObject.name == "Player")
        {
            isPlayerInside = true;
        }

        // Если зашел именно робот — активируем полет и вращение куба
        if (other.gameObject.name == "robot")
        {
            isRobotInside = true;
            Debug.LogWarning("Робот в триггере! Куб полетел!");
        }
    }

    // Срабатывает при выходе из триггера
    private void OnTriggerExit(Collider other)
    {
        if (other.CompareTag("Player") || other.gameObject.name == "Player")
        {
            isPlayerInside = false;
        }

        if (other.gameObject.name == "robot")
        {
            isRobotInside = false;
        }
    }
}
