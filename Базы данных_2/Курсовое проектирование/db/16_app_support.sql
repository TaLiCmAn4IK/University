-- =====================================================================
--  Файл 16_app_support.sql
--  Назначение: объекты, понадобившиеся при переносе приложения Flux
--              на PostgreSQL. Выделены в отдельный файл, чтобы его можно
--              было применить к уже развёрнутой базе, не пересоздавая её.
--
--  Что добавлено:
--    * таблица лока матчмейкера (заменяет прежнюю MatchmakerLocks);
--    * функции выборки очереди и пула игроков для матчмейкинга;
--    * функции работы с предложениями матча со стороны клиента;
--    * вспомогательные функции (пользователи по списку id, размер очереди).
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 16: объекты, добавленные при портировании приложения ==='

-- ---------------------------------------------------------------------
-- 1. Лок матчмейкера.
-- В сети может работать несколько экземпляров приложения; матчи должен
-- формировать только один из них. Лок — строка с фиксированным id = 1:
-- владелец продлевает expires_at, при падении клиента лок истекает сам.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS flux.matchmaker_locks (
    id          smallint    NOT NULL,
    owner_token uuid        NOT NULL,
    acquired_at timestamptz NOT NULL DEFAULT now(),
    expires_at  timestamptz NOT NULL,
    CONSTRAINT pk_matchmaker_locks PRIMARY KEY (id),
    CONSTRAINT ck_matchmaker_locks_single CHECK (id = 1)
);

COMMENT ON TABLE flux.matchmaker_locks
    IS 'Эксклюзивный лок формирования матчей (единственная строка id = 1)';

INSERT INTO flux.matchmaker_locks (id, owner_token, acquired_at, expires_at)
VALUES (1, gen_random_uuid(), now() - interval '1 day', now() - interval '1 day')
ON CONFLICT (id) DO NOTHING;

-- Захват или продление лока. Возвращает true, если лок принадлежит
-- переданному токену (только такой клиент имеет право формировать матчи).
CREATE OR REPLACE FUNCTION flux_api.fn_matchmaker_acquire(p_token uuid,
                                                          p_ttl_seconds integer DEFAULT 5)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_ok boolean;
BEGIN
    UPDATE flux.matchmaker_locks l
    SET owner_token = p_token,
        acquired_at = CASE WHEN l.owner_token = p_token THEN l.acquired_at ELSE now() END,
        expires_at  = now() + make_interval(secs => p_ttl_seconds)
    WHERE l.id = 1
      AND (l.owner_token = p_token OR l.expires_at < now())
    RETURNING true INTO v_ok;

    RETURN COALESCE(v_ok, false);
END;
$$;

COMMENT ON FUNCTION flux_api.fn_matchmaker_acquire(uuid, integer)
    IS 'Захват/продление лока матчмейкера с TTL';

-- Добровольное освобождение лока (при корректном завершении).
DROP ROUTINE IF EXISTS flux_api.sp_matchmaker_release(uuid);

CREATE OR REPLACE PROCEDURE flux_api.sp_matchmaker_release(p_token uuid)
LANGUAGE sql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    UPDATE flux.matchmaker_locks
    SET expires_at = now() - interval '1 second'
    WHERE id = 1 AND owner_token = p_token;
$$;

COMMENT ON PROCEDURE flux_api.sp_matchmaker_release(uuid)
    IS 'Освобождение лока матчмейкера';

-- ---------------------------------------------------------------------
-- 2. Очередь и пул игроков для матчмейкинга.
-- ---------------------------------------------------------------------

-- Полное содержимое очереди дисциплины (в порядке постановки).
CREATE OR REPLACE FUNCTION flux_api.fn_queue_online(p_game_code text)
RETURNS TABLE (queue_id    bigint,
               user_id     bigint,
               nickname    text,
               login       text,
               role_code   text,
               is_banned   boolean,
               elo         integer,
               created_at  timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT q.id,
           q.user_id,
           u.nickname::text,
           u.login::text,
           r.code::text,
           u.is_banned,
           q.elo_at_queue::integer,
           q.created_at
    FROM flux.queue_entries q
    JOIN flux.games g ON g.id = q.game_id
    JOIN flux.users u ON u.id = q.user_id
    JOIN flux.roles r ON r.id = u.role_id
    WHERE g.code = p_game_code
    ORDER BY q.created_at;
$$;

COMMENT ON FUNCTION flux_api.fn_queue_online(text)
    IS 'Очередь дисциплины с данными игроков (для матчмейкера)';

-- Пул игроков, которых можно добирать в матч (боты-соперники).
CREATE OR REPLACE FUNCTION flux_api.fn_player_pool(p_game_code text)
RETURNS TABLE (user_id   bigint,
               nickname  text,
               login     text,
               is_banned boolean,
               elo       integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT u.id,
           u.nickname::text,
           u.login::text,
           u.is_banned,
           COALESCE(pr.elo, 1000)::integer
    FROM flux.users u
    JOIN flux.roles r ON r.id = u.role_id
    JOIN flux.games g ON g.code = p_game_code
    LEFT JOIN flux.player_ratings pr ON pr.user_id = u.id AND pr.game_id = g.id
    WHERE r.code = 'player' AND NOT u.is_banned;
$$;

COMMENT ON FUNCTION flux_api.fn_player_pool(text)
    IS 'Игроки, доступные для автодобора в матч';

-- Постановка в очередь нескольких игроков одной «пачкой» (лобби).
-- Все записи получают одинаковое created_at, чтобы матчмейкер
-- мог распознать участников одного лобби.
CREATE OR REPLACE FUNCTION flux_api.sp_queue_join_many(p_user_ids bigint[],
                                                       p_game_code text)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_id smallint;
    v_uid     bigint;
    v_count   integer := 0;
    v_now     timestamptz := now();
BEGIN
    SELECT g.id INTO v_game_id FROM flux.games g WHERE g.code = p_game_code;
    IF v_game_id IS NULL THEN
        RAISE EXCEPTION 'Неизвестная дисциплина: %', p_game_code USING ERRCODE = '22023';
    END IF;

    FOREACH v_uid IN ARRAY p_user_ids
    LOOP
        INSERT INTO flux.queue_entries (user_id, game_id, elo_at_queue, created_at)
        SELECT v_uid, v_game_id,
               COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                         WHERE pr.user_id = v_uid AND pr.game_id = v_game_id), 1000),
               v_now
        WHERE NOT EXISTS (SELECT 1 FROM flux.queue_entries q WHERE q.user_id = v_uid)
        ON CONFLICT (user_id, game_id) DO UPDATE
            SET elo_at_queue = EXCLUDED.elo_at_queue,
                created_at   = EXCLUDED.created_at;
        v_count := v_count + 1;
    END LOOP;

    RETURN v_count;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_queue_join_many(bigint[], text)
    IS 'Постановка группы игроков в очередь с общим временем постановки';

CREATE OR REPLACE FUNCTION flux_api.fn_queue_size(p_game_code text)
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT count(*)::integer
    FROM flux.queue_entries q
    JOIN flux.games g ON g.id = q.game_id
    WHERE g.code = p_game_code;
$$;

COMMENT ON FUNCTION flux_api.fn_queue_size(text) IS 'Размер очереди дисциплины';

CREATE OR REPLACE FUNCTION flux_api.fn_is_in_queue(p_user_id bigint)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT EXISTS (SELECT 1 FROM flux.queue_entries q WHERE q.user_id = p_user_id);
$$;

COMMENT ON FUNCTION flux_api.fn_is_in_queue(bigint) IS 'Стоит ли игрок в очереди';

-- ---------------------------------------------------------------------
-- 3. Пользователи по списку идентификаторов.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION flux_api.fn_users_by_ids(p_ids bigint[])
RETURNS TABLE (user_id    bigint,
               login      text,
               nickname   text,
               email      text,
               role_code  text,
               is_banned  boolean,
               has_avatar boolean,
               elo_cs2    integer,
               elo_chess  integer,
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
           u.avatar IS NOT NULL,
           COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                     JOIN flux.games g ON g.id = pr.game_id
                     WHERE pr.user_id = u.id AND g.code = 'cs2'), 1000)::integer,
           COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                     JOIN flux.games g ON g.id = pr.game_id
                     WHERE pr.user_id = u.id AND g.code = 'chess'), 1000)::integer,
           u.created_at
    FROM flux.users u
    JOIN flux.roles r ON r.id = u.role_id
    WHERE u.id = ANY (p_ids);
$$;

COMMENT ON FUNCTION flux_api.fn_users_by_ids(bigint[])
    IS 'Данные пользователей по массиву идентификаторов';

-- ---------------------------------------------------------------------
-- 4. Предложения матча со стороны клиента.
-- ---------------------------------------------------------------------

-- Все актуальные предложения, в которых участвует игрок.
-- Используется клиентом для опроса прогресса окна готовности.
CREATE OR REPLACE FUNCTION flux_api.fn_proposals_for_user(p_user_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT COALESCE(jsonb_agg(flux_api.fn_proposal_state(p.id)), '[]'::jsonb)
    FROM (SELECT DISTINCT a.proposal_id AS id
          FROM flux.match_acks a
          JOIN flux.match_proposals p ON p.id = a.proposal_id
          WHERE a.user_id = p_user_id
            AND p.status IN ('pending', 'accepted', 'declined')
            AND p.created_at > now() - interval '30 minutes'
          ORDER BY 1) p;
$$;

COMMENT ON FUNCTION flux_api.fn_proposals_for_user(bigint)
    IS 'Актуальные предложения матча игрока (массив jsonb)';

-- Удаление завершённых/устаревших предложений (очистка окна готовности).
CREATE OR REPLACE FUNCTION flux_api.sp_proposals_cleanup(p_age_seconds integer DEFAULT 90)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_count integer;
BEGIN
    DELETE FROM flux.match_proposals p
    WHERE p.status <> 'pending'
      AND p.created_at < now() - make_interval(secs => p_age_seconds);
    GET DIAGNOSTICS v_count = ROW_COUNT;
    RETURN v_count;
END;
$$;

COMMENT ON FUNCTION flux_api.sp_proposals_cleanup(integer)
    IS 'Удаление завершённых предложений старше указанного возраста';

-- Матч, созданный по предложению (для перехода к экрану результата).
CREATE OR REPLACE FUNCTION flux_api.fn_match_id_by_proposal(p_proposal_id bigint)
RETURNS bigint
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT m.id FROM flux.matches m WHERE m.proposal_id = p_proposal_id
    ORDER BY m.id DESC LIMIT 1;
$$;

COMMENT ON FUNCTION flux_api.fn_match_id_by_proposal(bigint)
    IS 'Идентификатор матча, созданного по предложению';

-- ---------------------------------------------------------------------
-- 5. Матч и его счёт (плоские выборки для клиента).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION flux_api.fn_match_get(p_match_id bigint)
RETURNS TABLE (match_id bigint, game_code text, match_date timestamptz,
               is_draw boolean, winner_id bigint, winner_nickname text,
               score text, players_count integer, result_details jsonb)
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
                ELSE COALESCE(m.result_details ->> 'Result', '') END,
           (SELECT count(*)::integer FROM flux.match_players mp WHERE mp.match_id = m.id),
           m.result_details
    FROM flux.matches m
    JOIN flux.games g ON g.id = m.game_id
    LEFT JOIN flux.users w ON w.id = m.winner_id
    WHERE m.id = p_match_id;
$$;

COMMENT ON FUNCTION flux_api.fn_match_get(bigint)
    IS 'Заголовок одного матча (те же столбцы, что у fn_match_list)';

CREATE OR REPLACE FUNCTION flux_api.fn_match_players(p_match_id bigint)
RETURNS TABLE (user_id bigint, nickname text, team smallint, is_winner boolean,
               kills integer, deaths integer, assists integer, headshots integer,
               adr numeric, hltv_rating numeric,
               elo_before integer, elo_after integer, elo_change integer,
               move_count integer, good_moves integer, brilliant_moves integer,
               inaccuracies integer, mistakes integer, blunders integer)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT mp.user_id,
           u.nickname::text,
           mp.team,
           mp.is_winner,
           mp.kills, mp.deaths, mp.assists, mp.headshots,
           mp.adr, mp.hltv_rating,
           mp.elo_before::integer, mp.elo_after::integer, mp.elo_change,
           mp.move_count, mp.good_moves, mp.brilliant_moves,
           mp.inaccuracies, mp.mistakes, mp.blunders
    FROM flux.match_players mp
    JOIN flux.users u ON u.id = mp.user_id
    WHERE mp.match_id = p_match_id
    ORDER BY mp.team, mp.kills DESC, u.nickname;
$$;

COMMENT ON FUNCTION flux_api.fn_match_players(bigint)
    IS 'Счёт игроков конкретного матча';

-- ---------------------------------------------------------------------
-- 6. Предложение матча: снимок и ответы игроков.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION flux_api.fn_proposal_snapshot(p_proposal_id bigint)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT p.proposal FROM flux.match_proposals p WHERE p.id = p_proposal_id;
$$;

COMMENT ON FUNCTION flux_api.fn_proposal_snapshot(bigint)
    IS 'JSON-снимок предложения матча (состав, карта, сервер)';

CREATE OR REPLACE FUNCTION flux_api.fn_proposal_acks(p_proposal_id bigint)
RETURNS TABLE (user_id bigint, nickname text, is_bot boolean,
               status text, responded_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT a.user_id, u.nickname::text, a.is_bot, a.status::text, a.responded_at
    FROM flux.match_acks a
    JOIN flux.users u ON u.id = a.user_id
    WHERE a.proposal_id = p_proposal_id
    ORDER BY a.user_id;
$$;

COMMENT ON FUNCTION flux_api.fn_proposal_acks(bigint)
    IS 'Ответы игроков на предложение матча';

-- ---------------------------------------------------------------------
-- 7. Лобби: плоская выборка состояния (для приложения).
-- Вызов представления инкапсулирован в функцию, чтобы приложение
-- обращалось только к объектам схемы flux_api.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION flux_api.fn_lobby_get(p_lobby_id bigint DEFAULT NULL,
                                                 p_user_id bigint DEFAULT NULL)
RETURNS TABLE (lobby_id bigint, name text, game_code text, status text,
               leader_id bigint, leader_nickname text, max_members smallint,
               members_count integer, free_slots integer,
               reserved_at timestamptz, reserved_until timestamptz, is_reserved boolean,
               members jsonb, pending_invitations jsonb, created_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT v.lobby_id, v.name::text, v.game_code, v.status::text,
           v.leader_id, v.leader_nickname::text, v.max_members,
           v.members_count, v.free_slots,
           v.reserved_at, v.reserved_until, v.is_reserved,
           v.members, v.pending_invitations, v.created_at
    FROM flux.v_lobby_state v
    WHERE (p_lobby_id IS NOT NULL AND v.lobby_id = p_lobby_id)
       OR (p_user_id IS NOT NULL AND EXISTS (
              SELECT 1 FROM flux.lobby_members m
              WHERE m.lobby_id = v.lobby_id AND m.user_id = p_user_id));
$$;

COMMENT ON FUNCTION flux_api.fn_lobby_get(bigint, bigint)
    IS 'Состояние лобби по id лобби или по участнику';

-- ---------------------------------------------------------------------
-- 8. Точечные выборки, нужные клиенту для ответа на приглашения
-- и заявки (процедуры ответа требуют идентификатор адресата).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION flux_api.fn_invitation_get(p_invitation_id bigint)
RETURNS TABLE (invitation_id bigint, lobby_id bigint, from_user_id bigint,
               to_user_id bigint, game_code text, status text,
               created_at timestamptz, expires_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT i.id, i.lobby_id, i.from_user_id, i.to_user_id,
           g.code::text, i.status::text, i.created_at, i.expires_at
    FROM flux.lobby_invitations i
    JOIN flux.games g ON g.id = i.game_id
    WHERE i.id = p_invitation_id;
$$;

COMMENT ON FUNCTION flux_api.fn_invitation_get(bigint)
    IS 'Приглашение в лобби по идентификатору';

CREATE OR REPLACE FUNCTION flux_api.fn_friend_request_get(p_request_id bigint)
RETURNS TABLE (request_id bigint, from_user_id bigint, to_user_id bigint,
               status text, created_at timestamptz)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    SELECT r.id, r.from_user_id, r.to_user_id, r.status::text, r.created_at
    FROM flux.friend_requests r
    WHERE r.id = p_request_id;
$$;

COMMENT ON FUNCTION flux_api.fn_friend_request_get(bigint)
    IS 'Заявка в друзья по идентификатору';

-- Обновление снимка предложения (идентификатор предложения известен
-- только после вставки, поэтому снимок дописывается отдельным вызовом).
DROP ROUTINE IF EXISTS flux_api.sp_proposal_set_snapshot(bigint, jsonb);

CREATE OR REPLACE PROCEDURE flux_api.sp_proposal_set_snapshot(p_proposal_id bigint,
                                                             p_snapshot jsonb)
LANGUAGE sql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    UPDATE flux.match_proposals
    SET proposal = COALESCE(p_snapshot, '{}'::jsonb)
    WHERE id = p_proposal_id;
$$;

COMMENT ON PROCEDURE flux_api.sp_proposal_set_snapshot(bigint, jsonb)
    IS 'Запись снимка состава в предложение матча';

-- Удаление предложения матча (клиент убирает отработавшее окно готовности).
DROP ROUTINE IF EXISTS flux_api.sp_proposal_delete(bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_proposal_delete(p_proposal_id bigint)
LANGUAGE sql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
    DELETE FROM flux.match_proposals p WHERE p.id = p_proposal_id;
$$;

COMMENT ON PROCEDURE flux_api.sp_proposal_delete(bigint)
    IS 'Удаление предложения матча вместе с ответами игроков';

-- ---------------------------------------------------------------------
-- 9. Закрытие лобби (расформирование группы).
-- ---------------------------------------------------------------------
DROP ROUTINE IF EXISTS flux_api.sp_lobby_close(bigint, bigint);

CREATE OR REPLACE PROCEDURE flux_api.sp_lobby_close(p_lobby_id bigint,
                                                   p_actor_id bigint DEFAULT NULL)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_leader bigint;
BEGIN
    SELECT l.leader_id INTO v_leader FROM flux.lobbies l WHERE l.id = p_lobby_id;
    IF v_leader IS NULL THEN
        RETURN;
    END IF;
    -- закрыть может лидер лобби или администратор
    IF p_actor_id IS NOT NULL AND p_actor_id <> v_leader THEN
        PERFORM flux_api.fn_assert_role(p_actor_id, 2, 'закрытие лобби');
    END IF;

    UPDATE flux.lobbies l
    SET status = 'closed', updated_at = now()
    WHERE l.id = p_lobby_id;

    DELETE FROM flux.lobby_members m WHERE m.lobby_id = p_lobby_id;
END;
$$;

COMMENT ON PROCEDURE flux_api.sp_lobby_close(bigint, bigint)
    IS 'Расформирование лобби (лидер или администратор)';

-- ---------------------------------------------------------------------
-- 6. Итоговые права на объекты схемы flux_api.
--
--    В PostgreSQL новым функциям и процедурам СУБД по умолчанию выдаёт
--    EXECUTE роли PUBLIC. Команда ALTER DEFAULT PRIVILEGES ... REVOKE
--    EXECUTE ON ROUTINES FROM PUBLIC (файлы 00 и 08) это встроенное
--    право НЕ снимает, поэтому после создания всех routine файлов
--    15 и 16 нужен явный отзыв. Иначе процедуры и функции, созданные
--    позже 08_security.sql, остаются вызываемыми от имени PUBLIC.
-- ---------------------------------------------------------------------
GRANT  EXECUTE ON ALL FUNCTIONS  IN SCHEMA flux_api
    TO flux_app, flux_player, flux_admin, flux_root_admin;
GRANT  EXECUTE ON ALL PROCEDURES IN SCHEMA flux_api
    TO flux_app, flux_player, flux_admin, flux_root_admin;
REVOKE EXECUTE ON ALL FUNCTIONS  IN SCHEMA flux_api FROM PUBLIC;
REVOKE EXECUTE ON ALL PROCEDURES IN SCHEMA flux_api FROM PUBLIC;

\echo '=== 16: готово ==='
