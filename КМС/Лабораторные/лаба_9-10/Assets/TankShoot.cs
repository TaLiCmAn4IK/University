using UnityEngine;

public class TankShoot : MonoBehaviour
{
    public GameObject corePrefab; // Ссылка на префаб снаряда core
    public Transform firePoint;   // Точка на кончике дула (FirePoint)

    void Update()
    {
        // Выстрел при нажатии на Пробел
        if (Input.GetKeyDown(KeyCode.Space))
        {
            // Создаем снаряд в точке FirePoint с её поворотом
            Instantiate(corePrefab, firePoint.position, firePoint.rotation);

            // Проигрываем звук выстрела со ствола
            AudioSource shootAudio = GetComponent<AudioSource>();
            if (shootAudio != null && shootAudio.clip != null)
            {
                shootAudio.PlayOneShot(shootAudio.clip);
            }
        }
    }
}
