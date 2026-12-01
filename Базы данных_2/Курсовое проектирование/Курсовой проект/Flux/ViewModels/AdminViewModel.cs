using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using System.Windows.Data;
using System.Windows.Input;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using Flux.Data;
using Flux.Infrastructure;
using Flux.Localization;
using Flux.Models;
using Microsoft.Extensions.DependencyInjection;

namespace Flux.ViewModels;

public partial class AdminUserRow : ObservableObject
{
    public int Id { get; set; }
    [ObservableProperty] private string _nickname = string.Empty;
    [ObservableProperty] private string _login = string.Empty;
    [ObservableProperty] private string _email = string.Empty;
    [ObservableProperty] private int _eloCS2;
    [ObservableProperty] private int _eloChess;
    [ObservableProperty] private long _matchesPlayed;
    [ObservableProperty] private UserRole _role;
    [ObservableProperty] private bool _isBanned;

    public string RoleLabel => Role switch
    {
        UserRole.RootAdmin => LanguageService.Instance["RoleRootAdmin"],
        UserRole.Admin     => LanguageService.Instance["RoleModerator"],
        _                  => LanguageService.Instance["RolePlayer"]
    };

    public string StatusLabel => IsBanned
        ? LanguageService.Instance["Banned"]
        : LanguageService.Instance["Active"];
}

public partial class AdminMatchRow : ObservableObject
{
    public int Id { get; set; }
    [ObservableProperty] private DateTime _date;
    [ObservableProperty] private GameType _game;
    [ObservableProperty] private string _summary = string.Empty;

    public string GameLabel => Game == GameType.CS2
        ? LanguageService.Instance["CS2Stats"]
        : LanguageService.Instance["ChessStats"];
}

/// <summary>Вариант роли в редакторе игрока: код для БД и подпись для интерфейса.</summary>
public sealed record AdminRoleOption(string Code, string Label);

public partial class AdminViewModel : ViewModelBase
{
    private readonly IServiceProvider _sp;
    private readonly INavigationService _nav;
    private readonly IDialogService _dialog;

    /// <summary>Занятые логины — чтобы случайные имена не конфликтовали с существующими.</summary>
    private readonly HashSet<string> _usedLogins = new(StringComparer.OrdinalIgnoreCase);
    private const string PasswordAlphabet = "abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789";

    public ObservableCollection<AdminUserRow> Users { get; } = new();
    public ObservableCollection<AdminMatchRow> Matches { get; } = new();
    public ObservableCollection<AdminRoleOption> RoleOptions { get; } = new();

    public ICollectionView UsersView { get; }

    [ObservableProperty] private string _userFilter = string.Empty;

    // --- редактор игрока ---
    [ObservableProperty] private AdminUserRow? _selectedUser;
    [ObservableProperty] private string _editLogin = string.Empty;
    [ObservableProperty] private string _editNickname = string.Empty;
    [ObservableProperty] private string _editEmail = string.Empty;
    [ObservableProperty] private string _editPassword = string.Empty;
    [ObservableProperty] private AdminRoleOption? _selectedRole;
    [ObservableProperty] private bool _isEditing;

    // --- редактор матча ---
    [ObservableProperty] private AdminMatchRow? _selectedMatch;
    [ObservableProperty] private string _editMatchJson = string.Empty;
    [ObservableProperty] private bool _hasSelectedMatch;

    // Права текущего администратора: роль и удаление пользователей —
    // только для главного администратора (проверяются и в procedure БД).
    [ObservableProperty] private bool _canAssignRoles;
    [ObservableProperty] private bool _canDeleteUsers;
    [ObservableProperty] private bool _canDeleteSelectedUser;

    /// <summary>Карточка игрока (создание/изменение) — только главному администратору.</summary>
    [ObservableProperty] private bool _canManagePlayers;

    partial void OnUserFilterChanged(string value) => UsersView.Refresh();

    partial void OnSelectedUserChanged(AdminUserRow? value)
    {
        IsEditing = value != null;
        EditLogin = value?.Login ?? string.Empty;
        EditNickname = value?.Nickname ?? string.Empty;
        EditEmail = value?.Email ?? string.Empty;
        EditPassword = string.Empty;
        SelectedRole = value == null
            ? RoleOptions.FirstOrDefault()
            : RoleOptions.FirstOrDefault(r => r.Code == RoleCodeOf(value.Role));
        CanDeleteSelectedUser = CanDeleteUsers && value != null && value.Id != ActorId;
    }

    partial void OnSelectedMatchChanged(AdminMatchRow? value)
    {
        HasSelectedMatch = value != null;
        EditMatchJson = string.Empty;
        if (value != null) _ = LoadMatchJsonAsync(value.Id);
    }

    public ICommand ToggleBanCommand { get; }
    public ICommand OpenMatchCommand { get; }
    public ICommand RefreshCommand { get; }
    public ICommand SetFilterCommand { get; }
    public ICommand ClearFilterCommand { get; }
    public ICommand NewUserCommand { get; }
    public ICommand CreateUserCommand { get; }
    public ICommand SaveUserCommand { get; }
    public ICommand DeleteUserCommand { get; }
    public ICommand SaveMatchCommand { get; }
    public ICommand DeleteMatchCommand { get; }

    public AdminViewModel(IServiceProvider sp, INavigationService nav, IDialogService dialog)
    {
        _sp = sp; _nav = nav; _dialog = dialog;

        UsersView = CollectionViewSource.GetDefaultView(Users);
        UsersView.Filter = obj =>
        {
            if (string.IsNullOrWhiteSpace(UserFilter)) return true;
            if (obj is not AdminUserRow r) return true;
            var f = UserFilter.Trim();
            return r.Nickname.Contains(f, StringComparison.OrdinalIgnoreCase)
                || r.Login.Contains(f, StringComparison.OrdinalIgnoreCase)
                || r.EloCS2.ToString().Equals(f, StringComparison.OrdinalIgnoreCase)
                || r.EloChess.ToString().Equals(f, StringComparison.OrdinalIgnoreCase)
                || r.RoleLabel.Contains(f, StringComparison.OrdinalIgnoreCase)
                || r.StatusLabel.Contains(f, StringComparison.OrdinalIgnoreCase);
        };

        ToggleBanCommand = new AsyncRelayCommand<AdminUserRow>(ToggleBanAsync!);
        OpenMatchCommand = new AsyncRelayCommand<AdminMatchRow>(async row =>
        {
            if (row == null) return;
            var vm = _sp.GetRequiredService<MatchDetailsViewModel>();
            await vm.LoadAsync(row.Id);
            _nav.NavigateTo(vm);
        });
        RefreshCommand = new AsyncRelayCommand(LoadAsync);
        SetFilterCommand   = new RelayCommand<string?>(v => UserFilter = v ?? "");
        ClearFilterCommand = new RelayCommand(() => UserFilter = "");

        NewUserCommand    = new RelayCommand(NewUser);
        CreateUserCommand = new AsyncRelayCommand(CreateUserAsync);
        SaveUserCommand   = new AsyncRelayCommand(SaveUserAsync);
        DeleteUserCommand = new AsyncRelayCommand(DeleteUserAsync);
        SaveMatchCommand  = new AsyncRelayCommand(SaveMatchAsync);
        DeleteMatchCommand = new AsyncRelayCommand(DeleteMatchAsync);

        LanguageService.Instance.LanguageChanged += async (_, _) => await LoadAsync();
    }

    private ISessionService Session => _sp.GetRequiredService<ISessionService>();
    private int ActorId => Session.CurrentUser?.Id ?? 0;

    public async Task LoadAsync()
    {
        SelectedUser = null;
        SelectedMatch = null;
        Users.Clear();
        Matches.Clear();
        _usedLogins.Clear();

        var myRole = Session.CurrentUser?.Role ?? UserRole.Player;
        CanAssignRoles = myRole == UserRole.RootAdmin;
        CanDeleteUsers = CanAssignRoles;
        CanManagePlayers = CanAssignRoles;
        CanDeleteSelectedUser = false;
        BuildRoleOptions();

        var api = _sp.GetRequiredService<IFluxApi>();

        foreach (var u in await api.ListUsersAsync(null, 10000, 0))
        {
            _usedLogins.Add(u.Login);
            Users.Add(new AdminUserRow
            {
                Id = u.UserId,
                Nickname = u.Nickname,
                Login = u.Login,
                Email = u.Email,
                EloCS2 = u.EloCs2,
                EloChess = u.EloChess,
                MatchesPlayed = u.MatchesPlayed,
                Role = ApiCodes.ToRole(u.RoleCode),
                IsBanned = u.IsBanned
            });
        }

        foreach (var m in await api.MatchListAsync(null, 20000, 0))
        {
            Matches.Add(new AdminMatchRow
            {
                Id = (int)m.MatchId,
                Date = m.MatchDate.ToLocalTime(),
                Game = ApiCodes.ToGame(m.GameCode),
                Summary = m.GameCode == ApiCodes.Cs2
                    ? LanguageService.Instance["CS2Match"]
                    : LanguageService.Instance["ChessGame"]
            });
        }
    }

    /// <summary>
    /// Набор ролей, которые текущий администратор вправе назначить.
    /// Процедуры БД запрещают выдавать роль не ниже собственной,
    /// поэтому главный администратор не может создать второго root_admin.
    /// </summary>
    private void BuildRoleOptions()
    {
        var myRole = Session.CurrentUser?.Role ?? UserRole.Player;
        var currentCode = SelectedRole?.Code;

        RoleOptions.Clear();
        RoleOptions.Add(new AdminRoleOption("player", LanguageService.Instance["RolePlayer"]));
        // Только главный администратор может назначать модераторов.
        if (myRole == UserRole.RootAdmin)
            RoleOptions.Add(new AdminRoleOption("admin", LanguageService.Instance["RoleModerator"]));

        SelectedRole = RoleOptions.FirstOrDefault(r => r.Code == currentCode)
                       ?? RoleOptions.FirstOrDefault();
    }

    /// <summary>
    /// «Новый игрок»: очищает карточку и сразу заполняет её случайными,
    /// но гарантированно уникальными данными — остаётся только нажать «Создать».
    /// Доступно и главному администратору, и модератору.
    /// </summary>
    private void NewUser()
    {
        SelectedUser = null;
        EditPassword = string.Empty;
        SelectedRole = RoleOptions.FirstOrDefault(r => r.Code == "player");

        var login = GenerateUniqueLogin();
        _usedLogins.Add(login);
        EditLogin = login;
        EditNickname = login;
        EditEmail = $"{login}@flux.local";
        EditPassword = GenerateRandomPassword();
    }

    private string GenerateUniqueLogin()
    {
        for (var i = 0; i < 1000; i++)
        {
            var candidate = "u" + Random.Shared.Next(100000, 1000000);
            if (!_usedLogins.Contains(candidate)) return candidate;
        }
        return "u" + Guid.NewGuid().ToString("N")[..6];
    }

    private static string GenerateRandomPassword()
    {
        var chars = new char[10];
        for (var i = 0; i < chars.Length; i++)
            chars[i] = PasswordAlphabet[Random.Shared.Next(PasswordAlphabet.Length)];
        return new string(chars);
    }

    private async Task CreateUserAsync()
    {
        if (ActorId == 0) return;

        var login = EditLogin.Trim();
        var nickname = EditNickname.Trim();
        var email = EditEmail.Trim();
        if (string.IsNullOrWhiteSpace(login) || string.IsNullOrWhiteSpace(nickname)
            || string.IsNullOrWhiteSpace(email) || string.IsNullOrEmpty(EditPassword))
        {
            _dialog.ShowError(LanguageService.Instance["FieldsRequired"]);
            return;
        }
        if (!email.Contains('@') || !email.Contains('.'))
        {
            _dialog.ShowError(LanguageService.Instance["ValEmailInvalid"]);
            return;
        }
        if (EditPassword.Length < 6)
        {
            _dialog.ShowError(LanguageService.Instance["ValPasswordLength"]);
            return;
        }

        try
        {
            var api = _sp.GetRequiredService<IFluxApi>();
            var roleCode = SelectedRole?.Code ?? "player";
            await api.AddUserAsync(ActorId, login, nickname, email, EditPassword, roleCode);
            _dialog.ShowInfo(LanguageService.Instance[
                roleCode == "admin" ? "ModeratorCreated" : "PlayerCreated"]);
            await LoadAsync();
            NewUser();   // сразу подготовить следующую карточку
        }
        catch (Exception ex)
        {
            _dialog.ShowError(ex.Message);
        }
    }

    private async Task SaveUserAsync()
    {
        if (SelectedUser == null)
        {
            _dialog.ShowError(LanguageService.Instance["SelectPlayerHint"]);
            return;
        }

        var nickname = EditNickname.Trim();
        var email = EditEmail.Trim();
        if (string.IsNullOrWhiteSpace(nickname) || string.IsNullOrWhiteSpace(email))
        {
            _dialog.ShowError(LanguageService.Instance["FieldsRequired"]);
            return;
        }
        if (!email.Contains('@') || !email.Contains('.'))
        {
            _dialog.ShowError(LanguageService.Instance["ValEmailInvalid"]);
            return;
        }

        try
        {
            var api = _sp.GetRequiredService<IFluxApi>();
            var newRoleCode = CanAssignRoles && SelectedRole != null
                ? SelectedRole.Code
                : RoleCodeOf(SelectedUser.Role);
            await api.UpdateUserAsync(ActorId, SelectedUser.Id, nickname, email);

            if (CanAssignRoles && SelectedRole != null
                && SelectedRole.Code != RoleCodeOf(SelectedUser.Role))
                await api.SetRoleAsync(ActorId, SelectedUser.Id, SelectedRole.Code);

            _dialog.ShowInfo(LanguageService.Instance[
                newRoleCode == "admin" ? "ModeratorSaved" : "PlayerSaved"]);
            await LoadAsync();
        }
        catch (Exception ex)
        {
            _dialog.ShowError(ex.Message);
        }
    }

    private async Task DeleteUserAsync()
    {
        if (!CanDeleteUsers)
        {
            _dialog.ShowError(LanguageService.Instance["OnlyRootAdmin"]);
            return;
        }
        if (SelectedUser == null)
        {
            _dialog.ShowError(LanguageService.Instance["SelectPlayerHint"]);
            return;
        }
        if (SelectedUser.Id == ActorId)
        {
            _dialog.ShowError(LanguageService.Instance["DeleteUserHint"]);
            return;
        }
        if (!_dialog.Confirm(string.Format(
                LanguageService.Instance["DeletePlayerConfirm"], SelectedUser.Nickname)))
            return;

        try
        {
            var api = _sp.GetRequiredService<IFluxApi>();
            await api.DeleteUserAsync(ActorId, SelectedUser.Id);
            _dialog.ShowInfo(LanguageService.Instance["PlayerDeleted"]);
            await LoadAsync();
        }
        catch (Exception ex)
        {
            _dialog.ShowError(ex.Message);
        }
    }

    private async Task LoadMatchJsonAsync(int matchId)
    {
        try
        {
            var api = _sp.GetRequiredService<IFluxApi>();
            var match = await api.MatchGetAsync(matchId);
            if (SelectedMatch?.Id != matchId) return;   // пользователь уже выбрал другой матч
            EditMatchJson = PrettyJson(match?.ResultDetails);
        }
        catch
        {
            // Матч могли удалить параллельно — редактор просто останется пустым.
            if (SelectedMatch?.Id == matchId) EditMatchJson = "{}";
        }
    }

    private async Task SaveMatchAsync()
    {
        if (SelectedMatch == null)
        {
            _dialog.ShowError(LanguageService.Instance["SelectMatchHint"]);
            return;
        }

        var json = EditMatchJson.Trim();
        if (string.IsNullOrEmpty(json)) json = "{}";

        try
        {
            using var _ = JsonDocument.Parse(json);   // проверка синтаксиса до вызова БД
        }
        catch (JsonException ex)
        {
            _dialog.ShowError(string.Format(LanguageService.Instance["InvalidJson"], ex.Message));
            return;
        }

        try
        {
            var api = _sp.GetRequiredService<IFluxApi>();
            await api.UpdateMatchDetailsAsync(ActorId, SelectedMatch.Id, json);
            _dialog.ShowInfo(LanguageService.Instance["MatchSaved"]);
            await LoadAsync();
        }
        catch (Exception ex)
        {
            _dialog.ShowError(ex.Message);
        }
    }

    private async Task DeleteMatchAsync()
    {
        if (SelectedMatch == null)
        {
            _dialog.ShowError(LanguageService.Instance["SelectMatchHint"]);
            return;
        }
        if (!_dialog.Confirm(string.Format(
                LanguageService.Instance["DeleteMatchConfirm"], SelectedMatch.Id)))
            return;

        try
        {
            var api = _sp.GetRequiredService<IFluxApi>();
            await api.DeleteMatchAsync(ActorId, SelectedMatch.Id);
            _dialog.ShowInfo(LanguageService.Instance["MatchDeleted"]);
            await LoadAsync();
        }
        catch (Exception ex)
        {
            _dialog.ShowError(ex.Message);
        }
    }

    private static string RoleCodeOf(UserRole role) => role switch
    {
        UserRole.RootAdmin => "root_admin",
        UserRole.Admin     => "admin",
        _                  => "player"
    };

    private static string PrettyJson(string? json)
    {
        if (string.IsNullOrWhiteSpace(json)) return "{}";
        try
        {
            using var doc = JsonDocument.Parse(json);
            return JsonSerializer.Serialize(doc.RootElement,
                new JsonSerializerOptions { WriteIndented = true });
        }
        catch (JsonException)
        {
            return json;
        }
    }

    private async Task ToggleBanAsync(AdminUserRow row)
    {
        var api = _sp.GetRequiredService<IFluxApi>();
        var actorId = ActorId;
        if (actorId == 0) return;

        // Бан выполняет процедура БД: она же проверяет права и чистит очередь/лобби
        await api.SetBanAsync(actorId, row.Id, !row.IsBanned);
        row.IsBanned = !row.IsBanned;
    }
}
