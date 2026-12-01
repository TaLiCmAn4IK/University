using UnityEngine;

public class Rotation_Quaternion : MonoBehaviour
{
    private Quaternion startRotation;
    private float angle = 0f;

    public float speed = 60f;

    [Header("Произвольная ось вращения")]
    public bool useCustomAxis = false;
    // Проекции вектора на оси координат (НЕ угол поворота!)
    public Vector3 customAxis = new Vector3(1f, 1f, 0f);

    void Start()
    {
        startRotation = transform.rotation;
    }

    void Update()
    {
        angle += speed * Time.deltaTime;

        if (useCustomAxis)
        {
            // Вращение вокруг произвольной оси, заданной вектором Vector3(x,y,z)
            transform.rotation = startRotation *
                Quaternion.AngleAxis(angle, customAxis.normalized);
            return;
        }

        // Обычный режим — вокруг X и Z
        Quaternion rotX = Quaternion.AngleAxis(angle, Vector3.right);
        Quaternion rotZ = Quaternion.AngleAxis(angle, Vector3.forward);
        transform.rotation = startRotation * rotX * rotZ;
    }
}