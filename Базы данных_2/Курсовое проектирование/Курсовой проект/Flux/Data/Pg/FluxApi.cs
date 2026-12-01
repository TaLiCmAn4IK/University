using System;
using System.Collections.Generic;
using System.Text.Json;
using System.Threading;
using System.Threading.Tasks;
using Flux.Models;
using Npgsql;

namespace Flux.Data;

/// <summary>
/// Прикладной API базы данных.
///
/// Каждый метод — это ровно один вызов функции или процедуры схемы flux_api.
/// Никакой бизнес-логики в C# здесь нет: расчёт рейтинга Elo, проверка прав,
/// контроль состава матча и резервирование лобби выполняются в БД.
/// </summary>
public interface IFluxApi
{
    // --- служебное ---
    Task<bool> CanConnectAsync(CancellationToken ct = default);
    Task<bool> AcquireMatchmakerLockAsync(Guid token, int ttlSeconds = 5);
    Task ReleaseMatchmakerLockAsync(Guid token);

    // --- аутентификация и пользователи ---
    Task<AuthUserRow?> LoginAsync(string login, string password);
    Task<(bool NicknameTaken, bool EmailTaken)> RegistrationCheckAsync(string nickname, string email);
    Task<int> RegisterAsync(string nickname, string email, string password);
    Task<User?> GetUserAsync(int userId);
    Task<List<UserShortRow>> GetUsersByIdsAsync(IReadOnlyCollection<int> ids);
    Task<List<UserRow>> ListUsersAsync(string? search = null, int limit = 200, int offset = 0);
    Task<List<UserSearchRow>> SearchUsersAsync(string query, int viewerId, int limit = 50);
    Task<byte[]?> GetAvatarAsync(int userId);
    Task SetAvatarAsync(int userId, byte[]? avatar);
    Task UpdateUserAsync(int actorId, int userId, string? nickname = null, string? email = null);
    Task SetBanAsync(int actorId, int userId, bool banned);
    Task SetRoleAsync(int actorId, int userId, string roleCode);
    Task DeleteUserAsync(int actorId, int userId);
    Task SetPasswordAsync(int userId, string oldPassword, string newPassword);
    Task<int> AddUserAsync(int actorId, string login, string nickname, string email,
                           string password, string roleCode = "player");

    // --- рейтинг и статистика ---
    Task<List<LeaderRow>> LeaderboardAsync(GameType game, int limit = 100);
    Task<List<PlayerStatRow>> PlayerStatisticsAsync(int userId);
    Task<List<RecentMatchRow>> RecentMatchesAsync(int userId, GameType? game = null, int limit = 50);
    Task<List<EloPointRow>> EloHistoryAsync(int userId, GameType game, int limit = 30);
    Task<int> RecalculateRatingAsync(int userId, GameType game);

    // --- матчи ---
    Task<long> AddMatchAsync(int actorId, GameType game, bool isDraw, int? winnerId,
                             string resultDetailsJson, IReadOnlyList<MatchPlayerInput> players,
                             long? proposalId = null, DateTime? matchDate = null);
    Task<List<MatchListRow>> MatchListAsync(GameType? game = null, int limit = 100, int offset = 0);
    Task<MatchListRow?> MatchGetAsync(long matchId);
    Task<List<MatchPlayerRow>> MatchPlayersAsync(long matchId);
    Task UpdateMatchDetailsAsync(int actorId, long matchId, string resultDetailsJson);
    Task DeleteMatchAsync(int actorId, long matchId);
    Task<long?> MatchIdByProposalAsync(long proposalId);

    // --- очередь ---
    Task<List<QueueListItemRow>> QueueListAsync(GameType game);
    Task<List<QueueUserRow>> QueueOnlineAsync(GameType game);
    Task<List<PlayerPoolRow>> PlayerPoolAsync(GameType game);
    Task<List<CandidateRow>> QueueCandidatesAsync(int userId, GameType game,
                                                   int eloWindow = 200, int limit = 9);
    Task JoinQueueAsync(int userId, GameType game);
    Task<int> JoinQueueManyAsync(IReadOnlyCollection<int> userIds, GameType game);
    Task<int> LeaveQueueAsync(int userId, GameType? game = null);
    Task<bool> IsInQueueAsync(int userId);
    Task<int> QueueSizeAsync(GameType game);

    // --- предложения матча (окно готовности) ---
    Task<long> CreateProposalAsync(int creatorId, GameType game, IReadOnlyCollection<int> playerIds,
                                   string proposalJson, int ttlSeconds = 30);
    Task<string> RespondProposalAsync(long proposalId, int userId, bool accepted);
    Task<string?> ProposalSnapshotAsync(long proposalId);
    Task SetProposalSnapshotAsync(long proposalId, string snapshotJson);
    Task<List<ProposalAckRow>> ProposalAcksAsync(long proposalId);
    Task<string> ProposalsForUserAsync(int userId);
    Task CancelProposalAsync(int actorId, long proposalId);
    Task<int> ExpireProposalsAsync();
    Task<int> CleanupProposalsAsync(int olderThanSeconds = 90);

    // --- лобби ---
    Task<long> CreateLobbyAsync(int leaderId, GameType game, string name = "Party", int maxMembers = 5);
    Task<bool> JoinLobbyAsync(long lobbyId, int userId);
    Task LeaveLobbyAsync(long lobbyId, int userId);
    Task KickFromLobbyAsync(long lobbyId, int actorId, int userId);
    Task CloseLobbyAsync(long lobbyId, int? actorId = null);
    Task<LobbyRow?> LobbyStateAsync(long lobbyId);
    Task<LobbyRow?> LobbyOfUserAsync(int userId);
    Task<List<OpenLobbyRow>> OpenLobbiesAsync(GameType? game = null);
    Task<long> InviteToLobbyAsync(int fromUserId, int toUserId, GameType game,
                                  long? lobbyId = null, int ttlSeconds = 120);
    Task<string> RespondInvitationAsync(long invitationId, int userId, bool accept);
    Task CancelInvitationAsync(long invitationId, int fromUserId);
    Task<int> ExpireInvitationsAsync();
    Task<List<InvitationRow>> IncomingInvitationsAsync(int userId);
    Task<List<AcceptedInvitationRow>> AcceptedInvitationsAsync(int userId);
    Task<InvitationLookupRow?> InvitationGetAsync(long invitationId);
    Task<FriendRequestLookupRow?> FriendRequestGetAsync(long requestId);
    Task DeleteProposalAsync(long proposalId);
    Task<Guid> ReserveLobbyAsync(long lobbyId, int actorId, int ttlSeconds = 120);
    Task<bool> ReleaseLobbyAsync(long lobbyId, Guid token, int? actorId = null);
    Task<bool> StartLobbyMatchAsync(long lobbyId, Guid token);
    Task<int> ReleaseExpiredLobbiesAsync();

    // --- друзья ---
    Task<List<FriendRow>> FriendsAsync(int userId);
    Task<List<FriendRequestRow>> IncomingFriendRequestsAsync(int userId);
    Task<long?> SendFriendRequestAsync(int fromUserId, int toUserId);
    Task<bool> RespondFriendRequestAsync(long requestId, int userId, bool accept);
    Task RemoveFriendAsync(int userId, int friendId);
    Task<bool> AreFriendsAsync(int userId, int otherId);

    // --- турниры ---
    Task<List<TournamentRow>> TournamentsAsync(string? status = null);
    Task<TournamentRow?> TournamentAsync(long tournamentId);
    Task<long> CreateTournamentAsync(int creatorId, string name, GameType game,
                                     int maxPlayers = 8, int durationMinutes = 5);
    Task<bool> JoinTournamentAsync(long tournamentId, int userId);
    Task<bool> LeaveTournamentAsync(long tournamentId, int userId);
    Task CancelTournamentAsync(int actorId, long tournamentId);
    Task<int?> FinishTournamentAsync(long tournamentId, int? winnerId = null);
    Task<int> ExpireTournamentsAsync();

    // --- администрирование ---
    Task<string> AdminDashboardAsync();
    Task<List<AuditRow>> AuditLogAsync(int actorId, int limit = 100);
    Task<string> MaintenanceTickAsync();

    // --- импорт / экспорт JSON ---
    Task<string> ExportJsonAsync(string dataset, int? limit = null);
    Task<int> ImportJsonAsync(string dataset, string json, int? actorId = null);
}

/// <summary>Коды игровых дисциплин и ролей (соответствие C#-перечислений и БД).</summary>
public static class ApiCodes
{
    public const string Cs2   = "cs2";
    public const string Chess = "chess";

    public static string Game(GameType game) => game == GameType.Chess ? Chess : Cs2;
    public static GameType ToGame(string code) => code == Chess ? GameType.Chess : GameType.CS2;
    public static string ToGameCode(GameType? game) => game is null ? null! : Game(game.Value);

    public static UserRole ToRole(string code) => code switch
    {
        "root_admin" => UserRole.RootAdmin,
        "admin"      => UserRole.Admin,
        _            => UserRole.Player
    };
}

/// <summary>Статистика участника матча, передаваемая в sp_match_add.</summary>
public sealed record MatchPlayerInput(
    int UserId, int Team, bool IsWinner,
    int Kills = 0, int Deaths = 0, int Assists = 0, int Headshots = 0,
    decimal Adr = 0, decimal Rating = 0,
    int MoveCount = 0, int GoodMoves = 0, int BrilliantMoves = 0,
    int Inaccuracies = 0, int Mistakes = 0, int Blunders = 0);

public sealed class FluxApi : IFluxApi
{
    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase
    };

    private readonly PgDatabase _db;

    public FluxApi(PgDatabase db) => _db = db;

    // ==================================================================
    //  Служебное
    // ==================================================================
    public Task<bool> CanConnectAsync(CancellationToken ct = default) => _db.CanConnectAsync(ct);

    public Task<bool> AcquireMatchmakerLockAsync(Guid token, int ttlSeconds = 5) =>
        _db.ScalarAsync<bool>(
            "SELECT flux_api.fn_matchmaker_acquire(@token, @ttl)",
            default, PgDatabase.PUuid("token", token), PgDatabase.PInt("ttl", ttlSeconds));

    public Task ReleaseMatchmakerLockAsync(Guid token) =>
        _db.ExecuteAsync("CALL flux_api.sp_matchmaker_release(@token)",
            default, PgDatabase.PUuid("token", token));

    // ==================================================================
    //  Аутентификация и пользователи
    // ==================================================================
    public async Task<AuthUserRow?> LoginAsync(string login, string password)
    {
        var rows = await _db.QueryAsync(
            "SELECT user_id, login, nickname, email, role_code, role_title, " +
            "       is_banned, has_avatar, ratings::text " +
            "FROM flux_api.fn_login(@login, @password)",
            r => new AuthUserRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetString(2),
                r.GetString(3), r.GetString(4), r.GetString(5),
                r.GetBoolean(6), r.GetBoolean(7), r.GetString(8)),
            default,
            PgDatabase.PText("login", login),
            PgDatabase.PText("password", password));
        return rows.Count > 0 ? rows[0] : null;
    }

    public async Task<(bool NicknameTaken, bool EmailTaken)> RegistrationCheckAsync(string nickname, string email)
    {
        var rows = await _db.QueryAsync(
            "SELECT nickname_taken, email_taken FROM flux_api.fn_registration_check(@nick, @email)",
            r => (r.GetBoolean(0), r.GetBoolean(1)),
            default,
            PgDatabase.PText("nick", nickname),
            PgDatabase.PText("email", email));
        return rows.Count > 0 ? rows[0] : (false, false);
    }

    public Task<int> RegisterAsync(string nickname, string email, string password) =>
        _db.ScalarAsync<int>(
            "SELECT flux_api.sp_register_user(@nick, @email, @pwd)",
            default,
            PgDatabase.PText("nick", nickname),
            PgDatabase.PText("email", email),
            PgDatabase.PText("pwd", password));

    public async Task<User?> GetUserAsync(int userId)
    {
        var list = await GetUsersByIdsAsync(new[] { userId });
        return list.Count > 0 ? ToUser(list[0]) : null;
    }

    public Task<List<UserShortRow>> GetUsersByIdsAsync(IReadOnlyCollection<int> ids)
    {
        var arr = new long[ids.Count];
        var i = 0;
        foreach (var id in ids) arr[i++] = id;

        return _db.QueryAsync(
            "SELECT user_id, login, nickname, email, role_code, is_banned, has_avatar, " +
            "       elo_cs2, elo_chess, created_at " +
            "FROM flux_api.fn_users_by_ids(@ids)",
            r => new UserShortRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetString(2), r.GetString(3),
                r.GetString(4), r.GetBoolean(5), r.GetBoolean(6),
                r.GetInt32(7), r.GetInt32(8), r.GetDateTime(9)),
            default,
            PgDatabase.PBigintArray("ids", arr));
    }

    public Task<List<UserRow>> ListUsersAsync(string? search = null, int limit = 200, int offset = 0) =>
        _db.QueryAsync(
            "SELECT user_id, login, nickname, email, role_code, is_banned, " +
            "       elo_cs2, elo_chess, matches_played, last_match_at, created_at " +
            "FROM flux_api.fn_user_list(@search, @lim, @off)",
            r => new UserRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetString(2), r.GetString(3),
                r.GetString(4), r.GetBoolean(5), r.GetInt32(6), r.GetInt32(7),
                r.GetInt64(8), r.IsDBNull(9) ? null : r.GetDateTime(9), r.GetDateTime(10)),
            default,
            PgDatabase.PText("search", search),
            PgDatabase.PInt("lim", limit),
            PgDatabase.PInt("off", offset));

    public Task<List<UserSearchRow>> SearchUsersAsync(string query, int viewerId, int limit = 50) =>
        _db.QueryAsync(
            "SELECT user_id, nickname, elo_cs2, elo_chess, is_banned, is_friend " +
            "FROM flux_api.fn_user_search(@q, @viewer, @lim)",
            r => new UserSearchRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetInt32(2), r.GetInt32(3),
                r.GetBoolean(4), r.GetBoolean(5)),
            default,
            PgDatabase.PText("q", query),
            PgDatabase.PBigint("viewer", viewerId),
            PgDatabase.PInt("lim", limit));

    public async Task<byte[]?> GetAvatarAsync(int userId)
    {
        var rows = await _db.QueryAsync(
            "SELECT flux_api.fn_user_avatar(@id)",
            r => r.IsDBNull(0) ? null : r.GetFieldValue<byte[]>(0),
            default, PgDatabase.PBigint("id", userId));
        return rows.Count > 0 ? rows[0] : null;
    }

    public Task SetAvatarAsync(int userId, byte[]? avatar) =>
        _db.ExecuteAsync("CALL flux_api.sp_user_set_avatar(@id, @data)",
            default,
            PgDatabase.PBigint("id", userId),
            PgDatabase.PBytea("data", avatar));

    public Task UpdateUserAsync(int actorId, int userId, string? nickname = null, string? email = null) =>
        _db.ExecuteAsync("CALL flux_api.sp_user_update(@actor, @id, @nick, @email)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("id", userId),
            PgDatabase.PText("nick", nickname),
            PgDatabase.PText("email", email));

    public Task SetBanAsync(int actorId, int userId, bool banned) =>
        _db.ExecuteAsync("CALL flux_api.sp_user_set_ban(@actor, @id, @banned)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("id", userId),
            PgDatabase.PBool("banned", banned));

    public Task SetRoleAsync(int actorId, int userId, string roleCode) =>
        _db.ExecuteAsync("CALL flux_api.sp_user_set_role(@actor, @id, @role)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("id", userId),
            PgDatabase.PText("role", roleCode));

    public Task DeleteUserAsync(int actorId, int userId) =>
        _db.ExecuteAsync("CALL flux_api.sp_user_delete(@actor, @id)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("id", userId));

    public Task SetPasswordAsync(int userId, string oldPassword, string newPassword) =>
        _db.ExecuteAsync("CALL flux_api.sp_user_set_password(@id, @old, @new)",
            default,
            PgDatabase.PBigint("id", userId),
            PgDatabase.PText("old", oldPassword),
            PgDatabase.PText("new", newPassword));

    public Task<int> AddUserAsync(int actorId, string login, string nickname, string email,
                                  string password, string roleCode = "player") =>
        _db.ScalarAsync<int>(
            "SELECT flux_api.sp_user_add(@actor, @login, @nick, @email, @pwd, @role)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PText("login", login),
            PgDatabase.PText("nick", nickname),
            PgDatabase.PText("email", email),
            PgDatabase.PText("pwd", password),
            PgDatabase.PText("role", roleCode));

    // ==================================================================
    //  Рейтинг и статистика
    // ==================================================================
    public Task<List<LeaderRow>> LeaderboardAsync(GameType game, int limit = 100) =>
        _db.QueryAsync(
            "SELECT rank, user_id, nickname, elo, level, matches_played, wins, losses, draws, win_rate " +
            "FROM flux_api.fn_leaderboard(@game, @lim)",
            r => new LeaderRow(
                r.GetInt32(0), (int)r.GetInt64(1), r.GetString(2), r.GetInt32(3),
                r.GetInt16(4), r.GetInt32(5), r.GetInt32(6), r.GetInt32(7),
                r.GetInt32(8), r.GetDecimal(9)),
            default,
            PgDatabase.PText("game", ApiCodes.Game(game)),
            PgDatabase.PInt("lim", limit));

    public Task<List<PlayerStatRow>> PlayerStatisticsAsync(int userId) =>
        _db.QueryAsync(
            "SELECT game_code, matches_played, wins, losses, draws, total_kills, total_deaths, " +
            "       kd_ratio, avg_adr, avg_hltv_rating, avg_elo_change, first_match_at, last_match_at " +
            "FROM flux_api.fn_player_statistics(@id)",
            MapStat,
            default,
            PgDatabase.PBigint("id", userId));

    private static PlayerStatRow MapStat(NpgsqlDataReader r) => new(
        r.GetString(0), r.GetInt64(1), r.GetInt64(2), r.GetInt64(3), r.GetInt64(4),
        r.GetInt64(5), r.GetInt64(6),
        r.IsDBNull(7) ? null : r.GetDecimal(7),
        r.IsDBNull(8) ? null : r.GetDecimal(8),
        r.IsDBNull(9) ? null : r.GetDecimal(9),
        r.IsDBNull(10) ? null : r.GetDecimal(10),
        r.IsDBNull(11) ? null : r.GetDateTime(11),
        r.IsDBNull(12) ? null : r.GetDateTime(12));

    public Task<List<RecentMatchRow>> RecentMatchesAsync(int userId, GameType? game = null, int limit = 50) =>
        _db.QueryAsync(
            "SELECT match_id, game_code, match_date, is_draw, is_winner, team, " +
            "       kills, deaths, assists, headshots, adr, hltv_rating, " +
            "       move_count, good_moves, brilliant_moves, inaccuracies, mistakes, blunders, " +
            "       elo_before, elo_after, elo_change, result_details::text " +
            "FROM flux_api.fn_player_recent_matches(@id, @lim, @game)",
            r => new RecentMatchRow(
                r.GetInt64(0), r.GetString(1), r.GetDateTime(2), r.GetBoolean(3), r.GetBoolean(4),
                r.GetInt16(5),
                r.GetInt32(6), r.GetInt32(7), r.GetInt32(8), r.GetInt32(9),
                r.GetDecimal(10), r.GetDecimal(11),
                r.GetInt32(12), r.GetInt32(13), r.GetInt32(14),
                r.GetInt32(15), r.GetInt32(16), r.GetInt32(17),
                r.GetInt32(18), r.GetInt32(19), r.GetInt32(20), r.GetString(21)),
            default,
            PgDatabase.PBigint("id", userId),
            PgDatabase.PInt("lim", limit),
            PgDatabase.PText("game", game is null ? null : ApiCodes.Game(game.Value)));

    public Task<List<EloPointRow>> EloHistoryAsync(int userId, GameType game, int limit = 30) =>
        _db.QueryAsync(
            "SELECT match_id, match_date, elo FROM flux_api.fn_player_elo_history(@id, @game, @lim)",
            r => new EloPointRow(r.GetInt64(0), r.GetDateTime(1), r.GetInt32(2)),
            default,
            PgDatabase.PBigint("id", userId),
            PgDatabase.PText("game", ApiCodes.Game(game)),
            PgDatabase.PInt("lim", limit));

    public Task<int> RecalculateRatingAsync(int userId, GameType game) =>
        _db.ScalarAsync<int>("SELECT flux_api.sp_recalculate_rating(@id, @game)",
            default,
            PgDatabase.PBigint("id", userId),
            PgDatabase.PText("game", ApiCodes.Game(game)));

    // ==================================================================
    //  Матчи
    // ==================================================================
    public Task<long> AddMatchAsync(int actorId, GameType game, bool isDraw, int? winnerId,
                                    string resultDetailsJson, IReadOnlyList<MatchPlayerInput> players,
                                    long? proposalId = null, DateTime? matchDate = null) =>
        _db.ScalarAsync<long>(
            "SELECT flux_api.sp_match_add(@actor, @game, @draw, @winner, @details::jsonb, @players::jsonb, @proposal, @mdate)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PText("game", ApiCodes.Game(game)),
            PgDatabase.PBool("draw", isDraw),
            PgDatabase.PBigint("winner", winnerId),
            PgDatabase.PJson("details", resultDetailsJson),
            PgDatabase.PJson("players", JsonSerializer.Serialize(players, JsonOpts)),
            PgDatabase.PBigint("proposal", proposalId),
            PgDatabase.PTimestamp("mdate", matchDate));

    public Task<List<MatchListRow>> MatchListAsync(GameType? game = null, int limit = 100, int offset = 0) =>
        _db.QueryAsync(
            "SELECT match_id, game_code, match_date, is_draw, winner_id, winner_nickname, " +
            "       score, players_count, result_details::text " +
            "FROM flux_api.fn_match_list(@game, @lim, @off)",
            MapMatch,
            default,
            PgDatabase.PText("game", game is null ? null : ApiCodes.Game(game.Value)),
            PgDatabase.PInt("lim", limit),
            PgDatabase.PInt("off", offset));

    public async Task<MatchListRow?> MatchGetAsync(long matchId)
    {
        var rows = await _db.QueryAsync(
            "SELECT match_id, game_code, match_date, is_draw, winner_id, winner_nickname, " +
            "       score, players_count, result_details::text " +
            "FROM flux_api.fn_match_get(@id)",
            MapMatch,
            default,
            PgDatabase.PBigint("id", matchId));
        return rows.Count > 0 ? rows[0] : null;
    }

    private static MatchListRow MapMatch(NpgsqlDataReader r) => new(
        r.GetInt64(0), r.GetString(1), r.GetDateTime(2), r.GetBoolean(3),
        r.IsDBNull(4) ? null : (int)r.GetInt64(4),
        r.IsDBNull(5) ? null : r.GetString(5),
        r.IsDBNull(6) ? null : r.GetString(6),
        r.GetInt32(7), r.GetString(8));

    public Task<List<MatchPlayerRow>> MatchPlayersAsync(long matchId) =>
        _db.QueryAsync(
            "SELECT user_id, nickname, team, is_winner, kills, deaths, assists, headshots, " +
            "       adr, hltv_rating, elo_before, elo_after, elo_change, " +
            "       move_count, good_moves, brilliant_moves, inaccuracies, mistakes, blunders " +
            "FROM flux_api.fn_match_players(@id)",
            r => new MatchPlayerRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetInt16(2), r.GetBoolean(3),
                r.GetInt32(4), r.GetInt32(5), r.GetInt32(6), r.GetInt32(7),
                r.GetDecimal(8), r.GetDecimal(9),
                r.GetInt32(10), r.GetInt32(11), r.GetInt32(12),
                r.GetInt32(13), r.GetInt32(14), r.GetInt32(15),
                r.GetInt32(16), r.GetInt32(17), r.GetInt32(18)),
            default,
            PgDatabase.PBigint("id", matchId));

    public Task UpdateMatchDetailsAsync(int actorId, long matchId, string resultDetailsJson) =>
        _db.ExecuteAsync("CALL flux_api.sp_match_update(@actor, @id, @details::jsonb)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("id", matchId),
            PgDatabase.PJson("details", resultDetailsJson));

    public Task DeleteMatchAsync(int actorId, long matchId) =>
        _db.ExecuteAsync("CALL flux_api.sp_match_delete(@actor, @id)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("id", matchId));

    public async Task<long?> MatchIdByProposalAsync(long proposalId)
    {
        var rows = await _db.QueryAsync(
            "SELECT flux_api.fn_match_id_by_proposal(@id)",
            r => r.IsDBNull(0) ? (long?)null : r.GetInt64(0),
            default, PgDatabase.PBigint("id", proposalId));
        return rows.Count > 0 ? rows[0] : null;
    }

    // ==================================================================
    //  Очередь
    // ==================================================================
    public Task<List<QueueListItemRow>> QueueListAsync(GameType game) =>
        _db.QueryAsync(
            "SELECT queue_id, user_id, nickname, elo_at_queue, waiting_seconds, created_at " +
            "FROM flux_api.fn_queue_list(@game)",
            r => new QueueListItemRow(
                r.GetInt64(0), (int)r.GetInt64(1), r.GetString(2), r.GetInt32(3),
                r.GetInt32(4), r.GetDateTime(5)),
            default,
            PgDatabase.PText("game", ApiCodes.Game(game)));

    public Task<List<QueueUserRow>> QueueOnlineAsync(GameType game) =>
        _db.QueryAsync(
            "SELECT queue_id, user_id, nickname, login, role_code, is_banned, elo, created_at " +
            "FROM flux_api.fn_queue_online(@game)",
            r => new QueueUserRow(
                r.GetInt64(0), (int)r.GetInt64(1), r.GetString(2), r.GetString(3),
                r.GetString(4), r.GetBoolean(5), r.GetInt32(6), r.GetDateTime(7)),
            default,
            PgDatabase.PText("game", ApiCodes.Game(game)));

    public Task<List<PlayerPoolRow>> PlayerPoolAsync(GameType game) =>
        _db.QueryAsync(
            "SELECT user_id, nickname, login, is_banned, elo FROM flux_api.fn_player_pool(@game)",
            r => new PlayerPoolRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetString(2), r.GetBoolean(3), r.GetInt32(4)),
            default,
            PgDatabase.PText("game", ApiCodes.Game(game)));

    public Task<List<CandidateRow>> QueueCandidatesAsync(int userId, GameType game,
                                                         int eloWindow = 200, int limit = 9) =>
        _db.QueryAsync(
            "SELECT user_id, nickname, elo, elo_diff, waiting_seconds " +
            "FROM flux_api.fn_queue_candidates(@id, @game, @win, @lim)",
            r => new CandidateRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetInt32(2), r.GetInt32(3), r.GetInt32(4)),
            default,
            PgDatabase.PBigint("id", userId),
            PgDatabase.PText("game", ApiCodes.Game(game)),
            PgDatabase.PInt("win", eloWindow),
            PgDatabase.PInt("lim", limit));

    public Task JoinQueueAsync(int userId, GameType game) =>
        _db.ExecuteAsync("SELECT flux_api.sp_queue_join(@id, @game)",
            default,
            PgDatabase.PBigint("id", userId),
            PgDatabase.PText("game", ApiCodes.Game(game)));

    public Task<int> JoinQueueManyAsync(IReadOnlyCollection<int> userIds, GameType game)
    {
        var arr = new long[userIds.Count];
        var i = 0;
        foreach (var id in userIds) arr[i++] = id;

        return _db.ScalarAsync<int>("SELECT flux_api.sp_queue_join_many(@ids, @game)",
            default,
            PgDatabase.PBigintArray("ids", arr),
            PgDatabase.PText("game", ApiCodes.Game(game)));
    }

    public Task<int> LeaveQueueAsync(int userId, GameType? game = null) =>
        _db.ScalarAsync<int>("SELECT flux_api.sp_queue_leave(@id, @game)",
            default,
            PgDatabase.PBigint("id", userId),
            PgDatabase.PText("game", game is null ? null : ApiCodes.Game(game.Value)));

    public Task<bool> IsInQueueAsync(int userId) =>
        _db.ScalarAsync<bool>("SELECT flux_api.fn_is_in_queue(@id)",
            default, PgDatabase.PBigint("id", userId));

    public Task<int> QueueSizeAsync(GameType game) =>
        _db.ScalarAsync<int>("SELECT flux_api.fn_queue_size(@game)",
            default, PgDatabase.PText("game", ApiCodes.Game(game)));

    // ==================================================================
    //  Предложения матча
    // ==================================================================
    public Task<long> CreateProposalAsync(int creatorId, GameType game, IReadOnlyCollection<int> playerIds,
                                          string proposalJson, int ttlSeconds = 30)
    {
        var arr = new long[playerIds.Count];
        var i = 0;
        foreach (var id in playerIds) arr[i++] = id;

        return _db.ScalarAsync<long>(
            "SELECT flux_api.sp_proposal_create(@actor, @game, @ids, @proposal::jsonb, @ttl)",
            default,
            PgDatabase.PBigint("actor", creatorId),
            PgDatabase.PText("game", ApiCodes.Game(game)),
            PgDatabase.PBigintArray("ids", arr),
            PgDatabase.PJson("proposal", proposalJson),
            PgDatabase.PInt("ttl", ttlSeconds));
    }

    public Task<string> RespondProposalAsync(long proposalId, int userId, bool accepted) =>
        _db.ScalarAsync<string>("SELECT flux_api.sp_proposal_respond(@pid, @uid, @acc)",
            default,
            PgDatabase.PBigint("pid", proposalId),
            PgDatabase.PBigint("uid", userId),
            PgDatabase.PBool("acc", accepted));

    public Task<string?> ProposalSnapshotAsync(long proposalId) =>
        _db.QueryAsync("SELECT flux_api.fn_proposal_snapshot(@id)::text",
                r => r.IsDBNull(0) ? null : r.GetString(0),
                default, PgDatabase.PBigint("id", proposalId))
            .ContinueWith(t => t.Result.Count > 0 ? t.Result[0] : null, TaskScheduler.Default);

    public Task SetProposalSnapshotAsync(long proposalId, string snapshotJson) =>
        _db.ExecuteAsync("CALL flux_api.sp_proposal_set_snapshot(@id, @json::jsonb)",
            default,
            PgDatabase.PBigint("id", proposalId),
            PgDatabase.PJson("json", snapshotJson));

    public Task<List<ProposalAckRow>> ProposalAcksAsync(long proposalId) =>        _db.QueryAsync(
            "SELECT user_id, nickname, is_bot, status, responded_at FROM flux_api.fn_proposal_acks(@id)",
            r => new ProposalAckRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetBoolean(2), r.GetString(3),
                r.IsDBNull(4) ? null : r.GetDateTime(4)),
            default,
            PgDatabase.PBigint("id", proposalId));

    public Task<string> ProposalsForUserAsync(int userId) =>
        _db.ScalarAsync<string>("SELECT flux_api.fn_proposals_for_user(@id)::text",
            default, PgDatabase.PBigint("id", userId));

    public Task CancelProposalAsync(int actorId, long proposalId) =>
        _db.ExecuteAsync("CALL flux_api.sp_proposal_cancel(@actor, @pid)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("pid", proposalId));

    public Task<int> ExpireProposalsAsync() =>
        _db.ScalarAsync<int>("SELECT flux_api.sp_proposals_expire()");

    public Task<int> CleanupProposalsAsync(int olderThanSeconds = 90) =>
        _db.ScalarAsync<int>("SELECT flux_api.sp_proposals_cleanup(@age)",
            default, PgDatabase.PInt("age", olderThanSeconds));

    // ==================================================================
    //  Лобби
    // ==================================================================
    public Task<long> CreateLobbyAsync(int leaderId, GameType game, string name = "Party", int maxMembers = 5) =>
        _db.ScalarAsync<long>("SELECT flux_api.sp_lobby_create(@lead, @game, @name, @max)",
            default,
            PgDatabase.PBigint("lead", leaderId),
            PgDatabase.PText("game", ApiCodes.Game(game)),
            PgDatabase.PText("name", name),
            PgDatabase.PSmallint("max", (short)maxMembers));

    public Task<bool> JoinLobbyAsync(long lobbyId, int userId) =>
        _db.ScalarAsync<bool>("SELECT flux_api.sp_lobby_join(@lobby, @user)",
            default,
            PgDatabase.PBigint("lobby", lobbyId),
            PgDatabase.PBigint("user", userId));

    public Task LeaveLobbyAsync(long lobbyId, int userId) =>
        _db.ExecuteAsync("CALL flux_api.sp_lobby_leave(@lobby, @user)",
            default,
            PgDatabase.PBigint("lobby", lobbyId),
            PgDatabase.PBigint("user", userId));

    public Task KickFromLobbyAsync(long lobbyId, int actorId, int userId) =>
        _db.ExecuteAsync("CALL flux_api.sp_lobby_kick(@lobby, @actor, @user)",
            default,
            PgDatabase.PBigint("lobby", lobbyId),
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("user", userId));

    public Task CloseLobbyAsync(long lobbyId, int? actorId = null) =>
        _db.ExecuteAsync("CALL flux_api.sp_lobby_close(@lobby, @actor)",
            default,
            PgDatabase.PBigint("lobby", lobbyId),
            PgDatabase.PBigint("actor", actorId));

    public async Task<LobbyRow?> LobbyStateAsync(long lobbyId)
    {
        var rows = await _db.QueryAsync(LobbySql, MapLobby, default,
            PgDatabase.PBigint("id", lobbyId), PgDatabase.PBigint("user", null));
        return rows.Count > 0 ? rows[0] : null;
    }

    public async Task<LobbyRow?> LobbyOfUserAsync(int userId)
    {
        var rows = await _db.QueryAsync(LobbySql, MapLobby, default,
            PgDatabase.PBigint("id", null), PgDatabase.PBigint("user", userId));
        return rows.Count > 0 ? rows[0] : null;
    }

    private const string LobbySql =
        "SELECT lobby_id, name, game_code, status, leader_id, leader_nickname, max_members, " +
        "       members_count, free_slots, reserved_at, reserved_until, is_reserved, " +
        "       members::text, pending_invitations::text, created_at " +
        "FROM flux_api.fn_lobby_get(@id, @user)";

    private static LobbyRow MapLobby(NpgsqlDataReader r) => new(
        r.GetInt64(0), r.GetString(1), r.GetString(2), r.GetString(3),
        (int)r.GetInt64(4), r.GetString(5), r.GetInt16(6),
        r.GetInt32(7), r.GetInt32(8),
        r.IsDBNull(9) ? null : r.GetDateTime(9),
        r.IsDBNull(10) ? null : r.GetDateTime(10),
        r.GetBoolean(11), r.GetString(12), r.GetString(13), r.GetDateTime(14));

    public Task<List<OpenLobbyRow>> OpenLobbiesAsync(GameType? game = null) =>
        _db.QueryAsync(
            "SELECT lobby_id, name, game_code, leader_nickname, members_count, free_slots, status, created_at " +
            "FROM flux_api.fn_lobbies_open(@game)",
            r => new OpenLobbyRow(
                r.GetInt64(0), r.GetString(1), r.GetString(2), r.GetString(3),
                r.GetInt32(4), r.GetInt32(5), r.GetString(6), r.GetDateTime(7)),
            default,
            PgDatabase.PText("game", game is null ? null : ApiCodes.Game(game.Value)));

    public Task<long> InviteToLobbyAsync(int fromUserId, int toUserId, GameType game,
                                         long? lobbyId = null, int ttlSeconds = 120) =>
        _db.ScalarAsync<long>("SELECT flux_api.sp_lobby_invite(@from, @to, @game, @lobby, @ttl)",
            default,
            PgDatabase.PBigint("from", fromUserId),
            PgDatabase.PBigint("to", toUserId),
            PgDatabase.PText("game", ApiCodes.Game(game)),
            PgDatabase.PBigint("lobby", lobbyId),
            PgDatabase.PInt("ttl", ttlSeconds));

    public Task<string> RespondInvitationAsync(long invitationId, int userId, bool accept) =>
        _db.ScalarAsync<string>("SELECT flux_api.sp_lobby_invitation_respond(@inv, @user, @acc)",
            default,
            PgDatabase.PBigint("inv", invitationId),
            PgDatabase.PBigint("user", userId),
            PgDatabase.PBool("acc", accept));

    public Task CancelInvitationAsync(long invitationId, int fromUserId) =>
        _db.ExecuteAsync("CALL flux_api.sp_lobby_invitation_cancel(@inv, @from)",
            default,
            PgDatabase.PBigint("inv", invitationId),
            PgDatabase.PBigint("from", fromUserId));

    public Task<int> ExpireInvitationsAsync() =>
        _db.ScalarAsync<int>("SELECT flux_api.sp_lobby_invitations_expire()");

    public Task<List<InvitationRow>> IncomingInvitationsAsync(int userId) =>
        _db.QueryAsync(
            "SELECT invitation_id, lobby_id, from_user_id, from_nickname, game_code, " +
            "       created_at, expires_at, seconds_left " +
            "FROM flux_api.fn_incoming_invitations(@id)",
            r => new InvitationRow(
                r.GetInt64(0),
                r.IsDBNull(1) ? null : r.GetInt64(1),
                (int)r.GetInt64(2), r.GetString(3), r.GetString(4),
                r.GetDateTime(5), r.GetDateTime(6), r.GetInt32(7)),
            default,
            PgDatabase.PBigint("id", userId));

    public Task<List<AcceptedInvitationRow>> AcceptedInvitationsAsync(int userId) =>
        _db.QueryAsync(
            "SELECT invitation_id, lobby_id, to_user_id, to_nickname, responded_at " +
            "FROM flux_api.fn_accepted_invitations(@id)",
            r => new AcceptedInvitationRow(
                r.GetInt64(0),
                r.IsDBNull(1) ? null : r.GetInt64(1),
                (int)r.GetInt64(2), r.GetString(3),
                r.IsDBNull(4) ? null : r.GetDateTime(4)),
            default,
            PgDatabase.PBigint("id", userId));

    public Task<Guid> ReserveLobbyAsync(long lobbyId, int actorId, int ttlSeconds = 120) =>
        _db.ScalarAsync<Guid>("SELECT flux_api.sp_lobby_reserve(@lobby, @actor, @ttl)",
            default,
            PgDatabase.PBigint("lobby", lobbyId),
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PInt("ttl", ttlSeconds));

    public Task<bool> ReleaseLobbyAsync(long lobbyId, Guid token, int? actorId = null) =>
        _db.ScalarAsync<bool>("SELECT flux_api.sp_lobby_release(@lobby, @token, @actor)",
            default,
            PgDatabase.PBigint("lobby", lobbyId),
            PgDatabase.PUuid("token", token),
            PgDatabase.PBigint("actor", actorId));

    public Task<bool> StartLobbyMatchAsync(long lobbyId, Guid token) =>
        _db.ScalarAsync<bool>("SELECT flux_api.sp_lobby_start_match(@lobby, @token)",
            default,
            PgDatabase.PBigint("lobby", lobbyId),
            PgDatabase.PUuid("token", token));

    public Task<int> ReleaseExpiredLobbiesAsync() =>
        _db.ScalarAsync<int>("SELECT flux_api.sp_lobby_release_expired()");

    public async Task<InvitationLookupRow?> InvitationGetAsync(long invitationId)
    {
        var rows = await _db.QueryAsync(
            "SELECT invitation_id, lobby_id, from_user_id, to_user_id, game_code, status, " +
            "       created_at, expires_at FROM flux_api.fn_invitation_get(@id)",
            r => new InvitationLookupRow(
                r.GetInt64(0),
                r.IsDBNull(1) ? null : r.GetInt64(1),
                (int)r.GetInt64(2), (int)r.GetInt64(3),
                r.GetString(4), r.GetString(5), r.GetDateTime(6), r.GetDateTime(7)),
            default, PgDatabase.PBigint("id", invitationId));
        return rows.Count > 0 ? rows[0] : null;
    }

    public async Task<FriendRequestLookupRow?> FriendRequestGetAsync(long requestId)
    {
        var rows = await _db.QueryAsync(
            "SELECT request_id, from_user_id, to_user_id, status, created_at " +
            "FROM flux_api.fn_friend_request_get(@id)",
            r => new FriendRequestLookupRow(
                r.GetInt64(0), (int)r.GetInt64(1), (int)r.GetInt64(2),
                r.GetString(3), r.GetDateTime(4)),
            default, PgDatabase.PBigint("id", requestId));
        return rows.Count > 0 ? rows[0] : null;
    }

    public Task DeleteProposalAsync(long proposalId) =>
        _db.ExecuteAsync("CALL flux_api.sp_proposal_delete(@id)",
            default, PgDatabase.PBigint("id", proposalId));

    // ==================================================================
    //  Друзья
    // ==================================================================
    public Task<List<FriendRow>> FriendsAsync(int userId) =>
        _db.QueryAsync(
            "SELECT user_id, nickname, elo_cs2, elo_chess, is_online, friends_since " +
            "FROM flux_api.fn_friends(@id)",
            r => new FriendRow(
                (int)r.GetInt64(0), r.GetString(1), r.GetInt32(2), r.GetInt32(3),
                r.GetBoolean(4), r.GetDateTime(5)),
            default,
            PgDatabase.PBigint("id", userId));

    public Task<List<FriendRequestRow>> IncomingFriendRequestsAsync(int userId) =>
        _db.QueryAsync(
            "SELECT request_id, from_user_id, from_nickname, from_elo_cs2, created_at " +
            "FROM flux_api.fn_incoming_friend_requests(@id)",
            r => new FriendRequestRow(
                r.GetInt64(0), (int)r.GetInt64(1), r.GetString(2), r.GetInt32(3), r.GetDateTime(4)),
            default,
            PgDatabase.PBigint("id", userId));

    public async Task<long?> SendFriendRequestAsync(int fromUserId, int toUserId)
    {
        var rows = await _db.QueryAsync(
            "SELECT flux_api.sp_friend_request_send(@from, @to)",
            r => r.IsDBNull(0) ? (long?)null : r.GetInt64(0),
            default,
            PgDatabase.PBigint("from", fromUserId),
            PgDatabase.PBigint("to", toUserId));
        return rows.Count > 0 ? rows[0] : null;
    }

    public Task<bool> RespondFriendRequestAsync(long requestId, int userId, bool accept) =>
        _db.ScalarAsync<bool>("SELECT flux_api.sp_friend_request_respond(@req, @user, @acc)",
            default,
            PgDatabase.PBigint("req", requestId),
            PgDatabase.PBigint("user", userId),
            PgDatabase.PBool("acc", accept));

    public Task RemoveFriendAsync(int userId, int friendId) =>
        _db.ExecuteAsync("CALL flux_api.sp_friend_remove(@a, @b)",
            default,
            PgDatabase.PBigint("a", userId),
            PgDatabase.PBigint("b", friendId));

    public async Task<bool> AreFriendsAsync(int userId, int otherId)
    {
        var friends = await FriendsAsync(userId);
        foreach (var f in friends)
            if (f.UserId == otherId) return true;
        return false;
    }

    // ==================================================================
    //  Турниры
    // ==================================================================
    public Task<List<TournamentRow>> TournamentsAsync(string? status = null) =>
        _db.QueryAsync(
            "SELECT tournament_id, name, game_code, status, max_players, participants_count, " +
            "       slots_left, creator_nickname, winner_nickname, end_time, finished_at, participants::text " +
            "FROM flux_api.fn_tournament_list(@status)",
            MapTournament,
            default,
            PgDatabase.PText("status", status));

    public async Task<TournamentRow?> TournamentAsync(long tournamentId)
    {
        var rows = await _db.QueryAsync(
            "SELECT tournament_id, name, game_code, status, max_players, participants_count, " +
            "       slots_left, creator_nickname, winner_nickname, end_time, finished_at, participants::text " +
            "FROM flux_api.fn_tournament_list(NULL) t WHERE t.tournament_id = @id",
            MapTournament,
            default,
            PgDatabase.PBigint("id", tournamentId));
        return rows.Count > 0 ? rows[0] : null;
    }

    private static TournamentRow MapTournament(NpgsqlDataReader r) => new(
        r.GetInt64(0), r.GetString(1), r.GetString(2), r.GetString(3), r.GetInt16(4),
        r.GetInt32(5), r.GetInt32(6), r.GetString(7),
        r.IsDBNull(8) ? null : r.GetString(8),
        r.GetDateTime(9), r.IsDBNull(10) ? null : r.GetDateTime(10), r.GetString(11));

    private static TournamentRow ParseTournament(string json)
    {
        using var doc = JsonDocument.Parse(json);
        var e = doc.RootElement;
        string? Str(string name) =>
            e.TryGetProperty(name, out var p) && p.ValueKind != JsonValueKind.Null ? p.GetString() : null;
        long Num(string name) => e.TryGetProperty(name, out var p) ? p.GetInt64() : 0;
        DateTime Dt(string name) =>
            e.TryGetProperty(name, out var p) && p.ValueKind != JsonValueKind.Null
                ? p.GetDateTime() : default;
        DateTime? Dtn(string name) =>
            e.TryGetProperty(name, out var p) && p.ValueKind != JsonValueKind.Null
                ? p.GetDateTime() : null;

        return new TournamentRow(
            Num("id"), Str("name") ?? "", Str("game_code") ?? "", Str("status") ?? "",
            (short)Num("max_players"), (int)Num("participants_count"), (int)Num("slots_left"),
            Str("creator_nickname") ?? "", Str("winner_nickname"),
            Dt("end_time"), Dtn("finished_at"),
            e.TryGetProperty("participants", out var p2) ? p2.GetRawText() : "[]");
    }

    public Task<long> CreateTournamentAsync(int creatorId, string name, GameType game,
                                            int maxPlayers = 8, int durationMinutes = 5) =>
        _db.ScalarAsync<long>(
            "SELECT flux_api.sp_tournament_create(@actor, @name, @game, @max, @dur)",
            default,
            PgDatabase.PBigint("actor", creatorId),
            PgDatabase.PText("name", name),
            PgDatabase.PText("game", ApiCodes.Game(game)),
            PgDatabase.PSmallint("max", (short)maxPlayers),
            PgDatabase.PInt("dur", durationMinutes));

    public Task<bool> JoinTournamentAsync(long tournamentId, int userId) =>
        _db.ScalarAsync<bool>("SELECT flux_api.sp_tournament_join(@id, @user)",
            default,
            PgDatabase.PBigint("id", tournamentId),
            PgDatabase.PBigint("user", userId));

    public Task<bool> LeaveTournamentAsync(long tournamentId, int userId) =>
        _db.ScalarAsync<bool>("SELECT flux_api.sp_tournament_leave(@id, @user)",
            default,
            PgDatabase.PBigint("id", tournamentId),
            PgDatabase.PBigint("user", userId));

    public Task CancelTournamentAsync(int actorId, long tournamentId) =>
        _db.ExecuteAsync("CALL flux_api.sp_tournament_cancel(@actor, @id)",
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PBigint("id", tournamentId));

    public async Task<int?> FinishTournamentAsync(long tournamentId, int? winnerId = null)
    {
        var rows = await _db.QueryAsync(
            "SELECT flux_api.sp_tournament_finish(@id, @winner)",
            r => r.IsDBNull(0) ? (int?)null : (int)r.GetInt64(0),
            default,
            PgDatabase.PBigint("id", tournamentId),
            PgDatabase.PBigint("winner", winnerId));
        return rows.Count > 0 ? rows[0] : null;
    }

    public Task<int> ExpireTournamentsAsync() =>
        _db.ScalarAsync<int>("SELECT flux_api.sp_tournaments_expire()");

    // ==================================================================
    //  Администрирование
    // ==================================================================
    public Task<string> AdminDashboardAsync() =>
        _db.ScalarAsync<string>("SELECT flux_api.fn_admin_dashboard()::text");

    public Task<List<AuditRow>> AuditLogAsync(int actorId, int limit = 100) =>
        _db.QueryAsync(
            "SELECT id, table_name, operation, row_pk, old_data::text, new_data::text, " +
            "       changed_by, client_addr::text, changed_at " +
            "FROM flux_api.fn_audit_log(@actor, @lim)",
            r => new AuditRow(
                r.GetInt64(0), r.GetString(1), r.GetString(2),
                r.IsDBNull(3) ? null : r.GetString(3),
                r.IsDBNull(4) ? null : r.GetString(4),
                r.IsDBNull(5) ? null : r.GetString(5),
                r.IsDBNull(6) ? null : r.GetInt64(6),
                r.IsDBNull(7) ? null : r.GetString(7),
                r.GetDateTime(8)),
            default,
            PgDatabase.PBigint("actor", actorId),
            PgDatabase.PInt("lim", limit));

    public Task<string> MaintenanceTickAsync() =>
        _db.ScalarAsync<string>("SELECT flux_api.sp_maintenance_tick()::text");

    // ==================================================================
    //  Импорт / экспорт JSON
    // ==================================================================
    public Task<string> ExportJsonAsync(string dataset, int? limit = null) =>
        _db.ScalarAsync<string>("SELECT flux_api.fn_export_json(@ds, @lim)::text",
            default,
            PgDatabase.PText("ds", dataset),
            PgDatabase.PInt("lim", limit));

    public Task<int> ImportJsonAsync(string dataset, string json, int? actorId = null) =>
        _db.ScalarAsync<int>("SELECT flux_api.sp_import_json(@ds, @json::jsonb, @actor)",
            default,
            PgDatabase.PText("ds", dataset),
            PgDatabase.PJson("json", json),
            PgDatabase.PBigint("actor", actorId));

    // ==================================================================
    //  Преобразования строк БД в доменные объекты
    // ==================================================================
    public static User ToUser(UserShortRow r) => new()
    {
        Id = r.UserId,
        Login = r.Login,
        Nickname = r.Nickname,
        Email = r.Email,
        Role = ApiCodes.ToRole(r.RoleCode),
        IsBanned = r.IsBanned,
        EloCS2 = r.EloCs2,
        EloChess = r.EloChess,
        CreatedAt = r.CreatedAt
    };

    /// <summary>Разбор поля ratings из ответа fn_login: {"cs2": 1500, "chess": 1200}.</summary>
    public static (int Cs2, int Chess) ParseRatings(string? json)
    {
        var cs2 = 1000;
        var chess = 1000;
        if (string.IsNullOrWhiteSpace(json)) return (cs2, chess);
        try
        {
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.TryGetProperty(ApiCodes.Cs2, out var c)) cs2 = c.GetInt32();
            if (doc.RootElement.TryGetProperty(ApiCodes.Chess, out var h)) chess = h.GetInt32();
        }
        catch { /* некорректный JSON — оставляем значения по умолчанию */ }
        return (cs2, chess);
    }
}
