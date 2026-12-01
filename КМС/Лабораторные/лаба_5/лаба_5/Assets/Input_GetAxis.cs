using UnityEngine;

public class Input_GetAxis : MonoBehaviour
{
    private float x;
    private float z;

    private float rotX;
    private float rotY;

    private float pitch = 0f;

    public float moveSpeed = 5f;

    // Раздельная чувствительность мыши
    public float mouseSensitivityX = 300f;  // вокруг Y (влево-вправо)
    public float mouseSensitivityY = 300f;  // вокруг X (вверх-вниз)

    void Update()
    {
        // --- Перемещение ---
        x = Input.GetAxis("Horizontal");
        z = Input.GetAxis("Vertical");

        transform.Translate(x * moveSpeed * Time.deltaTime, 0f,
                            z * moveSpeed * Time.deltaTime);

        // --- Вращение мышью ---
        rotY = Input.GetAxis("Mouse X");
        rotX = Input.GetAxis("Mouse Y");

        // Вращение вокруг Y
        transform.Rotate(0f, rotY * mouseSensitivityX * Time.deltaTime, 0f);

        // Вращение по вертикали с Clamp
        pitch -= rotX * mouseSensitivityY * Time.deltaTime;
        pitch = Mathf.Clamp(pitch, 0f, 90f);

        Vector3 e = transform.eulerAngles;
        e.x = pitch;
        transform.eulerAngles = e;
    }
}