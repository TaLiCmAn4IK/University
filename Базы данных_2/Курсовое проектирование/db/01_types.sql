-- =====================================================================
--  Файл 01_types.sql
--  Назначение: пользовательские типы данных — домены и перечисления.
--              Вынесены отдельно, чтобы ограничения предметной области
--              были описаны один раз и переиспользовались в таблицах,
--              функциях и процедурах.
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 01: домены и перечисления ==='

-- ---------------------------------------------------------------------
-- ДОМЕНЫ
-- ---------------------------------------------------------------------

-- Рейтинг Elo: целое число в допустимом диапазоне. Домен наследует
-- ограничение во все колонки, где он используется (users → рейтинги,
-- match_players → elo_before / elo_after), поэтому проверка пишется
-- один раз.
-- Скрипты должны допускать повторный запуск (развёртывание «поверх»
-- существующей базы не должно падать), поэтому создание обёрнуто в DO-блок
-- с проверкой каталога pg_type.
DO
$$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_type t
                   JOIN pg_namespace n ON n.oid = t.typnamespace
                   WHERE n.nspname = 'flux' AND t.typname = 'elo_value') THEN
        CREATE DOMAIN flux.elo_value AS integer
            CONSTRAINT ck_elo_range CHECK (VALUE BETWEEN 0 AND 5000);
    END IF;

    -- Никнейм/логин: 3–20 символов, буквы, цифры и «_.-» (как в приложении).
    IF NOT EXISTS (SELECT 1 FROM pg_type t
                   JOIN pg_namespace n ON n.oid = t.typnamespace
                   WHERE n.nspname = 'flux' AND t.typname = 'account_name') THEN
        CREATE DOMAIN flux.account_name AS varchar(64)
            CONSTRAINT ck_account_name_fmt CHECK (VALUE ~ '^[A-Za-z0-9_.-]{3,20}$');
    END IF;
END
$$;

COMMENT ON DOMAIN flux.elo_value IS 'Рейтинг Elo игрока: 0..5000, по умолчанию 1000';
COMMENT ON DOMAIN flux.account_name IS 'Логин или никнейм: 3–20 символов [A-Za-z0-9_.-]';

-- ---------------------------------------------------------------------
-- ПЕРЕЧИСЛЕНИЯ (ENUM).
-- В приложении на C# это обычные enum: значения сопоставляются по имени,
-- поэтому в БД они хранятся строками в нижнем регистре.
-- ---------------------------------------------------------------------

-- Все перечисления создаются через DO-блок с проверкой каталога, чтобы
-- повторный запуск скрипта на уже развёрнутой базе не завершался ошибкой
-- «type ... already exists».
DO
$$
BEGIN
    -- Статус приглашения в лобби (Flux.Models.InvitationStatus)
    IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                   WHERE n.nspname = 'flux' AND t.typname = 'invitation_status') THEN
        CREATE TYPE flux.invitation_status AS ENUM (
            'pending',    -- отправлено, ждёт реакции получателя
            'accepted',   -- получатель принял
            'declined',   -- получатель отклонил
            'expired',    -- истекло по времени (2 минуты)
            'cancelled'   -- отменено отправителем
        );
    END IF;

    -- Статус заявки в друзья (Flux.Models.FriendRequestStatus)
    IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                   WHERE n.nspname = 'flux' AND t.typname = 'friend_request_status') THEN
        CREATE TYPE flux.friend_request_status AS ENUM ('pending', 'accepted', 'declined');
    END IF;

    -- Статус турнира (Flux.Models.TournamentStatus)
    IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                   WHERE n.nspname = 'flux' AND t.typname = 'tournament_status') THEN
        CREATE TYPE flux.tournament_status AS ENUM (
            'registration', -- идёт регистрация участников
            'finished',     -- завершён, победитель определён
            'cancelled'     -- отменён администратором
        );
    END IF;

    -- Статус игрового лобби. Значение reserved означает, что лобби
    -- зарезервировано под конкретный матч на время reserved_until.
    IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                   WHERE n.nspname = 'flux' AND t.typname = 'lobby_status') THEN
        CREATE TYPE flux.lobby_status AS ENUM ('open', 'reserved', 'in_match', 'closed');
    END IF;

    -- Статус предложения матча (окно готовности, заменяет MatchAck-предложение)
    IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                   WHERE n.nspname = 'flux' AND t.typname = 'proposal_status') THEN
        CREATE TYPE flux.proposal_status AS ENUM ('pending', 'accepted', 'declined', 'expired', 'completed');
    END IF;

    -- Ответ конкретного игрока в окне готовности (Flux.Models.MatchAckStatus)
    IF NOT EXISTS (SELECT 1 FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
                   WHERE n.nspname = 'flux' AND t.typname = 'ack_status') THEN
        CREATE TYPE flux.ack_status AS ENUM ('pending', 'accepted', 'declined');
    END IF;
END
$$;

COMMENT ON TYPE flux.invitation_status    IS 'Статус приглашения в игровое лобби';
COMMENT ON TYPE flux.proposal_status      IS 'Статус предложения матча (окно готовности)';
COMMENT ON TYPE flux.ack_status           IS 'Ответ игрока в окне готовности';
COMMENT ON TYPE flux.lobby_status         IS 'Статус игрового лобби, в т.ч. резервирование';

\echo '=== 01: готово (домены elo_value, account_name; 6 перечислений) ==='
