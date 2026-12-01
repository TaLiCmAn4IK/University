using UnityEngine;

public class ObjectGenerator : MonoBehaviour
{
    // Публичная переменная для префаба сферы
    public GameObject prefab1;

    private float minX = -4f;
    private float maxX = 4f;
    private float minZ = -4f;
    private float maxZ = 4f;
    private float spawnHeight = 5f;

    void Update()
    {
        // 1. Генерация куба при нажатии на клавишу Q
        if (Input.GetKeyDown(KeyCode.Q))
        {
            SpawnCube();
        }

        // 2. Наклон плоскости при удержании клавиши W
        if (Input.GetKey(KeyCode.W))
        {
            transform.Rotate(0, 0, 20f * Time.deltaTime);
        }

        // 3. Генерация сферы из префаба при нажатии на Пробел
        if (Input.GetKeyDown(KeyCode.Space))
        {
            SpawnSphere();
        }
    }

    void SpawnCube()
    {
        float randomX = Random.Range(minX, maxX);
        float randomZ = Random.Range(minZ, maxZ);
        Vector3 spawnPosition = new Vector3(randomX, spawnHeight, randomZ);

        GameObject cube = GameObject.CreatePrimitive(PrimitiveType.Cube);
        cube.transform.position = spawnPosition;
        cube.AddComponent<Rigidbody>();
    }

    void SpawnSphere()
    {
        // Проверяем, прикрепил ли ты префаб в инспекторе, чтобы не было ошибок
        if (prefab1 != null)
        {
            float randomX = Random.Range(minX, maxX);
            float randomZ = Random.Range(minZ, maxZ);
            Vector3 spawnPosition = new Vector3(randomX, spawnHeight, randomZ);

            // Создаем экземпляр сферы из префаба
            Instantiate(prefab1, spawnPosition, Quaternion.identity);
        }
    }
}
