using UnityEngine;

public class LightRotator : MonoBehaviour
{
    public Transform spotLight;
    public float rotationSpeed = 50f;

    // Метод сработает один раз в момент самого первого касания триггера
    private void OnTriggerEnter(Collider other)
    {
        Debug.LogWarning("КТО-ТО ВООБЩЕ КОСНУЛСЯ ТРИГГЕРА! Имя объекта: " + other.gameObject.name);
    }

    // Этот метод работает, пока игрок внутри
    private void OnTriggerStay(Collider other)
    {
        // Специально выводим сообщение без условий if
        Debug.Log("Объект находится внутри зоны: " + other.gameObject.name);

        if (spotLight != null)
        {
            // Вращаем свет
            spotLight.Rotate(Vector3.up * rotationSpeed * Time.deltaTime, Space.World);
        }
    }
}
