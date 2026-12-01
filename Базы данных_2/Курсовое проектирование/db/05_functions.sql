-- =====================================================================
--  Файл 05_functions.sql
--  Назначение: хранимые функции ЧТЕНИЯ и расчётные функции (схема flux_api).
--
--  ВАЖНО: приложение обращается к БД ТОЛЬКО через объекты схемы flux_api.
--  Все функции объявлены SECURITY DEFINER — выполняются с правами
--  владельца схемы (postgres), поэтому приложению не нужны привилегии
--  на таблицы. Дополнительно фиксируется search_path: это защита от
--  подмены объектов в схеме пользователя (классическая уязвимость
--  SECURITY DEFINER-функций).
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 05: расчётные функции и функции чтения ==='

-- =====================================================================
--  Часть 1. МАТЕМАТИКА РЕЙТИНГА ELO
--  Перенесено из Flux.Services.RatingService и Flux.Services.EloLevels.
-- =====================================================================

-- Ожидаемый счёт игрока в матче против соперника с рейтингом p_opponent.
-- E = 1 / (1 + 10^((R_opp - R_self) / 400))
CREATE OR REPLACE FUNCTION flux_api.fn_elo_expected(p_rating integer,
                                                    p_opponent integer)
RETURNS numeric
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    RETURN 1.0 / (1.0 + power(10.0, (p_opponent - p_rating)::numeric / 400.0));
END;
$$;

COMMENT ON FUNCTION flux_api.fn_elo_expected(integer, integer)
    IS 'Ожидаемый счёт по формуле Elo: 1/(1+10^((Ropp-R)/400))';

-- Изменение рейтинга: K * (фактический счёт - ожидаемый).
-- p_score: 1 — победа, 0.5 — ничья, 0 — поражение.
CREATE OR REPLACE FUNCTION flux_api.fn_elo_delta(p_rating integer,
                                                 p_opponent integer,
                                                 p_score numeric,
                                                 p_k integer DEFAULT 32)
RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
    RETURN round(p_k * (p_score - flux_api.fn_elo_expected(p_rating, p_opponent)))::integer;
END;
$$;

COMMENT ON FUNCTION flux_api.fn_elo_delta(integer, integer, numeric, integer)
    IS 'Изменение рейтинга Elo c коэффициентом K (по умолчанию 32)';

-- Бонус/штраф за личную эффективность в CS2 (±5 очков), как в RatingService.
-- Сравнивает K/D и ADR игрока со средними по команде.
CREATE OR REPLACE FUNCTION flux_api.fn_elo_performance_modifier(
        p_is_winner boolean,
        p_player_kd numeric,
        p_player_adr numeric,
        p_team_kd numeric,
        p_team_adr numeric)
RETURNS integer
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
    v_relative numeric;
    v_score    numeric;
BEGIN
    IF p_team_kd IS NULL OR p_team_adr IS NULL
       OR p_team_kd <= 0 OR p_team_adr <= 0 THEN
        RETURN 0;
    END IF;

    v_relative := ((p_player_kd / p_team_kd) + (p_player_adr / p_team_adr)) / 2.0;
    v_score    := greatest(-1.0, least(1.0, (v_relative - 1.0) / 0.25));

    RETURN greatest(-5, least(5, round(v_score * 5)::integer));
END;
$$;

COMMENT ON FUNCTION flux_api.fn_elo_performance_modifier(boolean, numeric, numeric, numeric, numeric)
    IS 'Модификатор за личную статистику: от -5 до +5 очков рейтинга';

-- Уровень игрока по рейтингу (таблица уровней приложения EloLevels).
CREATE OR REPLACE FUNCTION flux_api.fn_elo_level(p_elo integer)
RETURNS smallint
LANGUAGE sql
IMMUTABLE
AS $$
    SELECT CASE
             WHEN p_elo >= 2001 THEN 10
             WHEN p_elo >= 1751 THEN 9
             WHEN p_elo >= 1531 THEN 8
             WHEN p_elo >= 1351 THEN 7
             WHEN p_elo >= 1201 THEN 6
             WHEN p_elo >= 1051 THEN 5
             WHEN p_elo >= 901  THEN 4
             WHEN p_elo >= 751  THEN 3
             WHEN p_elo >= 501  THEN 2
             ELSE 1
           END::smallint;
$$;

COMMENT ON FUNCTION flux_api.fn_elo_level(integer) IS 'Уровень 1..10 по значению рейтинга';

-- =====================================================================
--  Часть 2. ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ ДОСТУПА И РОЛЕЙ
-- =====================================================================

-- Уровень прав пользователя: 3 — главный администратор, 2 — администратор,
-- 1 — пользователь. 0 — пользователь не найден.
CREATE OR REPLACE FUNCTION flux_api.fn_role_level(p_user_id bigint)
RETURNS smallint
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT COALESCE((SELECT r.level
                     FROM flux.users u
                     JOIN flux.roles r ON r.id = u.role_id
                     WHERE u.id = p_user_id), 0)::smallint;
$$;

COMMENT ON FUNCTION flux_api.fn_role_level(bigint) IS 'Уровень прав пользователя (0 — не найден)';

-- Проверка прав: прерывает операцию, если у пользователя их недостаточно.
-- Используется во всех административных процедурах.
CREATE OR REPLACE FUNCTION flux_api.fn_assert_role(p_actor_id bigint,
                                                   p_min_level integer,
                                                   p_action text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_level smallint;
BEGIN
    v_level := flux_api.fn_role_level(p_actor_id);
    IF v_level = 0 THEN
        RAISE EXCEPTION 'Пользователь % не найден', p_actor_id
            USING ERRCODE = '22023';
    END IF;
    IF v_level < p_min_level THEN
        RAISE EXCEPTION 'Недостаточно прав для операции «%» (требуется уровень %, у пользователя %)',
                        COALESCE(p_action, 'без названия'), p_min_level, v_level
            USING ERRCODE = '42501';
    END IF;
END;
$$;

COMMENT ON FUNCTION flux_api.fn_assert_role(bigint, integer, text)
    IS 'Проверка роли: исключение 42501 при недостатке прав';

-- Проверка, что игрок не забанен (перед игровыми операциями).
CREATE OR REPLACE FUNCTION flux_api.fn_assert_not_banned(p_user_id bigint)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_banned boolean;
BEGIN
    SELECT u.is_banned INTO v_banned FROM flux.users u WHERE u.id = p_user_id;
    IF v_banned IS NULL THEN
        RAISE EXCEPTION 'Пользователь % не найден', p_user_id USING ERRCODE = '22023';
    END IF;
    IF v_banned THEN
        RAISE EXCEPTION 'Пользователь % заблокирован', p_user_id USING ERRCODE = '42501';
    END IF;
END;
$$;

COMMENT ON FUNCTION flux_api.fn_assert_not_banned(bigint)
    IS 'Запрещает игровые операции забаненному пользователю';

-- =====================================================================
--  Часть 3. АУТЕНТИФИКАЦИЯ
-- =====================================================================

-- Вход в систему. Пароль проверяется встроенной функцией pgcrypto:
-- crypt(введённый пароль, сохранённый хеш) = сохранённый хеш.
-- Возвращает данные пользователя; пустой результат — неверная пара логин/пароль.
--
-- ВАЖНО (производительность). Функция написана на plpgsql, а не одним
-- SQL-запросом, намеренно: bcrypt-хеширование — дорогая операция (cost 10,
-- около 70 мс на строку). Если записать проверку как
--     WHERE lower(nickname) = lower(p_login)
--       AND password_hash = crypt(p_password, password_hash),
-- планировщик вправе вычислять crypt() для КАЖДОЙ строки таблицы users:
-- при 5 000 пользователей вход занимал ~17 секунд, при 100 000 — минуты.
-- Здесь сначала находится одна строка по никнейму, и только затем
-- выполняется ровно один вызов crypt().
CREATE OR REPLACE FUNCTION flux_api.fn_login(p_login text,
                                             p_password text)
RETURNS TABLE (user_id bigint,
               login text,
               nickname text,
               email text,
               role_code text,
               role_title text,
               role_level smallint,
               is_banned boolean,
               has_avatar boolean,
               ratings jsonb)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_user_id bigint;
    v_hash    text;
BEGIN
    -- 1. Поиск ровно одной учётной записи по никнейму (регистр не важен).
    SELECT u.id, u.password_hash
      INTO v_user_id, v_hash
      FROM flux.users u
     WHERE lower(u.nickname) = lower(p_login);

    IF v_user_id IS NULL THEN
        RETURN;                       -- пользователь не найден
    END IF;

    -- 2. Одна bcrypt-проверка для найденной строки.
    IF NOT coalesce(v_hash = public.crypt(p_password, v_hash), false) THEN
        RETURN;                       -- неверный пароль
    END IF;

    -- 3. Данные учётной записи и рейтинги по дисциплинам.
    RETURN QUERY
    SELECT u.id,
           u.login::text,
           u.nickname::text,
           u.email::text,
           r.code::text,
           r.title::text,
           r.level,
           u.is_banned,
           u.avatar IS NOT NULL,
           COALESCE((SELECT jsonb_object_agg(g.code, pr.elo)
                     FROM flux.player_ratings pr
                     JOIN flux.games g ON g.id = pr.game_id
                     WHERE pr.user_id = u.id), '{}'::jsonb)
    FROM flux.users u
    JOIN flux.roles r ON r.id = u.role_id
    WHERE u.id = v_user_id;
END;
$$;

COMMENT ON FUNCTION flux_api.fn_login(text, text)
    IS 'Аутентификация: bcrypt-проверка пароля средствами pgcrypto';

-- Проверка занятости ника и e-mail при регистрации.
CREATE OR REPLACE FUNCTION flux_api.fn_registration_check(p_nickname text,
                                                         p_email text)
RETURNS TABLE (nickname_taken boolean, email_taken boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT EXISTS (SELECT 1 FROM flux.users u WHERE lower(u.nickname) = lower(p_nickname)),
           EXISTS (SELECT 1 FROM flux.users u WHERE lower(u.email) = lower(p_email));
$$;

COMMENT ON FUNCTION flux_api.fn_registration_check(text, text)
    IS 'Проверка уникальности ника и e-mail перед регистрацией';

-- =====================================================================
--  Часть 4. ПОЛЬЗОВАТЕЛИ, ПРОФИЛЬ, СТАТИСТИКА
-- =====================================================================

-- Полный профиль игрока: учётные данные, рейтинги и агрегированная
-- статистика по дисциплинам. Одним вызовом закрывает экран «Профиль».
CREATE OR REPLACE FUNCTION flux_api.fn_user_get(p_user_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT jsonb_build_object(
               'userId',   p.user_id,
               'login',    p.login,
               'nickname', p.nickname,
               'email',    p.email,
               'role',     p.role_code,
               'roleTitle', p.role_title,
               'isBanned', p.is_banned,
               'createdAt', p.created_at,
               'ratings',  p.ratings,
               'statistics', COALESCE((
                   SELECT jsonb_object_agg(s.game_code, jsonb_build_object(
                              'matchesPlayed', s.matches_played,
                              'wins',          s.wins,
                              'losses',        s.losses,
                              'draws',         s.draws,
                              'kdRatio',       s.kd_ratio,
                              'avgAdr',        s.avg_adr,
                              'avgRating',     s.avg_hltv_rating,
                              'avgEloChange',  s.avg_elo_change,
                              'lastMatchAt',   s.last_match_at))
                   FROM (SELECT g.code AS game_code, st.*
                         FROM flux.v_player_statistics st
                         JOIN flux.games g ON g.id = st.game_id
                         WHERE st.user_id = p_user_id) s), '{}'::jsonb))
    FROM flux.v_player_profile p
    WHERE p.user_id = p_user_id;
$$;

COMMENT ON FUNCTION flux_api.fn_user_get(bigint)
    IS 'Профиль игрока с рейтингами и статистикой (jsonb)';

-- Список игроков для админ-панели и поиска.
-- p_search — подстрока ника/логина (NULL — все).
CREATE OR REPLACE FUNCTION flux_api.fn_user_list(p_search text DEFAULT NULL,
                                                 p_limit integer DEFAULT 100,
                                                 p_offset integer DEFAULT 0)
RETURNS TABLE (user_id bigint,
               login text,
               nickname text,
               email text,
               role_code text,
               is_banned boolean,
               elo_cs2 integer,
               elo_chess integer,
               matches_played bigint,
               last_match_at timestamptz,
               created_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT u.id,
           u.login::text,
           u.nickname::text,
           u.email::text,
           r.code::text,
           u.is_banned,
           COALESCE(rc.elo, 1000)::integer                       AS elo_cs2,
           COALESCE(rh.elo, 1000)::integer                       AS elo_chess,
           (COALESCE(rc.matches_played, 0) +
            COALESCE(rh.matches_played, 0))::bigint              AS matches_played,
           greatest(rc.updated_at, rh.updated_at)                AS last_match_at,
           u.created_at
    FROM flux.users u
    JOIN flux.roles r ON r.id = u.role_id
    LEFT JOIN flux.player_ratings rc
           ON rc.user_id = u.id
          AND rc.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'cs2')
    LEFT JOIN flux.player_ratings rh
           ON rh.user_id = u.id
          AND rh.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'chess')
    WHERE p_search IS NULL
       OR u.nickname ILIKE '%' || p_search || '%'
       OR u.login    ILIKE '%' || p_search || '%'
    ORDER BY u.nickname
    LIMIT p_limit OFFSET p_offset;
$$;

COMMENT ON FUNCTION flux_api.fn_user_list(text, integer, integer)
    IS 'Список игроков с рейтингами (админ-панель, поиск)';

-- Поиск игрока по части ника (использует триграммный индекс).
-- p_viewer_id — кто ищет: нужен, чтобы отметить уже добавленных друзей.
CREATE OR REPLACE FUNCTION flux_api.fn_user_search(p_query text,
                                                   p_viewer_id bigint DEFAULT NULL,
                                                   p_limit integer DEFAULT 20)
RETURNS TABLE (user_id bigint,
               nickname text,
               elo_cs2 integer,
               elo_chess integer,
               is_banned boolean,
               is_friend boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT u.id,
           u.nickname::text,
           COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                     JOIN flux.games g ON g.id = pr.game_id
                     WHERE pr.user_id = u.id AND g.code = 'cs2'), 1000)::integer,
           COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                     JOIN flux.games g ON g.id = pr.game_id
                     WHERE pr.user_id = u.id AND g.code = 'chess'), 1000)::integer,
           u.is_banned,
           EXISTS (SELECT 1 FROM flux.friendships f
                   WHERE f.user_a_id = least(u.id, p_viewer_id)
                     AND f.user_b_id = greatest(u.id, p_viewer_id))
    FROM flux.users u
    WHERE u.id <> COALESCE(p_viewer_id, 0)
      AND u.nickname ILIKE '%' || p_query || '%'
    ORDER BY u.nickname
    LIMIT p_limit;
$$;

COMMENT ON FUNCTION flux_api.fn_user_search(text, bigint, integer)
    IS 'Поиск игроков по части ника (триграммный индекс)';

-- Лидерборд по дисциплине с уровнями игроков.
CREATE OR REPLACE FUNCTION flux_api.fn_leaderboard(p_game_code text DEFAULT NULL,
                                                   p_limit integer DEFAULT 100)
RETURNS TABLE (rank integer,
               user_id bigint,
               nickname text,
               elo integer,
               level smallint,
               matches_played integer,
               wins integer,
               losses integer,
               draws integer,
               win_rate numeric)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT v.rank::integer,
           v.user_id,
           v.nickname::text,
           v.elo::integer,
           flux_api.fn_elo_level(v.elo),
           v.matches_played,
           v.wins,
           v.losses,
           v.draws,
           v.win_rate
    FROM flux.v_leaderboard v
    WHERE p_game_code IS NULL OR v.game_code = p_game_code
    ORDER BY v.game_id, v.rank
    LIMIT p_limit;
$$;

COMMENT ON FUNCTION flux_api.fn_leaderboard(text, integer)
    IS 'Топ игроков по рейтингу для указанной дисциплины';

-- Агрегированная статистика игрока по дисциплинам.
CREATE OR REPLACE FUNCTION flux_api.fn_player_statistics(p_user_id bigint)
RETURNS TABLE (game_code text,
               matches_played bigint,
               wins bigint,
               losses bigint,
               draws bigint,
               total_kills bigint,
               total_deaths bigint,
               kd_ratio numeric,
               avg_adr numeric,
               avg_hltv_rating numeric,
               avg_elo_change numeric,
               first_match_at timestamptz,
               last_match_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT g.code::text, s.matches_played, s.wins, s.losses, s.draws,
           s.total_kills, s.total_deaths, s.kd_ratio, s.avg_adr,
           s.avg_hltv_rating, s.avg_elo_change, s.first_match_at, s.last_match_at
    FROM flux.v_player_statistics s
    JOIN flux.games g ON g.id = s.game_id
    WHERE s.user_id = p_user_id
    ORDER BY g.code;
$$;

COMMENT ON FUNCTION flux_api.fn_player_statistics(bigint)
    IS 'Победы/поражения/ничьи, K/D и средние показатели игрока';

-- Последние матчи игрока (история со статистикой).
-- Клиент агрегирует эти строки для блока «последние 30 игр» и графика K/D,
-- поэтому сюда включены все личные показатели (включая шахматные метрики).
DROP FUNCTION IF EXISTS flux_api.fn_player_recent_matches(bigint, integer, text);

CREATE FUNCTION flux_api.fn_player_recent_matches(p_user_id bigint,
                                                  p_limit integer DEFAULT 50,
                                                  p_game_code text DEFAULT NULL)
RETURNS TABLE (match_id bigint,
               game_code text,
               match_date timestamptz,
               is_draw boolean,
               is_winner boolean,
               team smallint,
               kills integer,
               deaths integer,
               assists integer,
               headshots integer,
               adr numeric,
               hltv_rating numeric,
               move_count integer,
               good_moves integer,
               brilliant_moves integer,
               inaccuracies integer,
               mistakes integer,
               blunders integer,
               elo_before integer,
               elo_after integer,
               elo_change integer,
               result_details jsonb)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT m.id,
           g.code::text,
           m.match_date,
           m.is_draw,
           mp.is_winner,
           mp.team,
           mp.kills, mp.deaths, mp.assists, mp.headshots,
           mp.adr, mp.hltv_rating,
           mp.move_count, mp.good_moves, mp.brilliant_moves,
           mp.inaccuracies, mp.mistakes, mp.blunders,
           mp.elo_before::integer, mp.elo_after::integer, mp.elo_change,
           m.result_details
    FROM flux.match_players mp
    JOIN flux.matches m ON m.id = mp.match_id
    JOIN flux.games g ON g.id = m.game_id
    WHERE mp.user_id = p_user_id
      AND (p_game_code IS NULL OR g.code = p_game_code)
    ORDER BY m.match_date DESC, m.id DESC
    LIMIT p_limit;
$$;

COMMENT ON FUNCTION flux_api.fn_player_recent_matches(bigint, integer, text)
    IS 'История матчей игрока с личной статистикой (CS2 и шахматы)';

-- История рейтинга для графика в профиле (по возрастанию даты).
CREATE OR REPLACE FUNCTION flux_api.fn_player_elo_history(p_user_id bigint,
                                                          p_game_code text,
                                                          p_limit integer DEFAULT 30)
RETURNS TABLE (match_id bigint, match_date timestamptz, elo integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT t.match_id, t.match_date, t.elo_after
    FROM (SELECT mp.match_id, m.match_date, mp.elo_after
          FROM flux.match_players mp
          JOIN flux.matches m ON m.id = mp.match_id
          JOIN flux.games g ON g.id = m.game_id
          WHERE mp.user_id = p_user_id AND g.code = p_game_code
          ORDER BY m.match_date DESC, m.id DESC
          LIMIT p_limit) t
    ORDER BY t.match_date, t.match_id;
$$;

COMMENT ON FUNCTION flux_api.fn_player_elo_history(bigint, text, integer)
    IS 'Точки для графика изменения рейтинга';

-- Аватар игрока (bytea), возвращается отдельно, чтобы не грузить его в списках.
CREATE OR REPLACE FUNCTION flux_api.fn_user_avatar(p_user_id bigint)
RETURNS bytea
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT u.avatar FROM flux.users u WHERE u.id = p_user_id;
$$;

COMMENT ON FUNCTION flux_api.fn_user_avatar(bigint) IS 'Двоичные данные аватара игрока';

-- =====================================================================
--  Часть 5. МАТЧИ
-- =====================================================================

-- Список матчей (история, админ-панель). Счёт берётся из jsonb-деталей.
CREATE OR REPLACE FUNCTION flux_api.fn_match_list(p_game_code text DEFAULT NULL,
                                                  p_limit integer DEFAULT 50,
                                                  p_offset integer DEFAULT 0)
RETURNS TABLE (match_id bigint,
               game_code text,
               match_date timestamptz,
               is_draw boolean,
               winner_id bigint,
               winner_nickname text,
               score text,
               players_count integer,
               result_details jsonb)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT m.id,
           g.code::text,
           m.match_date,
           m.is_draw,
           m.winner_id,
           w.nickname::text,
           CASE WHEN g.code = 'cs2'
                THEN COALESCE(m.result_details ->> 'ScoreTeam1', '?') || ' : ' ||
                     COALESCE(m.result_details ->> 'ScoreTeam2', '?')
                ELSE COALESCE(m.result_details ->> 'Result', '')
           END,
           (SELECT count(*)::integer FROM flux.match_players mp WHERE mp.match_id = m.id),
           m.result_details
    FROM flux.matches m
    JOIN flux.games g ON g.id = m.game_id
    LEFT JOIN flux.users w ON w.id = m.winner_id
    WHERE p_game_code IS NULL OR g.code = p_game_code
    ORDER BY m.match_date DESC, m.id DESC
    LIMIT p_limit OFFSET p_offset;
$$;

COMMENT ON FUNCTION flux_api.fn_match_list(text, integer, integer)
    IS 'История матчей с кратким счётом';

-- Детали матча: счёт игроков, рейтинги до/после, JSON-детали.
CREATE OR REPLACE FUNCTION flux_api.fn_match_details(p_match_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT to_jsonb(v) FROM flux.v_match_details v WHERE v.match_id = p_match_id;
$$;

COMMENT ON FUNCTION flux_api.fn_match_details(bigint)
    IS 'Детали матча одним JSON-документом (состав + статистика)';

-- =====================================================================
--  Часть 6. ОЧЕРЕДЬ И ПОДБОР СОПЕРНИКОВ
-- =====================================================================

-- Кто стоит в очереди указанной дисциплины.
CREATE OR REPLACE FUNCTION flux_api.fn_queue_list(p_game_code text)
RETURNS TABLE (queue_id bigint,
               user_id bigint,
               nickname text,
               elo_at_queue integer,
               waiting_seconds integer,
               created_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT q.queue_id, q.user_id, q.nickname::text, q.elo_at_queue::integer,
           q.waiting_seconds, q.created_at
    FROM flux.v_active_queue q
    WHERE q.game_code = p_game_code
    ORDER BY q.created_at;
$$;

COMMENT ON FUNCTION flux_api.fn_queue_list(text) IS 'Активная очередь дисциплины';

-- Подбор соперников: игроки в очереди той же дисциплины с рейтингом
-- в окне ±p_elo_window, кроме самого игрока, отсортированные по близости.
-- Именно эту функцию вызывает таймер матчмейкинга приложения.
CREATE OR REPLACE FUNCTION flux_api.fn_queue_candidates(p_user_id bigint,
                                                        p_game_code text,
                                                        p_elo_window integer DEFAULT 200,
                                                        p_limit integer DEFAULT 9)
RETURNS TABLE (user_id bigint,
               nickname text,
               elo integer,
               elo_diff integer,
               waiting_seconds integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    WITH me AS (
        SELECT q.elo_at_queue AS elo
        FROM flux.queue_entries q
        JOIN flux.games g ON g.id = q.game_id
        WHERE q.user_id = p_user_id AND g.code = p_game_code
    )
    SELECT q.user_id, u.nickname::text, q.elo_at_queue::integer,
           abs(q.elo_at_queue - me.elo)::integer,
           extract(epoch FROM now() - q.created_at)::integer
    FROM flux.queue_entries q
    JOIN flux.games g ON g.id = q.game_id
    JOIN flux.users u ON u.id = q.user_id
    CROSS JOIN me
    WHERE g.code = p_game_code
      AND q.user_id <> p_user_id
      AND NOT u.is_banned
      AND abs(q.elo_at_queue - me.elo) <= p_elo_window
    ORDER BY abs(q.elo_at_queue - me.elo), q.created_at
    LIMIT p_limit;
$$;

COMMENT ON FUNCTION flux_api.fn_queue_candidates(bigint, text, integer, integer)
    IS 'Кандидаты на матч в окне рейтинга (матчмейкинг)';

-- =====================================================================
--  Часть 7. ЛОББИ И ПРИГЛАШЕНИЯ
-- =====================================================================

-- Состояние конкретного лобби одним JSON-документом.
CREATE OR REPLACE FUNCTION flux_api.fn_lobby_state(p_lobby_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT to_jsonb(v) FROM flux.v_lobby_state v WHERE v.lobby_id = p_lobby_id;
$$;

COMMENT ON FUNCTION flux_api.fn_lobby_state(bigint)
    IS 'Состав лобби, свободные слоты, состояние резервирования (jsonb)';

-- Лобби, в котором состоит пользователь (NULL — не состоит ни в одном).
CREATE OR REPLACE FUNCTION flux_api.fn_lobby_of_user(p_user_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT to_jsonb(v)
    FROM flux.v_lobby_state v
    JOIN flux.lobby_members m ON m.lobby_id = v.lobby_id
    WHERE m.user_id = p_user_id;
$$;

COMMENT ON FUNCTION flux_api.fn_lobby_of_user(bigint)
    IS 'Текущее лобби игрока (одно, из-за уникального индекса)';

-- Открытые лобби дисциплины — для списка «присоединиться».
CREATE OR REPLACE FUNCTION flux_api.fn_lobbies_open(p_game_code text DEFAULT NULL)
RETURNS TABLE (lobby_id bigint,
               name text,
               game_code text,
               leader_nickname text,
               members_count integer,
               free_slots integer,
               status text,
               created_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT v.lobby_id, v.name::text, v.game_code, v.leader_nickname::text,
           v.members_count, v.free_slots, v.status::text, v.created_at
    FROM flux.v_lobby_state v
    WHERE v.status = 'open'
      AND (p_game_code IS NULL OR v.game_code = p_game_code)
      AND v.free_slots > 0
    ORDER BY v.created_at DESC;
$$;

COMMENT ON FUNCTION flux_api.fn_lobbies_open(text)
    IS 'Открытые лобби со свободными слотами';

-- Входящие приглашения игрока (не истёкшие, статус pending).
CREATE OR REPLACE FUNCTION flux_api.fn_incoming_invitations(p_user_id bigint)
RETURNS TABLE (invitation_id bigint,
               lobby_id bigint,
               from_user_id bigint,
               from_nickname text,
               game_code text,
               created_at timestamptz,
               expires_at timestamptz,
               seconds_left integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT i.id,
           i.lobby_id,
           i.from_user_id,
           u.nickname::text,
           g.code::text,
           i.created_at,
           i.expires_at,
           greatest(extract(epoch FROM i.expires_at - now())::integer, 0)
    FROM flux.lobby_invitations i
    JOIN flux.users u ON u.id = i.from_user_id
    JOIN flux.games g ON g.id = i.game_id
    WHERE i.to_user_id = p_user_id
      AND i.status = 'pending'
      AND i.expires_at > now()
    ORDER BY i.created_at DESC;
$$;

COMMENT ON FUNCTION flux_api.fn_incoming_invitations(bigint)
    IS 'Активные входящие приглашения в лобби';

-- Принятые приглашения, отправленные пользователем (лидер видит ответ).
CREATE OR REPLACE FUNCTION flux_api.fn_accepted_invitations(p_user_id bigint)
RETURNS TABLE (invitation_id bigint,
               lobby_id bigint,
               to_user_id bigint,
               to_nickname text,
               responded_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT i.id, i.lobby_id, i.to_user_id, u.nickname::text, i.responded_at
    FROM flux.lobby_invitations i
    JOIN flux.users u ON u.id = i.to_user_id
    WHERE i.from_user_id = p_user_id
      AND i.status = 'accepted'
    ORDER BY i.responded_at DESC;
$$;

COMMENT ON FUNCTION flux_api.fn_accepted_invitations(bigint)
    IS 'Принятые приглашения отправителя (для добавления в лобби)';

-- =====================================================================
--  Часть 8. ДРУЗЬЯ
-- =====================================================================

-- Список друзей (дружба хранится канонически, поэтому ищем с двух сторон).
CREATE OR REPLACE FUNCTION flux_api.fn_friends(p_user_id bigint)
RETURNS TABLE (user_id bigint,
               nickname text,
               elo_cs2 integer,
               elo_chess integer,
               is_online boolean,
               friends_since timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT u.id,
           u.nickname::text,
           COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                     JOIN flux.games g ON g.id = pr.game_id
                     WHERE pr.user_id = u.id AND g.code = 'cs2'), 1000)::integer,
           COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                     JOIN flux.games g ON g.id = pr.game_id
                     WHERE pr.user_id = u.id AND g.code = 'chess'), 1000)::integer,
           -- «онлайн» = стоит в очереди или в лобби
           (EXISTS (SELECT 1 FROM flux.queue_entries q WHERE q.user_id = u.id)
            OR EXISTS (SELECT 1 FROM flux.lobby_members m WHERE m.user_id = u.id)),
           f.created_at
    FROM flux.friendships f
    JOIN flux.users u
      ON u.id = CASE WHEN f.user_a_id = p_user_id THEN f.user_b_id ELSE f.user_a_id END
    WHERE f.user_a_id = p_user_id OR f.user_b_id = p_user_id
    ORDER BY u.nickname;
$$;

COMMENT ON FUNCTION flux_api.fn_friends(bigint) IS 'Список друзей игрока';

-- Входящие заявки в друзья.
CREATE OR REPLACE FUNCTION flux_api.fn_incoming_friend_requests(p_user_id bigint)
RETURNS TABLE (request_id bigint,
               from_user_id bigint,
               from_nickname text,
               from_elo_cs2 integer,
               created_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT r.id, r.from_user_id, u.nickname::text,
           COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                     JOIN flux.games g ON g.id = pr.game_id
                     WHERE pr.user_id = u.id AND g.code = 'cs2'), 1000)::integer,
           r.created_at
    FROM flux.friend_requests r
    JOIN flux.users u ON u.id = r.from_user_id
    WHERE r.to_user_id = p_user_id AND r.status = 'pending'
    ORDER BY r.created_at DESC;
$$;

COMMENT ON FUNCTION flux_api.fn_incoming_friend_requests(bigint)
    IS 'Входящие заявки в друзья';

-- =====================================================================
--  Часть 9. ПРЕДЛОЖЕНИЯ МАТЧА (ОКНО ГОТОВНОСТИ)
-- =====================================================================

-- Состояние предложения: статусы всех игроков и итоговое решение.
CREATE OR REPLACE FUNCTION flux_api.fn_proposal_state(p_proposal_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT jsonb_build_object(
        'proposalId', p.id,
        'gameCode',   g.code,
        'status',     p.status,
        'proposal',   p.proposal,
        'expiresAt',  p.expires_at,
        'expired',    (p.status = 'pending' AND p.expires_at <= now()),
        'matchId',    (SELECT m.id FROM flux.matches m WHERE m.proposal_id = p.id
                       ORDER BY m.id DESC LIMIT 1),
        'acks', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                       'userId',   a.user_id,
                       'nickname', u.nickname,
                       'isBot',    a.is_bot,
                       'status',   a.status,
                       'respondedAt', a.responded_at) ORDER BY a.user_id)
            FROM flux.match_acks a
            JOIN flux.users u ON u.id = a.user_id
            WHERE a.proposal_id = p.id), '[]'::jsonb),
        'pendingCount', (SELECT count(*) FROM flux.match_acks a
                         WHERE a.proposal_id = p.id AND a.status = 'pending'),
        'acceptedCount', (SELECT count(*) FROM flux.match_acks a
                          WHERE a.proposal_id = p.id AND a.status = 'accepted'))
    FROM flux.match_proposals p
    JOIN flux.games g ON g.id = p.game_id
    WHERE p.id = p_proposal_id;
$$;

COMMENT ON FUNCTION flux_api.fn_proposal_state(bigint)
    IS 'Статус предложения матча и ответы всех игроков (jsonb)';

-- Актуальное предложение, в котором игрок ещё не ответил.
CREATE OR REPLACE FUNCTION flux_api.fn_pending_proposal_for_user(p_user_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT flux_api.fn_proposal_state(a.proposal_id)
    FROM flux.match_acks a
    JOIN flux.match_proposals p ON p.id = a.proposal_id
    WHERE a.user_id = p_user_id
      AND a.status = 'pending'
      AND p.status = 'pending'
      AND p.expires_at > now()
    ORDER BY p.created_at DESC
    LIMIT 1;
$$;

COMMENT ON FUNCTION flux_api.fn_pending_proposal_for_user(bigint)
    IS 'Предложение, ожидающее ответа игрока (для всплывающего окна готовности)';

-- =====================================================================
--  Часть 10. ТУРНИРЫ
-- =====================================================================

-- Список турниров с составом участников.
CREATE OR REPLACE FUNCTION flux_api.fn_tournament_list(p_status text DEFAULT NULL)
RETURNS TABLE (tournament_id bigint,
               name text,
               game_code text,
               status text,
               max_players smallint,
               participants_count integer,
               slots_left integer,
               creator_nickname text,
               winner_nickname text,
               end_time timestamptz,
               finished_at timestamptz,
               participants jsonb)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT v.id, v.name::text, v.game_code, v.status::text, v.max_players,
           v.participants_count, v.slots_left,
           v.creator_nickname::text, v.winner_nickname::text,
           v.end_time, v.finished_at, v.participants
    FROM flux.v_tournament_list v
    WHERE p_status IS NULL OR v.status::text = p_status
    ORDER BY v.created_at DESC;
$$;

COMMENT ON FUNCTION flux_api.fn_tournament_list(text)
    IS 'Турниры с составом участников (jsonb)';

-- Один турнир.
CREATE OR REPLACE FUNCTION flux_api.fn_tournament_get(p_tournament_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT to_jsonb(v) FROM flux.v_tournament_list v WHERE v.id = p_tournament_id;
$$;

COMMENT ON FUNCTION flux_api.fn_tournament_get(bigint)
    IS 'Данные турнира в виде JSON-документа';

-- =====================================================================
--  Часть 11. АДМИНИСТРАТИВНАЯ АНАЛИТИКА И АУДИТ
-- =====================================================================

-- Сводка для главной страницы администратора.
CREATE OR REPLACE FUNCTION flux_api.fn_admin_dashboard()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT jsonb_build_object(
        'users',        (SELECT count(*) FROM flux.users),
        'players',      (SELECT count(*) FROM flux.users u WHERE u.role_id = 3),
        'banned',       (SELECT count(*) FROM flux.users u WHERE u.is_banned),
        'matches',      (SELECT count(*) FROM flux.matches),
        'matchesToday', (SELECT count(*) FROM flux.matches m
                         WHERE m.match_date >= date_trunc('day', now())),
        'matchPlayers', (SELECT count(*) FROM flux.match_players),
        'tournaments',  (SELECT count(*) FROM flux.tournaments),
        'lobbiesOpen',  (SELECT count(*) FROM flux.lobbies l WHERE l.status = 'open'),
        'queueSize',    (SELECT count(*) FROM flux.queue_entries),
        'avgEloCs2',    (SELECT round(avg(pr.elo), 1) FROM flux.player_ratings pr
                         WHERE pr.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'cs2')),
        'avgEloChess',  (SELECT round(avg(pr.elo), 1) FROM flux.player_ratings pr
                         WHERE pr.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'chess')),
        'dbSizeBytes',  pg_database_size(current_database()));
$$;

COMMENT ON FUNCTION flux_api.fn_admin_dashboard()
    IS 'Сводные показатели платформы для админ-панели';

-- Журнал аудита (только для администраторов — проверка внутри).
CREATE OR REPLACE FUNCTION flux_api.fn_audit_log(p_actor_id bigint,
                                                 p_limit integer DEFAULT 100)
RETURNS TABLE (id bigint,
               table_name text,
               operation char(1),
               row_pk text,
               old_data jsonb,
               new_data jsonb,
               changed_by bigint,
               client_addr inet,
               changed_at timestamptz)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, flux_audit, public, pg_catalog
AS $$
BEGIN
    PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'просмотр журнала аудита');
    RETURN QUERY
        SELECT a.id, a.table_name, a.operation, a.row_pk, a.old_data, a.new_data,
               a.changed_by, a.client_addr, a.changed_at
        FROM flux_audit.audit_log a
        ORDER BY a.changed_at DESC, a.id DESC
        LIMIT p_limit;
END;
$$;

COMMENT ON FUNCTION flux_api.fn_audit_log(bigint, integer)
    IS 'Журнал изменений данных (доступ — администратор и выше)';
