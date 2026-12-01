using System.Text.RegularExpressions;
using System.Threading.Tasks;
using Flux.Data;
using Flux.Localization;
using Flux.Models;
using Microsoft.Extensions.Logging;

namespace Flux.Services;

public enum ValidationErrorKey
{
    None,
    NicknameRequired,
    NicknameLength,
    NicknameChars,
    NicknameTaken,
    EmailInvalid,
    EmailTaken,
    PasswordLength,
    PasswordComplexity,
    PasswordsMismatch
}

public record AuthResult(bool Success, ValidationErrorKey Error = ValidationErrorKey.None, User? User = null);

public interface IAuthService
{
    Task<User?> LoginAsync(string nickname, string password);

    Task<AuthResult> RegisterAsync(string nickname, string email, string password, string passwordConfirm);

    ValidationErrorKey ValidateNickname(string nickname);
    ValidationErrorKey ValidateEmail(string email);
    ValidationErrorKey ValidatePassword(string password);
}

public class AuthService : IAuthService
{
    private readonly IFluxApi _api;
    private readonly ILogger<AuthService> _logger;

    private static readonly Regex NicknameRegex = new(@"^[A-Za-z0-9_]+$", RegexOptions.Compiled);
    private static readonly Regex EmailRegex = new(
        @"^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$", RegexOptions.Compiled);

    public AuthService(IFluxApi api, ILogger<AuthService> logger)
    {
        _api = api;
        _logger = logger;
    }

    public ValidationErrorKey ValidateNickname(string nickname)
    {
        if (string.IsNullOrWhiteSpace(nickname)) return ValidationErrorKey.NicknameRequired;
        if (nickname.Length < 3 || nickname.Length > 20) return ValidationErrorKey.NicknameLength;
        if (!NicknameRegex.IsMatch(nickname)) return ValidationErrorKey.NicknameChars;
        return ValidationErrorKey.None;
    }

    public ValidationErrorKey ValidateEmail(string email)
    {
        if (string.IsNullOrWhiteSpace(email)) return ValidationErrorKey.EmailInvalid;
        if (!EmailRegex.IsMatch(email)) return ValidationErrorKey.EmailInvalid;
        return ValidationErrorKey.None;
    }

    public ValidationErrorKey ValidatePassword(string password)
    {
        if (string.IsNullOrEmpty(password) || password.Length < 6) return ValidationErrorKey.PasswordLength;
        bool hasLetter = false, hasDigit = false;
        foreach (var c in password)
        {
            if (char.IsLetter(c)) hasLetter = true;
            else if (char.IsDigit(c)) hasDigit = true;
        }
        if (!hasLetter || !hasDigit) return ValidationErrorKey.PasswordComplexity;
        return ValidationErrorKey.None;
    }

    public async Task<User?> LoginAsync(string nickname, string password)
    {
        // Проверка пароля выполняется в БД: flux_api.fn_login использует pgcrypto
        var row = await _api.LoginAsync(nickname, password);
        if (row == null) return null;

        _logger.LogInformation("User {Nickname} logged in", nickname);

        var (eloCs2, eloChess) = FluxApi.ParseRatings(row.RatingsJson);
        return new User
        {
            Id       = row.UserId,
            Login    = row.Login,
            Nickname = row.Nickname,
            Email    = row.Email,
            Role     = ApiCodes.ToRole(row.RoleCode),
            IsBanned = row.IsBanned,
            EloCS2   = eloCs2,
            EloChess = eloChess
        };
    }

    public async Task<AuthResult> RegisterAsync(string nickname, string email, string password, string passwordConfirm)
    {
        var err = ValidateNickname(nickname);
        if (err != ValidationErrorKey.None) return new AuthResult(false, err);
        err = ValidateEmail(email);
        if (err != ValidationErrorKey.None) return new AuthResult(false, err);
        err = ValidatePassword(password);
        if (err != ValidationErrorKey.None) return new AuthResult(false, err);
        if (password != passwordConfirm) return new AuthResult(false, ValidationErrorKey.PasswordsMismatch);

        var (nicknameTaken, emailTaken) = await _api.RegistrationCheckAsync(nickname, email);
        if (nicknameTaken) return new AuthResult(false, ValidationErrorKey.NicknameTaken);
        if (emailTaken) return new AuthResult(false, ValidationErrorKey.EmailTaken);

        // Хеширование bcrypt и создание стартовых рейтингов — внутри процедуры БД
        var userId = await _api.RegisterAsync(nickname, email, password);
        var user = await _api.GetUserAsync(userId);

        _logger.LogInformation("New user registered: {Nickname}", nickname);
        return new AuthResult(true, ValidationErrorKey.None, user);
    }
}
