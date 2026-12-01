-- =====================================================================
--  Файл 04_views.sql
--  Назначение: представления (views) — «витрины» данных для приложения,
--              аналитики и отчётов. Представления инкапсулируют сложные
--              соединения и агрегаты, чтобы приложение не писало SQL само.
--
--  Все представления создаются в схеме flux и используются функциями
--  схемы flux_api (они объявлены SECURITY DEFINER, поэтому приложению
--  не нужны прямые права на таблицы).
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 04: представления ==='

-- ---------------------------------------------------------------------
-- 1. Лидерборд по всем дисциплинам.
--    Ранг считается оконной функцией row_number() с разбиением по игре.
--    Забаненные игроки в рейтинг не попадают.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW flux.v_leaderboard AS
SELECT r.game_id,
       g.code                                                        AS game_code,
       row_number() OVER (PARTITION BY r.game_id
                          ORDER BY r.elo DESC, r.wins DESC, r.user_id) AS rank,
       r.user_id,
       u.nickname,
       r.elo,
       r.peak_elo,
       r.matches_played,
       r.wins,
       r.losses,
       r.draws,
       CASE WHEN r.matches_played = 0 THEN 0
            ELSE round(100.0 * r.wins / r.matches_played, 1)
       END                                                           AS win_rate
FROM flux.player_ratings r
JOIN flux.users u ON u.id = r.user_id
JOIN flux.games g ON g.id = r.game_id
WHERE NOT u.is_banned;

COMMENT ON VIEW flux.v_leaderboard IS 'Лидерборд: место игрока (rank) по каждой дисциплине';

-- Отдельные представления по дисциплинам — удобны для отчётов и приложения.
CREATE OR REPLACE VIEW flux.v_leaderboard_cs2 AS
SELECT rank, user_id, nickname, elo, matches_played, wins, losses, draws, win_rate
FROM flux.v_leaderboard
WHERE game_code = 'cs2'
ORDER BY rank;

CREATE OR REPLACE VIEW flux.v_leaderboard_chess AS
SELECT rank, user_id, nickname, elo, matches_played, wins, losses, draws, win_rate
FROM flux.v_leaderboard
WHERE game_code = 'chess'
ORDER BY rank;

COMMENT ON VIEW flux.v_leaderboard_cs2   IS 'Лидерборд Counter-Strike 2 (топ по рейтингу)';
COMMENT ON VIEW flux.v_leaderboard_chess IS 'Лидерборд шахмат (топ по рейтингу)';

-- ---------------------------------------------------------------------
-- 2. Игровая статистика по каждому игроку и дисциплине:
--    количество матчей, победы/поражения/ничьи, K/D, средние ADR и рейтинг.
--    Именно эти данные показывает экран «Профиль» приложения.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW flux.v_player_statistics AS
SELECT mp.user_id,
       m.game_id,
       count(*)                                                      AS matches_played,
       count(*) FILTER (WHERE NOT m.is_draw AND mp.is_winner)         AS wins,
       count(*) FILTER (WHERE NOT m.is_draw AND NOT mp.is_winner)     AS losses,
       count(*) FILTER (WHERE m.is_draw)                              AS draws,
       sum(mp.kills)                                                 AS total_kills,
       sum(mp.deaths)                                                AS total_deaths,
       sum(mp.assists)                                               AS total_assists,
       round(avg(mp.kills), 2)                                       AS avg_kills,
       round(avg(mp.deaths), 2)                                      AS avg_deaths,
       round(sum(mp.kills)::numeric / NULLIF(sum(mp.deaths), 0), 2)   AS kd_ratio,
       round(avg(mp.adr), 2)                                         AS avg_adr,
       round(avg(mp.hltv_rating), 2)                                 AS avg_hltv_rating,
       round(avg(mp.elo_change), 1)                                  AS avg_elo_change,
       max(m.match_date)                                             AS last_match_at,
       min(m.match_date)                                             AS first_match_at
FROM flux.match_players mp
JOIN flux.matches m ON m.id = mp.match_id
GROUP BY mp.user_id, m.game_id;

COMMENT ON VIEW flux.v_player_statistics IS 'Агрегированная статистика игрока по дисциплинам (W/L/D, K/D, ADR)';

-- ---------------------------------------------------------------------
-- 3. Профиль игрока: учётная запись, роль и рейтинги по всем дисциплинам.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW flux.v_player_profile AS
SELECT u.id            AS user_id,
       u.login,
       u.nickname,
       u.email,
       r.code          AS role_code,
       r.title         AS role_title,
       u.is_banned,
       u.created_at,
       COALESCE(jsonb_object_agg(g.code,
                        jsonb_build_object('elo', pr.elo,
                                           'peak', pr.peak_elo,
                                           'matches', pr.matches_played,
                                           'wins', pr.wins,
                                           'losses', pr.losses,
                                           'draws', pr.draws))
                        FILTER (WHERE g.code IS NOT NULL), '{}'::jsonb) AS ratings
FROM flux.users u
JOIN flux.roles r ON r.id = u.role_id
LEFT JOIN flux.player_ratings pr ON pr.user_id = u.id
LEFT JOIN flux.games g ON g.id = pr.game_id
GROUP BY u.id, u.login, u.nickname, u.email, r.code, r.title, u.is_banned, u.created_at;

COMMENT ON VIEW flux.v_player_profile IS 'Профиль игрока: роль + рейтинги по дисциплинам в виде JSON-объекта';

-- ---------------------------------------------------------------------
-- 4. Детали матча: заголовок + состав со статистикой в одном JSON-документе.
--    Демонстрирует совместное использование реляционной модели и jsonb.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW flux.v_match_details AS
SELECT m.id                       AS match_id,
       m.game_id,
       g.code                     AS game_code,
       m.match_date,
       m.is_draw,
       m.winner_id,
       w.nickname                 AS winner_nickname,
       m.result_details,
       COALESCE((
           SELECT jsonb_agg(jsonb_build_object(
                      'userId',    mp.user_id,
                      'nickname',  u.nickname,
                      'team',      mp.team,
                      'isWinner',  mp.is_winner,
                      'kills',     mp.kills,
                      'deaths',    mp.deaths,
                      'assists',   mp.assists,
                      'headshots', mp.headshots,
                      'adr',       mp.adr,
                      'rating',    mp.hltv_rating,
                      'eloBefore', mp.elo_before,
                      'eloAfter',  mp.elo_after,
                      'eloChange', mp.elo_change)
                      ORDER BY mp.team, mp.kills DESC, u.nickname)
           FROM flux.match_players mp
           JOIN flux.users u ON u.id = mp.user_id
           WHERE mp.match_id = m.id), '[]'::jsonb) AS scoreboard
FROM flux.matches m
JOIN flux.games g ON g.id = m.game_id
LEFT JOIN flux.users w ON w.id = m.winner_id;

COMMENT ON VIEW flux.v_match_details IS 'Детали матча со счётом игроков в формате JSON';

-- ---------------------------------------------------------------------
-- 5. Турниры: состояние регистрации, число участников и свободных мест.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW flux.v_tournament_list AS
SELECT t.id,
       t.name,
       t.game_id,
       g.code                                       AS game_code,
       t.status,
       t.max_players,
       cnt.participants_count,
       greatest(t.max_players - cnt.participants_count, 0) AS slots_left,
       t.creator_id,
       cu.nickname                                  AS creator_nickname,
       t.winner_id,
       wu.nickname                                  AS winner_nickname,
       t.end_time,
       t.created_at,
       t.finished_at,
       -- состав турнира одним JSON-массивом (удобно отдавать в приложение)
       COALESCE((
           SELECT jsonb_agg(jsonb_build_object(
                      'userId',   p.user_id,
                      'nickname', u.nickname,
                      'place',    p.place,
                      'joinedAt', p.joined_at) ORDER BY p.joined_at)
           FROM flux.tournament_participants p
           JOIN flux.users u ON u.id = p.user_id
           WHERE p.tournament_id = t.id), '[]'::jsonb) AS participants,
       -- прогресс регистрации в процентах
       round(100.0 * cnt.participants_count / t.max_players, 1) AS fill_percent
FROM flux.tournaments t
JOIN flux.games g ON g.id = t.game_id
JOIN flux.users cu ON cu.id = t.creator_id
LEFT JOIN flux.users wu ON wu.id = t.winner_id
CROSS JOIN LATERAL (
    SELECT count(*)::int AS participants_count
    FROM flux.tournament_participants p
    WHERE p.tournament_id = t.id) cnt;

COMMENT ON VIEW flux.v_tournament_list IS 'Турниры с числом участников, свободными местами и составом в JSON';

-- ---------------------------------------------------------------------
-- 6. Игровые лобби: состав, свободные слоты, состояние резервирования.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW flux.v_lobby_state AS
SELECT l.id                                                                 AS lobby_id,
       l.name,
       l.game_id,
       g.code                                                               AS game_code,
       l.status,
       l.leader_id,
       lu.nickname                                                          AS leader_nickname,
       l.max_members,
       m.cnt                                                                AS members_count,
       greatest(l.max_members - m.cnt, 0)                                   AS free_slots,
       l.reserved_at,
       l.reserved_until,
       (l.status = 'reserved' AND l.reserved_until > now())                  AS is_reserved,
       COALESCE(m.members, '[]'::jsonb)                                     AS members,
       COALESCE(i.pending, '[]'::jsonb)                                     AS pending_invitations,
       l.created_at
FROM flux.lobbies l
JOIN flux.games g ON g.id = l.game_id
JOIN flux.users lu ON lu.id = l.leader_id
CROSS JOIN LATERAL (
    SELECT count(*)::int AS cnt,
           jsonb_agg(jsonb_build_object(
               'userId',   mb.user_id,
               'nickname', mu.nickname,
               'slot',     mb.slot,
               'joinedAt', mb.joined_at) ORDER BY mb.slot) AS members
    FROM flux.lobby_members mb
    JOIN flux.users mu ON mu.id = mb.user_id
    WHERE mb.lobby_id = l.id) m
CROSS JOIN LATERAL (
    SELECT jsonb_agg(jsonb_build_object(
               'invitationId', li.id,
               'userId',       li.to_user_id,
               'nickname',     tu.nickname,
               'expiresAt',    li.expires_at) ORDER BY li.created_at) AS pending
    FROM flux.lobby_invitations li
    JOIN flux.users tu ON tu.id = li.to_user_id
    WHERE li.lobby_id = l.id AND li.status = 'pending') i;

COMMENT ON VIEW flux.v_lobby_state IS 'Состояние лобби: состав, свободные слоты, резервирование под матч';

-- ---------------------------------------------------------------------
-- 7. Очередь матчмейкинга: кто и сколько ждёт.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW flux.v_active_queue AS
SELECT q.id                                    AS queue_id,
       q.user_id,
       u.nickname,
       q.game_id,
       g.code                                  AS game_code,
       q.elo_at_queue,
       q.created_at,
       extract(epoch FROM now() - q.created_at)::int AS waiting_seconds
FROM flux.queue_entries q
JOIN flux.users u ON u.id = q.user_id
JOIN flux.games g ON g.id = q.game_id
WHERE NOT u.is_banned
ORDER BY q.game_id, q.created_at;

COMMENT ON VIEW flux.v_active_queue IS 'Активная очередь поиска матча с временем ожидания';

\echo '=== 04: готово (9 представлений) ==='
