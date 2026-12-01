using UnityEngine;

public class CoreMove : MonoBehaviour
{
    public float speed = 50f;         // Скорость полета снаряда
    public float lifeTime = 4f;       // Время жизни снаряда
    public float hitForce = 150f;     // Сила отталкивания цели
    public float hitRadius = 2.5f;    // Радиус обнаружения попадания снаряда
    public GameObject explosion1;     // Префаб взрыва (Explosion)

    private bool hasExploded = false;

    void Start()
    {
        Destroy(gameObject, lifeTime);
    }

    void Update()
    {
        if (hasExploded) return;

        // Двигаем снаряд вперед
        transform.Translate(Vector3.forward * speed * Time.deltaTime);

        // Проверяем все физические коллайдеры вокруг снаряда (игнорируя большие триггеры)
        Collider[] hits = Physics.OverlapSphere(transform.position, hitRadius, Physics.DefaultRaycastLayers, QueryTriggerInteraction.Ignore);
        foreach (Collider hit in hits)
        {
            // Проверяем тег на самом объекте или на его родительском corpus
            Transform targetRoot = hit.transform;
            while (targetRoot != null)
            {
                if (targetRoot.CompareTag("goal") || targetRoot.CompareTag("Player"))
                {
                    HandleHit(targetRoot.gameObject);
                    return;
                }
                targetRoot = targetRoot.parent;
            }
        }
    }

    void HandleHit(GameObject target)
    {
        hasExploded = true;

        // Звук взрыва
        AudioSource targetAudio = target.GetComponent<AudioSource>();
        if (targetAudio != null && targetAudio.clip != null)
        {
            targetAudio.PlayOneShot(targetAudio.clip);
        }

        // Импульс отталкивания
        Rigidbody targetRb = target.GetComponent<Rigidbody>();
        if (targetRb != null)
        {
            targetRb.AddForce(transform.forward * hitForce, ForceMode.Impulse);
        }

        // Эффект взрыва
        if (explosion1 != null)
        {
            Instantiate(explosion1, transform.position, Quaternion.identity);
        }

        // Скрываем снаряд
        Renderer rend = GetComponent<Renderer>();
        if (rend != null) rend.enabled = false;

        Collider col = GetComponent<Collider>();
        if (col != null) col.enabled = false;

        Destroy(gameObject, 1f);
    }
}
