using UnityEngine;
using UnityEngine.InputSystem;

public class TankController : MonoBehaviour
{
    [Header("Настройки движения корпуса")]
    public float moveSpeed = 15f;
    public float turboMultiplier = 70f; // Мощное турбо-ускорение при зажатом Shift
    public float rotateSpeed = 60f;

    [Header("Ссылки на части танка")]
    public Transform turret;
    public Transform gun;

    [Header("Настройки башни и ствола")]
    public float turretRotateSpeed = 45f;
    public float gunTiltSpeed = 30f;
    public float minGunAngle = -10f;
    public float maxGunAngle = 10f;

    private float currentGunPitch = 0f;

    [Header("Настройки бомбардировки (Пункт 16)")]
    public GameObject bombPrefab; // Сюда перетащим красную капсулу из Assets

    private AudioSource motorAudio; // Компонент для звука движения танка

    void Start()
    {
        // Ищем AudioSource сначала на самом объекте, а если его нет — на дочерних (например, на corpus)
        motorAudio = GetComponentInChildren<AudioSource>();

        if (motorAudio != null)
        {
            motorAudio.volume = 0f; // Глушим звук в самом начале игры
            motorAudio.Play();      // Сразу запускаем воспроизведение в беззвучном режиме
        }
    }

    void Update()
    {
        // 1. ДВИЖЕНИЕ КОРПУСА + ТУРБО НА SHIFT
        float moveInput = 0f;
        float rotateInput = 0f;
        bool isTurbo = false;

        if (Keyboard.current != null)
        {
            if (Keyboard.current.wKey.isPressed || Keyboard.current.upArrowKey.isPressed) moveInput = 1f;
            if (Keyboard.current.sKey.isPressed || Keyboard.current.downArrowKey.isPressed) moveInput = -1f;
            if (Keyboard.current.aKey.isPressed || Keyboard.current.leftArrowKey.isPressed) rotateInput = -1f;
            if (Keyboard.current.dKey.isPressed || Keyboard.current.rightArrowKey.isPressed) rotateInput = 1f;

            // Прямая проверка Левого и Правого Shift
            isTurbo = Keyboard.current.leftShiftKey.isPressed || Keyboard.current.rightShiftKey.isPressed;
        }

        // Расчет итоговой скорости (обычной или турбо)
        float currentMoveSpeed = isTurbo ? moveSpeed * turboMultiplier : moveSpeed;

        transform.Translate(Vector3.right * moveInput * currentMoveSpeed * Time.deltaTime);
        transform.Rotate(Vector3.up * rotateInput * rotateSpeed * Time.deltaTime);

        // 2. ЗВУК МОТОРА
        if (motorAudio != null && Keyboard.current != null)
        {
            bool isPressingButtons = moveInput != 0f || rotateInput != 0f;

            if (isPressingButtons)
            {
                motorAudio.volume = isTurbo ? 0.55f : 0.3f;
                motorAudio.pitch = isTurbo ? 1.5f : 1.0f;
            }
            else
            {
                motorAudio.volume = 0f;
                motorAudio.pitch = 1.0f;
            }
        }

        // 3. ВРАЩЕНИЕ БАШНИ
        if (turret != null && Keyboard.current != null)
        {
            if (Keyboard.current.qKey.isPressed)
                turret.Rotate(Vector3.up * -turretRotateSpeed * Time.deltaTime);
            if (Keyboard.current.eKey.isPressed)
                turret.Rotate(Vector3.up * turretRotateSpeed * Time.deltaTime);
        }

        // 4. НАКЛОН СТВОЛА НА МЕСТЕ
        if (gun != null && Keyboard.current != null)
        {
            float tiltInput = 0f;
            if (Keyboard.current.rKey.isPressed) tiltInput = -1f;
            if (Keyboard.current.fKey.isPressed) tiltInput = 1f;

            currentGunPitch += tiltInput * gunTiltSpeed * Time.deltaTime;
            currentGunPitch = Mathf.Clamp(currentGunPitch, minGunAngle, maxGunAngle);

            gun.localRotation = Quaternion.Euler(0f, 0f, currentGunPitch);
        }

        // 5. ГЕНЕРАЦИЯ БОМБ ПО НАЖАТИЮ КЛАВИШИ "G" (Пункт 16)
        if (Keyboard.current != null && Keyboard.current.gKey.wasPressedThisFrame)
        {
            SpawnBombs();
        }
    }

    void SpawnBombs()
    {
        if (bombPrefab == null) return;

        Vector3 centerForward = transform.position + transform.right * 3f;

        for (int i = 0; i < 5; i++)
        {
            float randomX = Random.Range(-6f, 6f);
            float randomZ = Random.Range(-6f, 6f);

            Vector3 spawnPosition = new Vector3(centerForward.x + randomX, 15f, centerForward.z + randomZ);

            Instantiate(bombPrefab, spawnPosition, Quaternion.identity);
        }
    }
}
