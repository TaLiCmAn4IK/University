# База данных турнирной платформы Flux (PostgreSQL)

Курсовой проект по дисциплине «Базы данных».
Тема: **«Реализация базы данных турнирной платформы с рейтингом с применением технологии сравнения SQL и NoSQL решений»**.

База данных реализована в PostgreSQL 17 и содержит:

* реляционную модель — 18 таблиц в 3НФ (схема `flux`);
* документную (NoSQL) модель тех же данных на `jsonb` — 3 коллекции (схема `flux_nosql`);
* 100 объектов API — **единственный** способ доступа к данным (схема `flux_api`):
  51 функция чтения (`fn_*`) и 49 объектов изменения (`sp_*`); из них 82 функции
  (`FUNCTION`) и 18 процедур (`PROCEDURE`);
* 9 представлений, 73 индекса, 10 триггеров, 6 перечислений, 2 домена, 34 ограничения CHECK;
* журнал аудита (схема `flux_audit`), разграничение прав и защиту на уровне строк (RLS);
* процедуры импорта и экспорта JSON;
* набор тестовых данных 126 000+ строк и скрипты замера производительности.

---

## 1. Что нужно установить

| Компонент | Версия | Зачем |
|---|---|---|
| PostgreSQL | 16 или 17 (проверено на 17) | СУБД |
| pgAdmin 4 | идёт в комплекте | просмотр объектов и скриншоты |
| psql | идёт в комплекте | запуск скриптов |
| Visual Studio 2022 / Rider | — | сборка приложения Flux |
| .NET SDK 8 | — | сборка приложения Flux |

### Установка PostgreSQL (Windows)

1. Скачать установщик с сайта EDB:
   `https://www.enterprisedb.com/downloads/postgres-postgresql-downloads`
   (выбрать версию 17, платформа Windows x86-64).
2. Запустить, оставить компоненты **PostgreSQL Server**, **pgAdmin 4**,
   **Command Line Tools**.
3. Пароль суперпользователя `postgres` — **запомнить**, он понадобится.
4. Порт оставить `5432`.
5. Добавить в `PATH` каталог `C:\Program Files\PostgreSQL\17\bin`,
   чтобы команда `psql` работала из консоли.
6. Проверить:

```powershell
psql --version
```

### Включение `pg_stat_statements` (для раздела «Тестирование производительности»)

Открыть `C:\Program Files\PostgreSQL\17\data\postgresql.conf`, найти строку
`shared_preload_libraries` и привести к виду:

```
shared_preload_libraries = 'pg_stat_statements'
```

Перезапустить службу:

```powershell
Restart-Service postgresql-x64-17
```

Без этого шага всё остальное работает, но не будет статистики запросов
(скрипт `00_create_db.sql` выдаст только NOTICE).

---

## 2. Развёртывание базы данных

Из каталога `db`:

```powershell
.\run_all.ps1
```

Скрипт спросит пароль пользователя `postgres` и последовательно выполнит все
файлы. Варианты запуска:

```powershell
.\run_all.ps1 -SkipGenerate      # только структура и небольшие данные (без 126 000 строк)
.\run_all.ps1 -SkipPerf -SkipNoSql
.\run_all.ps1 -Port 5433 -PgUser postgres
.\run_all.ps1 -DbName flux_test  # развернуть в базу с другим именем
```

Имя базы задаётся переменной `dbname`, которую `run_all.ps1` передаёт в `psql`.
Если SQL-файлы запускаются вручную без `-v dbname=...`, используется
`flux_tournament` (значение по умолчанию из `_env.sql`).

Если политика PowerShell запрещает запуск скриптов:

```powershell
powershell -ExecutionPolicy Bypass -File .\run_all.ps1
```

### Ручной запуск (если нужен полный контроль)

```powershell
$env:PGPASSWORD = "ваш_пароль"
$env:PGCLIENTENCODING = "UTF8"

psql -h localhost -U postgres -d postgres           -f 00_create_db.sql
psql -h localhost -U postgres -d flux_tournament    -f 01_types.sql
psql -h localhost -U postgres -d flux_tournament    -f 02_tables.sql
psql -h localhost -U postgres -d flux_tournament    -f 03_indexes.sql
psql -h localhost -U postgres -d flux_tournament    -f 04_views.sql
psql -h localhost -U postgres -d flux_tournament    -f 05_functions.sql
psql -h localhost -U postgres -d flux_tournament    -f 06_procedures.sql
psql -h localhost -U postgres -d flux_tournament    -f 07_triggers.sql
psql -h localhost -U postgres -d flux_tournament    -f 08_security.sql
psql -h localhost -U postgres -d flux_tournament    -f 09_seed.sql
psql -h localhost -U postgres -d flux_tournament    -f 10_api_smoke_test.sql
psql -h localhost -U postgres -d flux_tournament    -f 11_generate_test_data.sql
psql -h localhost -U postgres -d flux_tournament    -f 12_perf_tests.sql
psql -h localhost -U postgres -d flux_tournament    -f 13_nosql_document_model.sql
psql -h localhost -U postgres -d flux_tournament    -f 14_nosql_benchmark.sql
psql -h localhost -U postgres -d flux_tournament    -f 15_import_export.sql
psql -h localhost -U postgres -d flux_tournament    -f 16_app_support.sql
```

Чтобы развернуть базу с другим именем вручную, добавьте к каждой команде
`-v dbname=имя_базы` (для `00_create_db.sql` — тоже).

> Для ручной работы в psql используйте `.\psql.ps1` вместо обычного `psql`:
> ```powershell
> .\psql.ps1                          # войти в консоль psql
> .\psql.ps1 -f 12_perf_tests.sql     # выполнить скрипт
> .\psql.ps1 -c "select 1;"           # выполнить команду
> ```
> Скрипт сам выставляет UTF-8 и `LC_ALL=C`, поэтому служебные сообщения
> psql (`Time: ... ms`, `(1 row)`) не превращаются в «ромбики с ?».

### Полная переустановка «с нуля»

```powershell
psql -U postgres -d postgres -c "DROP DATABASE IF EXISTS flux_tournament WITH (FORCE);"
.\run_all.ps1
```

### Повторный запуск на уже развёрнутой базе

Все скрипты идемпотентны: `run_all.ps1` можно запускать повторно, не удаляя
базу. Проверено двойным прогоном всех 17 скриптов подряд.

| Объект | Как обеспечена идемпотентность |
|---|---|
| домены, перечисления (`01`) | `DO`-блок с проверкой `pg_type` |
| таблицы (`02`) | `CREATE TABLE IF NOT EXISTS`; единственный `ALTER TABLE ADD CONSTRAINT` обёрнут в `DO` с проверкой `pg_constraint` |
| индексы (`03`) | `CREATE [UNIQUE] INDEX IF NOT EXISTS` |
| представления, функции (`04`–`06`) | `CREATE OR REPLACE` |
| триггеры (`07`) | `CREATE OR REPLACE` для обычных, `DROP TRIGGER IF EXISTS` для ограничительных |
| политики RLS (`08`) | `DROP POLICY IF EXISTS` перед `CREATE POLICY` |
| справочники (`09`) | `ON CONFLICT DO NOTHING / DO UPDATE` |
| тестовые данные (`11`) | если игроки `@test.local` уже есть, генерация пропускается (`\if`) |
| документная модель (`13`) | `DROP TABLE IF EXISTS` + повторное заполнение |

Важно: `11_generate_test_data.sql` **не** добавляет второй раз 5 000 игроков и
126 000 строк статистики — иначе цифры замеров производительности перестали бы
соответствовать данным в пояснительной записке.

---

## 3. Состав файлов

| Файл | Содержание |
|---|---|
| `00_create_db.sql` | база данных (по умолчанию `flux_tournament`), схемы `flux` / `flux_nosql` / `flux_audit` / `flux_api`, роли СУБД, расширения `pgcrypto`, `pg_trgm`, `pg_stat_statements` |
| `_env.sql` | имя целевой базы: значение `-v dbname=...` или `flux_tournament` по умолчанию (подключается из остальных скриптов) |
| `01_types.sql` | домены `elo_value`, `account_name`; 6 перечислений (статусы приглашений, турниров, лобби, предложений, подтверждений, заявок) |
| `02_tables.sql` | 17 таблиц: ключи, внешние ключи, ограничения CHECK, комментарии (18-я таблица, `matchmaker_locks`, добавляется в `16_app_support.sql`) |
| `03_indexes.sql` | базовые индексы: по внешним ключам, уникальные частичные индексы бизнес-правил, триграммный индекс поиска |
| `04_views.sql` | 9 представлений: лидерборды, статистика, детали матча, турниры, лобби, очередь |
| `05_functions.sql` | функции чтения и расчёта (Elo, уровень, лидерборд, статистика, поиск, лобби, турниры, аудит) |
| `06_procedures.sql` | процедуры изменения данных (пользователи, матчи с расчётом Elo, очередь, окно готовности, лобби и резервирование, друзья, турниры) |
| `07_triggers.sql` | 10 триггеров: аудит, `updated_at`, отложенные проверки состава матча, защита резервирования |
| `08_security.sql` | иерархия ролей, права только на `flux_api`, RLS, аналитическая роль `flux_report` |
| `09_seed.sql` | справочники (роли, дисциплины), администраторы, боты-соперники |
| `10_api_smoke_test.sql` | функциональный тест API — 13 проверок предметной области |
| `11_generate_test_data.sql` | генерация 5 000 игроков, 15 000 матчей, **126 000 строк статистики**, лобби, турниров, друзей |
| `12_perf_tests.sql` | планы `EXPLAIN (ANALYZE, BUFFERS)` «до/после» индексов, влияние триггеров на массовую вставку, `pg_stat_statements` |
| `13_nosql_document_model.sql` | документная модель на `jsonb`: игроки, матчи, лобби + GIN-индексы и индексы по выражениям |
| `14_nosql_benchmark.sql` | сравнение SQL и NoSQL по 7 сценариям чтения + запись + размер данных |
| `15_import_export.sql` | `sp_import_json`, `sp_import_json_file`, `fn_export_json`, `sp_export_json_file` |
| `16_app_support.sql` | функции и процедуры, которые вызывает клиент Flux: очередь и пул игроков, блокировка матчмейкера, предложения матча и их снимки, состояние лобби, вход в очередь группой, закрытие лобби |
| `run_all.ps1` | развёртывание одной командой |
| `data/users_sample.json` | пример файла импорта пользователей |
| `data/matches_sample.json` | пример файла импорта матчей |
| `data/flux_statistics.json` | полный экспорт статистики: все пользователи с рейтингами, все матчи с статистикой игроков, турниры и лобби (~35 MB, без паролей) |
| `docs/SUMMARY.md` | готовые таблицы и цифры для пояснительной записки |
| `docs/er_diagram.md` | ER-диаграмма модели в синтаксисе Mermaid + таблица связей |
| `docs/er_diagram.html` | та же диаграмма, открывается в браузере; кнопки «Скачать PNG/SVG» — картинка для записки |

---

## 4. Подключение

Приложение работает под учётной записью `flux_app`, которой **не выданы**
права на таблицы — только на выполнение процедур схемы `flux_api`.

```
Host=localhost;Port=5432;Database=flux_tournament;Username=flux_app;Password=flux_app_pwd
```

Учётные записи платформы (создаются в `09_seed.sql`):

| Роль | Логин | Пароль | Что может |
|---|---|---|---|
| Главный администратор (один) | `Admin` | `admin123` | всё, в том числе назначать модераторов и удалять пользователей |
| Модератор | `Moderator` | `moderator123` | создавать игроков, редактировать матчи, банить; менять роли и удалять пользователей не может |
| Пользователь (бот) | любое имя из списка ботов, например `s1mple` | `password` | играть и смотреть статистику |

Главный администратор в системе ровно один: `sp_user_set_role` запрещает
назначить второго `root_admin` или понизить единственного.

Аналитическая роль только для чтения представлений: `flux_report` / `flux_report_pwd`.

---

## 4.1. Приложение Flux

Приложение полностью переведено с SQLite/EF Core на PostgreSQL:

* ORM удалён, добавлен драйвер `Npgsql`; строка подключения — в `appsettings.json`;
* весь доступ к данным идёт через `Flux.Data.IFluxApi` — это один метод на одну
  функцию или процедуру схемы `flux_api` (88 методов);
* прямых `SELECT`/`INSERT` к таблицам в коде приложения нет — роль `flux_app`
  их физически не может выполнить (`42501 insufficient_privilege`);
* расчёт рейтинга Elo, проверка прав, контроль состава матча и резервирование
  лобби выполняются в БД, клиент только отображает результат;
* админ-панель позволяет добавлять, изменять и удалять игроков (включая смену
  роли и блокировку), а также изменять JSON-детали и удалять матчи; все эти
  действия выполняются соответствующими процедурами `flux_api`, а не SQL
  напрямую.

Сборка и запуск:

```powershell
cd ".\Курсовой проект\Flux"
dotnet run
```

Проверено на развёрнутой базе: вход `Admin / admin123`, очередь и подбор
соперников, сохранение матча с расчётом Elo в БД, лидерборд, профиль
с графиком K/D, резервирование лобби, JSON-импорт/экспорт.

Проверку можно повторить одной командой — она вызывает те же методы
`IFluxApi`, что и интерфейс:

```powershell
powershell -ExecutionPolicy Bypass -File ".\Курсовой проект\Flux.SmokeTest\run_smoke.ps1"
```

Ожидаемый результат — 47 строк `[OK]` и итог `успешно 47, с ошибкой 0`.

---

## 5. Быстрая проверка после установки

```sql
-- 1. Аутентификация средствами БД (pgcrypto)
SELECT * FROM flux_api.fn_login('Admin', 'admin123');

-- 2. Лидерборд CS2 (топ-10)
SELECT * FROM flux_api.fn_leaderboard('cs2', 10);

-- 3. Сводка для админ-панели
SELECT flux_api.fn_admin_dashboard();

-- 4. Детали произвольного матча
SELECT flux_api.fn_match_details((SELECT max(id) FROM flux.matches));

-- 5. Экспорт и импорт JSON
SELECT jsonb_array_length(flux_api.fn_export_json('users', 10));
SELECT flux_api.sp_export_json_file('users', 'D:/temp/users.json', 10);
SELECT flux_api.sp_import_json_file('users', 'D:/temp/users.json');
```

### 5.2. Готовый JSON со всей статистикой

В `data/flux_statistics.json` лежит полный экспорт текущей базы: объект с
ключами `generatedAt`, `users` (логины, роли, e-mail, рейтинги CS2/шахматы),
`matches` (дата, победитель, `resultDetails` и статистика каждого игрока),
`tournaments`, `lobbies`. Пароли и хеши в файл **не попадают**.

Файл получен запросом:

```sql
SELECT jsonb_build_object(
    'generatedAt', now(),
    'users',       flux_api.fn_export_json('users', NULL),
    'matches',     flux_api.fn_export_json('matches', NULL),
    'tournaments', flux_api.fn_export_json('tournaments', NULL),
    'lobbies',     flux_api.fn_export_json('lobbies', NULL)
)::text;
```

`NULL` вместо лимита означает «все строки». Передать такой JSON обратно можно
двумя способами:

```sql
-- из строки, переданной клиентом:
SELECT flux_api.sp_import_json('users',
    (SELECT jsonb_agg(v) FROM jsonb_array_elements(:json_doc->'users') v));

-- из файла на СЕРВЕРЕ БД (путь указывается от имени postgres):
SELECT flux_api.sp_import_json_file('users', 'D:/temp/users.json');
```

Важно: `sp_import_json_file` читает файл **на компьютере с PostgreSQL**
(`pg_read_file`), а не на клиенте. Поэтому `data/flux_statistics.json` удобно
использовать как готовый артефакт/бэкап статистики и как источник данных для
демонстрации импорта; для загрузки из клиента достаточно передать JSON-text в
`sp_import_json`.

Функциональный тест целиком:

```powershell
psql -U postgres -d flux_tournament -f 10_api_smoke_test.sql
```

Ожидаемый результат — 13 сообщений `[OK]` и строка
`--- Все проверки пройдены: 13 из 13 ---`.

> В `sp_export_json_file` / `sp_import_json_file` путь указывается **от имени
> сервера БД** и только для суперпользователя. Каталог `D:/temp` должен
> существовать.

### 5.1. Почему документная модель реализована на `jsonb`

Задание требует **сравнить SQL и NoSQL подходы**, а не использовать конкретную
NoSQL-СУБД. Документная модель в схеме `flux_nosql` — это полноценное
документное хранилище: JSON-документы игрока, матча и лобби, вложенные объекты
и массивы, GIN-индексы и индексы по выражениям, запросы по полям документа.

Такой вариант выбран осознанно:

* обе модели работают на **одних и тех же данных**, поэтому замеры в
  `14_nosql_benchmark.sql` корректно сравнимы (нет разницы в сети, клиенте и
  наборе строк);
* не требуется устанавливать и настраивать вторую СУБД (MongoDB и т. п.);
* PostgreSQL в одном процессе даёт и реляционные агрегаты, и документные
  операции, что позволяет показать сильные и слабые стороны обоих подходов.

Ограничения варианта (их стоит указать в пояснительной записке): `jsonb` не
даёт распределённого шардирования и репликации по модели NoSQL-СУБД, а
конкурентная запись документов идёт через обычные транзакции PostgreSQL.
Если преподаватель требует именно отдельную NoSQL-СУБД, документную модель
можно перенести в MongoDB без изменения логики бенчмарка: структура документов
и сценарии запросов уже выделены в `13_nosql_document_model.sql`.

---

## 6. Что показывать на защите

1. `\d+ flux.match_players` — структура нагруженной таблицы.
2. `SELECT * FROM flux_api.fn_leaderboard('cs2', 10);` — лидерборд.
3. `CALL`-эквивалент: `SELECT flux_api.sp_match_add(...)` — матч и Elo считаются в БД.
4. `SELECT flux_api.sp_lobby_reserve(1, 1, 60);` — резервирование лобби, повторный вызов выдаёт ошибку `55P03`.
5. `12_perf_tests.sql` — планы «до/после» и влияние триггеров.
6. `14_nosql_benchmark.sql` — сравнительная таблица SQL и NoSQL.
7. `08_security.sql` — приложению запрещены таблицы, разрешены только процедуры.
8. `.\Курсовой проект\Flux.SmokeTest\run_smoke.ps1` — 47 вызовов API приложения
   к реальной базе, все проходят.
9. Админ-панель Flux: создать/изменить/удалить игрока, сменить роль, забанить;
   изменить JSON-детали или удалить матч — каждое действие уходит в
   соответствующую процедуру `flux_api`.
