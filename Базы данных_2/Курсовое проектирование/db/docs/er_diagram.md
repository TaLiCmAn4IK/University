# ER-диаграмма реляционной модели (схема `flux`)

Диаграмма в синтаксисе **Mermaid** (`erDiagram`, нотация «воронья лапка»).

Как получить картинку для пояснительной записки:

* открыть `er_diagram.html` в браузере и нажать **Скачать PNG** (файл готов для вставки в Word);
* либо вставить блок кода ниже в <https://mermaid.live> и сохранить как PNG/SVG;
* либо открыть `er_diagram.md` в VS Code с расширением Markdown Preview Mermaid Support.

```mermaid
erDiagram
    roles {
        smallint id PK
        varchar code UK
        varchar title
        smallint level "1..3"
    }
    games {
        smallint id PK
        varchar code UK "cs2, chess"
        varchar title
        smallint players_per_match "2..16"
    }
    users {
        bigint id PK
        smallint role_id FK
        account_name login UK
        account_name nickname UK
        varchar email UK
        text password_hash "bcrypt"
        boolean is_banned
        bytea avatar "<= 1 МБ"
        timestamptz created_at
    }
    player_ratings {
        bigint user_id PK
        smallint game_id PK
        elo_value elo "0..5000"
        int matches_played
        int wins
        int losses
        int draws
        elo_value peak_elo
    }
    matches {
        bigint id PK
        smallint game_id FK
        bigint winner_id FK
        boolean is_draw
        timestamptz match_date
        jsonb result_details "детали матча"
        bigint proposal_id FK
    }
    match_players {
        bigint id PK
        bigint match_id FK
        bigint user_id FK
        smallint team
        int kills
        int deaths
        int assists
        int headshots
        numeric adr
        numeric hltv_rating
        boolean is_winner
        elo_value elo_before
        elo_value elo_after
        int elo_change "вычисляемая"
    }
    queue_entries {
        bigint id PK
        bigint user_id FK
        smallint game_id FK
        elo_value elo_at_queue
    }
    match_proposals {
        bigint id PK
        smallint game_id FK
        bigint creator_id FK
        proposal_status status
        jsonb proposal "состав команд"
        timestamptz expires_at
    }
    match_acks {
        bigint id PK
        bigint proposal_id FK
        bigint user_id FK
        boolean is_bot
        ack_status status
        timestamptz responded_at
    }
    lobbies {
        bigint id PK
        bigint leader_id FK
        smallint game_id FK
        varchar name
        smallint max_members "2..10"
        lobby_status status
        uuid reservation_token
        timestamptz reserved_until "срок резерва"
    }
    lobby_members {
        bigint id PK
        bigint lobby_id FK
        bigint user_id FK
        smallint slot
    }
    lobby_invitations {
        bigint id PK
        bigint lobby_id FK
        bigint from_user_id FK
        bigint to_user_id FK
        smallint game_id FK
        invitation_status status
        timestamptz expires_at
    }
    friendships {
        bigint id PK
        bigint user_a_id FK
        bigint user_b_id FK "user_a_id < user_b_id"
    }
    friend_requests {
        bigint id PK
        bigint from_user_id FK
        bigint to_user_id FK
        friend_request_status status
        timestamptz responded_at
    }
    tournaments {
        bigint id PK
        varchar name
        smallint game_id FK
        smallint max_players "2..128"
        tournament_status status
        bigint creator_id FK
        bigint winner_id FK
        timestamptz end_time
    }
    tournament_participants {
        bigint id PK
        bigint tournament_id FK
        bigint user_id FK
        smallint place
    }
    matchmaker_locks {
        smallint id PK "всегда 1"
        uuid owner_token
        timestamptz expires_at
    }
    schema_meta {
        int id PK
        int version
        timestamptz applied_at
    }

    roles ||--o{ users : "роль"
    users ||--o{ player_ratings : "рейтинг по дисциплине"
    games ||--o{ player_ratings : "дисциплина"
    games ||--o{ matches : "дисциплина"
    users ||--o{ matches : "победитель"
    matches ||--o{ match_players : "статистика игрока"
    users ||--o{ match_players : "участие"
    games ||--o{ queue_entries : "очередь"
    users ||--o{ queue_entries : "стоит в очереди"
    games ||--o{ match_proposals : "дисциплина"
    users ||--o{ match_proposals : "инициатор подбора"
    match_proposals ||--o{ match_acks : "ответы игроков"
    users ||--o{ match_acks : "ответ"
    match_proposals ||--o| matches : "породило матч"
    games ||--o{ lobbies : "дисциплина"
    users ||--o{ lobbies : "лидер лобби"
    lobbies ||--o{ lobby_members : "состав"
    users ||--o{ lobby_members : "состоит в лобби"
    lobbies ||--o{ lobby_invitations : "приглашения"
    games ||--o{ lobby_invitations : "дисциплина"
    users ||--o{ lobby_invitations : "отправитель / получатель"
    users ||--o{ friendships : "дружба"
    users ||--o{ friend_requests : "заявка"
    games ||--o{ tournaments : "дисциплина"
    users ||--o{ tournaments : "создатель / победитель"
    tournaments ||--o{ tournament_participants : "участники"
    users ||--o{ tournament_participants : "участие"
```

---

## Связи (31 внешний ключ)

| Дочерняя таблица | Колонка | Родительская таблица | Смысл |
|---|---|---|---|
| `users` | `role_id` | `roles` | роль пользователя (главный администратор / администратор / пользователь) |
| `player_ratings` | `user_id`, `game_id` | `users`, `games` | рейтинг Elo и счётчики матчей по каждой дисциплине (составной PK) |
| `matches` | `game_id` | `games` | дисциплина матча |
| `matches` | `winner_id` | `users` | победитель (NULL при ничьей) |
| `matches` | `proposal_id` | `match_proposals` | матч, созданный из предложения матчмейкера |
| `match_players` | `match_id` | `matches` | нагруженная таблица статистики (126 000+ строк) |
| `match_players` | `user_id` | `users` | игрок в матче |
| `queue_entries` | `user_id`, `game_id` | `users`, `games` | очередь матчмейкинга |
| `match_proposals` | `game_id`, `creator_id` | `games`, `users` | окно готовности |
| `match_acks` | `proposal_id`, `user_id` | `match_proposals`, `users` | подтверждения участников |
| `lobbies` | `leader_id`, `game_id` | `users`, `games` | игровое лобби |
| `lobby_members` | `lobby_id`, `user_id` | `lobbies`, `users` | состав лобби |
| `lobby_invitations` | `lobby_id`, `from_user_id`, `to_user_id`, `game_id` | `lobbies`, `users`, `users`, `games` | приглашения |
| `friendships` | `user_a_id`, `user_b_id` | `users` | дружеская связь (канонический порядок id) |
| `friend_requests` | `from_user_id`, `to_user_id` | `users` | заявки в друзья |
| `tournaments` | `game_id`, `creator_id`, `winner_id` | `games`, `users`, `users` | турниры |
| `tournament_participants` | `tournament_id`, `user_id` | `tournaments`, `users` | участники турнира |

## Ограничения целостности, которые видно на диаграмме

* **Домены**: `elo_value` (0…5000), `account_name` (формат логина/ника).
* **Перечисления** (6): `flux.lobby_status`, `flux.invitation_status`, `flux.ack_status`,
  `flux.proposal_status`, `flux.tournament_status`, `flux.friend_request_status`.
* **CHECK** (34): `matches` — победитель только при отсутствии ничьей;
  `match_players` — `headshots <= kills`, `adr 0..500`, `hltv_rating 0..5`,
  уникальность `(match_id, user_id)`; `match_proposals` — `expires_at > created_at`;
  `lobbies` — `max_members 2..10`, резерв обязан иметь срок;
  `friendships` — `user_a_id < user_b_id`; `tournaments` — `max_players 2..128`,
  у завершённого турнира обязательны победитель и время завершения;
  `matchmaker_locks` — единственная строка (`id = 1`).
* **Отложенные ограничительные триггеры**: `trg_match_players_composition`
  (в конце транзакции — число участников и «победители — одна команда»),
  `trg_matches_winner_member` (победитель обязан быть участником матча).

## Документная (NoSQL) модель — схема `flux_nosql`

Для сравнения подходов те же данные описаны тремя коллекциями `jsonb`:

| Коллекция | Что внутри документа |
|---|---|
| `flux_nosql.doc_players` | профиль игрока + рейтинги по всем дисциплинам + агрегированная статистика |
| `flux_nosql.doc_matches` | матч целиком: команды, счёт, статистика всех участников |
| `flux_nosql.doc_lobbies` | лобби с составом и приглашениями |

Связей между коллекциями нет — связи выражены вложенностью документа
(это и есть предмет сравнения SQL и NoSQL в пояснительной записке,
замеры — в `SUMMARY.md`, раздел 7).
