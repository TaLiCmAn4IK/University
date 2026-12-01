-- =====================================================================
--  Файл 06_procedures.sql
--  Назначение: хранимые процедуры ИЗМЕНЕНИЯ данных (схема flux_api) —
--              весь прикладной API базы данных.
--
--  Приложение Flux после переноса на PostgreSQL не выполняет ни одного
--  INSERT/UPDATE/DELETE напрямую: каждая операция — вызов процедуры.
--  Это даёт:
--    * единую точку контроля целостности и прав (роль проверяется в БД);
--    * атомарность: бизнес-операция целиком выполняется в одной транзакции;
--    * невозможность обойти правила (например, начислить Elo в обход
--      формулы) из клиентского кода.
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 06: хранимые процедуры изменения данных ==='

-- =====================================================================
--  Часть 1. РАСЧЁТ РЕЙТИНГА ЗА МАТЧ
-- =====================================================================

-- Вычисляет elo_before / elo_after для каждого участника матча.
-- Используется и при вставке матча, и при импорте из JSON.
--
-- Правила (перенесены из Flux.Services.RatingService и CS2GameService):
--   * CS2: соперник — средний рейтинг противоположной команды,
--     к изменению добавляется модификатор за личную статистику (±5);
--   * шахматы: соперник — второй игрок, ничья даёт счёт 0.5;
--   * коэффициент K = 32; рейтинг ограничен доменом 0..5000.
CREATE OR REPLACE FUNCTION flux_api.fn_calculate_match_ratings(
        p_game_code text,
        p_is_draw boolean,
        p_players jsonb)
RETURNS TABLE (user_id bigint,
               elo_before integer,
               elo_after integer,
               elo_delta integer)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id     smallint;
    v_players_cnt smallint;
BEGIN
    SELECT g.id, g.players_per_match INTO v_game_id, v_players_cnt
    FROM flux.games g WHERE g.code = p_game_code;

    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;

    -- Разбор входного JSON в табличное представление.
    RETURN QUERY
    WITH input AS (
        SELECT i."userId"                 AS user_id,
               COALESCE(i.team, 0)::smallint AS team,
               COALESCE(i."isWinner", false) AS is_winner,
               COALESCE(i.kills, 0)        AS kills,
               COALESCE(i.deaths, 0)       AS deaths,
               COALESCE(i.adr, 0)          AS adr
        FROM jsonb_to_recordset(p_players) AS i(
                 "userId" bigint, team smallint, "isWinner" boolean,
                 kills integer, deaths integer, assists integer, headshots integer,
                 adr numeric, rating numeric, "moveCount" integer, "goodMoves" integer,
                 "brilliantMoves" integer, inaccuracies integer, mistakes integer,
                 blunders integer)
    ),
    cur AS (
        SELECT i.*, COALESCE(pr.elo, 1000)::integer AS elo_before
        FROM input i
        LEFT JOIN flux.player_ratings pr
               ON pr.user_id = i.user_id AND pr.game_id = v_game_id
    ),
    -- средние показатели по командам (только для командных дисциплин)
    team_stat AS (
        SELECT c.team,
               avg(c.elo_before)                          AS avg_elo,
               avg(c.kills::numeric / NULLIF(c.deaths, 0)) AS avg_kd,
               avg(c.adr)                                 AS avg_adr
        FROM cur c
        WHERE c.team > 0
        GROUP BY c.team
    ),
    calc AS (
        SELECT c.user_id,
               c.elo_before,
               c.is_winner,
               c.team,
               CASE
                   WHEN v_players_cnt <= 2 THEN             -- 1 на 1: соперник единственный
                       (SELECT o.elo_before FROM cur o WHERE o.user_id <> c.user_id LIMIT 1)
                   WHEN c.team = 1 THEN ts2.avg_elo         -- команда 1 против команды 2
                   WHEN c.team = 2 THEN ts1.avg_elo
               END::integer                                        AS opp_elo,
               CASE
                   WHEN p_is_draw THEN 0.5
                   WHEN c.is_winner THEN 1.0
                   ELSE 0.0
               END::numeric                                        AS score,
               CASE WHEN v_players_cnt > 2
                    THEN flux_api.fn_elo_performance_modifier(
                             c.is_winner,
                             c.kills::numeric / greatest(c.deaths, 1),
                             c.adr, ts.avg_kd, ts.avg_adr)
                    ELSE 0
               END                                                 AS perf_modifier
        FROM cur c
        LEFT JOIN team_stat ts1 ON ts1.team = 1
        LEFT JOIN team_stat ts2 ON ts2.team = 2
        LEFT JOIN team_stat ts  ON ts.team  = c.team
    )
    SELECT c.user_id,
           c.elo_before,
           least(5000, greatest(0,
               c.elo_before
               + flux_api.fn_elo_delta(c.elo_before, c.opp_elo, c.score)
               + c.perf_modifier))::integer AS elo_after,
           (least(5000, greatest(0,
               c.elo_before
               + flux_api.fn_elo_delta(c.elo_before, c.opp_elo, c.score)
               + c.perf_modifier)) - c.elo_before)::integer AS elo_delta
    FROM calc c;
END;
$$;

COMMENT ON FUNCTION flux_api.fn_calculate_match_ratings(text, boolean, jsonb)
    IS 'Расчёт Elo для всех участников матча (без записи в БД)';

-- =====================================================================
--  Часть 2. ПОЛЬЗОВАТЕЛИ
-- =====================================================================

-- Регистрация обычного игрока. Пароль хешируется pgcrypto (bcrypt, cost 10).
CREATE OR REPLACE FUNCTION flux_api.sp_register_user(p_nickname text,
                                                     p_email text,
                                                     p_password text)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_user_id bigint;
    v_exists  boolean;
BEGIN
    IF length(p_password) < 6 THEN
        RAISE EXCEPTION 'Пароль должен содержать не менее 6 символов' USING ERRCODE = '22023';
    END IF;

    SELECT EXISTS (SELECT 1 FROM flux.users u
                   WHERE lower(u.nickname) = lower(p_nickname)
                      OR lower(u.email) = lower(p_email))
      INTO v_exists;
    IF v_exists THEN
        RAISE EXCEPTION 'Игрок с таким ником или e-mail уже существует' USING ERRCODE = '23505';
    END IF;

    INSERT INTO flux.users (login, nickname, email, password_hash, role_id)
    VALUES (p_nickname, p_nickname, p_email,
            public.crypt(p_password, public.gen_salt('bf', 10)),
            (SELECT r.id FROM flux.roles r WHERE r.code = 'player'))
    RETURNING id INTO v_user_id;

    -- Начальные рейтинги по всем дисциплинам (1000 очков).
    INSERT INTO flux.player_ratings (user_id, game_id, elo)
    SELECT v_user_id, g.id, 1000 FROM flux.games g;

    RETURN v_user_id;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_register_user(text, text, text)
    IS 'Регистрация игрока: bcrypt-хеш, роль player, стартовый рейтинг 1000';

-- Добавление пользователя администратором (любая роль).
CREATE OR REPLACE FUNCTION flux_api.sp_user_add(p_actor_id bigint,
                                                p_login text,
                                                p_nickname text,
                                                p_email text,
                                                p_password text,
                                                p_role_code text DEFAULT 'player')
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_user_id bigint;
    v_role_id smallint;
    v_level   smallint;
BEGIN
    -- создавать пользователей может администратор, но роль не выше своей
    PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'добавление пользователя');

    SELECT r.id, r.level INTO v_role_id, v_level
    FROM flux.roles r WHERE r.code = p_role_code;
    IF v_role_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная роль: %', p_role_code USING ERRCODE = '22023';
    END IF;
    IF v_level >= flux_api.fn_role_level(p_actor_id) THEN
        RAISE EXCEPTION 'Нельзя назначить роль не ниже собственной' USING ERRCODE = '42501';
    END IF;

    INSERT INTO flux.users (login, nickname, email, password_hash, role_id)
    VALUES (p_login, p_nickname, p_email,
            public.crypt(p_password, public.gen_salt('bf', 10)), v_role_id)
    RETURNING id INTO v_user_id;

    INSERT INTO flux.player_ratings (user_id, game_id, elo)
    SELECT v_user_id, g.id, 1000 FROM flux.games g;

    RETURN v_user_id;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_user_add(bigint, text, text, text, text, text)
    IS 'Добавление пользователя администратором (роль не выше собственной)';

-- Изменение профиля: сам игрок или администратор.
DROP ROUTINE IF EXISTS flux_api.sp_user_update(bigint, bigint, text, text);

CREATE OR REPLACE PROCEDURE flux_api.sp_user_update(p_actor_id bigint,
                                                   p_user_id bigint,
                                                   p_nickname text DEFAULT NULL,
                                                   p_email text DEFAULT NULL)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
BEGIN
    IF p_actor_id <> p_user_id THEN
        PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'изменение чужого профиля');
    END IF;

    UPDATE flux.users u
    SET nickname   = COALESCE(p_nickname, u.nickname),
        email      = COALESCE(p_email, u.email),
        updated_at = now()
    WHERE u.id = p_user_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Пользователь % не найден', p_user_id USING ERRCODE = '22023';
    END IF;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_user_update(bigint, bigint, text, text)
    IS 'Изменение ника и e-mail (себя или администратором)';

-- Смена пароля: игрок обязан подтвердить старый пароль.
DROP ROUTINE IF EXISTS flux_api.sp_user_set_password(bigint, text, text);

CREATE OR REPLACE PROCEDURE flux_api.sp_user_set_password(p_user_id bigint,
                                                         p_old_password text,
                                                         p_new_password text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
BEGIN
    IF length(p_new_password) < 6 THEN
        RAISE EXCEPTION 'Новый пароль короче 6 символов' USING ERRCODE = '22023';
    END IF;

    UPDATE flux.users u
    SET password_hash = public.crypt(p_new_password, public.gen_salt('bf', 10)),
        updated_at    = now()
    WHERE u.id = p_user_id
      AND u.password_hash = public.crypt(p_old_password, u.password_hash);

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Старый пароль указан неверно' USING ERRCODE = '28P01';
    END IF;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_user_set_password(bigint, text, text)
    IS 'Смена пароля с проверкой старого';

-- Блокировка/разблокировка игрока — администратор.
DROP ROUTINE IF EXISTS flux_api.sp_user_set_ban(bigint, bigint, boolean);

CREATE OR REPLACE PROCEDURE flux_api.sp_user_set_ban(p_actor_id bigint,
                                                    p_user_id bigint,
                                                    p_banned boolean)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
BEGIN
    PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'блокировка игрока');

    IF p_actor_id = p_user_id THEN
        RAISE EXCEPTION 'Нельзя заблокировать самого себя' USING ERRCODE = '22023';
    END IF;
    IF flux_api.fn_role_level(p_user_id) >= flux_api.fn_role_level(p_actor_id) THEN
        RAISE EXCEPTION 'Нельзя блокировать пользователя с равными или большими правами'
            USING ERRCODE = '42501';
    END IF;

    UPDATE flux.users SET is_banned = p_banned, updated_at = now() WHERE id = p_user_id;

    -- забаненный игрок удаляется из очереди и лобби
    IF p_banned THEN
        DELETE FROM flux.queue_entries q WHERE q.user_id = p_user_id;
        DELETE FROM flux.lobby_members m WHERE m.user_id = p_user_id;
        UPDATE flux.lobby_invitations i SET status = 'cancelled', responded_at = now()
        WHERE i.to_user_id = p_user_id AND i.status = 'pending';
    END IF;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_user_set_ban(bigint, bigint, boolean)
    IS 'Бан/разбан игрока с очисткой очереди и лобби';

-- Смена роли — только главный администратор.
DROP ROUTINE IF EXISTS flux_api.sp_user_set_role(bigint, bigint, text);

CREATE OR REPLACE PROCEDURE flux_api.sp_user_set_role(p_actor_id bigint,
                                                     p_user_id bigint,
                                                     p_role_code text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_role_id smallint;
BEGIN
    PERFORM flux_api.fn_assert_role(p_actor_id, 3, 'смена роли пользователя');

    -- В системе ровно один главный администратор. Нельзя ни назначить
    -- второго, ни понизить единственного — иначе платформа останется
    -- без учётной записи с полными правами.
    IF p_role_code = 'root_admin'
       AND flux_api.fn_role_level(p_user_id) <> 3
       AND EXISTS (SELECT 1
                   FROM flux.users u JOIN flux.roles r ON r.id = u.role_id
                   WHERE r.code = 'root_admin' AND u.id <> p_user_id)
    THEN
        RAISE EXCEPTION 'Главный администратор может быть только один' USING ERRCODE = '23514';
    END IF;

    IF flux_api.fn_role_level(p_user_id) = 3
       AND p_role_code <> 'root_admin'
       AND (SELECT count(*)
            FROM flux.users u JOIN flux.roles r ON r.id = u.role_id
            WHERE r.code = 'root_admin') = 1
    THEN
        RAISE EXCEPTION 'Нельзя понизить единственного главного администратора' USING ERRCODE = '23514';
    END IF;

    SELECT r.id INTO v_role_id FROM flux.roles r WHERE r.code = p_role_code;
    IF v_role_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная роль: %', p_role_code USING ERRCODE = '22023';
    END IF;

    UPDATE flux.users SET role_id = v_role_id, updated_at = now() WHERE id = p_user_id;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_user_set_role(bigint, bigint, text)
    IS 'Назначение роли (доступно только главному администратору)';

-- Удаление пользователя — главный администратор.
-- Матчи не удаляются (ON DELETE RESTRICT), поэтому игрок с историей
-- Удаление пользователя главным администратором. Матчи, турниры и прочие
-- зависимые записи удаляются, рейтинг остальных игроков пересчитывается.
DROP ROUTINE IF EXISTS flux_api.sp_user_delete(bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_user_delete(p_actor_id bigint,
                                                   p_user_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_affected bigint[];   -- остальные участники матчей удаляемого игрока
    r          record;
BEGIN
    PERFORM flux_api.fn_assert_role(p_actor_id, 3, 'удаление пользователя');

    IF p_actor_id = p_user_id THEN
        RAISE EXCEPTION 'Нельзя удалить самого себя' USING ERRCODE = '22023';
    END IF;

    -- Запоминаем участников матчей ДО каскадного удаления статистики.
    SELECT array_agg(DISTINCT mp2.user_id)
      INTO v_affected
    FROM flux.match_players mp2
    WHERE mp2.match_id IN (
        SELECT mp.match_id FROM flux.match_players mp WHERE mp.user_id = p_user_id
    )
      AND mp2.user_id <> p_user_id;

    -- Турниры, созданные игроком (участники удалятся каскадно).
    DELETE FROM flux.tournaments WHERE creator_id = p_user_id;
    -- Прочие заявки на турниры (FK RESTRICT).
    DELETE FROM flux.tournament_participants WHERE user_id = p_user_id;

    -- Матчи игрока: статистика удалится каскадно, winner_id обнулится FK.
    DELETE FROM flux.matches m
     WHERE EXISTS (SELECT 1 FROM flux.match_players mp
                   WHERE mp.match_id = m.id AND mp.user_id = p_user_id);

    -- Очередь, лобби, друзья, предложения удаляются по ON DELETE CASCADE.
    DELETE FROM flux.users u WHERE u.id = p_user_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Пользователь % не найден', p_user_id USING ERRCODE = '22023';
    END IF;

    -- Рейтинг оставшихся игроков пересчитывается из оставшейся истории.
    IF v_affected IS NOT NULL THEN
        FOR r IN
            SELECT u.id AS uid, g.code AS game_code
            FROM unnest(v_affected) AS a(uid)
            JOIN flux.users u ON u.id = a.uid
            CROSS JOIN flux.games g
        LOOP
            PERFORM flux_api.sp_recalculate_rating(r.uid, r.game_code);
        END LOOP;
    END IF;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_user_delete(bigint, bigint)
    IS 'Удаление любого пользователя главным администратором: матчи удаляются, рейтинг остальных пересчитывается';

-- Установка аватара.
DROP ROUTINE IF EXISTS flux_api.sp_user_set_avatar(bigint, bytea);

CREATE OR REPLACE PROCEDURE flux_api.sp_user_set_avatar(p_user_id bigint,
                                                       p_avatar bytea)
LANGUAGE sql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    UPDATE flux.users SET avatar = p_avatar, updated_at = now() WHERE id = p_user_id;
$$;

COMMENT ON PROCEDURE flux_api.sp_user_set_avatar(bigint, bytea)
    IS 'Сохранение аватара (BLOB) в записи игрока';

-- =====================================================================
--  Часть 3. МАТЧИ (с расчётом рейтинга в БД)
-- =====================================================================

-- Добавление сыгранного матча.
-- p_players — JSON-массив статистики участников, например:
--   '[{"userId":1,"team":1,"isWinner":true,"kills":22,"deaths":15,
--      "assists":4,"headshots":10,"adr":88.5,"rating":1.25}]'
-- Процедура сама:
--   1) проверяет состав (число игроков, отсутствие банов, дублей);
--   2) рассчитывает Elo до/после для каждого;
--   3) вставляет матч и статистику;
--   4) обновляет таблицу рейтингов (elo, счётчики, пик).
-- (при изменении набора параметров старую версию нужно удалить явно)
DROP FUNCTION IF EXISTS flux_api.sp_match_add(bigint, text, boolean, bigint, jsonb, jsonb, bigint);

CREATE OR REPLACE FUNCTION flux_api.sp_match_add(p_actor_id bigint,
                                                 p_game_code text,
                                                 p_is_draw boolean,
                                                 p_winner_id bigint,
                                                 p_result_details jsonb,
                                                 p_players jsonb,
                                                 p_proposal_id bigint DEFAULT NULL,
                                                 p_match_date timestamptz DEFAULT NULL)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id     smallint;
    v_need        smallint;
    v_count       integer;
    v_match_id    bigint;
    v_winners     integer;
BEGIN
    SELECT g.id, g.players_per_match INTO v_game_id, v_need
    FROM flux.games g WHERE g.code = p_game_code;
    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;

    -- ---- проверки состава ----
    SELECT count(*),
           count(*) FILTER (WHERE COALESCE((pl->>'isWinner')::boolean, false))
      INTO v_count, v_winners
    FROM jsonb_array_elements(p_players) pl;

    IF v_count <> v_need THEN
        RAISE EXCEPTION 'Для дисциплины % требуется % игроков, передано %',
                        p_game_code, v_need, v_count USING ERRCODE = '22023';
    END IF;
    IF v_count <> (SELECT count(DISTINCT (pl->>'userId')::bigint)
                   FROM jsonb_array_elements(p_players) pl) THEN
        RAISE EXCEPTION 'В составе матча повторяются игроки' USING ERRCODE = '22023';
    END IF;
    IF p_is_draw AND p_winner_id IS NOT NULL THEN
        RAISE EXCEPTION 'У ничейного матча не может быть победителя' USING ERRCODE = '22023';
    END IF;
    IF NOT p_is_draw AND p_winner_id IS NULL THEN
        RAISE EXCEPTION 'Не указан победитель матча' USING ERRCODE = '22023';
    END IF;
    IF p_is_draw AND v_winners > 0 THEN
        RAISE EXCEPTION 'При ничьей ни у кого не должно быть признака победы'
            USING ERRCODE = '22023';
    END IF;
    IF NOT p_is_draw AND v_winners = 0 THEN
        RAISE EXCEPTION 'Ни одному игроку не выставлен признак победы' USING ERRCODE = '22023';
    END IF;

    -- ---- матч ----
    INSERT INTO flux.matches (game_id, winner_id, is_draw, match_date,
                              result_details, proposal_id)
    VALUES (v_game_id, p_winner_id, p_is_draw, COALESCE(p_match_date, now()),
            COALESCE(p_result_details, '{}'::jsonb), p_proposal_id)
    RETURNING id INTO v_match_id;

    -- ---- статистика участников + рассчитанный рейтинг ----
    INSERT INTO flux.match_players (
        match_id, user_id, team,
        kills, deaths, assists, headshots, adr, hltv_rating,
        move_count, good_moves, brilliant_moves, inaccuracies, mistakes, blunders,
        is_winner, elo_before, elo_after)
    SELECT v_match_id,
           (pl->>'userId')::bigint,
           COALESCE((pl->>'team')::smallint, 0),
           COALESCE((pl->>'kills')::integer, 0),
           COALESCE((pl->>'deaths')::integer, 0),
           COALESCE((pl->>'assists')::integer, 0),
           COALESCE((pl->>'headshots')::integer, 0),
           COALESCE((pl->>'adr')::numeric, 0),
           COALESCE((pl->>'rating')::numeric, 0),
           COALESCE((pl->>'moveCount')::integer, 0),
           COALESCE((pl->>'goodMoves')::integer, 0),
           COALESCE((pl->>'brilliantMoves')::integer, 0),
           COALESCE((pl->>'inaccuracies')::integer, 0),
           COALESCE((pl->>'mistakes')::integer, 0),
           COALESCE((pl->>'blunders')::integer, 0),
           COALESCE((pl->>'isWinner')::boolean, false),
           r.elo_before, r.elo_after
    FROM jsonb_array_elements(p_players) pl
    JOIN flux_api.fn_calculate_match_ratings(p_game_code, p_is_draw, p_players) r
      ON r.user_id = (pl->>'userId')::bigint;

    -- ---- обновление рейтингов ----
    UPDATE flux.player_ratings pr
    SET elo            = r.elo_after,
        matches_played = pr.matches_played + 1,
        wins           = pr.wins   + CASE WHEN NOT p_is_draw AND mp."isWinner" THEN 1 ELSE 0 END,
        losses         = pr.losses + CASE WHEN NOT p_is_draw AND NOT mp."isWinner" THEN 1 ELSE 0 END,
        draws          = pr.draws  + CASE WHEN p_is_draw THEN 1 ELSE 0 END,
        peak_elo       = greatest(COALESCE(pr.peak_elo, pr.elo), r.elo_after),
        updated_at     = now()
    FROM flux_api.fn_calculate_match_ratings(p_game_code, p_is_draw, p_players) r
    JOIN jsonb_to_recordset(p_players) AS mp("userId" bigint, "isWinner" boolean)
      ON mp."userId" = r.user_id
    WHERE pr.user_id = r.user_id AND pr.game_id = v_game_id;

    -- ---- очистка очереди и завершение предложения ----
    DELETE FROM flux.queue_entries q
    WHERE q.game_id = v_game_id
      AND q.user_id IN (SELECT (pl->>'userId')::bigint
                        FROM jsonb_array_elements(p_players) pl);

    IF p_proposal_id IS NOT NULL THEN
        UPDATE flux.match_proposals SET status = 'completed' WHERE id = p_proposal_id;
    END IF;

    RETURN v_match_id;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_match_add(bigint, text, boolean, bigint, jsonb, jsonb, bigint, timestamptz)
    IS 'Добавление матча с автоматическим расчётом Elo и обновлением рейтингов';

-- Изменение деталей матча (администратор).
DROP ROUTINE IF EXISTS flux_api.sp_match_update(bigint, bigint, jsonb);

CREATE OR REPLACE PROCEDURE flux_api.sp_match_update(p_actor_id bigint,
                                                    p_match_id bigint,
                                                    p_result_details jsonb)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
BEGIN
    PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'изменение матча');
    UPDATE flux.matches SET result_details = COALESCE(p_result_details, '{}'::jsonb)
    WHERE id = p_match_id;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Матч % не найден', p_match_id USING ERRCODE = '22023';
    END IF;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_match_update(bigint, bigint, jsonb)
    IS 'Изменение деталей матча (администратор)';

-- Удаление матча с пересчётом рейтингов всех его участников:
-- удаление матча не должно оставлять «след» в рейтинге.
DROP ROUTINE IF EXISTS flux_api.sp_match_delete(bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_match_delete(p_actor_id bigint,
                                                    p_match_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_code text;
    v_user_ids  bigint[];
BEGIN
    PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'удаление матча');

    -- запоминаем участников и дисциплину ДО удаления (статистика удалится каскадно)
    SELECT g.code, array_agg(mp.user_id)
      INTO v_game_code, v_user_ids
    FROM flux.matches m
    JOIN flux.games g ON g.id = m.game_id
    LEFT JOIN flux.match_players mp ON mp.match_id = m.id
    WHERE m.id = p_match_id
    GROUP BY g.code;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Матч % не найден', p_match_id USING ERRCODE = '22023';
    END IF;

    DELETE FROM flux.matches m WHERE m.id = p_match_id;

    -- рейтинг участников пересчитывается по оставшейся истории
    IF v_user_ids IS NOT NULL THEN
        PERFORM flux_api.sp_recalculate_rating(uid, v_game_code)
        FROM unnest(v_user_ids) AS uid;
    END IF;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_match_delete(bigint, bigint)
    IS 'Удаление матча (статистика удаляется каскадно)';

-- Полный пересчёт рейтинга игрока по истории матчей.
-- Нужен после удаления/исправления матчей: рейтинг всегда можно
-- восстановить из таблицы match_players.
CREATE OR REPLACE FUNCTION flux_api.sp_recalculate_rating(p_user_id bigint,
                                                          p_game_code text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id  smallint;
    v_elo      integer := 1000;
    v_matches  integer := 0;
    v_wins     integer := 0;
    v_losses   integer := 0;
    v_draws    integer := 0;
    v_peak     integer := 1000;
    r          record;
BEGIN
    SELECT g.id INTO v_game_id FROM flux.games g WHERE g.code = p_game_code;
    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;

    FOR r IN
        SELECT mp.elo_after, mp.is_winner, m.is_draw
        FROM flux.match_players mp
        JOIN flux.matches m ON m.id = mp.match_id
        WHERE mp.user_id = p_user_id AND m.game_id = v_game_id
        ORDER BY m.match_date, m.id
    LOOP
        v_matches := v_matches + 1;
        v_elo     := r.elo_after;
        v_peak    := greatest(v_peak, v_elo);
        IF r.is_draw THEN
            v_draws := v_draws + 1;
        ELSIF r.is_winner THEN
            v_wins := v_wins + 1;
        ELSE
            v_losses := v_losses + 1;
        END IF;
    END LOOP;

    INSERT INTO flux.player_ratings (user_id, game_id, elo, matches_played,
                                     wins, losses, draws, peak_elo, updated_at)
    VALUES (p_user_id, v_game_id, v_elo, v_matches, v_wins, v_losses, v_draws,
            v_peak, now())
    ON CONFLICT (user_id, game_id) DO UPDATE
    SET elo = EXCLUDED.elo,
        matches_played = EXCLUDED.matches_played,
        wins = EXCLUDED.wins,
        losses = EXCLUDED.losses,
        draws = EXCLUDED.draws,
        peak_elo = EXCLUDED.peak_elo,
        updated_at = now();

    RETURN v_elo;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_recalculate_rating(bigint, text)
    IS 'Пересчёт рейтинга и счётчиков игрока по истории матчей';

-- =====================================================================
--  Часть 4. ОЧЕРЕДЬ
-- =====================================================================

CREATE OR REPLACE FUNCTION flux_api.sp_queue_join(p_user_id bigint,
                                                  p_game_code text)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id smallint;
    v_elo     integer;
    v_id      bigint;
BEGIN
    PERFORM flux_api.fn_assert_not_banned(p_user_id);

    SELECT g.id INTO v_game_id FROM flux.games g WHERE g.code = p_game_code;
    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;

    SELECT COALESCE(pr.elo, 1000) INTO v_elo
    FROM flux.player_ratings pr
    WHERE pr.user_id = p_user_id AND pr.game_id = v_game_id;
    v_elo := COALESCE(v_elo, 1000);

    INSERT INTO flux.queue_entries (user_id, game_id, elo_at_queue)
    VALUES (p_user_id, v_game_id, v_elo)
    ON CONFLICT (user_id, game_id) DO UPDATE
        SET elo_at_queue = EXCLUDED.elo_at_queue
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_queue_join(bigint, text)
    IS 'Постановка игрока в очередь (повторный вызов обновляет рейтинг в очереди)';

CREATE OR REPLACE FUNCTION flux_api.sp_queue_leave(p_user_id bigint,
                                                   p_game_code text DEFAULT NULL)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_deleted integer;
BEGIN
    DELETE FROM flux.queue_entries q
    WHERE q.user_id = p_user_id
      AND (p_game_code IS NULL
           OR q.game_id = (SELECT g.id FROM flux.games g WHERE g.code = p_game_code));
    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    RETURN v_deleted;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_queue_leave(bigint, text)
    IS 'Выход из очереди (NULL — из всех очередей)';

-- =====================================================================
--  Часть 5. ПРЕДЛОЖЕНИЯ МАТЧА И ОКНО ГОТОВНОСТИ
-- =====================================================================

-- Создание предложения матча: снимок состава + срок годности окна.
CREATE OR REPLACE FUNCTION flux_api.sp_proposal_create(p_creator_id bigint,
                                                       p_game_code text,
                                                       p_player_ids bigint[],
                                                       p_proposal jsonb DEFAULT '{}'::jsonb,
                                                       p_ttl_seconds integer DEFAULT 30)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id  smallint;
    v_need     smallint;
    v_proposal bigint;
    v_uid      bigint;
BEGIN
    SELECT g.id, g.players_per_match INTO v_game_id, v_need
    FROM flux.games g WHERE g.code = p_game_code;
    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;
    IF array_length(p_player_ids, 1) <> v_need THEN
        RAISE EXCEPTION 'Для дисциплины % требуется % игроков', p_game_code, v_need
            USING ERRCODE = '22023';
    END IF;

    INSERT INTO flux.match_proposals (game_id, creator_id, proposal, expires_at)
    VALUES (v_game_id, p_creator_id, COALESCE(p_proposal, '{}'::jsonb),
            now() + make_interval(secs => p_ttl_seconds))
    RETURNING id INTO v_proposal;

    FOREACH v_uid IN ARRAY p_player_ids
    LOOP
        -- боты распознаются по служебному домену e-mail (см. 09_seed.sql)
        INSERT INTO flux.match_acks (proposal_id, user_id, is_bot, status)
        VALUES (v_proposal, v_uid,
                EXISTS (SELECT 1 FROM flux.users u
                        WHERE u.id = v_uid AND u.email LIKE '%@bot.local'),
                'pending');
    END LOOP;

    RETURN v_proposal;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_proposal_create(bigint, text, bigint[], jsonb, integer)
    IS 'Создание предложения матча и окна готовности для всех участников';

-- Ответ игрока в окне готовности. Когда ответили все:
--   * все согласны  → предложение accepted;
--   * кто-то против → declined (матч не состоится).
CREATE OR REPLACE FUNCTION flux_api.sp_proposal_respond(p_proposal_id bigint,
                                                        p_user_id bigint,
                                                        p_accepted boolean)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_status    flux.proposal_status;
    v_pending   integer;
    v_declined  integer;
    v_answered  timestamp with time zone := now();
BEGIN
    SELECT p.status INTO v_status FROM flux.match_proposals p WHERE p.id = p_proposal_id;
    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Предложение % не найдено', p_proposal_id USING ERRCODE = '22023';
    END IF;
    IF v_status <> 'pending' THEN
        RETURN v_status::text;   -- уже обработано, повторный ответ игнорируется
    END IF;

    UPDATE flux.match_acks a
    SET status = CASE WHEN p_accepted THEN 'accepted'::flux.ack_status
                      ELSE 'declined'::flux.ack_status END,
        responded_at = v_answered
    WHERE a.proposal_id = p_proposal_id AND a.user_id = p_user_id AND a.status = 'pending';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Игрок % не участвует в предложении % или уже ответил',
                        p_user_id, p_proposal_id USING ERRCODE = '22023';
    END IF;

    SELECT count(*) FILTER (WHERE a.status = 'pending'),
           count(*) FILTER (WHERE a.status = 'declined')
      INTO v_pending, v_declined
    FROM flux.match_acks a WHERE a.proposal_id = p_proposal_id;

    IF v_declined > 0 THEN
        UPDATE flux.match_proposals SET status = 'declined' WHERE id = p_proposal_id;
        v_status := 'declined';
    ELSIF v_pending = 0 THEN
        UPDATE flux.match_proposals SET status = 'accepted' WHERE id = p_proposal_id;
        v_status := 'accepted';
    ELSE
        v_status := 'pending';
    END IF;

    RETURN v_status::text;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_proposal_respond(bigint, bigint, boolean)
    IS 'Ответ на предложение; возвращает итоговый статус предложения';

-- Отмена предложения (инициатор или администратор).
DROP ROUTINE IF EXISTS flux_api.sp_proposal_cancel(bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_proposal_cancel(p_actor_id bigint,
                                                       p_proposal_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_creator bigint;
BEGIN
    SELECT p.creator_id INTO v_creator FROM flux.match_proposals p WHERE p.id = p_proposal_id;
    IF v_creator IS NULL AND NOT FOUND THEN
        RAISE EXCEPTION 'Предложение % не найдено', p_proposal_id USING ERRCODE = '22023';
    END IF;

    IF v_creator IS DISTINCT FROM p_actor_id THEN
        PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'отмена чужого предложения');
    END IF;

    UPDATE flux.match_proposals
    SET status = 'declined'
    WHERE id = p_proposal_id AND status = 'pending';
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_proposal_cancel(bigint, bigint)
    IS 'Отмена предложения матча';

-- Массовое истечение окон готовности (вызывается таймером приложения).
CREATE OR REPLACE FUNCTION flux_api.sp_proposals_expire()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_count integer;
BEGIN
    UPDATE flux.match_proposals p
    SET status = 'expired'
    WHERE p.status = 'pending' AND p.expires_at <= now();
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_proposals_expire()
    IS 'Пометка просроченных предложений матча';

-- =====================================================================
--  Часть 6. ЛОББИ И РЕЗЕРВИРОВАНИЕ
-- =====================================================================

CREATE OR REPLACE FUNCTION flux_api.sp_lobby_create(p_leader_id bigint,
                                                    p_game_code text,
                                                    p_name text DEFAULT 'Party',
                                                    p_max_members smallint DEFAULT 5)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id smallint;
    v_lobby   bigint;
BEGIN
    PERFORM flux_api.fn_assert_not_banned(p_leader_id);

    SELECT g.id INTO v_game_id FROM flux.games g WHERE g.code = p_game_code;
    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;

    -- игрок может быть только в одном лобби: старое закрываем
    DELETE FROM flux.lobby_members m WHERE m.user_id = p_leader_id;

    INSERT INTO flux.lobbies (leader_id, game_id, name, max_members)
    VALUES (p_leader_id, v_game_id, p_name, p_max_members)
    RETURNING id INTO v_lobby;

    INSERT INTO flux.lobby_members (lobby_id, user_id, slot)
    VALUES (v_lobby, p_leader_id, 0);

    RETURN v_lobby;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_create(bigint, text, text, smallint)
    IS 'Создание лобби; лидер автоматически занимает слот 0';

-- Вход в лобби с проверкой вместимости. Блокировка строки лобби
-- (FOR UPDATE) не даёт двум игрокам занять последний слот одновременно.
CREATE OR REPLACE FUNCTION flux_api.sp_lobby_join(p_lobby_id bigint,
                                                  p_user_id bigint)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_max      smallint;
    v_status   flux.lobby_status;
    v_count    integer;
    v_slot     smallint;
BEGIN
    PERFORM flux_api.fn_assert_not_banned(p_user_id);

    SELECT l.max_members, l.status INTO v_max, v_status
    FROM flux.lobbies l WHERE l.id = p_lobby_id
    FOR UPDATE;

    IF v_max IS NULL THEN
        RAISE EXCEPTION 'Лобби % не найдено', p_lobby_id USING ERRCODE = '22023';
    END IF;
    IF v_status <> 'open' THEN
        RETURN false;   -- лобби закрыто или зарезервировано
    END IF;

    SELECT count(*) INTO v_count FROM flux.lobby_members m WHERE m.lobby_id = p_lobby_id;
    IF v_count >= v_max THEN
        RETURN false;
    END IF;

    -- свободный минимальный слот
    SELECT COALESCE(min(s.slot), 0) INTO v_slot
    FROM generate_series(0, v_max - 1) AS s(slot)
    WHERE NOT EXISTS (SELECT 1 FROM flux.lobby_members m
                      WHERE m.lobby_id = p_lobby_id AND m.slot = s.slot);

    INSERT INTO flux.lobby_members (lobby_id, user_id, slot)
    VALUES (p_lobby_id, p_user_id, v_slot)
    ON CONFLICT (user_id) DO UPDATE
        SET lobby_id = EXCLUDED.lobby_id, slot = EXCLUDED.slot, joined_at = now();

    RETURN true;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_join(bigint, bigint)
    IS 'Вход в лобби с контролем вместимости (блокировка строки лобби)';

-- Выход из лобби. Если выходит лидер — лобби закрывается целиком.
DROP ROUTINE IF EXISTS flux_api.sp_lobby_leave(bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_lobby_leave(p_lobby_id bigint,
                                                   p_user_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_leader bigint;
BEGIN
    SELECT l.leader_id INTO v_leader FROM flux.lobbies l WHERE l.id = p_lobby_id FOR UPDATE;
    IF v_leader IS NULL THEN
        RETURN;
    END IF;

    IF v_leader = p_user_id THEN
        UPDATE flux.lobbies SET status = 'closed', updated_at = now() WHERE id = p_lobby_id;
        DELETE FROM flux.lobby_members m WHERE m.lobby_id = p_lobby_id;
    ELSE
        DELETE FROM flux.lobby_members m
        WHERE m.lobby_id = p_lobby_id AND m.user_id = p_user_id;
    END IF;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_lobby_leave(bigint, bigint)
    IS 'Выход из лобби (выход лидера закрывает лобби)';

-- Исключение игрока лидером.
DROP ROUTINE IF EXISTS flux_api.sp_lobby_kick(bigint, bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_lobby_kick(p_lobby_id bigint,
                                                  p_actor_id bigint,
                                                  p_user_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_leader bigint;
BEGIN
    SELECT l.leader_id INTO v_leader FROM flux.lobbies l WHERE l.id = p_lobby_id;
    IF v_leader IS NULL THEN
        RAISE EXCEPTION 'Лобби % не найдено', p_lobby_id USING ERRCODE = '22023';
    END IF;
    IF v_leader <> p_actor_id THEN
        PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'исключение игрока из лобби');
    END IF;

    DELETE FROM flux.lobby_members m
    WHERE m.lobby_id = p_lobby_id AND m.user_id = p_user_id;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_lobby_kick(bigint, bigint, bigint)
    IS 'Исключение игрока из лобби (лидер или администратор)';

-- ---------------------------------------------------------------------
--  РЕЗЕРВИРОВАНИЕ ЛОББИ
--  Требование задания: «обеспечение резервирования игровых лобби».
--
--  Реализация: строка лобби блокируется (SELECT ... FOR UPDATE NOWAIT),
--  выставляется статус reserved и срок reserved_until. Дополнительно
--  берётся рекомендательная блокировка pg_try_advisory_xact_lock —
--  она сериализует параллельные попытки зарезервировать одно лобби
--  даже между разными приложениями, работающими с этой БД.
--  Через reserved_until резерв снимается автоматически
--  (функция sp_lobby_release_expired / cм. триггер проверки).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION flux_api.sp_lobby_reserve(p_lobby_id bigint,
                                                     p_actor_id bigint,
                                                     p_ttl_seconds integer DEFAULT 120)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_status flux.lobby_status;
    v_until  timestamptz;
    v_token  uuid := gen_random_uuid();
BEGIN
    -- рекомендательная блокировка на объект «лобби №N»: снимается в конце транзакции
    IF NOT pg_try_advisory_xact_lock(hashtext('flux.lobby'), p_lobby_id::integer) THEN
        RAISE EXCEPTION 'Лобби % уже обрабатывается другим процессом', p_lobby_id
            USING ERRCODE = '55P03';
    END IF;

    SELECT l.status, l.reserved_until INTO v_status, v_until
    FROM flux.lobbies l WHERE l.id = p_lobby_id
    FOR UPDATE;

    IF v_status IS NULL THEN
        RAISE EXCEPTION 'Лобби % не найдено', p_lobby_id USING ERRCODE = '22023';
    END IF;

    -- нельзя зарезервировать лобби, которое уже кем-то зарезервировано
    IF v_status = 'reserved' AND v_until > now() THEN
        RAISE EXCEPTION 'Лобби % уже зарезервировано до %', p_lobby_id, v_until
            USING ERRCODE = '55P03';
    END IF;
    IF v_status NOT IN ('open', 'reserved') THEN
        RAISE EXCEPTION 'Лобби % нельзя зарезервировать (статус %)', p_lobby_id, v_status
            USING ERRCODE = '22023';
    END IF;

    UPDATE flux.lobbies l
    SET status            = 'reserved',
        reservation_token = v_token,
        reserved_at       = now(),
        reserved_until    = now() + make_interval(secs => p_ttl_seconds),
        updated_at        = now()
    WHERE l.id = p_lobby_id;

    RETURN v_token;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_reserve(bigint, bigint, integer)
    IS 'Резервирование лобби под матч: FOR UPDATE + advisory lock, возвращает токен';

-- Освобождение резерва (по токену — только держатель может снять резерв).
CREATE OR REPLACE FUNCTION flux_api.sp_lobby_release(p_lobby_id bigint,
                                                     p_token uuid,
                                                     p_actor_id bigint DEFAULT NULL)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_ok boolean;
BEGIN
    UPDATE flux.lobbies l
    SET status            = 'open',
        reservation_token = NULL,
        reserved_at       = NULL,
        reserved_until    = NULL,
        updated_at        = now()
    WHERE l.id = p_lobby_id
      AND l.status = 'reserved'
      AND (l.reservation_token = p_token
           OR (p_actor_id IS NOT NULL AND flux_api.fn_role_level(p_actor_id) >= 2));

    GET DIAGNOSTICS v_ok = ROW_COUNT;
    RETURN v_ok;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_release(bigint, uuid, bigint)
    IS 'Снятие резерва лобби держателем токена или администратором';

-- Снятие просроченных резервов (вызывается по таймеру).
CREATE OR REPLACE FUNCTION flux_api.sp_lobby_release_expired()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_count integer;
BEGIN
    UPDATE flux.lobbies l
    SET status            = 'open',
        reservation_token = NULL,
        reserved_at       = NULL,
        reserved_until    = NULL,
        updated_at        = now()
    WHERE l.status = 'reserved' AND l.reserved_until <= now();
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_release_expired()
    IS 'Автоматическое снятие просроченных резервов лобби';

-- Перевод зарезервированного лобби в состояние «в матче».
CREATE OR REPLACE FUNCTION flux_api.sp_lobby_start_match(p_lobby_id bigint,
                                                         p_token uuid)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
BEGIN
    UPDATE flux.lobbies l
    SET status = 'in_match', updated_at = now()
    WHERE l.id = p_lobby_id
      AND l.status = 'reserved'
      AND l.reservation_token = p_token
      AND l.reserved_until > now();
    RETURN FOUND;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_start_match(bigint, uuid)
    IS 'Подтверждение резерва: лобби переходит в состояние «в матче»';

-- ---------------------------------------------------------------------
--  Приглашения в лобби
-- ---------------------------------------------------------------------

CREATE OR REPLACE FUNCTION flux_api.sp_lobby_invite(p_from_user_id bigint,
                                                    p_to_user_id bigint,
                                                    p_game_code text,
                                                    p_lobby_id bigint DEFAULT NULL,
                                                    p_ttl_seconds integer DEFAULT 120)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id smallint;
    v_id      bigint;
BEGIN
    PERFORM flux_api.fn_assert_not_banned(p_from_user_id);
    PERFORM flux_api.fn_assert_not_banned(p_to_user_id);

    IF p_from_user_id = p_to_user_id THEN
        RAISE EXCEPTION 'Нельзя пригласить самого себя' USING ERRCODE = '22023';
    END IF;

    SELECT g.id INTO v_game_id FROM flux.games g WHERE g.code = p_game_code;
    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;

    -- снимаем прежние активные приглашения этой пары
    UPDATE flux.lobby_invitations i
    SET status = 'cancelled', responded_at = now()
    WHERE i.from_user_id = p_from_user_id AND i.to_user_id = p_to_user_id
      AND i.status = 'pending';

    INSERT INTO flux.lobby_invitations (lobby_id, from_user_id, to_user_id, game_id, expires_at)
    VALUES (p_lobby_id, p_from_user_id, p_to_user_id, v_game_id,
            now() + make_interval(secs => p_ttl_seconds))
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_invite(bigint, bigint, text, bigint, integer)
    IS 'Приглашение игрока в лобби (срок жизни по умолчанию 2 минуты)';

-- Ответ на приглашение. При согласии игрок сразу добавляется в лобби.
CREATE OR REPLACE FUNCTION flux_api.sp_lobby_invitation_respond(p_invitation_id bigint,
                                                               p_user_id bigint,
                                                               p_accept boolean)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_inv  record;
    v_ok   boolean := true;
BEGIN
    SELECT i.*, g.code AS game_code
      INTO v_inv
    FROM flux.lobby_invitations i
    JOIN flux.games g ON g.id = i.game_id
    WHERE i.id = p_invitation_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Приглашение % не найдено', p_invitation_id USING ERRCODE = '22023';
    END IF;
    IF v_inv.to_user_id <> p_user_id THEN
        RAISE EXCEPTION 'Приглашение адресовано другому игроку' USING ERRCODE = '42501';
    END IF;
    IF v_inv.status <> 'pending' THEN
        RETURN v_inv.status::text;
    END IF;
    IF v_inv.expires_at <= now() THEN
        UPDATE flux.lobby_invitations SET status = 'expired', responded_at = now()
        WHERE id = p_invitation_id;
        RETURN 'expired';
    END IF;

    IF p_accept AND v_inv.lobby_id IS NOT NULL THEN
        v_ok := flux_api.sp_lobby_join(v_inv.lobby_id, p_user_id);
    END IF;

    UPDATE flux.lobby_invitations
    SET status = CASE WHEN p_accept AND v_ok THEN 'accepted'::flux.invitation_status
                      ELSE 'declined'::flux.invitation_status END,
        responded_at = now()
    WHERE id = p_invitation_id;

    RETURN CASE WHEN p_accept AND v_ok THEN 'accepted' ELSE 'declined' END;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_invitation_respond(bigint, bigint, boolean)
    IS 'Ответ на приглашение; при согласии игрок добавляется в лобби';

DROP ROUTINE IF EXISTS flux_api.sp_lobby_invitation_cancel(bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_lobby_invitation_cancel(p_invitation_id bigint,
                                                               p_from_user_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
BEGIN
    UPDATE flux.lobby_invitations i
    SET status = 'cancelled', responded_at = now()
    WHERE i.id = p_invitation_id AND i.from_user_id = p_from_user_id
      AND i.status = 'pending';
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_lobby_invitation_cancel(bigint, bigint)
    IS 'Отмена отправленного приглашения';

CREATE OR REPLACE FUNCTION flux_api.sp_lobby_invitations_expire()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_count integer;
BEGIN
    UPDATE flux.lobby_invitations i
    SET status = 'expired', responded_at = now()
    WHERE i.status = 'pending' AND i.expires_at <= now();
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_lobby_invitations_expire()
    IS 'Пометка просроченных приглашений в лобби';

-- =====================================================================
--  Часть 7. ДРУЗЬЯ
-- =====================================================================

CREATE OR REPLACE FUNCTION flux_api.sp_friend_request_send(p_from_user_id bigint,
                                                           p_to_user_id bigint)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_a bigint;
    v_b bigint;
    v_id bigint;
BEGIN
    IF p_from_user_id = p_to_user_id THEN
        RAISE EXCEPTION 'Нельзя добавить в друзья самого себя' USING ERRCODE = '22023';
    END IF;
    PERFORM flux_api.fn_assert_not_banned(p_from_user_id);
    PERFORM flux_api.fn_assert_not_banned(p_to_user_id);

    v_a := least(p_from_user_id, p_to_user_id);
    v_b := greatest(p_from_user_id, p_to_user_id);

    IF EXISTS (SELECT 1 FROM flux.friendships f
               WHERE f.user_a_id = v_a AND f.user_b_id = v_b) THEN
        RAISE EXCEPTION 'Игроки уже друзья' USING ERRCODE = '23505';
    END IF;

    INSERT INTO flux.friend_requests (from_user_id, to_user_id)
    VALUES (p_from_user_id, p_to_user_id)
    ON CONFLICT DO NOTHING
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_friend_request_send(bigint, bigint)
    IS 'Отправка заявки в друзья';

CREATE OR REPLACE FUNCTION flux_api.sp_friend_request_respond(p_request_id bigint,
                                                              p_user_id bigint,
                                                              p_accept boolean)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_req record;
BEGIN
    SELECT r.* INTO v_req FROM flux.friend_requests r
    WHERE r.id = p_request_id FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Заявка % не найдена', p_request_id USING ERRCODE = '22023';
    END IF;
    IF v_req.to_user_id <> p_user_id THEN
        RAISE EXCEPTION 'Заявка адресована другому игроку' USING ERRCODE = '42501';
    END IF;
    IF v_req.status <> 'pending' THEN
        RETURN false;
    END IF;

    UPDATE flux.friend_requests
    SET status = CASE WHEN p_accept THEN 'accepted'::flux.friend_request_status
                      ELSE 'declined'::flux.friend_request_status END,
        responded_at = now()
    WHERE id = p_request_id;

    IF p_accept THEN
        INSERT INTO flux.friendships (user_a_id, user_b_id)
        VALUES (least(v_req.from_user_id, v_req.to_user_id),
                greatest(v_req.from_user_id, v_req.to_user_id))
        ON CONFLICT (user_a_id, user_b_id) DO NOTHING;
    END IF;

    RETURN p_accept;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_friend_request_respond(bigint, bigint, boolean)
    IS 'Ответ на заявку в друзья (при согласии создаётся дружба)';

DROP ROUTINE IF EXISTS flux_api.sp_friend_remove(bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_friend_remove(p_user_id bigint,
                                                     p_friend_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
BEGIN
    DELETE FROM flux.friendships f
    WHERE f.user_a_id = least(p_user_id, p_friend_id)
      AND f.user_b_id = greatest(p_user_id, p_friend_id);
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_friend_remove(bigint, bigint)
    IS 'Удаление из друзей';

-- =====================================================================
--  Часть 8. ТУРНИРЫ
-- =====================================================================

CREATE OR REPLACE FUNCTION flux_api.sp_tournament_create(p_creator_id bigint,
                                                         p_name text,
                                                         p_game_code text,
                                                         p_max_players smallint DEFAULT 8,
                                                         p_duration_minutes integer DEFAULT 5)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id smallint;
    v_id      bigint;
BEGIN
    PERFORM flux_api.fn_assert_not_banned(p_creator_id);

    SELECT g.id INTO v_game_id FROM flux.games g WHERE g.code = p_game_code;
    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;

    INSERT INTO flux.tournaments (name, game_id, max_players, creator_id, end_time)
    VALUES (trim(p_name), v_game_id, greatest(p_max_players, 2), p_creator_id,
            now() + make_interval(mins => greatest(p_duration_minutes, 1)))
    RETURNING id INTO v_id;

    RETURN v_id;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_tournament_create(bigint, text, text, smallint, integer)
    IS 'Создание турнира с окном регистрации';

CREATE OR REPLACE FUNCTION flux_api.sp_tournament_join(p_tournament_id bigint,
                                                       p_user_id bigint)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_t      record;
    v_count  integer;
BEGIN
    PERFORM flux_api.fn_assert_not_banned(p_user_id);

    SELECT t.* INTO v_t FROM flux.tournaments t WHERE t.id = p_tournament_id FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Турнир % не найден', p_tournament_id USING ERRCODE = '22023';
    END IF;
    IF v_t.status <> 'registration' THEN
        RETURN false;
    END IF;
    IF v_t.end_time <= now() THEN
        RETURN false;
    END IF;

    SELECT count(*) INTO v_count
    FROM flux.tournament_participants p WHERE p.tournament_id = p_tournament_id;
    IF v_count >= v_t.max_players THEN
        RETURN false;
    END IF;

    INSERT INTO flux.tournament_participants (tournament_id, user_id)
    VALUES (p_tournament_id, p_user_id)
    ON CONFLICT (tournament_id, user_id) DO NOTHING;

    RETURN FOUND;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_tournament_join(bigint, bigint)
    IS 'Регистрация в турнире с контролем мест и срока';

CREATE OR REPLACE FUNCTION flux_api.sp_tournament_leave(p_tournament_id bigint,
                                                        p_user_id bigint)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_status flux.tournament_status;
BEGIN
    SELECT t.status INTO v_status FROM flux.tournaments t WHERE t.id = p_tournament_id;
    IF v_status IS NULL OR v_status <> 'registration' THEN
        RETURN false;
    END IF;

    DELETE FROM flux.tournament_participants p
    WHERE p.tournament_id = p_tournament_id AND p.user_id = p_user_id;

    RETURN FOUND;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_tournament_leave(bigint, bigint)
    IS 'Отмена регистрации в турнире';

DROP ROUTINE IF EXISTS flux_api.sp_tournament_cancel(bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_tournament_cancel(p_actor_id bigint,
                                                         p_tournament_id bigint)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
BEGIN
    PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'отмена турнира');

    UPDATE flux.tournaments
    SET status = 'cancelled'
    WHERE id = p_tournament_id AND status = 'registration';

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Турнир % не в состоянии регистрации', p_tournament_id
            USING ERRCODE = '22023';
    END IF;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_tournament_cancel(bigint, bigint)
    IS 'Отмена турнира администратором';

-- Завершение турнира с указанием победителя и распределением мест.
CREATE OR REPLACE FUNCTION flux_api.sp_tournament_finish(p_tournament_id bigint,
                                                         p_winner_id bigint DEFAULT NULL)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_winner bigint;
BEGIN
    -- если победитель не задан — выбирается случайный участник (как в приложении)
    IF p_winner_id IS NULL THEN
        SELECT p.user_id INTO v_winner
        FROM flux.tournament_participants p
        WHERE p.tournament_id = p_tournament_id
        ORDER BY random()
        LIMIT 1;
    ELSE
        v_winner := p_winner_id;
    END IF;

    IF v_winner IS NULL THEN
        UPDATE flux.tournaments SET status = 'cancelled' WHERE id = p_tournament_id;
        RETURN NULL;
    END IF;

    UPDATE flux.tournaments
    SET status = 'finished', winner_id = v_winner, finished_at = now()
    WHERE id = p_tournament_id;

    UPDATE flux.tournament_participants p
    SET place = CASE WHEN p.user_id = v_winner THEN 1 ELSE 2 END
    WHERE p.tournament_id = p_tournament_id;

    RETURN v_winner;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_tournament_finish(bigint, bigint)
    IS 'Завершение турнира и распределение мест';

-- Автоматическое завершение турниров с истёкшей регистрацией
-- (замена таймера TournamentService.TickAsync в приложении).
CREATE OR REPLACE FUNCTION flux_api.sp_tournaments_expire()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_t      record;
    v_count  integer := 0;
BEGIN
    FOR v_t IN
        SELECT t.id FROM flux.tournaments t
        WHERE t.status = 'registration' AND t.end_time <= now()
        FOR UPDATE
    LOOP
        PERFORM flux_api.sp_tournament_finish(v_t.id, NULL);
        v_count := v_count + 1;
    END LOOP;
    RETURN v_count;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_tournaments_expire()
    IS 'Автозавершение турниров с истёкшим сроком регистрации';

-- =====================================================================
--  Часть 9. АДМИНИСТРАТИВНЫЕ ОПЕРАЦИИ
-- =====================================================================

-- Очистка «просроченных» сущностей (вызывается фоновым таймером приложения).
CREATE OR REPLACE FUNCTION flux_api.sp_maintenance_tick()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_inv     integer;
    v_prop    integer;
    v_res     integer;
    v_tour    integer;
BEGIN
    v_inv  := flux_api.sp_lobby_invitations_expire();
    v_prop := flux_api.sp_proposals_expire();
    v_res  := flux_api.sp_lobby_release_expired();
    v_tour := flux_api.sp_tournaments_expire();

    RETURN jsonb_build_object(
        'expiredInvitations', v_inv,
        'expiredProposals',   v_prop,
        'releasedLobbies',    v_res,
        'finishedTournaments', v_tour);
END;
$$;

COMMENT ON FUNCTION flux_api.sp_maintenance_tick()
    IS 'Единый вызов обслуживания: приглашения, предложения, резервы, турниры';

\echo '=== 06: готово (процедуры изменения данных созданы) ==='
