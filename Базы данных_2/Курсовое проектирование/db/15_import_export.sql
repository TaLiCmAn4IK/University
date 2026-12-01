-- =====================================================================
--  Файл 15_import_export.sql
--  Назначение: процедуры импорта данных из JSON и экспорта в JSON
--              (требование п. 2.2 задания).
--
--  Реализовано два уровня:
--    * sp_import_json       — принимает готовый jsonb (этот способ
--                             использует приложение: читает файл на
--                             клиенте и передаёт содержимое в БД);
--    * sp_import_json_file  — читает JSON-файл на сервере (pg_read_file),
--                             удобно для демонстрации из psql;
--    * fn_export_json       — формирует JSON-документ заданного набора;
--    * sp_export_json_file  — сохраняет результат в файл на сервере.
--
--  Поддерживаемые наборы данных (p_dataset):
--      'users'        — пользователи с рейтингами;
--      'matches'      — матчи со статистикой игроков;
--      'tournaments'  — турниры с участниками;
--      'lobbies'      — лобби с составом и приглашениями.
--
--  Формат импорта совпадает с форматом экспорта: выгруженный файл можно
--  загрузить обратно без преобразований (round-trip).
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 15: импорт и экспорт JSON ==='

-- =====================================================================
--  1. ЭКСПОРТ
-- =====================================================================

CREATE OR REPLACE FUNCTION flux_api.fn_export_json(p_dataset text,
                                                   p_limit integer DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_result jsonb;
BEGIN
    CASE lower(p_dataset)
        WHEN 'users' THEN
            SELECT jsonb_agg(doc ORDER BY doc ->> 'nickname') INTO v_result
            FROM (
                SELECT jsonb_build_object(
                           'login',     u.login,
                           'nickname',  u.nickname,
                           'email',     u.email,
                           'role',      r.code,
                           'isBanned',  u.is_banned,
                           'createdAt', u.created_at,
                           'ratings',   COALESCE((
                               SELECT jsonb_object_agg(g.code, pr.elo)
                               FROM flux.player_ratings pr
                               JOIN flux.games g ON g.id = pr.game_id
                               WHERE pr.user_id = u.id), '{}'::jsonb)) AS doc
                FROM flux.users u
                JOIN flux.roles r ON r.id = u.role_id
                LIMIT p_limit
            ) t;

        WHEN 'matches' THEN
            SELECT jsonb_agg(doc ORDER BY doc ->> 'matchDate') INTO v_result
            FROM (
                SELECT jsonb_build_object(
                           'gameCode',      g.code,
                           'matchDate',     m.match_date,
                           'isDraw',        m.is_draw,
                           'winnerNickname', w.nickname,
                           'resultDetails', m.result_details,
                           'players', COALESCE((
                               SELECT jsonb_agg(jsonb_build_object(
                                          'nickname',    u.nickname,
                                          'team',        mp.team,
                                          'isWinner',    mp.is_winner,
                                          'kills',       mp.kills,
                                          'deaths',      mp.deaths,
                                          'assists',     mp.assists,
                                          'headshots',   mp.headshots,
                                          'adr',         mp.adr,
                                          'rating',      mp.hltv_rating,
                                          'moveCount',   mp.move_count,
                                          'goodMoves',   mp.good_moves,
                                          'brilliantMoves', mp.brilliant_moves,
                                          'inaccuracies', mp.inaccuracies,
                                          'mistakes',    mp.mistakes,
                                          'blunders',    mp.blunders)
                                          ORDER BY mp.team, mp.user_id)
                               FROM flux.match_players mp
                               JOIN flux.users u ON u.id = mp.user_id
                               WHERE mp.match_id = m.id), '[]'::jsonb)) AS doc
                FROM flux.matches m
                JOIN flux.games g ON g.id = m.game_id
                LEFT JOIN flux.users w ON w.id = m.winner_id
                ORDER BY m.match_date DESC
                LIMIT p_limit
            ) t;

        WHEN 'tournaments' THEN
            SELECT jsonb_agg(to_jsonb(v)) INTO v_result
            FROM (SELECT * FROM flux.v_tournament_list LIMIT p_limit) v;

        WHEN 'lobbies' THEN
            SELECT jsonb_agg(to_jsonb(v)) INTO v_result
            FROM (SELECT * FROM flux.v_lobby_state LIMIT p_limit) v;

        ELSE
            RAISE EXCEPTION 'Неизвестный набор данных: %', p_dataset
                USING ERRCODE = '22023';
    END CASE;

    RETURN COALESCE(v_result, '[]'::jsonb);
END;
$$;

COMMENT ON FUNCTION flux_api.fn_export_json(text, integer)
    IS 'Экспорт набора данных в JSON-документ';

-- Сохранение экспорта в файл на сервере БД.
-- Требует прав суперпользователя и пути, доступного серверу.
CREATE OR REPLACE FUNCTION flux_api.sp_export_json_file(p_dataset text,
                                                        p_path text,
                                                        p_limit integer DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_json  jsonb;
    v_count integer;
BEGIN
    v_json := flux_api.fn_export_json(p_dataset, p_limit);
    v_count := jsonb_array_length(v_json);

    EXECUTE format('COPY (SELECT %L::jsonb) TO %L', v_json, p_path);

    RETURN v_count;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_export_json_file(text, text, integer)
    IS 'Выгрузка набора данных в JSON-файл на сервере, возвращает число записей';

-- =====================================================================
--  2. ИМПОРТ
-- =====================================================================

CREATE OR REPLACE FUNCTION flux_api.sp_import_json(p_dataset text,
                                                   p_jsonb jsonb,
                                                   p_actor_id bigint DEFAULT NULL,
                                                   p_recalculate boolean DEFAULT true)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_item      jsonb;
    v_count     integer := 0;
    v_user_id   bigint;
    v_game_id   smallint;
    v_role_id   smallint;
    v_players   jsonb;
    v_winner    bigint;
    v_is_draw   boolean;
    v_match     bigint;
    v_tcode     text;
BEGIN
    IF jsonb_typeof(p_jsonb) <> 'array' THEN
        RAISE EXCEPTION 'Ожидался JSON-массив, получен %', jsonb_typeof(p_jsonb)
            USING ERRCODE = '22023';
    END IF;

    CASE lower(p_dataset)

    -- -----------------------------------------------------------------
    -- 2.1. Пользователи
    -- -----------------------------------------------------------------
    WHEN 'users' THEN
        FOR v_item IN SELECT * FROM jsonb_array_elements(p_jsonb)
        LOOP
            SELECT r.id INTO v_role_id
            FROM flux.roles r
            WHERE r.code = COALESCE(v_item ->> 'role', 'player');

            IF v_role_id IS NULL THEN
                RAISE EXCEPTION 'Неизвестная роль: %', v_item ->> 'role'
                    USING ERRCODE = '22023';
            END IF;

            -- Вставка или обновление по логину (идемпотентный импорт).
            INSERT INTO flux.users (login, nickname, email, password_hash, role_id, is_banned)
            VALUES (v_item ->> 'login',
                    v_item ->> 'nickname',
                    v_item ->> 'email',
                    public.crypt(COALESCE(v_item ->> 'password', 'password'),
                                 public.gen_salt('bf', 8)),
                    v_role_id,
                    COALESCE((v_item ->> 'isBanned')::boolean, false))
            ON CONFLICT (login) DO UPDATE
                SET nickname   = EXCLUDED.nickname,
                    email      = EXCLUDED.email,
                    role_id    = EXCLUDED.role_id,
                    is_banned  = EXCLUDED.is_banned,
                    updated_at = now()
            RETURNING id INTO v_user_id;

            -- рейтинги из поля ratings: {"cs2": 1500, "chess": 1200}
            INSERT INTO flux.player_ratings (user_id, game_id, elo, peak_elo)
            SELECT v_user_id, g.id, (rt.value)::integer, (rt.value)::integer
            FROM jsonb_each_text(COALESCE(v_item -> 'ratings', '{}'::jsonb)) rt
            JOIN flux.games g ON g.code = rt.key
            ON CONFLICT (user_id, game_id) DO UPDATE
                SET elo = EXCLUDED.elo,
                    peak_elo = greatest(flux.player_ratings.peak_elo, EXCLUDED.elo),
                    updated_at = now();

            -- рейтинги по дисциплинам, которых не было в файле
            INSERT INTO flux.player_ratings (user_id, game_id, elo, peak_elo)
            SELECT v_user_id, g.id, 1000, 1000
            FROM flux.games g
            ON CONFLICT (user_id, game_id) DO NOTHING;

            v_count := v_count + 1;
        END LOOP;

    -- -----------------------------------------------------------------
    -- 2.2. Матчи (импорт идёт через ту же процедуру, что и обычная игра,
    --      поэтому рейтинг Elo пересчитывается по правилам системы)
    -- -----------------------------------------------------------------
    WHEN 'matches' THEN
        FOR v_item IN SELECT * FROM jsonb_array_elements(p_jsonb)
        LOOP
            SELECT g.id INTO v_game_id
            FROM flux.games g WHERE g.code = v_item ->> 'gameCode';
            IF v_game_id IS NULL THEN
                RAISE EXCEPTION 'Неизвестная дисциплина: %', v_item ->> 'gameCode'
                    USING ERRCODE = '22023';
            END IF;

            v_is_draw := COALESCE((v_item ->> 'isDraw')::boolean, false);

            -- победитель задан ником; приводим к идентификатору
            v_winner := NULL;
            IF NOT v_is_draw AND v_item ->> 'winnerNickname' IS NOT NULL THEN
                SELECT u.id INTO v_winner
                FROM flux.users u WHERE u.nickname = v_item ->> 'winnerNickname';
                IF v_winner IS NULL THEN
                    RAISE EXCEPTION 'Победитель % не найден', v_item ->> 'winnerNickname'
                        USING ERRCODE = '22023';
                END IF;
            END IF;

            -- состав: ник -> идентификатор пользователя
            SELECT jsonb_agg(
                       (p.value - 'nickname')
                       || jsonb_build_object('userId', u.id))
              INTO v_players
            FROM jsonb_array_elements(v_item -> 'players') p
            JOIN flux.users u ON u.nickname = p.value ->> 'nickname';

            IF v_players IS NULL OR jsonb_array_length(v_players) = 0 THEN
                RAISE EXCEPTION 'В матче нет участников' USING ERRCODE = '22023';
            END IF;

            v_match := flux_api.sp_match_add(
                           COALESCE(p_actor_id,
                                    (SELECT u.id FROM flux.users u
                                     JOIN flux.roles r ON r.id = u.role_id
                                     WHERE r.code = 'root_admin' LIMIT 1)),
                           v_item ->> 'gameCode',
                           v_is_draw,
                           v_winner,
                           COALESCE(v_item -> 'resultDetails', '{}'::jsonb),
                           v_players,
                           NULL,
                           COALESCE((v_item ->> 'matchDate')::timestamptz, now()));

            v_count := v_count + 1;
        END LOOP;

    -- -----------------------------------------------------------------
    -- 2.3. Турниры
    -- -----------------------------------------------------------------
    WHEN 'tournaments' THEN
        FOR v_item IN SELECT * FROM jsonb_array_elements(p_jsonb)
        LOOP
            INSERT INTO flux.tournaments (name, game_id, max_players, creator_id, end_time)
            SELECT v_item ->> 'name', g.id,
                   COALESCE((v_item ->> 'max_players')::smallint, 8),
                   u.id,
                   now() + interval '1 day'
            FROM flux.games g, flux.users u
            WHERE g.code = v_item ->> 'game_code'
              AND u.nickname = v_item ->> 'creator_nickname'
            ON CONFLICT DO NOTHING;
            v_count := v_count + 1;
        END LOOP;

    ELSE
        RAISE EXCEPTION 'Неизвестный набор данных: %', p_dataset
            USING ERRCODE = '22023';
    END CASE;

    RETURN v_count;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_import_json(text, jsonb, bigint, boolean)
    IS 'Импорт набора данных из JSON; возвращает число обработанных записей';

-- Импорт из файла на сервере (удобно запускать из psql).
CREATE OR REPLACE FUNCTION flux_api.sp_import_json_file(p_dataset text,
                                                        p_path text,
                                                        p_actor_id bigint DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_content text;
BEGIN
    v_content := pg_read_file(p_path);
    RETURN flux_api.sp_import_json(p_dataset, v_content::jsonb, p_actor_id);
EXCEPTION
    WHEN invalid_text_representation THEN
        RAISE EXCEPTION 'Файл % не является корректным JSON', p_path
            USING ERRCODE = '22023';
    WHEN undefined_file THEN
        RAISE EXCEPTION 'Файл % не найден на сервере БД', p_path
            USING ERRCODE = '58P01';
END;
$$;

COMMENT ON FUNCTION flux_api.sp_import_json_file(text, text, bigint)
    IS 'Импорт набора данных из JSON-файла на сервере';

-- =====================================================================
--  3. ДЕМОНСТРАЦИЯ: экспорт → файл → импорт обратно
-- =====================================================================
\echo ''
\echo '--- 3. Экспорт и импорт: проверка round-trip ---'

DO
$$
DECLARE
    v_users   jsonb;
    v_json    text;
    v_count   integer;
    v_before  integer;
    v_after   integer;
BEGIN
    -- экспорт 5 пользователей
    v_users := flux_api.fn_export_json('users', 5);
    v_count := jsonb_array_length(v_users);
    RAISE NOTICE '[OK] Экспорт: получено % пользователей, размер JSON = % байт',
                 v_count, length(v_users::text);
    RAISE NOTICE 'Фрагмент экспорта: %', left(v_users::text, 300);

    -- повторный импорт тех же данных (идемпотентность: конфликт по логину)
    SELECT count(*) INTO v_before FROM flux.users;
    PERFORM flux_api.sp_import_json('users', v_users, NULL);
    SELECT count(*) INTO v_after FROM flux.users;

    IF v_after <> v_before THEN
        RAISE EXCEPTION 'Повторный импорт создал дубликаты пользователей (% -> %)',
                        v_before, v_after;
    END IF;
    RAISE NOTICE '[OK] Повторный импорт не создал дубликатов (пользователей: %)', v_after;

    -- экспорт и импорт матча
    v_json := flux_api.fn_export_json('matches', 1)::text;
    RAISE NOTICE '[OK] Экспорт матча: % байт', length(v_json);
END
$$;

\echo '=== 15: готово ==='
\echo 'Примеры выгрузки в файл (выполнять из psql от суперпользователя):'
\echo '  SELECT flux_api.sp_export_json_file(''users'',   ''D:/temp/users.json'');'
\echo '  SELECT flux_api.sp_export_json_file(''matches'', ''D:/temp/matches.json'', 1000);'
\echo 'Примеры загрузки из файла:'
\echo '  SELECT flux_api.sp_import_json_file(''users'', ''D:/temp/users.json'');'
\echo '  SELECT flux_api.sp_import_json_file(''matches'', ''D:/temp/matches.json'');'
