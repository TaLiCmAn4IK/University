using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Threading.Tasks;
using Flux.Data;
using Flux.Models;

namespace Flux.SmokeTest;

/// <summary>
/// Интеграционный прогон прикладного API БД (Flux.Data.IFluxApi)
/// против реально развёрнутой базы flux_tournament.
/// Каждая проверка печатает [OK] или [FAIL], в конце — итог.
/// </summary>
internal static class Program
{
    private static int _ok;
    private static int _fail;
    private static readonly List<string> Failures = new();

    private const string ConnStr =
        "Host=localhost;Port=5432;Database=flux_tournament;Username=flux_app;Password=flux_app_pwd";

    private static async Task<int> Main()
    {
        Console.OutputEncoding = System.Text.Encoding.UTF8;

        using var db = new PgDatabase(ConnStr);
        var api = new FluxApi(db);

        await Run("соединение с БД", async () =>
        {
            if (!await api.CanConnectAsync()) throw new Exception("CanConnectAsync вернул false");
        });

        // ---------------- аутентификация ----------------
        AuthUserRow? admin = null;
        await Run("вход Admin/admin123", async () =>
        {
            admin = await api.LoginAsync("Admin", "admin123")
                    ?? throw new Exception("fn_login вернул пусто");
            if (admin.RoleCode != "root_admin") throw new Exception($"роль = {admin.RoleCode}");
            var (cs2, chess) = FluxApi.ParseRatings(admin.RatingsJson);
            if (cs2 <= 0 || chess <= 0) throw new Exception($"рейтинги = {admin.RatingsJson}");
        });

        await Run("неверный пароль отклонён", async () =>
        {
            var bad = await api.LoginAsync("Admin", "wrong-password");
            if (bad is not null) throw new Exception("fn_login пропустил неверный пароль");
        });

        await Run("проверка занятости ника/почты", async () =>
        {
            var (nickTaken, emailTaken) = await api.RegistrationCheckAsync("Admin", "admin@flux.local");
            if (!nickTaken || !emailTaken)
                throw new Exception($"nickname_taken={nickTaken}, email_taken={emailTaken}");
        });

        // ---------------- регистрация ----------------
        var stamp = DateTime.Now.ToString("HHmmss");
        var nick = "smk" + stamp;
        var newUserId = 0;

        await Run("регистрация игрока sp_register_user", async () =>
        {
            newUserId = await api.RegisterAsync(nick, nick + "@smoke.local", "secret123");
            if (newUserId <= 0) throw new Exception("не вернулся id");
        });

        await Run("новый игрок входит с паролем", async () =>
        {
            var u = await api.LoginAsync(nick, "secret123")
                    ?? throw new Exception("вход не выполнен");
            if (u.UserId != newUserId) throw new Exception($"id {u.UserId} <> {newUserId}");
        });

        // ---------------- профиль / пользователи ----------------
        await Run("профиль fn_user_get / fn_users_by_ids", async () =>
        {
            var u = await api.GetUserAsync(newUserId) ?? throw new Exception("пользователь не найден");
            if (u.Nickname != nick) throw new Exception($"ник {u.Nickname}");
            var list = await api.GetUsersByIdsAsync(new[] { admin!.UserId, newUserId });
            if (list.Count != 2) throw new Exception($"fn_users_by_ids вернул {list.Count}");
        });

        await Run("список пользователей fn_user_list", async () =>
        {
            var rows = await api.ListUsersAsync("smk", 50, 0);
            if (rows.Count == 0) throw new Exception("поиск по 'smk' пуст");
        });

        await Run("поиск игроков fn_user_search", async () =>
        {
            var rows = await api.SearchUsersAsync("s1mp", admin!.UserId, 20);
            if (rows.Count == 0) throw new Exception("поиск 's1mp' пуст");
        });

        await Run("обновление профиля sp_user_update", async () =>
        {
            await api.UpdateUserAsync(newUserId, newUserId, nick + "x", null);
            var u = await api.GetUserAsync(newUserId) ?? throw new Exception("не найден");
            if (u.Nickname != nick + "x") throw new Exception($"ник {u.Nickname}");
            await api.UpdateUserAsync(newUserId, newUserId, nick, null);
        });

        await Run("аватар sp_user_set_avatar / fn_user_avatar", async () =>
        {
            var png = new byte[] { 0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4 };
            await api.SetAvatarAsync(newUserId, png);
            var back = await api.GetAvatarAsync(newUserId) ?? throw new Exception("аватар не вернулся");
            if (back.Length != png.Length) throw new Exception($"длина {back.Length} <> {png.Length}");
        });

        // ---------------- рейтинг / статистика ----------------
        await Run("лидерборд CS2 fn_leaderboard", async () =>
        {
            var rows = await api.LeaderboardAsync(GameType.CS2, 10);
            if (rows.Count != 10) throw new Exception($"строк {rows.Count}");
            if (rows[0].Rank != 1) throw new Exception($"первое место rank={rows[0].Rank}");
        });

        await Run("лидерборд шахматы fn_leaderboard", async () =>
        {
            var rows = await api.LeaderboardAsync(GameType.Chess, 5);
            if (rows.Count != 5) throw new Exception($"строк {rows.Count}");
        });

        // Статистику проверяем на игроке, у которого есть матчи:
        // у учётной записи Admin (как и у любого нового пользователя) история пуста,
        // поэтому выбираем самого активного игрока из списка.
        var activeId = 0;
        await Run("выбор игрока с историей матчей", async () =>
        {
            var users = await api.ListUsersAsync("player", 200, 0);
            var best = users.OrderByDescending(u => u.MatchesPlayed).FirstOrDefault();
            if (best is null || best.MatchesPlayed == 0)
                throw new Exception("в базе нет игроков с сыгранными матчами");
            activeId = best.UserId;
            Console.WriteLine($"       (игрок {best.Nickname}, матчей {best.MatchesPlayed})");
        });

        await Run("статистика игрока fn_player_statistics", async () =>
        {
            var rows = await api.PlayerStatisticsAsync(activeId);
            if (rows.Count == 0) throw new Exception($"статистика игрока {activeId} пуста");
        });

        await Run("последние матчи fn_player_recent_matches", async () =>
        {
            var rows = await api.RecentMatchesAsync(activeId, null, 10);
            if (rows.Count == 0) throw new Exception($"история игрока {activeId} пуста");
        });

        await Run("история рейтинга fn_player_elo_history", async () =>
        {
            var rows = await api.EloHistoryAsync(activeId, GameType.CS2, 10);
            if (rows.Count == 0) throw new Exception($"история Elo игрока {activeId} пуста");
        });

        // ---------------- матчи ----------------
        long matchId = 0;
        await Run("сохранение матча CS2 sp_match_add (Elo в БД)", async () =>
        {
            var pool = await api.PlayerPoolAsync(GameType.CS2);
            var ten = pool.Take(10).ToList();
            if (ten.Count < 10) throw new Exception("в пуле меньше 10 игроков");

            var players = new List<MatchPlayerInput>();
            for (var i = 0; i < 10; i++)
            {
                var team = i < 5 ? 1 : 2;
                players.Add(new MatchPlayerInput(
                    ten[i].UserId, team, team == 1,
                    Kills: 20 - i, Deaths: 15, Assists: 5, Headshots: 8,
                    Adr: 80m + i, Rating: 1.1m));
            }

            matchId = await api.AddMatchAsync(admin!.UserId, GameType.CS2, false, ten[0].UserId,
                "{\"Map\":\"Mirage\",\"ScoreTeam1\":13,\"ScoreTeam2\":9}", players);

            if (matchId <= 0) throw new Exception("не вернулся id матча");
        });

        await Run("детали матча fn_match_get / fn_match_players", async () =>
        {
            var m = await api.MatchGetAsync(matchId) ?? throw new Exception("матч не найден");
            if (m.PlayersCount != 10) throw new Exception($"игроков {m.PlayersCount}");
            var ps = await api.MatchPlayersAsync(matchId);
            if (ps.Count != 10) throw new Exception($"строк статистики {ps.Count}");
            var winner = ps.First(p => p.IsWinner);
            if (winner.EloAfter <= winner.EloBefore) throw new Exception("Elo победителя не вырос");
        });

        await Run("список матчей fn_match_list", async () =>
        {
            var rows = await api.MatchListAsync(GameType.CS2, 20, 0);
            if (rows.Count == 0) throw new Exception("лента пуста");
        });

        await Run("изменение деталей матча sp_match_update", async () =>
        {
            await api.UpdateMatchDetailsAsync(admin!.UserId, matchId,
                "{\"Map\":\"Mirage\",\"ScoreTeam1\":13,\"ScoreTeam2\":9,\"Note\":\"smoke\"}");
            var m = await api.MatchGetAsync(matchId) ?? throw new Exception("матч не найден");
            if (!m.ResultDetails.Contains("smoke")) throw new Exception("детали не обновились");
        });

        // ---------------- очередь ----------------
        await Run("очередь: постановка / список / кандидаты / выход", async () =>
        {
            var pool = await api.PlayerPoolAsync(GameType.CS2);
            var ids = pool.Take(4).Select(p => p.UserId).ToList();

            var added = await api.JoinQueueManyAsync(ids, GameType.CS2);
            if (added <= 0) throw new Exception("sp_queue_join_many ничего не добавил");

            if (!await api.IsInQueueAsync(ids[0])) throw new Exception("fn_is_in_queue = false");
            if (await api.QueueSizeAsync(GameType.CS2) <= 0) throw new Exception("очередь пуста");

            var online = await api.QueueOnlineAsync(GameType.CS2);
            if (online.Count == 0) throw new Exception("fn_queue_online пуст");
            var listed = await api.QueueListAsync(GameType.CS2);
            if (listed.Count == 0) throw new Exception("fn_queue_list пуст");
            var cand = await api.QueueCandidatesAsync(ids[0], GameType.CS2, 5000, 9);
            if (cand.Count == 0) throw new Exception("кандидаты не найдены");

            foreach (var id in ids) await api.LeaveQueueAsync(id, GameType.CS2);
            if (await api.IsInQueueAsync(ids[0])) throw new Exception("игрок остался в очереди");
        });


        // ---------------- лобби + резервирование ----------------
        long lobbyId = 0;
        var token = Guid.Empty;

        await Run("лобби: создание / вход / состояние", async () =>
        {
            lobbyId = await api.CreateLobbyAsync(newUserId, GameType.CS2, "Smoke lobby", 5);
            if (lobbyId <= 0) throw new Exception("лобби не создано");

            var state = await api.LobbyStateAsync(lobbyId) ?? throw new Exception("fn_lobby_state = null");
            if (state.LeaderId != newUserId) throw new Exception($"лидер {state.LeaderId}");

            var mine = await api.LobbyOfUserAsync(newUserId) ?? throw new Exception("fn_lobby_of_user = null");
            if (mine.LobbyId != lobbyId) throw new Exception($"лобби {mine.LobbyId}");
        });

        await Run("резервирование лобби sp_lobby_reserve", async () =>
        {
            token = await api.ReserveLobbyAsync(lobbyId, newUserId, 120);
            if (token == Guid.Empty) throw new Exception("токен пустой");
            var state = await api.LobbyStateAsync(lobbyId) ?? throw new Exception("нет состояния");
            if (!state.IsReserved) throw new Exception($"статус {state.Status}");
        });

        await Run("повторный резерв отклоняется (55P03)", async () =>
        {
            try
            {
                await api.ReserveLobbyAsync(lobbyId, newUserId, 120);
                throw new Exception("повторный резерв прошёл");
            }
            catch (Npgsql.PostgresException e) when (e.SqlState == "55P03")
            {
                // ожидаемо: лок уже занят
            }
        });

        await Run("подтверждение резерва sp_lobby_start_match", async () =>
        {
            if (!await api.StartLobbyMatchAsync(lobbyId, token)) throw new Exception("вернул false");
            var state = await api.LobbyStateAsync(lobbyId) ?? throw new Exception("нет состояния");
            if (state.Status != "in_match") throw new Exception($"статус {state.Status}");
        });

        await Run("освобождение и закрытие лобби", async () =>
        {
            await api.ReleaseLobbyAsync(lobbyId, token, newUserId);
            await api.CloseLobbyAsync(lobbyId, newUserId);
        });

        // ---------------- приглашения ----------------
        await Run("приглашение в лобби и ответ", async () =>
        {
            var lobby2 = await api.CreateLobbyAsync(newUserId, GameType.CS2, "Invite lobby", 5);
            var inv = await api.InviteToLobbyAsync(newUserId, admin!.UserId, GameType.CS2, lobby2, 120);
            if (inv <= 0) throw new Exception("приглашение не создано");

            var incoming = await api.IncomingInvitationsAsync(admin!.UserId);
            if (incoming.All(i => i.InvitationId != inv)) throw new Exception("нет в fn_incoming_invitations");

            var lookup = await api.InvitationGetAsync(inv) ?? throw new Exception("fn_invitation_get = null");
            if (lookup.Status != "pending") throw new Exception($"статус {lookup.Status}");

            var res = await api.RespondInvitationAsync(inv, admin!.UserId, true);
            if (res != "accepted") throw new Exception($"ответ '{res}'");

            var accepted = await api.AcceptedInvitationsAsync(newUserId);
            if (accepted.All(a => a.InvitationId != inv)) throw new Exception("нет в fn_accepted_invitations");

            await api.CloseLobbyAsync(lobby2, newUserId);
        });

        // ---------------- окно готовности ----------------
        await Run("окно готовности: создание / ответы / снимок", async () =>
        {
            var pool = await api.PlayerPoolAsync(GameType.Chess);
            var two = pool.Take(2).Select(p => p.UserId).ToList();
            if (two.Count < 2) throw new Exception("мало игроков в пуле");

            var pid = await api.CreateProposalAsync(admin!.UserId, GameType.Chess, two,
                "{\"mode\":\"blitz\"}", 60);

            var a1 = await api.RespondProposalAsync(pid, two[0], true);
            var a2 = await api.RespondProposalAsync(pid, two[1], true);
            if (a2 != "accepted") throw new Exception($"состояние '{a2}' (первый ответ '{a1}')");

            var acks = await api.ProposalAcksAsync(pid);
            if (acks.Count != 2) throw new Exception($"ack-строк {acks.Count}");

            var mine = await api.ProposalsForUserAsync(two[0]);
            if (string.IsNullOrWhiteSpace(mine) || mine == "[]") throw new Exception("fn_proposals_for_user пуст");

            await api.SetProposalSnapshotAsync(pid, "{\"players\":[1,2]}");
            var snap = await api.ProposalSnapshotAsync(pid);
            if (string.IsNullOrWhiteSpace(snap)) throw new Exception("снимок не сохранён");

            await api.DeleteProposalAsync(pid);
        });

        await Run("служебные: expire / cleanup / maintenance", async () =>
        {
            await api.ExpireProposalsAsync();
            await api.CleanupProposalsAsync(90);
            await api.ExpireInvitationsAsync();
            await api.ReleaseExpiredLobbiesAsync();
            await api.ExpireTournamentsAsync();
            var tick = await api.MaintenanceTickAsync();
            if (tick is null) throw new Exception("sp_maintenance_tick = null");
        });

        // ---------------- друзья ----------------
        await Run("друзья: заявка / ответ / список / удаление", async () =>
        {
            var pool = await api.PlayerPoolAsync(GameType.CS2);
            var other = pool.First(p => p.UserId != newUserId).UserId;

            var req = await api.SendFriendRequestAsync(newUserId, other)
                      ?? throw new Exception("заявка не создана");

            var lookup = await api.FriendRequestGetAsync(req)
                         ?? throw new Exception("fn_friend_request_get = null");
            if (lookup.Status != "pending") throw new Exception($"статус {lookup.Status}");

            var incoming = await api.IncomingFriendRequestsAsync(other);
            if (incoming.All(r => r.RequestId != req))
                throw new Exception("нет в fn_incoming_friend_requests");

            if (!await api.RespondFriendRequestAsync(req, other, true)) throw new Exception("ответ false");
            if (!await api.AreFriendsAsync(newUserId, other)) throw new Exception("не друзья после согласия");

            var friends = await api.FriendsAsync(newUserId);
            if (friends.All(f => f.UserId != other)) throw new Exception("нет в fn_friends");

            await api.RemoveFriendAsync(newUserId, other);
            if (await api.AreFriendsAsync(newUserId, other)) throw new Exception("дружба не удалена");
        });

        // ---------------- турниры ----------------
        long tourId = 0;
        await Run("турнир: создание / регистрация / завершение", async () =>
        {
            tourId = await api.CreateTournamentAsync(admin!.UserId, "Smoke Cup " + stamp, GameType.CS2, 8, 30);
            if (tourId <= 0) throw new Exception("турнир не создан");

            if (!await api.JoinTournamentAsync(tourId, newUserId)) throw new Exception("регистрация не удалась");
            if (await api.JoinTournamentAsync(tourId, newUserId)) throw new Exception("повторная регистрация прошла");

            var list = await api.TournamentsAsync(null);
            if (list.All(t => t.TournamentId != tourId)) throw new Exception("нет в fn_tournament_list");

            var one = await api.TournamentAsync(tourId) ?? throw new Exception("fn_tournament_list по id = null");
            if (one.ParticipantsCount < 1) throw new Exception($"участников {one.ParticipantsCount}");

            var winner = await api.FinishTournamentAsync(tourId, newUserId);
            if (winner != newUserId) throw new Exception($"победитель {winner}");

            var done = await api.TournamentAsync(tourId) ?? throw new Exception("турнир исчез");
            if (done.Status != "finished") throw new Exception($"статус {done.Status}");
        });

        await Run("турнир: отмена sp_tournament_cancel", async () =>
        {
            var t2 = await api.CreateTournamentAsync(admin!.UserId, "Cancel Cup " + stamp, GameType.Chess, 4, 30);
            await api.CancelTournamentAsync(admin!.UserId, t2);
            var row = await api.TournamentAsync(t2) ?? throw new Exception("турнир исчез");
            if (row.Status != "cancelled") throw new Exception($"статус {row.Status}");
        });


        // ---------------- админ ----------------
        await Run("сводка администратора fn_admin_dashboard", async () =>
        {
            var json = await api.AdminDashboardAsync();
            using var doc = JsonDocument.Parse(json);
            if (doc.RootElement.ValueKind != JsonValueKind.Object) throw new Exception("не объект");
        });

        await Run("журнал аудита fn_audit_log", async () =>
        {
            var rows = await api.AuditLogAsync(admin!.UserId, 20);
            if (rows.Count == 0) throw new Exception("журнал пуст");
        });

        await Run("бан и разбан sp_user_set_ban", async () =>
        {
            await api.SetBanAsync(admin!.UserId, newUserId, true);
            var banned = await api.GetUserAsync(newUserId) ?? throw new Exception("не найден");
            if (!banned.IsBanned) throw new Exception("бан не применён");
            await api.SetBanAsync(admin!.UserId, newUserId, false);
        });

        await Run("матчмейкер-лок fn_matchmaker_acquire", async () =>
        {
            var t = Guid.NewGuid();
            if (!await api.AcquireMatchmakerLockAsync(t, 5)) throw new Exception("лок не захвачен");
            await api.ReleaseMatchmakerLockAsync(t);
        });

        // ---------------- импорт / экспорт ----------------
        await Run("экспорт JSON fn_export_json", async () =>
        {
            foreach (var ds in new[] { "users", "matches", "tournaments", "lobbies" })
            {
                var json = await api.ExportJsonAsync(ds, 5);
                using var doc = JsonDocument.Parse(json);
                if (doc.RootElement.ValueKind != JsonValueKind.Array)
                    throw new Exception($"{ds}: не массив");
            }
        });

        await Run("импорт JSON sp_import_json (round-trip)", async () =>
        {
            var json = await api.ExportJsonAsync("users", 3);
            var n = await api.ImportJsonAsync("users", json, null);
            if (n <= 0) throw new Exception($"обработано {n}");
        });

        // ---------------- права роли flux_app ----------------
        await Run("прямой SELECT к flux.users запрещён (42501)", async () =>
        {
            try
            {
                await db.ScalarAsync<long>("SELECT count(*) FROM flux.users");
                throw new Exception("прямой SELECT разрешён — требование задания нарушено");
            }
            catch (Npgsql.PostgresException e) when (e.SqlState == "42501")
            {
                // ожидаемо: нет прав на таблицу
            }
        });

        await Run("удаление матча sp_match_delete", async () =>
        {
            await api.DeleteMatchAsync(admin!.UserId, matchId);
            var m = await api.MatchGetAsync(matchId);
            if (m is not null) throw new Exception("матч не удалён");
        });
        // ---------------- оставшиеся методы API ----------------
        await Run("лобби: вход / выход / кик участника", async () =>
        {
            var lobby3 = await api.CreateLobbyAsync(newUserId, GameType.CS2, "Join lobby", 5);
            var pool = await api.PlayerPoolAsync(GameType.CS2);
            var guest = pool.First(p => p.UserId != newUserId).UserId;

            if (!await api.JoinLobbyAsync(lobby3, guest)) throw new Exception("вход в лобби не выполнен");

            var state = await api.LobbyStateAsync(lobby3) ?? throw new Exception("нет состояния");
            if (state.MembersCount < 2) throw new Exception($"участников {state.MembersCount}");

            await api.KickFromLobbyAsync(lobby3, newUserId, guest);
            var after = await api.LobbyStateAsync(lobby3) ?? throw new Exception("нет состояния");
            if (after.MembersCount != 1) throw new Exception($"после кика участников {after.MembersCount}");

            await api.JoinLobbyAsync(lobby3, guest);
            await api.LeaveLobbyAsync(lobby3, guest);
            var left = await api.LobbyStateAsync(lobby3) ?? throw new Exception("нет состояния");
            if (left.MembersCount != 1) throw new Exception($"после выхода участников {left.MembersCount}");

            await api.CloseLobbyAsync(lobby3, newUserId);
        });

        await Run("список открытых лобби fn_lobbies_open", async () =>
        {
            var open = await api.OpenLobbiesAsync(GameType.CS2);
            if (open is null) throw new Exception("вернулся null");
        });

        await Run("отмена приглашения sp_lobby_invitation_cancel", async () =>
        {
            var lobby4 = await api.CreateLobbyAsync(newUserId, GameType.Chess, "Cancel invite", 3);
            var pool = await api.PlayerPoolAsync(GameType.Chess);
            var guest = pool.First(p => p.UserId != newUserId).UserId;

            var inv = await api.InviteToLobbyAsync(newUserId, guest, GameType.Chess, lobby4, 120);
            await api.CancelInvitationAsync(inv, newUserId);

            var lookup = await api.InvitationGetAsync(inv) ?? throw new Exception("приглашение исчезло");
            if (lookup.Status != "cancelled") throw new Exception($"статус {lookup.Status}");

            await api.CloseLobbyAsync(lobby4, newUserId);
        });

        await Run("администратор: добавление и удаление пользователя", async () =>
        {
            var login = "adm" + stamp;
            var created = await api.AddUserAsync(admin!.UserId, login, login,
                login + "@smoke.local", "secret123", "player");
            if (created <= 0) throw new Exception("пользователь не создан");

            await api.DeleteUserAsync(admin!.UserId, created);
            if (await api.GetUserAsync(created) is not null)
                throw new Exception("пользователь не удалён");
        });

        await Run("смена роли sp_user_set_role и смена пароля", async () =>
        {
            var login = "rol" + stamp;
            var uid = await api.AddUserAsync(admin!.UserId, login, login,
                login + "@smoke.local", "secret123", "player");

            await api.SetRoleAsync(admin!.UserId, uid, "admin");
            var u = await api.GetUserAsync(uid) ?? throw new Exception("не найден");
            if (u.Role != UserRole.Admin) throw new Exception($"роль {u.Role}");

            await api.SetPasswordAsync(uid, "secret123", "newsecret456");
            if (await api.LoginAsync(login, "newsecret456") is null)
                throw new Exception("вход с новым паролем не выполнен");

            await api.SetRoleAsync(admin!.UserId, uid, "player");
            await api.DeleteUserAsync(admin!.UserId, uid);
        });

        await Run("пересчёт рейтинга sp_recalculate_rating", async () =>
        {
            var elo = await api.RecalculateRatingAsync(activeId, GameType.CS2);
            if (elo < 0) throw new Exception($"рейтинг {elo}");
        });




        // ---------------- итог ----------------
        Console.WriteLine();
        Console.WriteLine(new string('=', 62));
        Console.WriteLine($"  ИТОГ: успешно {_ok}, с ошибкой {_fail}");
        if (_fail > 0)
        {
            Console.WriteLine("  Ошибки:");
            foreach (var f in Failures) Console.WriteLine("   - " + f);
        }
        Console.WriteLine(new string('=', 62));
        return _fail == 0 ? 0 : 1;
    }

    private static async Task Run(string name, Func<Task> body)
    {
        try
        {
            await body();
            _ok++;
            Console.WriteLine($"[OK]   {name}");
        }
        catch (Exception e)
        {
            _fail++;
            var msg = $"{name}: {e.GetType().Name}: {e.Message}";
            Failures.Add(msg);
            Console.WriteLine($"[FAIL] {msg}");
        }
    }
}

