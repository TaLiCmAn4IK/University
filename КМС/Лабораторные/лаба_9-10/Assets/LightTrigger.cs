using UnityEngine;

public class LightTrigger : MonoBehaviour
{
    // Ссылка на источник света (перетаскивается в Инспекторе)
    public Light targetLight;

    // Метод срабатывает при ВХОДЕ в триггер
    public void OnTriggerEnter(Collider other)
    {
        // Исправлено: CompareTag написан с большой буквы
        if (other.attachedRigidbody != null &&
           (other.attachedRigidbody.gameObject.name == "corpus" || other.attachedRigidbody.gameObject.CompareTag("Player")))
        {
            if (targetLight != null)
            {
                targetLight.intensity = 1000f; // Включаем свет
            }
        }
    }

    // Метод срабатывает при ВЫХОДЕ из триггера
    public void OnTriggerExit(Collider other)
    {
        // Исправлено: CompareTag написан с большой буквы
        if (other.attachedRigidbody != null &&
           (other.attachedRigidbody.gameObject.name == "corpus" || other.attachedRigidbody.gameObject.CompareTag("Player")))
        {
            if (targetLight != null)
            {
                targetLight.intensity = 0f; // Выключаем свет
            }
        }
    }
}
