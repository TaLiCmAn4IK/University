-- =====================================================================
--  Файл 03_indexes.sql
--  Назначение: БАЗОВЫЙ набор индексов — индексы по внешним ключам и
--              уникальные частичные индексы для бизнес-правил.
--
--  Индексы, которые добавляются по результатам тестирования
--  производительности (раздел «до/после»), вынесены в файл 12_perf_tests.sql,
--  чтобы в пояснительной записке было видно, какие индексы появились
--  именно как результат анализа планов запросов.
--
--  Первичные ключи и ограничения UNIQUE из файла 02_tables.sql уже создали
--  собственные индексы — здесь они не дублируются.
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 03: базовые индексы ==='

-- ---------------------------------------------------------------------
-- users
-- ---------------------------------------------------------------------
-- Поиск пользователей по роли (админ-панель, фильтр «только игроки»).
CREATE INDEX IF NOT EXISTS ix_users_role ON flux.users (role_id);

-- Частичный индекс: забаненных мало, отдельный индекс по ним дешевле
-- полного (используется в проверках бана при входе).
CREATE INDEX IF NOT EXISTS ix_users_banned ON flux.users (nickname) WHERE is_banned;

-- Триграммный индекс для поиска игрока по части ника (ILIKE '%...%').
CREATE INDEX IF NOT EXISTS ix_users_nickname_trgm ON flux.users USING gin (nickname gin_trgm_ops);

-- ---------------------------------------------------------------------
-- player_ratings
-- ---------------------------------------------------------------------
-- Лидерборд: выборка «топ-N по дисциплине» — составной индекс с DESC.
CREATE INDEX IF NOT EXISTS ix_player_ratings_game_elo ON flux.player_ratings (game_id, elo DESC);

-- ---------------------------------------------------------------------
-- matches
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_matches_game_date  ON flux.matches (game_id, match_date DESC);
CREATE INDEX IF NOT EXISTS ix_matches_winner     ON flux.matches (winner_id) WHERE winner_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS ix_matches_proposal   ON flux.matches (proposal_id) WHERE proposal_id IS NOT NULL;

-- ---------------------------------------------------------------------
-- match_players (нагруженная таблица)
-- ---------------------------------------------------------------------
-- История матчей игрока: «все матчи игрока, свежие сверху».
CREATE INDEX IF NOT EXISTS ix_match_players_user ON flux.match_players (user_id, match_id DESC);
CREATE INDEX IF NOT EXISTS ix_match_players_match ON flux.match_players (match_id);

-- ---------------------------------------------------------------------
-- queue_entries
-- ---------------------------------------------------------------------
-- Матчмейкинг ищет игроков заданной дисциплины в окне рейтинга.
CREATE INDEX IF NOT EXISTS ix_queue_game_elo ON flux.queue_entries (game_id, elo_at_queue, created_at);

-- ---------------------------------------------------------------------
-- match_proposals / match_acks
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_proposals_status ON flux.match_proposals (status, expires_at);
CREATE INDEX IF NOT EXISTS ix_acks_user_status ON flux.match_acks (user_id, status);

-- ---------------------------------------------------------------------
-- lobbies / lobby_members / lobby_invitations
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_lobbies_leader ON flux.lobbies (leader_id);
CREATE INDEX IF NOT EXISTS ix_lobbies_open   ON flux.lobbies (game_id, created_at) WHERE status = 'open';
-- индекс по сроку резервирования: по нему работает процедура снятия просроченных резервов
CREATE INDEX IF NOT EXISTS ix_lobbies_reserved ON flux.lobbies (reserved_until) WHERE status = 'reserved';

CREATE INDEX IF NOT EXISTS ix_lobby_members_lobby ON flux.lobby_members (lobby_id);

CREATE INDEX IF NOT EXISTS ix_invitations_to   ON flux.lobby_invitations (to_user_id, status);
CREATE INDEX IF NOT EXISTS ix_invitations_from ON flux.lobby_invitations (from_user_id, status);
-- Бизнес-правило: у пары (отправитель, получатель) может быть только одно
-- активное приглашение. Реализовано УНИКАЛЬНЫМ ЧАСТИЧНЫМ индексом.
CREATE UNIQUE INDEX IF NOT EXISTS uq_invitations_pending_pair
    ON flux.lobby_invitations (from_user_id, to_user_id)
    WHERE status = 'pending';

-- ---------------------------------------------------------------------
-- friendships / friend_requests
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_friendships_b
    ON flux.friendships (user_b_id, user_a_id);   -- обратное направление поиска друзей

-- Аналогично приглашениям: одна активная заявка на пару.
CREATE UNIQUE INDEX IF NOT EXISTS uq_friend_requests_pending
    ON flux.friend_requests (from_user_id, to_user_id)
    WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS ix_friend_requests_to ON flux.friend_requests (to_user_id, status);

-- ---------------------------------------------------------------------
-- tournaments / tournament_participants
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_tournaments_status_end ON flux.tournaments (status, end_time);
CREATE INDEX IF NOT EXISTS ix_tournaments_creator    ON flux.tournaments (creator_id);
CREATE INDEX IF NOT EXISTS ix_tp_tournament          ON flux.tournament_participants (tournament_id);
CREATE INDEX IF NOT EXISTS ix_tp_user                ON flux.tournament_participants (user_id);

-- ---------------------------------------------------------------------
-- flux_audit.audit_log
-- ---------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_audit_changed_at ON flux_audit.audit_log (changed_at DESC);
CREATE INDEX IF NOT EXISTS ix_audit_table_row  ON flux_audit.audit_log (table_name, row_pk);

\echo '=== 03: готово (базовые индексы созданы) ==='
