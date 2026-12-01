-- =====================================================================
--  Файл 12_perf_tests.sql
--  Назначение: тестирование производительности и анализ планов запросов.
--
--  Методика: для каждого сценария индекс, который его ускоряет, сначала
--  УДАЛЯЕТСЯ (состояние «до оптимизации»), снимается план
--  EXPLAIN (ANALYZE, BUFFERS), затем индекс создаётся и план снимается
--  повторно (состояние «после оптимизации»). Так видно, что даёт индекс
--  и насколько меняется стоимость запроса.
--
--  Скрипт можно запускать многократно: он сам создаёт нужные индексы.
--  Требует заполненного набора данных (файл 11).
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 12: тестирование производительности ==='

-- =====================================================================
--  1. ОБЪЁМ ДАННЫХ И РАЗМЕРЫ ОБЪЕКТОВ
-- =====================================================================
\echo ''
\echo '--- 1. Объём данных ---'

SELECT t.relname                                        AS "таблица",
       to_char(t.n_live_tup, '999G999')                 AS "строк (оценка)",
       pg_size_pretty(pg_relation_size(c.oid))          AS "таблица",
       pg_size_pretty(pg_total_relation_size(c.oid))    AS "с индексами"
FROM pg_stat_user_tables t
JOIN pg_class c ON c.oid = t.relid
WHERE t.schemaname = 'flux'
ORDER BY pg_total_relation_size(c.oid) DESC
LIMIT 12;

SELECT count(*)                                                      AS "строк match_players",
       pg_size_pretty(pg_total_relation_size('flux.match_players'))  AS "размер с индексами"
FROM flux.match_players;

-- =====================================================================
--  2. СЦЕНАРИЙ «ЛИДЕРБОРД»: топ-100 по рейтингу
-- =====================================================================
\echo ''
\echo '--- 2. Лидерборд: до индекса ix_player_ratings_game_elo ---'

DROP INDEX IF EXISTS flux.ix_player_ratings_game_elo;

EXPLAIN (ANALYZE, BUFFERS, COSTS ON)
SELECT r.user_id, u.nickname, r.elo
FROM flux.player_ratings r
JOIN flux.users u ON u.id = r.user_id
WHERE r.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'cs2')
ORDER BY r.elo DESC
LIMIT 100;

\echo '--- 2. Лидерборд: после создания индекса ---'

CREATE INDEX ix_player_ratings_game_elo
    ON flux.player_ratings (game_id, elo DESC);
ANALYZE flux.player_ratings;

EXPLAIN (ANALYZE, BUFFERS, COSTS ON)
SELECT r.user_id, u.nickname, r.elo
FROM flux.player_ratings r
JOIN flux.users u ON u.id = r.user_id
WHERE r.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'cs2')
ORDER BY r.elo DESC
LIMIT 100;

-- =====================================================================
--  3. СЦЕНАРИЙ «ИСТОРИЯ И СТАТИСТИКА ИГРОКА»
-- =====================================================================
\echo ''
\echo '--- 3. Статистика игрока: до индекса ix_match_players_user ---'

DROP INDEX IF EXISTS flux.ix_match_players_user;

EXPLAIN (ANALYZE, BUFFERS, COSTS ON)
SELECT count(*)                        AS matches,
       sum(mp.kills)                   AS kills,
       sum(mp.deaths)                  AS deaths,
       round(avg(mp.adr), 2)           AS avg_adr,
       round(avg(mp.hltv_rating), 2)   AS avg_rating
FROM flux.match_players mp
JOIN flux.matches m ON m.id = mp.match_id
WHERE mp.user_id = (SELECT min(u.id) FROM flux.users u WHERE u.email LIKE '%@test.local')
  AND m.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'cs2');

\echo '--- 3. Статистика игрока: после создания индекса ---'

CREATE INDEX ix_match_players_user
    ON flux.match_players (user_id, match_id DESC);
ANALYZE flux.match_players;

EXPLAIN (ANALYZE, BUFFERS, COSTS ON)
SELECT count(*)                        AS matches,
       sum(mp.kills)                   AS kills,
       sum(mp.deaths)                  AS deaths,
       round(avg(mp.adr), 2)           AS avg_adr,
       round(avg(mp.hltv_rating), 2)   AS avg_rating
FROM flux.match_players mp
JOIN flux.matches m ON m.id = mp.match_id
WHERE mp.user_id = (SELECT min(u.id) FROM flux.users u WHERE u.email LIKE '%@test.local')
  AND m.game_id = (SELECT g.id FROM flux.games g WHERE g.code = 'cs2');

-- =====================================================================
--  4. СЦЕНАРИЙ «ПОИСК ИГРОКА ПО ЧАСТИ НИКА»
-- =====================================================================
\echo ''
\echo '--- 4. Поиск по нику: до триграммного индекса ---'

DROP INDEX IF EXISTS flux.ix_users_nickname_trgm;

EXPLAIN (ANALYZE, BUFFERS, COSTS ON)
SELECT u.id, u.nickname
FROM flux.users u
WHERE u.nickname ILIKE '%s1mp%'
ORDER BY u.nickname
LIMIT 20;

\echo '--- 4. Поиск по нику: после создания GIN-индекса pg_trgm ---'

CREATE INDEX ix_users_nickname_trgm
    ON flux.users USING gin (nickname gin_trgm_ops);
ANALYZE flux.users;

EXPLAIN (ANALYZE, BUFFERS, COSTS ON)
SELECT u.id, u.nickname
FROM flux.users u
WHERE u.nickname ILIKE '%s1mp%'
ORDER BY u.nickname
LIMIT 20;

-- =====================================================================
--  5. СЦЕНАРИЙ «ФИЛЬТРАЦИЯ ПО JSONB-ДЕТАЛЯМ МАТЧА»
--  Демонстрирует работу с документами внутри реляционной СУБД.
-- =====================================================================
\echo ''
\echo '--- 5. Поиск по jsonb-деталям: до GIN-индекса ---'

DROP INDEX IF EXISTS flux.ix_matches_details_gin;

EXPLAIN (ANALYZE, BUFFERS, COSTS ON)
SELECT count(*) AS matches_on_mirage
FROM flux.matches m
WHERE m.result_details @> '{"Map": "Mirage"}'::jsonb;

\echo '--- 5. Поиск по jsonb-деталям: после GIN-индекса ---'

CREATE INDEX ix_matches_details_gin
    ON flux.matches USING gin (result_details jsonb_path_ops);
ANALYZE flux.matches;

EXPLAIN (ANALYZE, BUFFERS, COSTS ON)
SELECT count(*) AS matches_on_mirage
FROM flux.matches m
WHERE m.result_details @> '{"Map": "Mirage"}'::jsonb;

-- =====================================================================
--  6. СЦЕНАРИЙ «ВЛИЯНИЕ ТРИГГЕРОВ НА МАССОВУЮ ВСТАВКУ»
--  Сравнивается время вставки 1 000 матчей (2 000 строк статистики)
--  при включённых и отключённых триггерах.
-- =====================================================================
\echo ''
\echo '--- 6. Массовая вставка с включёнными триггерами ---'

-- тестовые пользователи, чтобы пересчёт рейтинга не затрагивал основных
INSERT INTO flux.users (login, nickname, email, password_hash, role_id)
VALUES ('perf_user_a', 'perf_user_a', 'perf_a@test.local',
        public.crypt('password', public.gen_salt('bf', 4)),
        (SELECT r.id FROM flux.roles r WHERE r.code = 'player')),
       ('perf_user_b', 'perf_user_b', 'perf_b@test.local',
        public.crypt('password', public.gen_salt('bf', 4)),
        (SELECT r.id FROM flux.roles r WHERE r.code = 'player'))
ON CONFLICT DO NOTHING;

INSERT INTO flux.player_ratings (user_id, game_id, elo, peak_elo)
SELECT u.id, g.id, 1000, 1000
FROM flux.users u CROSS JOIN flux.games g
WHERE u.email IN ('perf_a@test.local', 'perf_b@test.local')
ON CONFLICT DO NOTHING;

\timing on

WITH a AS (
    SELECT u.id AS uid FROM flux.users u WHERE u.email = 'perf_a@test.local'
), b AS (
    SELECT u.id AS uid FROM flux.users u WHERE u.email = 'perf_b@test.local'
), m AS (
    INSERT INTO flux.matches (game_id, winner_id, is_draw, result_details)
    SELECT (SELECT g.id FROM flux.games g WHERE g.code = 'chess'),
           a.uid, false, '{"test": "perf", "phase": "triggers_on"}'
    FROM a, b, generate_series(1, 1000)
    RETURNING id
)
INSERT INTO flux.match_players (match_id, user_id, team, move_count,
                                is_winner, elo_before, elo_after)
SELECT m.id,
       CASE WHEN k = 1 THEN (SELECT uid FROM a) ELSE (SELECT uid FROM b) END,
       0, 40, k = 1, 1000, 1012
FROM m, generate_series(1, 2) AS k;

\echo '--- 6. Та же вставка с отключёнными триггерами ---'

SET session_replication_role = replica;

WITH a AS (
    SELECT u.id AS uid FROM flux.users u WHERE u.email = 'perf_a@test.local'
), b AS (
    SELECT u.id AS uid FROM flux.users u WHERE u.email = 'perf_b@test.local'
), m AS (
    INSERT INTO flux.matches (game_id, winner_id, is_draw, result_details)
    SELECT (SELECT g.id FROM flux.games g WHERE g.code = 'chess'),
           a.uid, false, '{"test": "perf", "phase": "triggers_off"}'
    FROM a, b, generate_series(1, 1000)
    RETURNING id
)
INSERT INTO flux.match_players (match_id, user_id, team, move_count,
                                is_winner, elo_before, elo_after)
SELECT m.id,
       CASE WHEN k = 1 THEN (SELECT uid FROM a) ELSE (SELECT uid FROM b) END,
       0, 40, k = 1, 1000, 1012
FROM m, generate_series(1, 2) AS k;

RESET session_replication_role;

\timing off

\echo '--- 6. Уборка тестовых матчей ---'

-- Внимание: внешние ключи в PostgreSQL реализованы триггерами, поэтому
-- при session_replication_role = replica каскадное удаление НЕ выполняется.
-- Удаляем дочерние строки явно, в правильном порядке.
SET session_replication_role = replica;

DELETE FROM flux.match_players mp
USING flux.matches m
WHERE m.id = mp.match_id
  AND m.result_details ->> 'test' = 'perf';

DELETE FROM flux.matches m WHERE m.result_details ->> 'test' = 'perf';

RESET session_replication_role;

DELETE FROM flux.users u WHERE u.email IN ('perf_a@test.local', 'perf_b@test.local');

-- =====================================================================
--  7. СВОДКА ПО САМЫМ ТЯЖЁЛЫМ ЗАПРОСАМ (pg_stat_statements)
-- =====================================================================
\echo ''
\echo '--- 7. Статистика выполнения запросов (самые «дорогие» запросы) ---'

-- При необходимости статистику можно обнулить:
-- SELECT pg_stat_statements_reset();

SELECT calls,
       round(mean_exec_time::numeric, 2) AS "среднее, мс",
       round(total_exec_time::numeric, 1) AS "всего, мс",
       rows,
       left(regexp_replace(query, '\s+', ' ', 'g'), 90) AS "запрос"
FROM pg_stat_statements
WHERE query ILIKE '%flux.%'
ORDER BY total_exec_time DESC
LIMIT 15;

-- =====================================================================
--  8. ОБСЛУЖИВАНИЕ: обновление статистики планировщика
-- =====================================================================
\echo ''
\echo '--- 8. VACUUM ANALYZE ---'
VACUUM (ANALYZE) flux.match_players;
VACUUM (ANALYZE) flux.matches;
VACUUM (ANALYZE) flux.player_ratings;

\echo '=== 12: тестирование производительности завершено ==='
