-- =====================================================================
--  Файл 09_seed.sql
--  Назначение: заполнение справочников и начальных данных.
--  Выполняется после создания объектов (файлы 00–08) и до генерации
--  тестовых данных (файл 11).
-- =====================================================================

\set ON_ERROR_STOP on
\ir _env.sql
\connect :dbname
\echo '=== 09: справочники и начальные данные ==='

-- ---------------------------------------------------------------------
-- 1. Роли (три роли из задания).
-- ---------------------------------------------------------------------
INSERT INTO flux.roles (id, code, title, level) VALUES
    (1, 'root_admin', 'Главный администратор', 3),
    (2, 'admin',      'Администратор',         2),
    (3, 'player',     'Пользователь',          1)
ON CONFLICT (id) DO UPDATE
    SET code = EXCLUDED.code, title = EXCLUDED.title, level = EXCLUDED.level;

-- ---------------------------------------------------------------------
-- 2. Игровые дисциплины.
-- ---------------------------------------------------------------------
INSERT INTO flux.games (id, code, title, players_per_match) VALUES
    (1, 'cs2',   'Counter-Strike 2', 10),
    (2, 'chess', 'Шахматы',           2)
ON CONFLICT (id) DO UPDATE
    SET code = EXCLUDED.code,
        title = EXCLUDED.title,
        players_per_match = EXCLUDED.players_per_match;

-- ---------------------------------------------------------------------
-- 3. Учётные записи.
--    Пароли хешируются pgcrypto: 'admin123' для администратора,
--    'password' для ботов (те же, что в приложении).
-- ---------------------------------------------------------------------
INSERT INTO flux.users (login, nickname, email, password_hash, role_id)
VALUES ('Admin', 'Admin', 'admin@flux.local',
        public.crypt('admin123', public.gen_salt('bf', 10)),
        (SELECT r.id FROM flux.roles r WHERE r.code = 'root_admin'))
ON CONFLICT (login) DO NOTHING;

-- Второй администратор (роль «администратор») — демонстрация разграничения прав.
INSERT INTO flux.users (login, nickname, email, password_hash, role_id)
VALUES ('Moderator', 'Moderator', 'moderator@flux.local',
        public.crypt('moderator123', public.gen_salt('bf', 10)),
        (SELECT r.id FROM flux.roles r WHERE r.code = 'admin'))
ON CONFLICT (login) DO NOTHING;

-- Боты-соперники для матчмейкинга (ники из приложения).
INSERT INTO flux.users (login, nickname, email, password_hash, role_id)
SELECT lower(n), n, lower(n) || '@bot.local',
       public.crypt('password', public.gen_salt('bf', 10)),
       (SELECT r.id FROM flux.roles r WHERE r.code = 'player')
FROM unnest(ARRAY['s1mple','ZywOo','NiKo','dev1ce','GuardiaN','olofmeister',
                  'GeT_RiGhT','coldzera','electronic','shox',
                  'Magnus','Hikaru','Fabiano','Levon','Anish']) AS n
ON CONFLICT (login) DO NOTHING;

-- Стартовые рейтинги: у всех по 1000, у администраторов — 1500 (как в приложении).
INSERT INTO flux.player_ratings (user_id, game_id, elo)
SELECT u.id, g.id,
       CASE WHEN u.nickname = 'Admin' THEN 1500
            WHEN u.email LIKE '%@bot.local' THEN 900 + (random() * 300)::integer
            ELSE 1000 END
FROM flux.users u
CROSS JOIN flux.games g
ON CONFLICT (user_id, game_id) DO NOTHING;

-- Пик рейтинга = текущий рейтинг на старте.
UPDATE flux.player_ratings
SET peak_elo = elo
WHERE peak_elo IS NULL;

-- ---------------------------------------------------------------------
-- 4. Дружеские связи и лобби для демонстрации (немного, для наглядности).
-- ---------------------------------------------------------------------
INSERT INTO flux.friendships (user_a_id, user_b_id)
SELECT least(a.id, b.id), greatest(a.id, b.id)
FROM flux.users a, flux.users b
WHERE a.nickname = 's1mple' AND b.nickname = 'ZywOo'
ON CONFLICT DO NOTHING;

INSERT INTO flux.friendships (user_a_id, user_b_id)
SELECT least(a.id, b.id), greatest(a.id, b.id)
FROM flux.users a, flux.users b
WHERE a.nickname = 'NiKo' AND b.nickname = 'dev1ce'
ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------
-- 5. Версия схемы.
-- ---------------------------------------------------------------------
INSERT INTO flux.schema_meta (version)
SELECT 1
WHERE NOT EXISTS (SELECT 1 FROM flux.schema_meta);

\echo '=== 09: готово ==='

-- Контрольный вывод
SELECT r.code AS роль, count(*) AS пользователей
FROM flux.users u JOIN flux.roles r ON r.id = u.role_id
GROUP BY r.code ORDER BY r.code;
