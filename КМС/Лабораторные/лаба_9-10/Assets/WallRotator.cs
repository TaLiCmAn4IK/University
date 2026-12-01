using UnityEngine;

public class WallRotator : MonoBehaviour
{
    // Ссылка на саму стену, которую будем крутить
    public Transform wallTransform;
    public float rotationSpeed = 50f;

    // Функция срабатывает каждый кадр, пока танк находится внутри зоны
    private void OnTriggerStay(Collider other)
    {
        if (other.name.Contains("corpus"))
        {
            if (wallTransform != null)
            {
                // Вращаем стену вокруг вертикальной оси Y
                wallTransform.Rotate(Vector3.up * rotationSpeed * Time.deltaTime);
            }
        }
    }
}
