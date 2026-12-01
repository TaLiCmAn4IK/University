using System.Collections;
using UnityEngine;

public class Bot : MonoBehaviour
{
    [Header("Настройки движения и стрельбы")]
    public float moveSpeed = 0.5f;        // Скорость движения бота
    public float rotSpeedTank = 2.0f;     // Скорость поворота корпуса бота
    public float rotSpeedBash = 3.0f;     // Скорость поворота башни бота
    public float chaseDistance = 90.0f;   // Дистанция, с которой бот начинает ехать

    [Header("Ссылки на объекты")]
    public Transform bash;                // Башня бота (bashnya)
    public Transform stvol;               // Ствол бота (stvol)
    public Transform firePoint;           // Точка вылета на конце ствола (FirePoint)
    public GameObject core;               // Префаб снаряда (core)

    private bool canShoot = true;

    private void OnTriggerStay(Collider other)
    {
        if (other.CompareTag("Player"))
        {
            float distance = Vector3.Distance(other.transform.position, transform.position);

            Vector3 relativePos = other.transform.position - transform.position;
            relativePos.y = 0;

            Quaternion newRot = Quaternion.LookRotation(relativePos) * Quaternion.AngleAxis(-90, Vector3.up);

            if (bash != null)
            {
                bash.rotation = Quaternion.Slerp(bash.rotation, newRot, Time.deltaTime * rotSpeedBash);

                // Проверяем угол между текущим поворотом башни и целевым на игрока
                float angleToPlayer = Quaternion.Angle(bash.rotation, newRot);

                // Если башня почти навелась на игрока (угол меньше 15 градусов) — стреляем!
                if (angleToPlayer < 15f && canShoot)
                {
                    StartCoroutine(BotShoot());
                }
            }

            // Бот едет навстречу игроку
            if (distance < chaseDistance)
            {
                transform.rotation = Quaternion.Slerp(transform.rotation, newRot, Time.deltaTime * rotSpeedTank);
                transform.position = Vector3.Lerp(transform.position, other.transform.position, Time.deltaTime * moveSpeed);
            }
        }
    }

    IEnumerator BotShoot()
    {
        canShoot = false;

        Transform spawnPoint = firePoint != null ? firePoint : stvol;
        if (spawnPoint != null && core != null)
        {
            Instantiate(core, spawnPoint.position, spawnPoint.rotation);
        }

        if (stvol != null)
        {
            AudioSource audio = stvol.GetComponent<AudioSource>();
            if (audio != null && audio.clip != null)
            {
                audio.PlayOneShot(audio.clip);
            }
        }

        yield return new WaitForSeconds(2.0f); // Стреляет каждые 2 секунды
        canShoot = true;
    }
}
