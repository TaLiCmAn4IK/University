using UnityEngine;

public class ScriptScale : MonoBehaviour
{
    public float stepX = 0.008f;   // приращение по X
    public float stepY = 0.008f;   // приращение по Y

    void FixedUpdate()
    {
        // Масштабирование через transform.localScale и Vector3(x, y, z)
        transform.localScale += new Vector3(stepX, stepY, 0f);
    }
}