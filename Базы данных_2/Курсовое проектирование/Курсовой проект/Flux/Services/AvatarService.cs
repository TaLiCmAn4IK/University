using System;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Flux.Data;

namespace Flux.Services;

public interface IAvatarService
{
    /// <summary>Сохраняет файл как аватар пользователя в БД (BLOB). Возвращает true при успехе.</summary>
    Task<bool> SaveAvatarAsync(int userId, string sourceFilePath);

    Task DeleteAvatarAsync(int userId);
}

/// <summary>
/// Работа с аватарами. Данные пишутся в БД вызовом flux_api.sp_user_set_avatar;
/// ограничение размера (1 МБ) задано в БД доменом-ограничением ck_users_avatar_size,
/// здесь оно проверяется заранее, чтобы не отправлять заведомо отклоняемый запрос.
/// </summary>
public class AvatarService : IAvatarService
{
    private static readonly string[] AllowedExtensions = { ".png", ".jpg", ".jpeg" };
    private const int MaxBytes = 1024 * 1024;   // столько же, сколько в БД

    private readonly IFluxApi _api;

    public AvatarService(IFluxApi api) => _api = api;

    public async Task<bool> SaveAvatarAsync(int userId, string sourceFilePath)
    {
        if (string.IsNullOrWhiteSpace(sourceFilePath) || !File.Exists(sourceFilePath))
            return false;

        var ext = Path.GetExtension(sourceFilePath).ToLowerInvariant();
        if (!AllowedExtensions.Contains(ext)) return false;

        var info = new FileInfo(sourceFilePath);
        if (info.Length > MaxBytes) return false;

        var user = await _api.GetUserAsync(userId);
        if (user == null) return false;

        byte[] bytes = await File.ReadAllBytesAsync(sourceFilePath);
        await _api.SetAvatarAsync(userId, bytes);
        return true;
    }

    public async Task DeleteAvatarAsync(int userId)
    {
        var user = await _api.GetUserAsync(userId);
        if (user == null) return;
        await _api.SetAvatarAsync(userId, null);
    }
}
