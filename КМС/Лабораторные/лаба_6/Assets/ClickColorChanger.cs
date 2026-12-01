using UnityEngine;
using UnityEngine.EventSystems;

public class ClickColorChanger : MonoBehaviour, IPointerClickHandler
{
    // Переменная, определяющая силу физического удара по кубу
    private float force = 300f;

    public void OnPointerClick(PointerEventData eventData)
    {
        // 1. Смена цвета (уже знакомый нам код)
        float red = Random.Range(0.0f, 1.0f);
        float green = Random.Range(0.0f, 1.0f);
        float blue = Random.Range(0.0f, 1.0f);
        Color col1 = new Color(red, green, blue);
        gameObject.GetComponent<Renderer>().material.color = col1;

        // 2. Физический сдвиг от щелчка мыши
        // Вектор точки удара в глобальных координатах сцены
        Vector3 target = eventData.pointerPressRaycast.worldPosition;

        // Вектор положения камеры, откуда производится клик
        Vector3 collid = Camera.main.transform.position;

        // Рассчитываем направление удара (от камеры к точке клика) и нормализуем его
        Vector3 distance = target - collid;
        Vector3 direction = distance.normalized;

        // Переопределяем вектор воздействия с учетом силы удара
        Vector3 finalForce = direction * force;

        // Применяем силу к физическому компоненту в конкретной точке клика
        Rigidbody rb = gameObject.GetComponent<Rigidbody>();
        if (rb != null)
        {
            rb.AddForceAtPosition(finalForce, target);
        }
    }
}
