-- =====================================================================
--  Файл 10_api_smoke_test.sql
--  Назначение: функциональный тест прикладного API базы данных.
--  Проверяет, что все ключевые операции предметной области выполняются
--  через процедуры и дают ожидаемый результат.
--
--  Запуск:
--      psql -U postgres -d flux_tournament -f 10_api_smoke_test.sql
--  Успех — сообщения NOTICE с отметкой «[OK]» и итоговая строка
--  «Все проверки пройдены».
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 10: функциональный тест API ==='

DO
$$
DECLARE
    v_admin       bigint;
    v_cs2         smallint;
    v_chess       smallint;
    v_login       record;
    v_new_user    bigint;
    v_m1          bigint;
    v_m2          bigint;
    v_elo_before  integer;
    v_elo_after   integer;
    v_players     jsonb;
    v_ten_ids     bigint[];
    v_lobby       bigint;
    v_inv         bigint;
    v_token       uuid;
    v_res         text;
    v_proposal    bigint;
    v_tour        bigint;
    v_rank        record;
    v_stats       record;
    v_ok          integer := 0;
BEGIN
    SELECT (SELECT r.id FROM flux.roles r WHERE r.code = 'root_admin') INTO v_admin;
    SELECT u.id INTO v_admin FROM flux.users u WHERE u.email = 'admin@flux.local';
    SELECT g.id INTO v_cs2   FROM flux.games g WHERE g.code = 'cs2';
    SELECT g.id INTO v_chess FROM flux.games g WHERE g.code = 'chess';

    -- -----------------------------------------------------------------
    -- 1. Аутентификация
    -- -----------------------------------------------------------------
    SELECT * INTO v_login FROM flux_api.fn_login('Admin', 'admin123');
    ASSERT v_login.user_id = v_admin, 'Вход администратора не выполнен';
    ASSERT v_login.role_code = 'root_admin', 'Роль администратора определена неверно';
    RAISE NOTICE '[OK] 1. Вход: % (роль %, рейтинги %)',
                 v_login.nickname, v_login.role_code, v_login.ratings;
    v_ok := v_ok + 1;

    -- неверный пароль не должен проходить
    ASSERT NOT EXISTS (SELECT 1 FROM flux_api.fn_login('Admin', 'wrong_password')),
           'Аутентификация пропустила неверный пароль';
    RAISE NOTICE '[OK] 2. Неверный пароль отклонён';
    v_ok := v_ok + 1;

    -- -----------------------------------------------------------------
    -- 3. Регистрация игрока
    -- -----------------------------------------------------------------
    BEGIN
        SELECT flux_api.sp_register_user('smoke_player', 'smoke@flux.local', 'secret123')
          INTO v_new_user;
    EXCEPTION WHEN unique_violation THEN
        SELECT u.id INTO v_new_user FROM flux.users u WHERE u.login = 'smoke_player';
    END;
    ASSERT (SELECT count(*) FROM flux.player_ratings pr WHERE pr.user_id = v_new_user) = 2,
           'При регистрации не созданы рейтинги по двум дисциплинам';
    RAISE NOTICE '[OK] 3. Регистрация игрока: id=%, рейтинги по 2 дисциплинам', v_new_user;
    v_ok := v_ok + 1;

    -- -----------------------------------------------------------------
    -- 4. Матч CS2 5x5 через процедуру: рейтинг считается в БД
    -- -----------------------------------------------------------------
    SELECT array_agg(u.id ORDER BY u.id) INTO v_ten_ids
    FROM (SELECT u.id FROM flux.users u
          WHERE u.email LIKE '%@bot.local'
          ORDER BY u.id LIMIT 10) u;

    v_players := jsonb_agg(jsonb_build_object(
                     'userId', uid,
                     'team',   CASE WHEN ord <= 5 THEN 1 ELSE 2 END,
                     'isWinner', ord <= 5,
                     'kills',  10 + (ord % 15),
                     'deaths', 12 + (ord % 7),
                     'assists', 3,
                     'headshots', 4,
                     'adr',    60 + ord,
                     'rating', 0.9 + (ord % 5) * 0.1))
    FROM unnest(v_ten_ids) WITH ORDINALITY AS t(uid, ord);

    -- Перед матчем выравниваем рейтинги всех десяти участников: проверка не
    -- должна зависеть от рейтингов, накопленных предыдущими прогонами теста
    -- (при большой разнице рейтингов прибавка победителя может быть меньше
    -- штрафа за личную статистику и рост рейтинга не наблюдается).
    UPDATE flux.player_ratings
       SET peak_elo = greatest(peak_elo, 1200),
           elo      = 1200
     WHERE game_id = v_cs2
       AND user_id = ANY (v_ten_ids);

    SELECT pr.elo INTO v_elo_before
    FROM flux.player_ratings pr WHERE pr.user_id = v_ten_ids[1] AND pr.game_id = v_cs2;

    v_m1 := flux_api.sp_match_add(v_admin, 'cs2', false, v_ten_ids[1],
                                  jsonb_build_object('Map', 'Mirage',
                                                     'Server', 'EU East',
                                                     'ScoreTeam1', 16,
                                                     'ScoreTeam2', 12),
                                  v_players);

    SELECT pr.elo INTO v_elo_after
    FROM flux.player_ratings pr WHERE pr.user_id = v_ten_ids[1] AND pr.game_id = v_cs2;

    ASSERT (SELECT count(*) FROM flux.match_players mp WHERE mp.match_id = v_m1) = 10,
           'В матче CS2 должно быть 10 участников';
    ASSERT v_elo_after > v_elo_before, 'Победитель не получил прибавку рейтинга';
    ASSERT (SELECT mp.elo_after - mp.elo_before FROM flux.match_players mp
            WHERE mp.match_id = v_m1 AND mp.user_id = v_ten_ids[1]) = v_elo_after - v_elo_before,
           'Elo в match_players не совпадает с таблицей рейтингов';
    ASSERT (SELECT count(*) FROM flux.matches m WHERE m.id = v_m1
            AND m.result_details ->> 'Map' = 'Mirage') = 1,
           'Детали матча (jsonb) не сохранены';
    RAISE NOTICE '[OK] 4. Матч CS2 #%: рейтинг % -> % (+%)', v_m1, v_elo_before,
                 v_elo_after, v_elo_after - v_elo_before;
    v_ok := v_ok + 1;

    -- -----------------------------------------------------------------
    -- 5. Матч 1x1 (шахматы) с ничьей
    -- -----------------------------------------------------------------
    v_players := jsonb_build_array(
        jsonb_build_object('userId', v_ten_ids[1], 'isWinner', false,
                           'moveCount', 42, 'goodMoves', 30, 'brilliantMoves', 1,
                           'inaccuracies', 2, 'mistakes', 1, 'blunders', 0),
        jsonb_build_object('userId', v_ten_ids[2], 'isWinner', false,
                           'moveCount', 42, 'goodMoves', 28, 'brilliantMoves', 0,
                           'inaccuracies', 3, 'mistakes', 0, 'blunders', 1));

    v_m2 := flux_api.sp_match_add(v_admin, 'chess', true, NULL,
                                  jsonb_build_object('Moves', 'e4 e5 Nf3 Nc6',
                                                     'Result', '1/2-1/2',
                                                     'EndReason', 'Draw'),
                                  v_players);

    ASSERT (SELECT count(*) FROM flux.match_players mp
            WHERE mp.match_id = v_m2 AND mp.is_winner) = 0,
           'В ничейном матче не должно быть победителей';
    ASSERT (SELECT pr.draws FROM flux.player_ratings pr
            WHERE pr.user_id = v_ten_ids[1] AND pr.game_id = v_chess) >= 1,
           'Счётчик ничьих не увеличен';
    RAISE NOTICE '[OK] 5. Ничейный матч #% учтён, счётчик ничьих обновлён', v_m2;
    v_ok := v_ok + 1;

    -- -----------------------------------------------------------------
    -- 6. Проверка ограничений: неверный состав отклоняется
    -- -----------------------------------------------------------------
    BEGIN
        PERFORM flux_api.sp_match_add(v_admin, 'cs2', false, v_ten_ids[1],
                                     '{}'::jsonb,
                                     jsonb_build_array(
                                         jsonb_build_object('userId', v_ten_ids[1],
                                                            'team', 1, 'isWinner', true)));
        RAISE EXCEPTION 'Процедура приняла неполный состав матча CS2';
    EXCEPTION WHEN SQLSTATE '22023' THEN
        RAISE NOTICE '[OK] 6. Неполный состав матча отклонён (SQLSTATE 22023)';
        v_ok := v_ok + 1;
    END;

    -- -----------------------------------------------------------------
    -- 7. Лобби и резервирование
    -- -----------------------------------------------------------------
    v_lobby := flux_api.sp_lobby_create(v_admin, 'cs2', 'Smoke Party', 5::smallint);
    ASSERT flux_api.sp_lobby_join(v_lobby, v_ten_ids[3]), 'Не удалось войти в лобби';
    v_inv := flux_api.sp_lobby_invite(v_admin, v_ten_ids[4], 'cs2', v_lobby);
    v_res := flux_api.sp_lobby_invitation_respond(v_inv, v_ten_ids[4], true);
    ASSERT v_res = 'accepted', 'Приглашение не принято: ' || v_res;

    v_token := flux_api.sp_lobby_reserve(v_lobby, v_admin, 60);
    ASSERT (SELECT l.status FROM flux.lobbies l WHERE l.id = v_lobby) = 'reserved',
           'Лобби не перешло в состояние reserved';

    -- повторное резервирование того же лобби должно быть запрещено
    BEGIN
        PERFORM flux_api.sp_lobby_reserve(v_lobby, v_admin, 60);
        RAISE EXCEPTION 'Повторное резервирование лобби было разрешено';
    EXCEPTION WHEN SQLSTATE '55P03' THEN
        RAISE NOTICE '[OK] 7. Резервирование лобби: токен %, повторный захват запрещён', v_token;
        v_ok := v_ok + 1;
    END;

    ASSERT flux_api.sp_lobby_start_match(v_lobby, v_token), 'Лобби не перешло в игру';
    RAISE NOTICE '[OK] 8. Подтверждение резерва: лобби в состоянии in_match';
    v_ok := v_ok + 1;

    -- -----------------------------------------------------------------
    -- 9. Окно готовности (предложение матча)
    -- -----------------------------------------------------------------
    v_proposal := flux_api.sp_proposal_create(v_admin, 'chess',
                                              ARRAY[v_ten_ids[1], v_ten_ids[2]],
                                              '{"map":"-","mode":"blitz"}'::jsonb, 60);
    PERFORM flux_api.sp_proposal_respond(v_proposal, v_ten_ids[1], true);
    v_res := flux_api.sp_proposal_respond(v_proposal, v_ten_ids[2], true);
    ASSERT v_res = 'accepted', 'Предложение не принято всеми: ' || v_res;
    ASSERT (SELECT (flux_api.fn_proposal_state(v_proposal) ->> 'acceptedCount')::integer) = 2,
           'Число согласий в предложении неверно';
    RAISE NOTICE '[OK] 9. Окно готовности #%: все согласились', v_proposal;
    v_ok := v_ok + 1;

    -- -----------------------------------------------------------------
    -- 10. Турнир
    -- -----------------------------------------------------------------
    v_tour := flux_api.sp_tournament_create(v_admin, 'Smoke Cup', 'cs2', 8::smallint, 10);
    ASSERT flux_api.sp_tournament_join(v_tour, v_ten_ids[1]), 'Не удалось зарегистрироваться';
    ASSERT flux_api.sp_tournament_join(v_tour, v_ten_ids[2]), 'Не удалось зарегистрироваться';
    ASSERT NOT flux_api.sp_tournament_join(v_tour, v_ten_ids[1]),
           'Повторная регистрация в турнире прошла';
    PERFORM flux_api.sp_tournament_finish(v_tour, v_ten_ids[1]);
    ASSERT (SELECT t.status FROM flux.tournaments t WHERE t.id = v_tour) = 'finished',
           'Турнир не завершён';
    RAISE NOTICE '[OK] 10. Турнир #% завершён, победитель %', v_tour, v_ten_ids[1];
    v_ok := v_ok + 1;

    -- -----------------------------------------------------------------
    -- 11. Лидерборд и статистика
    -- -----------------------------------------------------------------
    SELECT * INTO v_rank FROM flux_api.fn_leaderboard('cs2', 5) LIMIT 1;
    ASSERT v_rank.rank = 1 AND v_rank.elo >= 1000, 'Лидерборд вернул некорректные данные';
    SELECT * INTO v_stats FROM flux_api.fn_player_statistics(v_ten_ids[1]) LIMIT 1;
    ASSERT v_stats.matches_played >= 1, 'Статистика игрока пуста';
    RAISE NOTICE '[OK] 11. Лидерборд: 1 место — % (%), статистика: матчей %',
                 v_rank.nickname, v_rank.elo, v_stats.matches_played;
    v_ok := v_ok + 1;

    -- -----------------------------------------------------------------
    -- 12. Права: игрок не может выполнять административные операции
    -- -----------------------------------------------------------------
    BEGIN
        CALL flux_api.sp_user_set_ban(v_ten_ids[5], v_ten_ids[6], true);
        RAISE EXCEPTION 'Игроку разрешили банить другого игрока';
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE NOTICE '[OK] 12. Бан игроком отклонён (недостаточно прав)';
        v_ok := v_ok + 1;
    END;

    -- -----------------------------------------------------------------
    -- 13. Удаление матча с пересчётом рейтинга
    -- -----------------------------------------------------------------
    CALL flux_api.sp_match_delete(v_admin, v_m1);
    ASSERT NOT EXISTS (SELECT 1 FROM flux.matches m WHERE m.id = v_m1),
           'Матч не удалён';
    ASSERT NOT EXISTS (SELECT 1 FROM flux.match_players mp WHERE mp.match_id = v_m1),
           'Статистика матча не удалена каскадно';
    RAISE NOTICE '[OK] 13. Матч #% удалён, статистика удалена каскадно', v_m1;
    v_ok := v_ok + 1;

    RAISE NOTICE '--- Все проверки пройдены: % из 13 ---', v_ok;
END;
$$;
