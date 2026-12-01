-- =====================================================================
--  Файл 11_generate_test_data.sql
--  Назначение: генерация тестового набора данных для тестирования
--              производительности.
--
--  Объём:
--      пользователей ............ 5 000
--      матчей ................... 15 000  (12 000 CS2 + 3 000 шахматы)
--      строк match_players ...... 126 000  ← требование «не менее 100 000»
--      лобби .................... 200
--      приглашений .............. 500
--      турниров ................. 100
--      дружеских связей ......... 2 000
--
--  ВАЖНО: на время массовой загрузки отключаются триггеры
--  (SET session_replication_role = replica). Это стандартный приём:
--  отложенные ограничительные триггеры проверяют состав матча на каждой
--  строке и превращают вставку 126 000 строк в часы работы. Целостность
--  восстанавливается проверочными запросами в конце скрипта.
--  Требуются права суперпользователя.
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\timing on
\echo '=== 11: генерация тестовых данных ==='

-- ---------------------------------------------------------------------
-- Защита от повторной генерации.
-- Скрипт входит в состав run_all.ps1, а тот может быть запущен повторно
-- на уже развёрнутой базе. Без этой проверки каждый прогон добавлял бы
-- ещё 5 000 игроков и 126 000 строк статистики, и замеры производительности
-- перестали бы соответствовать данным в пояснительной записке.
-- Признак готового набора — наличие игроков домена @test.local.
-- ---------------------------------------------------------------------
SELECT CASE WHEN EXISTS (SELECT 1 FROM flux.users u WHERE u.email LIKE '%@test.local')
            THEN 'true' ELSE 'false' END AS test_data_exists \gset

\if :test_data_exists
\echo '--- Тестовый набор уже загружен: генерация пропущена (idempotent skip) ---'
\else

SET session_replication_role = replica;   -- отключаем триггеры на время загрузки

-- ---------------------------------------------------------------------
-- 1. Пользователи: 5 000 игроков со случайными рейтингами.
-- ---------------------------------------------------------------------
INSERT INTO flux.users (login, nickname, email, password_hash, role_id, created_at)
SELECT 'player' || i,
       'player' || i,
       'player' || i || '@test.local',
       public.crypt('password', public.gen_salt('bf', 6)),
       (SELECT r.id FROM flux.roles r WHERE r.code = 'player'),
       now() - (random() * interval '730 days')
FROM generate_series(1, 5000) AS i
ON CONFLICT DO NOTHING;

-- Стартовые рейтинги по обеим дисциплинам.
INSERT INTO flux.player_ratings (user_id, game_id, elo, peak_elo)
SELECT u.id, g.id, 1000, 1000
FROM flux.users u
CROSS JOIN flux.games g
WHERE u.email LIKE '%@test.local'
ON CONFLICT (user_id, game_id) DO NOTHING;

-- Пул игроков с непрерывной нумерацией — по нему детерминированно
-- выбираются участники матчей (быстрее, чем ORDER BY random()).
DROP TABLE IF EXISTS pg_temp.pool;
CREATE TEMP TABLE pool AS
SELECT row_number() OVER (ORDER BY u.id)::integer AS idx, u.id AS user_id
FROM flux.users u
WHERE u.role_id = (SELECT r.id FROM flux.roles r WHERE r.code = 'player');

\echo '--- пользователи и пул игроков готовы'

-- ---------------------------------------------------------------------
-- 2. Матчи: 12 000 CS2 и 3 000 шахматных.
-- ---------------------------------------------------------------------
INSERT INTO flux.matches (game_id, winner_id, is_draw, match_date, result_details)
SELECT g.id,
       -- временный победитель: настоящий проставится после вставки статистики
       (SELECT p.user_id FROM pool p WHERE p.idx = 1),
       false,
       now() - (random() * interval '730 days'),
       jsonb_build_object('Map',     (ARRAY['Mirage','Inferno','Dust2','Nuke',
                                            'Ancient','Anubis','Vertigo'])[1 + (i % 7)],
                          'Server',  'EU ' || (ARRAY['East','West','North'])[1 + (i % 3)],
                          'ScoreTeam1', 13,
                          'ScoreTeam2', 10)
FROM generate_series(1, 12000) AS i
CROSS JOIN flux.games g
WHERE g.code = 'cs2';

-- шахматные матчи; каждый десятый — ничья (winner_id = NULL при is_draw)
INSERT INTO flux.matches (game_id, winner_id, is_draw, match_date, result_details)
SELECT g.id,
       CASE WHEN i % 10 = 0 THEN NULL
            ELSE (SELECT p.user_id FROM pool p WHERE p.idx = 1) END,
       (i % 10 = 0),
       now() - (random() * interval '730 days'),
       jsonb_build_object('Moves', 'e4 e5 Nf3 Nc6 Bb5 a6',
                          'Result', CASE WHEN i % 10 = 0 THEN '1/2-1/2' ELSE '1-0' END,
                          'EndReason', CASE WHEN i % 10 = 0 THEN 'Draw' ELSE 'Resignation' END)
FROM generate_series(1, 3000) AS i
CROSS JOIN flux.games g
WHERE g.code = 'chess';

\echo '--- матчи созданы'

-- ---------------------------------------------------------------------
-- 3. Статистика участников (основная нагруженная таблица).
--    Для каждого CS2-матча — 10 игроков, для шахматного — 2.
-- ---------------------------------------------------------------------
INSERT INTO flux.match_players (
    match_id, user_id, team,
    kills, deaths, assists, headshots, adr, hltv_rating,
    move_count, good_moves, brilliant_moves, inaccuracies, mistakes, blunders,
    is_winner, elo_before, elo_after)
SELECT m.id,
       p.user_id,
       t.team,
       t.kills, t.deaths, t.assists, t.headshots, t.adr, t.rating,
       0, 0, 0, 0, 0, 0,
       t.is_winner,
       t.elo_before,
       t.elo_after
FROM flux.matches m
JOIN flux.games g ON g.id = m.game_id
CROSS JOIN LATERAL (
    -- 10 участников: 5 в команде 1 и 5 в команде 2.
    -- Индекс игрока выбран так, чтобы внутри матча участники не повторялись:
    -- для слотов k = 1..10 значения (m.id*10 + k) mod N различны при N > 10.
    SELECT k,
           (1 + ((m.id * 10 + k) % (SELECT count(*) FROM pool))) AS idx,
           CASE WHEN k <= 5 THEN 1 ELSE 2 END AS team
    FROM generate_series(1, 10) AS k
) slot
JOIN pool p ON p.idx = slot.idx
CROSS JOIN LATERAL (
    SELECT slot.team,
           (CASE WHEN slot.team = 1 THEN (m.id % 2 = 0) ELSE (m.id % 2 = 1) END) AS is_winner,
           8  + (abs(hashtext(m.id::text || ':k' || slot.k)) % 28) AS kills,
           10 + (abs(hashtext(m.id::text || ':d' || slot.k)) % 18) AS deaths,
           (abs(hashtext(m.id::text || ':a' || slot.k)) % 8)::integer AS assists,
           (abs(hashtext(m.id::text || ':h' || slot.k)) % 10)::integer AS headshots,
           round((45 + (abs(hashtext(m.id::text || ':r' || slot.k)) % 70))::numeric, 2) AS adr,
           round((0.75 + (abs(hashtext(m.id::text || ':t' || slot.k)) % 90) / 100.0)::numeric, 2) AS rating,
           (900 + (abs(hashtext(m.id::text || ':e' || slot.k)) % 1300)) AS elo_before
) stat
CROSS JOIN LATERAL (
    SELECT stat.team,
           stat.kills, stat.deaths, stat.assists,
           least(stat.headshots, stat.kills) AS headshots,
           stat.adr, stat.rating, stat.is_winner,
           stat.elo_before,
           least(5000, greatest(0, stat.elo_before
                + CASE WHEN stat.is_winner
                       THEN 10 + (abs(hashtext(m.id::text || ':w' || slot.k)) % 21)
                       ELSE -10 - (abs(hashtext(m.id::text || ':l' || slot.k)) % 21)
                  END)) AS elo_after
) t
WHERE g.code = 'cs2'
  -- статистика добавляется только матчам, у которых её ещё нет
  AND NOT EXISTS (SELECT 1 FROM flux.match_players mp WHERE mp.match_id = m.id);

\echo '--- CS2-статистика вставлена'

-- Шахматные пары: 2 участника, у одного is_winner, при ничьей — ни у кого.
INSERT INTO flux.match_players (
    match_id, user_id, team, kills, deaths, assists, headshots, adr, hltv_rating,
    move_count, good_moves, brilliant_moves, inaccuracies, mistakes, blunders,
    is_winner, elo_before, elo_after)
SELECT m.id,
       p.user_id,
       0,
       0, 0, 0, 0, 0, 0,
       t.move_count, t.good_moves, t.brilliant_moves,
       t.inaccuracies, t.mistakes, t.blunders,
       t.is_winner,
       t.elo_before,
       t.elo_after
FROM flux.matches m
JOIN flux.games g ON g.id = m.game_id
CROSS JOIN LATERAL (
    -- два участника; индексы идут подряд и потому не совпадают
    SELECT k,
           (1 + ((m.id * 2 + k) % (SELECT count(*) FROM pool))) AS idx
    FROM generate_series(1, 2) AS k
) slot
JOIN pool p ON p.idx = slot.idx
CROSS JOIN LATERAL (
    SELECT (NOT m.is_draw AND ((slot.k = 1 AND m.id % 2 = 0)
                               OR (slot.k = 2 AND m.id % 2 = 1))) AS is_winner,
           30 + (abs(hashtext(m.id::text || ':mv' || slot.k)) % 40) AS move_count,
           20 + (abs(hashtext(m.id::text || ':gm' || slot.k)) % 20) AS good_moves,
           (abs(hashtext(m.id::text || ':br' || slot.k)) % 2)::integer AS brilliant_moves,
           (abs(hashtext(m.id::text || ':in' || slot.k)) % 4)::integer AS inaccuracies,
           (abs(hashtext(m.id::text || ':mi' || slot.k)) % 3)::integer AS mistakes,
           (abs(hashtext(m.id::text || ':bl' || slot.k)) % 2)::integer AS blunders,
           (900 + (abs(hashtext(m.id::text || ':ce' || slot.k)) % 1300)) AS elo_before
) src
CROSS JOIN LATERAL (
    SELECT src.*,
           least(5000, greatest(0, src.elo_before
                + CASE WHEN m.is_draw THEN 0
                       WHEN src.is_winner THEN 12 + (abs(hashtext(m.id::text || ':cw' || slot.k)) % 18)
                       ELSE -12 - (abs(hashtext(m.id::text || ':cl' || slot.k)) % 18)
                  END)) AS elo_after
) t
WHERE g.code = 'chess'
  AND NOT EXISTS (SELECT 1 FROM flux.match_players mp WHERE mp.match_id = m.id);

\echo '--- статистика шахмат вставлена'

-- ---------------------------------------------------------------------
-- 4. Настоящий победитель матча = игрок с признаком is_winner.
-- ---------------------------------------------------------------------
UPDATE flux.matches m
SET winner_id = w.user_id
FROM (SELECT DISTINCT ON (mp.match_id) mp.match_id, mp.user_id
      FROM flux.match_players mp
      WHERE mp.is_winner
      ORDER BY mp.match_id, mp.user_id) w
WHERE w.match_id = m.id AND NOT m.is_draw;

-- ---------------------------------------------------------------------
-- 5. Пересчёт итоговых рейтингов по сгенерированной истории:
--    elo = 1000 + (победы - поражения) * 15, счётчики — из статистики.
-- ---------------------------------------------------------------------
INSERT INTO flux.player_ratings AS pr (user_id, game_id, elo, matches_played,
                                       wins, losses, draws, peak_elo, updated_at)
SELECT mp.user_id,
       m.game_id,
       least(5000, greatest(0, 1000 + (count(*) FILTER (WHERE NOT m.is_draw AND mp.is_winner)
                                      - count(*) FILTER (WHERE NOT m.is_draw AND NOT mp.is_winner)) * 15)),
       count(*),
       count(*) FILTER (WHERE NOT m.is_draw AND mp.is_winner),
       count(*) FILTER (WHERE NOT m.is_draw AND NOT mp.is_winner),
       count(*) FILTER (WHERE m.is_draw),
       least(5000, greatest(0, 1000 + (count(*) FILTER (WHERE NOT m.is_draw AND mp.is_winner)
                                      - count(*) FILTER (WHERE NOT m.is_draw AND NOT mp.is_winner)) * 15)),
       max(m.match_date)
FROM flux.match_players mp
JOIN flux.matches m ON m.id = mp.match_id
GROUP BY mp.user_id, m.game_id
ON CONFLICT (user_id, game_id) DO UPDATE
SET elo            = EXCLUDED.elo,
    peak_elo       = greatest(pr.peak_elo, EXCLUDED.elo),
    matches_played = EXCLUDED.matches_played,
    wins           = EXCLUDED.wins,
    losses         = EXCLUDED.losses,
    draws          = EXCLUDED.draws,
    updated_at     = EXCLUDED.updated_at;

\echo '--- рейтинги пересчитаны'

-- ---------------------------------------------------------------------
-- 6. Очередь, лобби, приглашения, турниры, друзья.
-- ---------------------------------------------------------------------
-- очередь: 300 случайных игроков
INSERT INTO flux.queue_entries (user_id, game_id, elo_at_queue, created_at)
SELECT u.id,
       (SELECT g.id FROM flux.games g WHERE g.code = 'cs2'),
       COALESCE((SELECT pr.elo FROM flux.player_ratings pr
                 WHERE pr.user_id = u.id
                   AND pr.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'cs2')), 1000),
       now() - (random() * interval '10 minutes')
FROM flux.users u
WHERE u.email LIKE '%@test.local'
ORDER BY u.id
LIMIT 300;

-- лобби: 200 штук, в каждом 2–5 участников (уникальные игроки)
INSERT INTO flux.lobbies (leader_id, game_id, name, max_members, created_at)
SELECT p.user_id,
       (SELECT g.id FROM flux.games g WHERE g.code = 'cs2'),
       'Party #' || i,
       5,
       now() - (random() * interval '30 days')
FROM generate_series(1, 200) AS i
JOIN pool p ON p.idx = i * 5 + 1;

INSERT INTO flux.lobby_members (lobby_id, user_id, slot)
SELECT l.id,
       p.user_id,
       (p.idx - (l.ord - 1) * 5 - 2)::smallint
FROM (
    SELECT id, row_number() OVER (ORDER BY id) AS ord
    FROM flux.lobbies
    WHERE name LIKE 'Party #%'
) l
JOIN pool p ON p.idx BETWEEN (l.ord - 1) * 5 + 2 AND (l.ord - 1) * 5 + 4
ON CONFLICT DO NOTHING;

-- приглашения: 500 штук
INSERT INTO flux.lobby_invitations (from_user_id, to_user_id, game_id, status, created_at)
SELECT p1.user_id, p2.user_id,
       (SELECT g.id FROM flux.games g WHERE g.code = 'cs2'),
       (ARRAY['pending','accepted','declined','expired','cancelled'])[1 + (i % 5)]::flux.invitation_status,
       now() - (random() * interval '30 days')
FROM generate_series(1, 500) AS i
JOIN pool p1 ON p1.idx = 2000 + i
JOIN pool p2 ON p2.idx = 3000 + i;

-- турниры: 100 штук, по 8 участников
INSERT INTO flux.tournaments (name, game_id, max_players, status, creator_id, end_time, created_at)
SELECT 'Tournament #' || i,
       (SELECT g.id FROM flux.games g WHERE g.code = 'cs2'),
       8,
       'registration',
       p.user_id,
       now() + interval '1 day',
       now() - (random() * interval '60 days')
FROM generate_series(1, 100) AS i
JOIN pool p ON p.idx = 4000 + i;

INSERT INTO flux.tournament_participants (tournament_id, user_id)
SELECT t.id, p.user_id
FROM (
    SELECT id, row_number() OVER (ORDER BY id) AS ord
    FROM flux.tournaments WHERE name LIKE 'Tournament #%'
) t
JOIN pool p ON p.idx BETWEEN (t.ord - 1) * 8 + 1001 AND (t.ord - 1) * 8 + 1008
ON CONFLICT DO NOTHING;

-- друзья: 2 000 связей
INSERT INTO flux.friendships (user_a_id, user_b_id)
SELECT least(p1.user_id, p2.user_id), greatest(p1.user_id, p2.user_id)
FROM generate_series(1, 2000) AS i
JOIN pool p1 ON p1.idx = 1 + (i * 2) % 5000
JOIN pool p2 ON p2.idx = 1 + (i * 2 + 1) % 5000
WHERE p1.user_id <> p2.user_id
ON CONFLICT DO NOTHING;

RESET session_replication_role;   -- возвращаем триггеры и ограничения

-- ---------------------------------------------------------------------
-- 7. Обновление статистики планировщика и проверка целостности.
-- ---------------------------------------------------------------------
ANALYZE flux.users;
ANALYZE flux.matches;
ANALYZE flux.match_players;
ANALYZE flux.player_ratings;
ANALYZE flux.lobbies;
ANALYZE flux.tournaments;

\echo '=== 11: готово, объём таблиц: ==='
SELECT t.relname AS "таблица",
       to_char(n_live_tup, '999G999') AS "строк",
       pg_size_pretty(pg_total_relation_size(c.oid)) AS "размер"
FROM pg_stat_user_tables t
JOIN pg_class c ON c.oid = t.relid
WHERE t.schemaname = 'flux'
  AND t.n_live_tup > 0
ORDER BY n_live_tup DESC;

-- Проверки целостности после массовой загрузки
DO
$$
DECLARE
    v_bad_composition integer;
    v_bad_winner      integer;
    v_orphans         integer;
BEGIN
    SELECT count(*) INTO v_bad_composition
    FROM (SELECT mp.match_id, count(*) AS cnt
          FROM flux.match_players mp GROUP BY mp.match_id) s
    JOIN flux.matches m ON m.id = s.match_id
    JOIN flux.games g ON g.id = m.game_id
    WHERE s.cnt <> g.players_per_match;

    SELECT count(*) INTO v_bad_winner
    FROM flux.matches m
    WHERE NOT m.is_draw
      AND NOT EXISTS (SELECT 1 FROM flux.match_players mp
                      WHERE mp.match_id = m.id AND mp.user_id = m.winner_id);

    SELECT count(*) INTO v_orphans
    FROM flux.match_players mp
    LEFT JOIN flux.matches m ON m.id = mp.match_id
    WHERE m.id IS NULL;

    RAISE NOTICE 'Проверка целостности: матчей с неверным составом = %, матчей с чужим победителем = %, «сирот» = %',
                 v_bad_composition, v_bad_winner, v_orphans;
    IF v_bad_composition > 0 OR v_bad_winner > 0 OR v_orphans > 0 THEN
        RAISE EXCEPTION 'Тестовые данные содержат нарушения целостности';
    END IF;
END
$$;

\endif   -- конец блока «данные уже загружены / генерируем»

