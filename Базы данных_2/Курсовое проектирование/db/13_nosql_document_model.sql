-- =====================================================================
--  Файл 13_nosql_document_model.sql
--  Назначение: документная (NoSQL) модель тех же данных на jsonb —
--              вторая часть сравнения SQL и NoSQL.
--
--  Идея: те же сущности описываются не набором нормализованных таблиц,
--  а документами JSON, как это делается в документных СУБД (MongoDB,
--  CouchDB): матч хранится вместе со своим счётом, игрок — вместе
--  со своей статистикой, лобби — вместе с составом и приглашениями.
--
--  PostgreSQL позволяет реализовать такую модель без второй СУБД:
--    * тип jsonb (двоичное представление, поддерживает индексы);
--    * GIN-индексы по документам (jsonb_path_ops) для поиска по полям;
--    * индексы по выражениям (expression index) для сортировки
--      по вложенному атрибуту.
--
--  Данные переносятся из реляционной модели одним запросом —
--  это и есть процедура «денормализации».
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\timing on
\echo '=== 13: документная (NoSQL) модель ==='

-- ---------------------------------------------------------------------
-- 1. Таблицы документов.
-- ---------------------------------------------------------------------

DROP TABLE IF EXISTS flux_nosql.doc_matches CASCADE;
DROP TABLE IF EXISTS flux_nosql.doc_players CASCADE;
DROP TABLE IF EXISTS flux_nosql.doc_lobbies CASCADE;

-- Документ игрока: профиль + рейтинги по всем дисциплинам + статистика.
CREATE TABLE flux_nosql.doc_players (
    id         bigint      GENERATED ALWAYS AS IDENTITY,
    user_id    bigint      NOT NULL,
    document   jsonb       NOT NULL,
    updated_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT pk_doc_players PRIMARY KEY (id),
    CONSTRAINT uq_doc_players_user UNIQUE (user_id),
    CONSTRAINT ck_doc_players_json CHECK (jsonb_typeof(document) = 'object')
);

COMMENT ON TABLE flux_nosql.doc_players
    IS 'Документная модель игрока: профиль, рейтинги и статистика в одном jsonb';

-- Документ матча: матч + весь счёт (в реляционной модели это 1 + 10 строк
-- в двух таблицах).
CREATE TABLE flux_nosql.doc_matches (
    id         bigint      GENERATED ALWAYS AS IDENTITY,
    match_id   bigint      NOT NULL,
    document   jsonb       NOT NULL,
    match_date timestamptz NOT NULL,   -- дублируется для удобства сортировки
    CONSTRAINT pk_doc_matches PRIMARY KEY (id),
    CONSTRAINT uq_doc_matches_match UNIQUE (match_id),
    CONSTRAINT ck_doc_matches_json CHECK (jsonb_typeof(document) = 'object')
);

COMMENT ON TABLE flux_nosql.doc_matches
    IS 'Документная модель матча: матч и счёт игроков одним документом';

-- Документ лобби: состав и приглашения вложены в документ.
CREATE TABLE flux_nosql.doc_lobbies (
    id         bigint      GENERATED ALWAYS AS IDENTITY,
    lobby_id   bigint      NOT NULL,
    document   jsonb       NOT NULL,
    CONSTRAINT pk_doc_lobbies PRIMARY KEY (id),
    CONSTRAINT uq_doc_lobbies_lobby UNIQUE (lobby_id),
    CONSTRAINT ck_doc_lobbies_json CHECK (jsonb_typeof(document) = 'object')
);

COMMENT ON TABLE flux_nosql.doc_lobbies
    IS 'Документная модель лобби: состав и приглашения внутри документа';

-- ---------------------------------------------------------------------
-- 2. Заполнение документов из реляционной модели.
-- ---------------------------------------------------------------------

-- 2.1. Игроки: профиль + рейтинги + агрегированная статистика.
INSERT INTO flux_nosql.doc_players (user_id, document)
SELECT u.id,
       jsonb_build_object(
           'userId',    u.id,
           'login',     u.login,
           'nickname',  u.nickname,
           'role',      r.code,
           'isBanned',  u.is_banned,
           'createdAt', u.created_at,
           'ratings',   COALESCE((
               SELECT jsonb_object_agg(g.code, jsonb_build_object(
                          'elo',     pr.elo,
                          'peak',    pr.peak_elo,
                          'matches', pr.matches_played,
                          'wins',    pr.wins,
                          'losses',  pr.losses,
                          'draws',   pr.draws))
               FROM flux.player_ratings pr
               JOIN flux.games g ON g.id = pr.game_id
               WHERE pr.user_id = u.id), '{}'::jsonb),
           'stats',     COALESCE((
               SELECT jsonb_object_agg(g.code, jsonb_build_object(
                          'matches',   s.matches_played,
                          'wins',      s.wins,
                          'losses',    s.losses,
                          'draws',     s.draws,
                          'kdRatio',   s.kd_ratio,
                          'avgAdr',    s.avg_adr,
                          'avgRating', s.avg_hltv_rating,
                          'lastMatchAt', s.last_match_at))
               FROM flux.v_player_statistics s
               JOIN flux.games g ON g.id = s.game_id
               WHERE s.user_id = u.id), '{}'::jsonb))
FROM flux.users u
JOIN flux.roles r ON r.id = u.role_id;

\echo '--- документы игроков созданы'

-- 2.2. Матчи: матч и весь счёт игроков одним документом.
INSERT INTO flux_nosql.doc_matches (match_id, document, match_date)
SELECT m.id,
       jsonb_build_object(
           'matchId',    m.id,
           'gameCode',   g.code,
           'matchDate',  m.match_date,
           'isDraw',     m.is_draw,
           'winnerId',   m.winner_id,
           'result',     m.result_details,
           'scoreboard', COALESCE((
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
                          'eloAfter',  mp.elo_after) ORDER BY mp.team, mp.user_id)
               FROM flux.match_players mp
               JOIN flux.users u ON u.id = mp.user_id
               WHERE mp.match_id = m.id), '[]'::jsonb)),
       m.match_date
FROM flux.matches m
JOIN flux.games g ON g.id = m.game_id;

\echo '--- документы матчей созданы'

-- 2.3. Лобби: состояние вместе с составом и приглашениями.
INSERT INTO flux_nosql.doc_lobbies (lobby_id, document)
SELECT v.lobby_id,
       jsonb_build_object(
           'lobbyId',            v.lobby_id,
           'name',               v.name,
           'gameCode',           v.game_code,
           'status',             v.status,
           'leaderId',           v.leader_id,
           'leaderNickname',     v.leader_nickname,
           'maxMembers',         v.max_members,
           'membersCount',       v.members_count,
           'freeSlots',          v.free_slots,
           'isReserved',         v.is_reserved,
           'reservedUntil',      v.reserved_until,
           'members',            v.members,
           'pendingInvitations', v.pending_invitations)
FROM flux.v_lobby_state v;

\echo '--- документы лобби созданы'

-- ---------------------------------------------------------------------
-- 3. Индексы документной модели.
-- ---------------------------------------------------------------------

-- GIN-индекс по документу: ускоряет операторы @>, ?, ?| (поиск по
-- вложенным атрибутам). jsonb_path_ops компактнее, чем jsonb_ops.
CREATE INDEX ix_doc_matches_gin
    ON flux_nosql.doc_matches USING gin (document jsonb_path_ops);

CREATE INDEX ix_doc_players_gin
    ON flux_nosql.doc_players USING gin (document jsonb_path_ops);

-- Индекс по ВЫРАЖЕНИЮ: сортировка по вложенному атрибуту.
-- В документной модели это единственный способ сделать лидерборд
-- без полного перебора документов.
CREATE INDEX ix_doc_players_cs2_elo
    ON flux_nosql.doc_players
       (((document #>> '{ratings,cs2,elo}')::integer) DESC);

CREATE INDEX ix_doc_players_chess_elo
    ON flux_nosql.doc_players
       (((document #>> '{ratings,chess,elo}')::integer) DESC);

-- Обычные B-tree индексы по вынесенным из документа скалярным полям:
-- неизбежная денормализация при работе с документами.
CREATE INDEX ix_doc_matches_date  ON flux_nosql.doc_matches (match_date DESC);
CREATE INDEX ix_doc_matches_game  ON flux_nosql.doc_matches ((document ->> 'gameCode'));

ANALYZE flux_nosql.doc_players;
ANALYZE flux_nosql.doc_matches;
ANALYZE flux_nosql.doc_lobbies;

-- ---------------------------------------------------------------------
-- 4. Сводка по объёму.
-- ---------------------------------------------------------------------
\timing off

\echo '=== 13: готово, документная модель создана ==='
SELECT 'doc_players' AS "коллекция", count(*) AS "документов",
       pg_size_pretty(pg_total_relation_size('flux_nosql.doc_players')) AS "размер"
FROM flux_nosql.doc_players
UNION ALL
SELECT 'doc_matches', count(*),
       pg_size_pretty(pg_total_relation_size('flux_nosql.doc_matches'))
FROM flux_nosql.doc_matches
UNION ALL
SELECT 'doc_lobbies', count(*),
       pg_size_pretty(pg_total_relation_size('flux_nosql.doc_lobbies'))
FROM flux_nosql.doc_lobbies;

-- Для сравнения: размер тех же данных в реляционной модели.
SELECT 'SQL: users+ratings+statistics' AS "модель",
       pg_size_pretty(pg_total_relation_size('flux.users') +
                      pg_total_relation_size('flux.player_ratings')) AS "размер"
UNION ALL
SELECT 'SQL: matches+match_players',
       pg_size_pretty(pg_total_relation_size('flux.matches') +
                      pg_total_relation_size('flux.match_players'))
UNION ALL
SELECT 'SQL: lobbies+members+invitations',
       pg_size_pretty(pg_total_relation_size('flux.lobbies') +
                      pg_total_relation_size('flux.lobby_members') +
                      pg_total_relation_size('flux.lobby_invitations'));
