-- =====================================================================
--  Курсовой проект: «Реализация базы данных турнирной платформы
--  с рейтингом с применением технологии сравнения SQL и NoSQL решений»
--  СУБД: PostgreSQL 17
--
--  Файл 00_create_db.sql
--  Назначение: создание базы данных, схем, расширений и ролей уровня
--              сервера. Выполняется ОДИН раз от имени суперпользователя.
--
--  Запуск (из командной строки):
--      psql -U postgres -f 00_create_db.sql
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\echo '=== 00: создание базы данных и ролей сервера ==='

-- ---------------------------------------------------------------------
-- 1. Роли уровня сервера.
--    Групповые роли соответствуют трём ролям предметной области:
--      flux_root_admin  — главный администратор;
--      flux_admin       — администратор;
--      flux_player      — пользователь (игрок).
--    Приложение подключается одной учётной записью flux_app, а признак
--    роли хранится в таблице flux.roles и проверяется процедурами.
-- ---------------------------------------------------------------------
DO
$$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'flux_root_admin') THEN
        CREATE ROLE flux_root_admin NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'flux_admin') THEN
        CREATE ROLE flux_admin NOLOGIN;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'flux_player') THEN
        CREATE ROLE flux_player NOLOGIN;
    END IF;
    -- учётная запись, от имени которой работает приложение Flux
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'flux_app') THEN
        CREATE ROLE flux_app LOGIN PASSWORD 'flux_app_pwd' CONNECTION LIMIT 50;
    END IF;
END
$$;

-- ---------------------------------------------------------------------
-- 2. База данных. Кодировка UTF8 обязательна: в БД хранятся русские
--    названия ролей, турниров и JSON-документы с кириллицей.
-- ---------------------------------------------------------------------
SELECT format('CREATE DATABASE %I ENCODING ''UTF8'' TEMPLATE template0', :'dbname')
WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = :'dbname')
\gexec

\connect :dbname

-- ---------------------------------------------------------------------
-- 3. Схемы.
--    flux         — реляционная (SQL) модель данных, 3НФ;
--    flux_nosql   — документная (NoSQL) модель на jsonb, используется
--                   для сравнения подходов;
--    flux_audit   — журнал изменений, заполняется триггерами;
--    flux_api     — функции и процедуры доступа к данным (весь API БД).
-- ---------------------------------------------------------------------
CREATE SCHEMA IF NOT EXISTS flux;
CREATE SCHEMA IF NOT EXISTS flux_nosql;
CREATE SCHEMA IF NOT EXISTS flux_audit;
CREATE SCHEMA IF NOT EXISTS flux_api;

COMMENT ON SCHEMA flux       IS 'Реляционная модель турнирной платформы (3НФ)';
COMMENT ON SCHEMA flux_nosql IS 'Документная модель (jsonb) для сравнения SQL и NoSQL';
COMMENT ON SCHEMA flux_audit IS 'Журнал аудита изменений данных';
COMMENT ON SCHEMA flux_api   IS 'Хранимые функции и процедуры — единственный способ доступа к данным';

-- ---------------------------------------------------------------------
-- 4. Расширения.
--    pgcrypto          — bcrypt-хеширование паролей (crypt, gen_salt('bf')),
--                        то же, что делает BCrypt.Net в приложении;
--    pg_stat_statements — сбор статистики выполнения запросов
--                        (нужен для раздела «Тестирование производительности»);
--    pg_trgm           — триграммный поиск по нику (индекс GIN).
-- ---------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS pg_trgm;

DO
$$
BEGIN
    BEGIN
        EXECUTE 'CREATE EXTENSION IF NOT EXISTS pg_stat_statements';
    EXCEPTION WHEN OTHERS THEN
        RAISE NOTICE 'pg_stat_statements не создан (%): добавьте shared_preload_libraries в postgresql.conf',
                     SQLERRM;
    END;
END
$$;

-- ---------------------------------------------------------------------
-- 5. Привилегии по умолчанию: приложение не работает с таблицами напрямую,
--    ему разрешено только ВЫПОЛНЯТЬ объекты схемы flux_api.
-- ---------------------------------------------------------------------
REVOKE ALL ON SCHEMA flux, flux_nosql, flux_audit FROM PUBLIC;
REVOKE ALL ON SCHEMA flux_api FROM PUBLIC;

GRANT USAGE ON SCHEMA flux_api TO flux_app, flux_player, flux_admin, flux_root_admin;

-- ON ROUTINES охватывает и функции, и процедуры
ALTER DEFAULT PRIVILEGES IN SCHEMA flux_api
    GRANT EXECUTE ON ROUTINES TO flux_app, flux_player, flux_admin, flux_root_admin;

-- PostgreSQL по умолчанию разрешает EXECUTE роли PUBLIC. Для API доступа
-- к данным это не нужно: единственный потребитель — flux_app.
--
-- ВАЖНО: встроенное право PUBLIC эта команда не снимает (проверено на
-- PostgreSQL 17), поэтому окончательный отзыв выполняется явно в конце
-- 16_app_support.sql, когда созданы все функции и процедуры. Здесь
-- команда оставлена для единообразия и на случай смены поведения СУБД.
ALTER DEFAULT PRIVILEGES IN SCHEMA flux_api
    REVOKE EXECUTE ON ROUTINES FROM PUBLIC;

\echo '=== 00: готово (база данных, схемы flux / flux_nosql / flux_audit / flux_api) ==='
