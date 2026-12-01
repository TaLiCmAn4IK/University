-- =====================================================================
--  Файл 08_security.sql
--  Назначение: разграничение прав доступа на уровне СУБД.
--
--  Задание требует, чтобы доступ к данным осуществлялся ТОЛЬКО через
--  процедуры. Это обеспечено технически:
--    * приложению (роль flux_app) не выданы права SELECT/INSERT/UPDATE/
--      DELETE ни на одну таблицу схемы flux;
--    * выданы только права EXECUTE на объекты схемы flux_api;
--    * дополнительно настроена защита на уровне строк (RLS) для
--      пользовательских ролей — на случай прямого доступа;
--    * создана отдельная аналитическая роль flux_report с доступом
--      только на представления (без персональных данных).
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 08: права доступа и защита на уровне строк ==='

-- ---------------------------------------------------------------------
-- 1. Закрываем схему public и служебные схемы от всех.
-- ---------------------------------------------------------------------
REVOKE CREATE ON SCHEMA public FROM PUBLIC;
REVOKE ALL ON SCHEMA flux, flux_nosql, flux_audit FROM PUBLIC;
REVOKE ALL ON ALL TABLES    IN SCHEMA flux, flux_nosql, flux_audit FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA flux, flux_nosql, flux_audit FROM PUBLIC;

-- ---------------------------------------------------------------------
-- 2. Иерархия групповых ролей: пользователь → администратор →
--    главный администратор. Роли наследуют права друг друга.
--
--    ВАЖНО: учётная запись приложения flux_app НЕ включается в эти
--    групповые роли. Раньше здесь стояло «GRANT flux_player TO flux_app»,
--    из-за чего приложение через наследование получало прямые права
--    SELECT/INSERT/DELETE на flux.queue_entries, flux.match_acks и
--    flux.lobby_invitations. Это противоречило требованию задания
--    «доступ к данным — только через процедуры». Теперь flux_app имеет
--    исключительно права EXECUTE на схему flux_api.
-- ---------------------------------------------------------------------
GRANT flux_player TO flux_admin;
GRANT flux_admin  TO flux_root_admin;
REVOKE flux_player FROM flux_app;   -- на случай базы, созданной старой версией скрипта

-- ---------------------------------------------------------------------
-- 3. Единственное, что разрешено приложению — вызов процедур и функций.
-- ---------------------------------------------------------------------
GRANT EXECUTE ON ALL FUNCTIONS  IN SCHEMA flux_api
    TO flux_app, flux_player, flux_admin, flux_root_admin;
GRANT EXECUTE ON ALL PROCEDURES IN SCHEMA flux_api
    TO flux_app, flux_player, flux_admin, flux_root_admin;
GRANT USAGE ON SCHEMA flux_api TO flux_app;

-- Функции, создаваемые позже (файлы 15 и 16), тоже должны быть доступны
-- приложению и закрыты для остальных.
ALTER DEFAULT PRIVILEGES IN SCHEMA flux_api
    GRANT EXECUTE ON ROUTINES TO flux_app, flux_player, flux_admin, flux_root_admin;

-- По умолчанию PostgreSQL разрешает EXECUTE любой роли (PUBLIC). Для API
-- это лишнее: вызывать процедуры должен только flux_app. Явно закрываем.
-- ВНИМАНИЕ: ALTER DEFAULT PRIVILEGES ... REVOKE EXECUTE ON ROUTINES
-- FROM PUBLIC встроенное право PUBLIC не снимает (проверено на PG 17),
-- поэтому для функций и процедур из файлов 15 и 16 окончательный отзыв
-- повторяется в конце 16_app_support.sql.
REVOKE EXECUTE ON ALL FUNCTIONS  IN SCHEMA flux_api FROM PUBLIC;
REVOKE EXECUTE ON ALL PROCEDURES IN SCHEMA flux_api FROM PUBLIC;
ALTER DEFAULT PRIVILEGES IN SCHEMA flux_api
    REVOKE EXECUTE ON ROUTINES FROM PUBLIC;

COMMENT ON SCHEMA flux_api IS 'API базы данных: единственный путь доступа приложения к данным';

-- Настройки сессии приложения: короткий search_path и тайм-аут на запрос.
ALTER ROLE flux_app SET search_path = flux_api, public;
ALTER ROLE flux_app SET statement_timeout = '30s';
ALTER ROLE flux_app SET idle_in_transaction_session_timeout = '60s';

-- ---------------------------------------------------------------------
-- 4. Аналитическая роль: только представления, без персональных данных
--    (нет доступа к users, паролям и аватарам).
-- ---------------------------------------------------------------------
DO
$$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'flux_report') THEN
        CREATE ROLE flux_report LOGIN PASSWORD 'flux_report_pwd';
    END IF;
END
$$;

GRANT USAGE ON SCHEMA flux TO flux_report;
GRANT SELECT ON flux.v_leaderboard,
                flux.v_leaderboard_cs2,
                flux.v_leaderboard_chess,
                flux.v_player_statistics,
                flux.v_match_details,
                flux.v_tournament_list,
                flux.v_lobby_state
    TO flux_report;

-- ---------------------------------------------------------------------
-- 5. Защита на уровне строк (Row Level Security).
--    Приложение работает через SECURITY DEFINER-процедуры, но если
--    пользовательская роль получит прямой доступ к таблице, RLS
--    ограничит её своими строками. Идентификатор пользователя передаётся
--    в параметре сессии flux.actor_id (set_config).
-- ---------------------------------------------------------------------

-- Очередь: игрок видит только свою запись.
ALTER TABLE flux.queue_entries ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, DELETE ON flux.queue_entries TO flux_player;

-- CREATE POLICY не поддерживает IF NOT EXISTS, поэтому политика сначала
-- удаляется: скрипт можно запускать повторно на уже настроенной базе.
DROP POLICY IF EXISTS queue_own_rows ON flux.queue_entries;
CREATE POLICY queue_own_rows ON flux.queue_entries
    FOR ALL TO flux_player
    USING (user_id = nullif(current_setting('flux.actor_id', true), '')::bigint)
    WITH CHECK (user_id = nullif(current_setting('flux.actor_id', true), '')::bigint);

-- Окно готовности: игрок видит только свои приглашения.
ALTER TABLE flux.match_acks ENABLE ROW LEVEL SECURITY;
GRANT SELECT, UPDATE ON flux.match_acks TO flux_player;

DROP POLICY IF EXISTS acks_own_rows ON flux.match_acks;
CREATE POLICY acks_own_rows ON flux.match_acks
    FOR SELECT TO flux_player
    USING (user_id = nullif(current_setting('flux.actor_id', true), '')::bigint);

DROP POLICY IF EXISTS acks_own_update ON flux.match_acks;
CREATE POLICY acks_own_update ON flux.match_acks
    FOR UPDATE TO flux_player
    USING (user_id = nullif(current_setting('flux.actor_id', true), '')::bigint)
    WITH CHECK (user_id = nullif(current_setting('flux.actor_id', true), '')::bigint);

-- Приглашения в лобби: видны обеим сторонам (отправителю и получателю).
ALTER TABLE flux.lobby_invitations ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON flux.lobby_invitations TO flux_player;

DROP POLICY IF EXISTS invitations_own_rows ON flux.lobby_invitations;
CREATE POLICY invitations_own_rows ON flux.lobby_invitations
    FOR SELECT TO flux_player
    USING (from_user_id = nullif(current_setting('flux.actor_id', true), '')::bigint
        OR to_user_id   = nullif(current_setting('flux.actor_id', true), '')::bigint);

-- Администраторы видят все строки этих таблиц.
DROP POLICY IF EXISTS queue_admin_all ON flux.queue_entries;
CREATE POLICY queue_admin_all ON flux.queue_entries
    FOR ALL TO flux_admin
    USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS acks_admin_all ON flux.match_acks;
CREATE POLICY acks_admin_all ON flux.match_acks
    FOR ALL TO flux_admin
    USING (true) WITH CHECK (true);

DROP POLICY IF EXISTS invitations_admin_all ON flux.lobby_invitations;
CREATE POLICY invitations_admin_all ON flux.lobby_invitations
    FOR ALL TO flux_admin
    USING (true) WITH CHECK (true);

COMMENT ON POLICY queue_own_rows ON flux.queue_entries
    IS 'Игрок видит только свою запись в очереди';

-- ---------------------------------------------------------------------
-- 6. Итоговая матрица прав (для пояснительной записки).
-- ---------------------------------------------------------------------
DO
$$
DECLARE
    r record;
BEGIN
    RAISE NOTICE 'Права ролей на схему flux:';
    FOR r IN
        SELECT grantee, privilege_type, count(*) AS objects
        FROM information_schema.table_privileges
        WHERE table_schema IN ('flux', 'flux_audit', 'flux_nosql')
        GROUP BY grantee, privilege_type
        ORDER BY grantee, privilege_type
    LOOP
        RAISE NOTICE '  % : % — объектов %', r.grantee, r.privilege_type, r.objects;
    END LOOP;
END
$$;

\echo '=== 08: готово (права выданы, RLS настроена) ==='
