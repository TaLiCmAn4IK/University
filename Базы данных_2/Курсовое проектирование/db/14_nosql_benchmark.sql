-- =====================================================================
--  Файл 14_nosql_benchmark.sql
--  Назначение: сравнительный замер производительности реляционной (SQL)
--              и документной (NoSQL) моделей на одних и тех же данных.
--
--  Методика: каждая пара запросов решает одну задачу разными способами;
--  время измеряется функцией flux_nosql.fn_bench (один прогрев + N
--  прогонов, возвращается среднее в миллисекундах).
--  Нагрузка: 5 017 игроков, 15 000 матчей, 126 000 строк статистики.
--
--  Требует заполненных моделей: файлы 11 и 13.
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 14: сравнение производительности SQL и NoSQL ==='

-- ---------------------------------------------------------------------
-- 0. Измерительная функция.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION flux_nosql.fn_bench(p_sql text,
                                               p_iterations integer DEFAULT 10)
RETURNS numeric
LANGUAGE plpgsql
AS $$
DECLARE
    v_start timestamptz;
    v_i     integer;
    v_dummy bigint;
BEGIN
    EXECUTE 'SELECT count(*) FROM (' || p_sql || ') t' INTO v_dummy;  -- прогрев
    v_start := clock_timestamp();
    FOR v_i IN 1..p_iterations LOOP
        EXECUTE 'SELECT count(*) FROM (' || p_sql || ') t' INTO v_dummy;
    END LOOP;
    RETURN round(extract(epoch FROM clock_timestamp() - v_start) * 1000 / p_iterations, 3);
END;
$$;

COMMENT ON FUNCTION flux_nosql.fn_bench(text, integer)
    IS 'Замер среднего времени выполнения запроса, мс';

-- ---------------------------------------------------------------------
-- 1. Замеры чтения.
-- ---------------------------------------------------------------------
\echo ''
\echo '--- 1. Сравнение запросов чтения (среднее время, мс) ---'

CREATE TEMP TABLE bench AS
WITH s AS (
    -- 1.1. Лидерборд: топ-100 по CS2 -------------------------------
    SELECT 'Лидерборд: топ-100 CS2' AS scenario,
           flux_nosql.fn_bench($q$
               SELECT r.elo, r.user_id, u.nickname
               FROM flux.player_ratings r
               JOIN flux.users u ON u.id = r.user_id
               WHERE r.game_id = 1                 -- 1 = cs2, см. 09_seed.sql
               ORDER BY r.elo DESC
               LIMIT 100
           $q$) AS sql_ms,
           flux_nosql.fn_bench($q$
               SELECT (document #>> '{ratings,cs2,elo}')::integer AS elo,
                      user_id,
                      document ->> 'nickname' AS nickname
               FROM flux_nosql.doc_players
               ORDER BY (document #>> '{ratings,cs2,elo}')::integer DESC
               LIMIT 100
           $q$) AS nosql_ms

    UNION ALL
    -- 1.2. Детали матча со счётом ----------------------------------
    SELECT 'Детали матча со счётом',
           flux_nosql.fn_bench($q$
               SELECT mp.user_id, mp.kills, mp.deaths, mp.adr, mp.elo_before, mp.elo_after
               FROM flux.match_players mp
               WHERE mp.match_id = 7777
           $q$),
           flux_nosql.fn_bench($q$
               SELECT document
               FROM flux_nosql.doc_matches
               WHERE match_id = 7777
           $q$)

    UNION ALL
    -- 1.3. Поиск матчей по карте -----------------------------------
    SELECT 'Матчи на карте Mirage',
           flux_nosql.fn_bench($q$
               SELECT m.id
               FROM flux.matches m
               WHERE m.result_details @> '{"Map": "Mirage"}'::jsonb
           $q$),
           flux_nosql.fn_bench($q$
               SELECT match_id
               FROM flux_nosql.doc_matches
               WHERE document @> '{"result": {"Map": "Mirage"}}'::jsonb
           $q$)

    UNION ALL
    -- 1.4. Статистика одного игрока --------------------------------
    SELECT 'Статистика игрока (W/L, K/D, ADR)',
           flux_nosql.fn_bench($q$
               SELECT count(*) AS matches,
                      count(*) FILTER (WHERE NOT m.is_draw AND mp.is_winner) AS wins,
                      round(sum(mp.kills)::numeric / NULLIF(sum(mp.deaths), 0), 2) AS kd,
                      round(avg(mp.adr), 2) AS adr
               FROM flux.match_players mp
               JOIN flux.matches m ON m.id = mp.match_id
               WHERE mp.user_id = 1234
           $q$),
           flux_nosql.fn_bench($q$
               SELECT document #> '{stats}' AS stats
               FROM flux_nosql.doc_players
               WHERE user_id = 1234
           $q$)

    UNION ALL
    -- 1.5. Последние 30 матчей игрока ------------------------------
    SELECT 'Последние 30 матчей игрока',
           flux_nosql.fn_bench($q$
               SELECT m.id, m.match_date, mp.is_winner
               FROM flux.match_players mp
               JOIN flux.matches m ON m.id = mp.match_id
               WHERE mp.user_id = 1234
               ORDER BY m.match_date DESC
               LIMIT 30
           $q$),
           flux_nosql.fn_bench($q$
               SELECT d.match_id, d.match_date
               FROM flux_nosql.doc_matches d
               WHERE d.document @> '{"scoreboard": [{"userId": 1234}]}'::jsonb
               ORDER BY d.match_date DESC
               LIMIT 30
           $q$)

    UNION ALL
    -- 1.6. Агрегат по всем игрокам: суммарные победы ----------------
    SELECT 'Суммарные победы всех игроков',
           flux_nosql.fn_bench($q$
               SELECT count(*) FILTER (WHERE mp.is_winner) AS total_wins
               FROM flux.match_players mp
               JOIN flux.matches m ON m.id = mp.match_id
               WHERE NOT m.is_draw
           $q$, 5),
           flux_nosql.fn_bench($q$
               SELECT sum((s ->> 'isWinner')::boolean::integer) AS total_wins
               FROM flux_nosql.doc_matches d
               CROSS JOIN LATERAL jsonb_array_elements(d.document -> 'scoreboard') s
               WHERE NOT (d.document ->> 'isDraw')::boolean
           $q$, 5)

    UNION ALL
    -- 1.7. Поиск игрока по части ника ------------------------------
    SELECT 'Поиск игрока по части ника',
           flux_nosql.fn_bench($q$
               SELECT id, nickname FROM flux.users WHERE nickname ILIKE '%s1mp%' LIMIT 20
           $q$),
           flux_nosql.fn_bench($q$
               SELECT user_id, document ->> 'nickname'
               FROM flux_nosql.doc_players
               WHERE document ->> 'nickname' ILIKE '%s1mp%' LIMIT 20
           $q$)
)
SELECT scenario                                   AS "сценарий",
       sql_ms                                     AS "SQL, мс",
       nosql_ms                                   AS "NoSQL, мс",
       round(nosql_ms / NULLIF(sql_ms, 0), 2)     AS "NoSQL/SQL",
       CASE WHEN nosql_ms < sql_ms THEN 'документы быстрее'
            WHEN nosql_ms > sql_ms THEN 'SQL быстрее'
            ELSE 'одинаково' END                  AS "вывод"
FROM s;

TABLE bench;

-- ---------------------------------------------------------------------
-- 2. Замеры записи: один матч CS2 (11 строк против 1 документа).
--    Операции выполняются в транзакции, которая откатывается, —
--    тестовый набор данных не меняется.
-- ---------------------------------------------------------------------
\echo ''
\echo '--- 2. Вставка 200 матчей CS2 (SQL против документа) ---'

BEGIN;

DO
$$
DECLARE
    v_start timestamptz;
    v_ids   bigint[];
    v_doc   jsonb;
    v_i     integer;
    v_sql_ms numeric;
    v_doc_ms numeric;
    v_match bigint;
BEGIN
    SELECT array_agg(u.id ORDER BY u.id) INTO v_ids
    FROM (SELECT u.id FROM flux.users u WHERE u.email LIKE '%@test.local'
          ORDER BY u.id LIMIT 10) u;

    -- ---- реляционная модель: 1 матч + 10 строк статистики + рейтинги
    v_start := clock_timestamp();
    FOR v_i IN 1..200 LOOP
        INSERT INTO flux.matches (game_id, winner_id, is_draw, result_details)
        VALUES ((SELECT g.id FROM flux.games g WHERE g.code = 'cs2'),
                v_ids[1], false, '{"Map": "Nuke"}')
        RETURNING id INTO v_match;

        INSERT INTO flux.match_players (match_id, user_id, team, kills, deaths,
                                        assists, headshots, adr, hltv_rating,
                                        is_winner, elo_before, elo_after)
        SELECT v_match, v_ids[k], CASE WHEN k <= 5 THEN 1 ELSE 2 END,
               15, 12, 4, 5, 75.5, 1.10, k <= 5, 1000, 1015
        FROM generate_series(1, 10) AS k;
    END LOOP;
    v_sql_ms := round(extract(epoch FROM clock_timestamp() - v_start) * 1000 / 200, 3);

    -- ---- документная модель: одна вставка одного документа
    v_doc := jsonb_build_object(
        'gameCode', 'cs2', 'isDraw', false, 'winnerId', v_ids[1],
        'result', jsonb_build_object('Map', 'Nuke'),
        'scoreboard', (SELECT jsonb_agg(jsonb_build_object(
                              'userId', v_ids[k],
                              'team', CASE WHEN k <= 5 THEN 1 ELSE 2 END,
                              'isWinner', k <= 5,
                              'kills', 15, 'deaths', 12, 'assists', 4,
                              'adr', 75.5, 'rating', 1.10))
                       FROM generate_series(1, 10) AS k));

    v_start := clock_timestamp();
    FOR v_i IN 1..200 LOOP
        INSERT INTO flux_nosql.doc_matches (match_id, document, match_date)
        VALUES (100000 + v_i, v_doc, now());
    END LOOP;
    v_doc_ms := round(extract(epoch FROM clock_timestamp() - v_start) * 1000 / 200, 3);

    RAISE NOTICE 'Средняя вставка одного матча CS2: SQL = % мс, NoSQL = % мс (документы быстрее в % раза)',
                 v_sql_ms, v_doc_ms, round(v_sql_ms / NULLIF(v_doc_ms, 0), 1);
END
$$;

ROLLBACK;

-- ---------------------------------------------------------------------
-- 3. Размер данных.
-- ---------------------------------------------------------------------
\echo ''
\echo '--- 3. Размер моделей ---'

SELECT 'SQL (все таблицы схемы flux)' AS "модель",
       pg_size_pretty(sum(pg_total_relation_size(c.oid))) AS "размер"
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'flux' AND c.relkind = 'r'
UNION ALL
SELECT 'NoSQL (документные таблицы)',
       pg_size_pretty(sum(pg_total_relation_size(c.oid)))
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'flux_nosql' AND c.relkind = 'r';

-- ---------------------------------------------------------------------
-- 4. Итоговые выводы эксперимента.
-- ---------------------------------------------------------------------
DO
$$
DECLARE
    r            record;
    v_doc_faster integer := 0;
    v_sql_faster integer := 0;
BEGIN
    FOR r IN SELECT * FROM bench LOOP
        IF r."NoSQL, мс" <= r."SQL, мс" THEN
            v_doc_faster := v_doc_faster + 1;
        ELSE
            v_sql_faster := v_sql_faster + 1;
        END IF;
    END LOOP;

    RAISE NOTICE 'Итог: документная модель быстрее в % сценариях, реляционная — в %',
                 v_doc_faster, v_sql_faster;
    RAISE NOTICE 'Чтение «одного документа целиком» (матч, профиль) — сильная сторона NoSQL';
    RAISE NOTICE 'Агрегация по всей таблице и связи «многие ко многим» — сильная сторона SQL';
END
$$;

\echo '=== 14: сравнительный замер завершён ==='
