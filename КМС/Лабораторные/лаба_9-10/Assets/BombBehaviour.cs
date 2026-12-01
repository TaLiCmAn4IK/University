using UnityEngine;

public class BombBehaviour : MonoBehaviour
{
    [Header("Звук взрыва бомбы")]
    public AudioClip explosionSound; // Сюда в Инспекторе перетащим краткий звук взрыва

    private void OnCollisionEnter(Collision collision)
    {
        // 1. Если бомба коснулась земли (Plane)
        if (collision.gameObject.name.Contains("Plane") || collision.gameObject.name.Contains("plane"))
        {
            PlayExplosionSound();
            Destroy(gameObject);  // Уничтожаем бомбу
        }

        // 2. Если бомба попала в танк
        if (collision.gameObject.name.Contains("corpus") || collision.gameObject.name.Contains("stvol") || collision.gameObject.name.Contains("bashnya"))
        {
            PlayExplosionSound();
            Destroy(gameObject);  // Уничтожаем бомбу при попадании
        }
    }

    private void PlayExplosionSound()
    {
        // Проверяем, назначен ли аудиофайл взрыва и существует ли вообще камера на сцене
        if (explosionSound != null && Camera.main != null)
        {
            // Воспроизводим звук прямо в точке нахождения камеры (в ушах игрока) на полной громкости.
            // Этот способ гарантирует, что звук НЕ оборвется при моментальном удалении (Destroy) префаба бомбы!
            AudioSource.PlayClipAtPoint(explosionSound, Camera.main.transform.position, 1f);
        }
    }
}
