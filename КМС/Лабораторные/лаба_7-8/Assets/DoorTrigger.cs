using UnityEngine;

public class DoorTrigger : MonoBehaviour
{
    [Header("Ссылка на дверь")]
    public GameObject door; // Перетащите сюда объект Door в Инспекторе

    [Header("Настройки движения двери")]
    public Vector3 openOffset = new Vector3(0, 5f, 0); // На сколько сдвинется дверь (вверх на 5 метров)
    public float speed = 3f; // Скорость открытия двери

    private Vector3 closedPosition;
    private Vector3 openPosition;
    private bool isPlayerInside = false;

    void Start()
    {
        if (door != null)
        {
            // Запоминаем начальную (закрытую) позицию двери
            closedPosition = door.transform.position;
            // Вычисляем позицию, где дверь будет открыта
            openPosition = closedPosition + openOffset;
        }
    }

    void Update()
    {
        if (door == null) return;

        // Плавно двигаем дверь в зависимости от того, находится ли игрок внутри триггера
        if (isPlayerInside)
        {
            door.transform.position = Vector3.Lerp(door.transform.position, openPosition, Time.deltaTime * speed);
        }
        else
        {
            door.transform.position = Vector3.Lerp(door.transform.position, closedPosition, Time.deltaTime * speed);
        }
    }

    // Пункты 18-20: Срабатывает, когда объект входит в триггер
    private void OnTriggerEnter(Collider other)
    {
        if (other.gameObject.name == "Player")
        {
            isPlayerInside = true;
            Debug.Log("Игрок вошел в зону триггера. Дверь открывается!");
        }
    }

    // Пункты 21-23: Срабатывает, когда объект выходит из триггера
    private void OnTriggerExit(Collider other)
    {
        if (other.gameObject.name == "Player")
        {
            isPlayerInside = false;
            Debug.Log("Игрок вышел из зоны триггера. Дверь закрывается!");
        }
    }
}
