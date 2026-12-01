-- =====================================================================
--  Файл 07_triggers.sql
--  Назначение: триггеры — автоматическое поддержание целостности,
--              служебных полей и журнала аудита.
--
--  Реализованы четыре группы триггеров:
--    1) служебные (обновление updated_at);
--    2) аудит изменений (запись в flux_audit.audit_log);
--    3) отложенные ограничительные триггеры (CONSTRAINT TRIGGER) —
--       проверяют состав матча и корректность победителя в конце
--       транзакции, когда все строки уже вставлены;
--    4) поддержание резервирования лобби (сброс просроченного резерва).
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 07: триггеры ==='

-- =====================================================================
--  1. СЛУЖЕБНЫЕ ТРИГГЕРЫ: updated_at
-- =====================================================================

CREATE OR REPLACE FUNCTION flux.trg_touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION flux.trg_touch_updated_at() IS 'Обновляет служебное поле updated_at';

CREATE OR REPLACE TRIGGER trg_users_touch
    BEFORE UPDATE ON flux.users
    FOR EACH ROW EXECUTE FUNCTION flux.trg_touch_updated_at();

CREATE OR REPLACE TRIGGER trg_lobbies_touch
    BEFORE UPDATE ON flux.lobbies
    FOR EACH ROW EXECUTE FUNCTION flux.trg_touch_updated_at();

-- =====================================================================
--  2. АУДИТ ИЗМЕНЕНИЙ
--  Один универсальный триггер-функция подключается к нескольким таблицам.
--  Кто изменил — берётся из параметра сессии flux.actor_id, который
--  выставляет приложение (или процедура) через set_config(...).
-- =====================================================================

CREATE OR REPLACE FUNCTION flux_audit.fn_audit_trigger()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_audit, public, pg_catalog
AS $$
DECLARE
    v_actor bigint;
BEGIN
    -- идентификатор действующего пользователя; NULL — изменение вне приложения
    BEGIN
        v_actor := nullif(current_setting('flux.actor_id', true), '')::bigint;
    EXCEPTION WHEN OTHERS THEN
        v_actor := NULL;
    END;

    IF TG_OP = 'INSERT' THEN
        INSERT INTO flux_audit.audit_log (table_name, operation, row_pk, new_data, changed_by)
        VALUES (TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, 'I',
                to_jsonb(NEW) ->> 'id', to_jsonb(NEW), v_actor);
        RETURN NEW;

    ELSIF TG_OP = 'UPDATE' THEN
        INSERT INTO flux_audit.audit_log (table_name, operation, row_pk, old_data, new_data, changed_by)
        VALUES (TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, 'U',
                to_jsonb(NEW) ->> 'id', to_jsonb(OLD), to_jsonb(NEW), v_actor);
        RETURN NEW;

    ELSE  -- DELETE
        INSERT INTO flux_audit.audit_log (table_name, operation, row_pk, old_data, changed_by)
        VALUES (TG_TABLE_SCHEMA || '.' || TG_TABLE_NAME, 'D',
                to_jsonb(OLD) ->> 'id', to_jsonb(OLD), v_actor);
        RETURN OLD;
    END IF;
END;
$$;

COMMENT ON FUNCTION flux_audit.fn_audit_trigger()
    IS 'Универсальный триггер аудита: пишет старые/новые значения в формате jsonb';

-- Аудит учётных записей: кто, когда и какие поля изменил.
CREATE OR REPLACE TRIGGER trg_users_audit
    AFTER INSERT OR UPDATE OR DELETE ON flux.users
    FOR EACH ROW EXECUTE FUNCTION flux_audit.fn_audit_trigger();

-- Аудит лобби: важно для разбора конфликтов резервирования.
CREATE OR REPLACE TRIGGER trg_lobbies_audit
    AFTER INSERT OR UPDATE OR DELETE ON flux.lobbies
    FOR EACH ROW EXECUTE FUNCTION flux_audit.fn_audit_trigger();

-- Аудит турниров.
CREATE OR REPLACE TRIGGER trg_tournaments_audit
    AFTER INSERT OR UPDATE OR DELETE ON flux.tournaments
    FOR EACH ROW EXECUTE FUNCTION flux_audit.fn_audit_trigger();

-- Аудит матчей (без статистики игроков — она объёмная).
CREATE OR REPLACE TRIGGER trg_matches_audit
    AFTER INSERT OR UPDATE OR DELETE ON flux.matches
    FOR EACH ROW EXECUTE FUNCTION flux_audit.fn_audit_trigger();

-- =====================================================================
--  3. ОГРАНИЧИТЕЛЬНЫЕ ТРИГГЕРЫ (CONSTRAINT TRIGGER)
--  Проверка выполняется в конце транзакции (DEFERRABLE INITIALLY DEFERRED):
--  процедура sp_match_add вставляет матч и статистику несколькими
--  операторами, поэтому промежуточное состояние неполное — проверять
--  состав можно только на COMMIT.
-- =====================================================================

-- 3.1. Состав матча должен соответствовать дисциплине:
--      число участников = players_per_match, а признак победы выставлен
--      либо всем игрокам одной команды, либо никому (ничья).
CREATE OR REPLACE FUNCTION flux.trg_check_match_composition()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, public, pg_catalog
AS $$
DECLARE
    v_match_id bigint;
    v_need     smallint;
    v_cnt      integer;
    v_winners  integer;
    v_teams    integer;
    v_win_teams integer;
BEGIN
    v_match_id := COALESCE(NEW.match_id, OLD.match_id);

    -- матч мог быть удалён каскадом — тогда проверять нечего
    IF NOT EXISTS (SELECT 1 FROM flux.matches m WHERE m.id = v_match_id) THEN
        RETURN NULL;
    END IF;

    SELECT g.players_per_match INTO v_need
    FROM flux.matches m JOIN flux.games g ON g.id = m.game_id
    WHERE m.id = v_match_id;

    SELECT count(*),
           count(*) FILTER (WHERE mp.is_winner),
           count(DISTINCT mp.team) FILTER (WHERE mp.team > 0),
           count(DISTINCT mp.team) FILTER (WHERE mp.is_winner)
      INTO v_cnt, v_winners, v_teams, v_win_teams
    FROM flux.match_players mp
    WHERE mp.match_id = v_match_id;

    IF v_cnt <> v_need THEN
        RAISE EXCEPTION 'Матч % : требуется % участников, в составе %',
                        v_match_id, v_need, v_cnt
            USING ERRCODE = '23514';
    END IF;

    IF v_teams > 2 THEN
        RAISE EXCEPTION 'Матч % : недопустимое число команд (%)', v_match_id, v_teams
            USING ERRCODE = '23514';
    END IF;

    -- все победители обязаны быть в одной команде
    IF v_winners > 0 AND v_win_teams <> 1 THEN
        RAISE EXCEPTION 'Матч % : победителями должны быть все игроки одной команды',
                        v_match_id USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$$;

-- (ограничительные триггеры не поддерживают CREATE OR REPLACE — пересоздаём)
DROP TRIGGER IF EXISTS trg_match_players_composition ON flux.match_players;
CREATE CONSTRAINT TRIGGER trg_match_players_composition
    AFTER INSERT OR UPDATE OR DELETE ON flux.match_players
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION flux.trg_check_match_composition();

COMMENT ON TRIGGER trg_match_players_composition ON flux.match_players
    IS 'Проверка состава матча в конце транзакции';

-- 3.2. Победитель матча обязан быть его участником.
CREATE OR REPLACE FUNCTION flux.trg_check_match_winner()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, public, pg_catalog
AS $$
BEGIN
    IF NEW.winner_id IS NULL THEN
        RETURN NULL;
    END IF;

    -- триггер отложенный: к моменту проверки матч мог быть уже удалён
    IF NOT EXISTS (SELECT 1 FROM flux.matches m WHERE m.id = NEW.id) THEN
        RETURN NULL;
    END IF;

    IF NOT EXISTS (SELECT 1 FROM flux.match_players mp
                   WHERE mp.match_id = NEW.id AND mp.user_id = NEW.winner_id) THEN
        RAISE EXCEPTION 'Победитель матча % не входит в состав участников', NEW.id
            USING ERRCODE = '23514';
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_matches_winner_member ON flux.matches;
CREATE CONSTRAINT TRIGGER trg_matches_winner_member
    AFTER INSERT OR UPDATE OF winner_id ON flux.matches
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW EXECUTE FUNCTION flux.trg_check_match_winner();

COMMENT ON TRIGGER trg_matches_winner_member ON flux.matches
    IS 'Победитель должен быть участником матча';

-- =====================================================================
--  4. ПОДДЕРЖАНИЕ РЕЗЕРВИРОВАНИЯ ЛОББИ
--  Если резерв просрочен, запись при следующем обращении автоматически
--  освобождается — резерв не «зависает» из-за упавшего клиента.
-- =====================================================================

CREATE OR REPLACE FUNCTION flux.trg_lobby_reservation_guard()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF NEW.status = 'reserved' THEN
        IF NEW.reserved_until IS NULL THEN
            RAISE EXCEPTION 'Резервирование лобби % без срока недопустимо', NEW.id
                USING ERRCODE = '23514';
        END IF;
        IF NEW.reserved_until <= now() THEN
            -- просроченный резерв немедленно снимается
            NEW.status            := 'open';
            NEW.reservation_token := NULL;
            NEW.reserved_at       := NULL;
            NEW.reserved_until    := NULL;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE OR REPLACE TRIGGER trg_lobbies_reservation_guard
    BEFORE INSERT OR UPDATE ON flux.lobbies
    FOR EACH ROW EXECUTE FUNCTION flux.trg_lobby_reservation_guard();

COMMENT ON TRIGGER trg_lobbies_reservation_guard ON flux.lobbies
    IS 'Не даёт сохранить просроченный или бессрочный резерв лобби';

-- =====================================================================
--  5. АВТООБНОВЛЕНИЕ СЧЁТЧИКОВ РЕЙТИНГА ПРИ УДАЛЕНИИ СТАТИСТИКИ
--  (страховка: если строку match_players удалили напрямую, а не через
--   процедуру, счётчики всё равно не разъедутся)
-- =====================================================================

CREATE OR REPLACE FUNCTION flux.trg_match_players_after_delete()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = flux, flux_api, public, pg_catalog
AS $$
DECLARE
    v_game_code text;
BEGIN
    IF pg_trigger_depth() > 1 THEN
        RETURN NULL;   -- вложенные вызовы не обрабатываем
    END IF;

    SELECT g.code INTO v_game_code
    FROM flux.matches m JOIN flux.games g ON g.id = m.game_id
    WHERE m.id = OLD.match_id;

    IF v_game_code IS NOT NULL
       AND EXISTS (SELECT 1 FROM flux.matches m WHERE m.id = OLD.match_id) THEN
        PERFORM flux_api.sp_recalculate_rating(OLD.user_id, v_game_code);
    END IF;

    RETURN NULL;
END;
$$;

CREATE OR REPLACE TRIGGER trg_match_players_after_delete
    AFTER DELETE ON flux.match_players
    FOR EACH ROW EXECUTE FUNCTION flux.trg_match_players_after_delete();

COMMENT ON TRIGGER trg_match_players_after_delete ON flux.match_players
    IS 'Пересчёт рейтинга игрока при удалении строки статистики';

\echo '=== 07: готово (10 триггеров) ==='
