using UnityEngine;

public class PlayerController : MonoBehaviour
{
    [Header("Настройки движения")]
    public float moveSpeed = 5f;
    public float rotateSpeed = 100f;

    [Header("Текстуры для наложения (Шаг 6)")]
    public Texture textureToApply; // Перетащите сюда картинку 666 в Инспекторе

    [Header("Ссылка на Cube1 (Шаг 7)")]
    public GameObject cube1; // Перетащите сюда Cube1 из Hierarchy
    public KeyCode textureKey = KeyCode.T; // Клавиша для смены текстуры Cube1

    void Update()
    {
        // Шаг 4: Движение WASD в плоскости X-Z
        float moveX = Input.GetAxis("Horizontal") * moveSpeed * Time.deltaTime;
        float moveZ = Input.GetAxis("Vertical") * moveSpeed * Time.deltaTime;
        transform.Translate(moveX, 0, moveZ);

        // Шаг 4: Поворот мышью по горизонтали (Mouse X)
        float mouseX = Input.GetAxis("Mouse X") * rotateSpeed * Time.deltaTime;
        transform.Rotate(0, mouseX, 0);

        // Шаг 7: Изменение текстуры Cube1 напрямую по нажатию клавиши T
        if (Input.GetKeyDown(textureKey))
        {
            if (cube1 != null && textureToApply != null)
            {
                Material mat = cube1.GetComponent<Renderer>().material;
                mat.color = Color.white; // Сбрасываем цвет на белый, чтобы картинку было хорошо видно
                mat.mainTexture = textureToApply;
                Debug.Log("Текстура на Cube1 изменена по нажатию клавиши!");
            }
        }
    }

    // Шаг 5 и 6: Обработка физического столкновения
    private void OnCollisionEnter(Collision col)
    {
        // Проверяем, что столкнулись с кубом (Cube1 или Cube2)
        if (col.gameObject.name == "Cube1" || col.gameObject.name == "Cube2")
        {
            Material mat = col.gameObject.GetComponent<Renderer>().material;

            // Шаг 6: Если текстура загружена, накладываем её на чистый белый фон
            if (textureToApply != null)
            {
                mat.color = Color.white; // Белый цвет делает картинку яркой и исходной
                mat.mainTexture = textureToApply;
            }
            else
            {
                // Шаг 5: Если картинка не выбрана, просто красим куб в красный цвет
                mat.color = Color.red;
            }

            Debug.Log("Произошло столкновение с: " + col.gameObject.name);
        }
    }
}
