# COMP3030 Physical Schema Specification & 3NF Normalization Proof

**Project:** LoL Worlds Esports Operations & Analytics System (2024–2026)  
**Course:** COMP3030 – Databases and Database Systems (Fall 2026, VinUniversity)  
**Team:** Group Poro — Do Phuong Linh (`V202502939`), Nguyen Ha My (`V202502445`), Le Cong Duy (`V202502713`)  
**Target DBMS:** MySQL 8.0+ (`InnoDB`, `utf8mb4`, `utf8mb4_0900_ai_ci`)  
**Deliverable Scope:** Task 4 (3NF Proof, Key & Constraint Dictionary, Composite Index Plan, `Audit_Log` Partitioning Strategy) — ready for `database/01_schema_ddl.sql` and M3 Design Document.

---

## 1. Architecture Overview

The physical schema consists of **12 core tables** organized into four functional domains:

1. **Tournament Metadata:** `Tournament`, `Tournament_Stage`
2. **Entities & Rosters:** `Team`, `Player`, `Roster`, `Champion`
3. **Matches, Drafts & Telemetry:** `Match_Series`, `Game`, `Game_Ban`, `Player_Game_Stats`
4. **Security & Audit:** `System_User`, `Audit_Log`

All operational tables follow strict **Third Normal Form (3NF)**. Derived metrics (win/loss flags, win rates, pick/ban presence, KDA, CS/min, Damage/min, Vision/min, duo synergies, and lane counter-picks) are excluded from base tables and computed dynamically via SQL views (`v_champion_pos_stats`, `v_team_standings`, `v_champion_synergy`, `v_lane_matchups`) and window-function queries.

---

## 2. Strict 3NF Normalization Proof

### 2.1 Decomposition from Unnormalized Source Data (`worlds_2024_2026.csv`)

The raw Worlds 2024–2026 esports dataset (`worlds_2024_2026.csv`, 3,456 rows across 288 unique games and 165 columns) exhibits classic normalization anomalies if stored directly in a single table:

- **1NF Violations (Repeating Groups & Mixed Granularity):** Each row stores repeating columns (`ban1`..`ban5`, `pick1`..`pick5`) and mixes two distinct entity granularities in one table (10 player rows plus 2 aggregated `position = 'team'` rows per game).
- **2NF Violations (Partial Dependencies):** On a composite grain `(gameid, playerid)`, game-level attributes (`date`, `patch`, `gamelength`, `year`) depend only on `gameid`, while player metadata (`playername`) depends only on `playerid`.
- **3NF Violations (Transitive & Derived Dependencies):** `teamname` depends on `teamid`; `patch` and `year` depend on the tournament edition; `result` (win/loss) is derivable from the game's winner; and rate columns (`cspm`, `dpm`, `vspm`, `earned gpm`) are arithmetically derived from raw totals and `gamelength`.

### 2.2 First Normal Form (1NF) Verification

Every one of the 12 physical tables satisfies **1NF**:

- All columns hold atomic, single-valued domains (no comma-separated lists, nested arrays, or repeating numbered columns).
- Repeating bans (`ban1`..`ban5`) are normalized into `Game_Ban` with composite key `(game_id, ban_turn)`.
- Repeating picks and per-player box scores are normalized into `Player_Game_Stats` with composite key `(game_id, player_id)`.
- Team-level aggregate rows (`position = 'team'`) are eliminated from base storage and computed dynamically via SQL views.
- Every table defines an explicit `PRIMARY KEY`.

### 2.3 Second Normal Form (2NF) Verification (Elimination of Partial Dependencies)

All 8 single-attribute primary key tables (`System_User`, `Tournament`, `Tournament_Stage`, `Team`, `Player`, `Champion`, `Match_Series`, `Game`) trivially satisfy **2NF** because no proper subset of a single-column PK exists.

For the **4 composite-PK tables**, every non-key attribute is fully functionally dependent on the entire candidate/primary key:

| Table | Primary Key & Candidate Keys | Functional Dependencies (FDs) | 2NF Verdict |
| :--- | :--- | :--- | :--- |
| `Roster` | PK: `(tournament_id, team_id, player_id)`<br>CK: `(tournament_id, player_id)` | `(tournament_id, player_id) -> team_id, assigned_role, is_starter` | **Pass (2NF/BCNF).** Because `UNIQUE (tournament_id, player_id)` is a candidate key (one team per player per Worlds edition), every non-key attribute depends on the full candidate key, never on `tournament_id`, `team_id`, or `player_id` alone. |
| `Game_Ban` | PK: `(game_id, ban_turn)`<br>CK: `(game_id, champion_id)` | `(game_id, ban_turn) -> team_id, champion_id`<br>`(game_id, champion_id) -> ban_turn, team_id` | **Pass (2NF/BCNF).** Neither `team_id` nor `champion_id` is determined by `game_id` alone or `ban_turn` alone; both require the exact ban slot in a specific game. |
| `Player_Game_Stats` | PK: `(game_id, player_id)`<br>CK1: `(game_id, champion_id)`<br>CK2: `(game_id, team_id, position)` | `(game_id, player_id) -> team_id, champion_id, position, kills, deaths, assists, gold_earned, minion_kills, monster_kills, damage_to_champions, vision_score` | **Pass (2NF).** Every telemetry attribute describes one player's performance in one specific game; no attribute depends solely on `game_id` or `player_id`. |
| `Audit_Log` | PK: `(log_id, changed_at)` | `log_id -> changed_at, table_name, record_id, action_type, changed_by, details` | **Partition-Driven Composite PK.** `log_id` is an `AUTO_INCREMENT` surrogate key; `changed_at` is included in the PK strictly to satisfy MySQL InnoDB's requirement that all unique/primary keys include the partitioning key (`YEAR(changed_at)`). `Audit_Log` is an append-only log with no update anomalies. |

### 2.4 Third Normal Form (3NF) Verification (Elimination of Transitive Dependencies)

A relation is in **3NF** if it is in 2NF and for every non-trivial functional dependency $X \to A$, either $X$ is a superkey or $A$ is a prime attribute (part of some candidate key).

| Table | Primary Key | Candidate Keys | Non-Key Attributes | Non-Trivial FDs Verified | 3NF Status |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `System_User` | `user_id` | `username` | `password_hash`, `role`, `created_at` | `user_id -> all`; `username -> all` | **3NF / BCNF** |
| `Tournament` | `tournament_id` | `year` | `name`, `host_region`, `patch_version`, `draft_mode` | `tournament_id -> all`; `year -> all` | **3NF / BCNF** |
| `Tournament_Stage` | `stage_id` | `(tournament_id, stage_name)` | `tournament_id`, `stage_name`, `format` | `stage_id -> all`; `(tournament_id, stage_name) -> format` | **3NF / BCNF** |
| `Team` | `team_id` | `team_tag` | `team_name`, `region` | `team_id -> all`; `team_tag -> all` | **3NF / BCNF** |
| `Player` | `player_id` | — | `ign`, `real_name`, `nationality`, `primary_role` | `player_id -> all` | **3NF / BCNF** |
| `Roster` | `(tournament_id, team_id, player_id)` | `(tournament_id, player_id)` | `assigned_role`, `is_starter` | `(tournament_id, player_id) -> team_id, assigned_role, is_starter` | **3NF / BCNF** |
| `Champion` | `champion_id` | `champion_name` | `primary_class`, `damage_type`, `release_patch` | `champion_id -> all`; `champion_name -> all` | **3NF / BCNF** |
| `Match_Series` | `series_id` | — | `stage_id`, `series_round`, `team1_id`, `team2_id`, `best_of`, `status`, `winner_id`, `scheduled_date` | `series_id -> all` (no `tournament_id` duplicated) | **3NF / BCNF** |
| `Game` | `game_id` | `(series_id, game_number)` | `blue_team_id`, `red_team_id`, `winner_id`, `status`, `duration_sec`, `played_at` | `game_id -> all`; `(series_id, game_number) -> all` | **3NF / BCNF** |
| `Game_Ban` | `(game_id, ban_turn)` | `(game_id, champion_id)` | `team_id`, `champion_id` / `ban_turn` | `(game_id, ban_turn) -> team_id, champion_id`; `(game_id, champion_id) -> ban_turn, team_id` | **3NF / BCNF** |
| `Player_Game_Stats` | `(game_id, player_id)` | `(game_id, champion_id)`, `(game_id, team_id, position)` | `position`, `kills`, `deaths`, `assists`, `gold_earned`, `minion_kills`, `monster_kills`, `damage_to_champions`, `vision_score` | `(game_id, player_id) -> all`; `team_id` is a prime attribute of CK2 `(game_id, team_id, position)` | **3NF** |
| `Audit_Log` | `(log_id, changed_at)` | — | `table_name`, `record_id`, `action_type`, `changed_by`, `details` | `(log_id, changed_at) -> all` (append-only, partitioned log) | **3NF** (operational log) |

#### Key Transitive & Derived Dependencies Explicitly Eliminated

1. **No `win` flag in `Player_Game_Stats`:** Storing `win` on each player row would create a transitive dependency `(game_id, player_id) -> (game_id, team_id) -> (Game.winner_id = team_id)` and cause update anomalies if a match result is amended. Instead, views compute `CASE WHEN g.winner_id = pgs.team_id THEN 1 ELSE 0 END`.
2. **No cached KDA, CS/min, Damage/min, Vision/min, or win rates:** `Champion`, `Team`, and `Player_Game_Stats` store only raw atomic facts. Rates (`(kills + assists) / GREATEST(deaths, 1)`, `(minion_kills + monster_kills) / (duration_sec / 60.0)`) are computed dynamically in `v_champion_pos_stats` and `v_team_standings`.
3. **No `tournament_id` or `patch_version` duplicated in `Match_Series` or `Game`:** Both reach `Tournament` through the normalized hierarchy `Game -> Match_Series -> Tournament_Stage -> Tournament`.
4. **Justification for `team_id` in `Player_Game_Stats`:** Although a player's team for a tournament is recorded in `Roster`, retaining `team_id` in `Player_Game_Stats` makes `team_id` a **prime attribute** of candidate key `(game_id, team_id, position)`. This allows MySQL to enforce the core esports rule—*exactly one player per role (`TOP`, `JNG`, `MID`, `BOT`, `SUP`) per team per game*—via a native `UNIQUE` constraint while accelerating `(team_id, game_id)` analytics joins. A `BEFORE INSERT/UPDATE` trigger verifies that `(tournament_id, team_id, player_id)` exists in `Roster`, guaranteeing zero inconsistency.

---

## 3. Physical Schema: Key, Constraint & Column Dictionary

### 3.1 `System_User`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `user_id` | `INT` | `NO` | `AUTO_INCREMENT` | `PRIMARY KEY` |
| `username` | `VARCHAR(50)` | `NO` | — | `UNIQUE (uq_user_username)` |
| `password_hash` | `VARCHAR(255)` | `NO` | — | Salted `bcrypt` / `werkzeug.security` hash |
| `role` | `ENUM('ADMIN')` | `NO` | `'ADMIN'` | Restricted from `public_viewer` role |
| `created_at` | `DATETIME` | `NO` | `CURRENT_TIMESTAMP` | — |

### 3.2 `Tournament`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `tournament_id` | `INT` | `NO` | `AUTO_INCREMENT` | `PRIMARY KEY` |
| `name` | `VARCHAR(100)` | `NO` | — | e.g., `Worlds 2024` |
| `year` | `SMALLINT` | `NO` | — | `UNIQUE (uq_tournament_year)`, `CHECK (year BETWEEN 2011 AND 2100)` |
| `host_region` | `VARCHAR(50)` | `NO` | — | — |
| `patch_version` | `VARCHAR(20)` | `NO` | — | e.g., `14.18`, `15.2`, `16.2` |
| `draft_mode` | `ENUM('STANDARD','FEARLESS')` | `NO` | `'STANDARD'` | Drives Fearless Draft validation trigger |

### 3.3 `Tournament_Stage`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `stage_id` | `INT` | `NO` | `AUTO_INCREMENT` | `PRIMARY KEY` |
| `tournament_id` | `INT` | `NO` | — | `FK -> Tournament(tournament_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `stage_name` | `ENUM('Play-In','Swiss','Knockout')` | `NO` | — | `UNIQUE (tournament_id, stage_name)` (`uq_stage_tournament_name`) |
| `format` | `VARCHAR(50)` | `NO` | — | e.g., `Swiss System`, `Single Elimination Bo5` |

### 3.4 `Team`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `team_id` | `INT` | `NO` | `AUTO_INCREMENT` | `PRIMARY KEY` |
| `team_name` | `VARCHAR(100)` | `NO` | — | — |
| `team_tag` | `VARCHAR(10)` | `NO` | — | `UNIQUE (uq_team_tag)` (e.g., `T1`, `GEN`, `BLG`) |
| `region` | `VARCHAR(20)` | `NO` | — | e.g., `LCK`, `LPL`, `LEC`, `LCS` |

### 3.5 `Player`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `player_id` | `INT` | `NO` | `AUTO_INCREMENT` | `PRIMARY KEY` |
| `ign` | `VARCHAR(50)` | `NO` | — | In-Game Name |
| `real_name` | `VARCHAR(100)` | `YES` | `NULL` | Optional real name |
| `nationality` | `VARCHAR(50)` | `YES` | `NULL` | Optional nationality |
| `primary_role` | `ENUM('TOP','JNG','MID','BOT','SUP')` | `NO` | — | Default role |

### 3.6 `Roster`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `tournament_id` | `INT` | `NO` | — | `PK (1/3)`, `FK -> Tournament(tournament_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `team_id` | `INT` | `NO` | — | `PK (2/3)`, `FK -> Team(team_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `player_id` | `INT` | `NO` | — | `PK (3/3)`, `FK -> Player(player_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `assigned_role` | `ENUM('TOP','JNG','MID','BOT','SUP')` | `NO` | — | Role registered for that Worlds edition |
| `is_starter` | `BOOLEAN` | `NO` | `TRUE` | `TRUE` = starter, `FALSE` = substitute |

- **Table-Level Constraints:** `PRIMARY KEY (tournament_id, team_id, player_id)`, `UNIQUE KEY uq_roster_tournament_player (tournament_id, player_id)` (prevents a player from appearing on two teams in the same tournament).

### 3.7 `Champion`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `champion_id` | `INT` | `NO` | `AUTO_INCREMENT` | `PRIMARY KEY` |
| `champion_name` | `VARCHAR(50)` | `NO` | — | `UNIQUE (uq_champion_name)` |
| `primary_class` | `VARCHAR(30)` | `NO` | — | e.g., `Fighter`, `Mage`, `Marksman`, `Tank`, `Support`, `Assassin` |
| `damage_type` | `ENUM('AD','AP','MIXED','TRUE')` | `NO` | — | Static damage profile |
| `release_patch` | `VARCHAR(20)` | `YES` | `NULL` | Optional release patch |

### 3.8 `Match_Series`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `series_id` | `INT` | `NO` | `AUTO_INCREMENT` | `PRIMARY KEY` |
| `stage_id` | `INT` | `NO` | — | `FK -> Tournament_Stage(stage_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `series_round` | `VARCHAR(50)` | `NO` | — | e.g., `Swiss 2-1`, `Quarterfinals`, `Finals` |
| `team1_id` | `INT` | `NO` | — | `FK -> Team(team_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `team2_id` | `INT` | `NO` | — | `FK -> Team(team_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `best_of` | `TINYINT` | `NO` | — | `CHECK (best_of IN (1, 3, 5))` (`chk_series_best_of`) |
| `status` | `ENUM('SCHEDULED','IN_PROGRESS','COMPLETED','WALKOVER','CANCELLED')` | `NO` | `'SCHEDULED'` | Lifecycle status |
| `winner_id` | `INT` | `YES` | `NULL` | Nullable `FK -> Team(team_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `scheduled_date` | `DATE` | `NO` | — | Scheduled match date |

- **Table-Level `CHECK` Constraints:**
  - `chk_series_distinct_teams`: `CHECK (team1_id <> team2_id)`
  - `chk_series_winner_valid`: `CHECK (winner_id IS NULL OR winner_id IN (team1_id, team2_id))`
  - `chk_series_winner_status`: `CHECK ((status IN ('COMPLETED','WALKOVER') AND winner_id IS NOT NULL) OR (status IN ('SCHEDULED','IN_PROGRESS','CANCELLED') AND winner_id IS NULL))`

### 3.9 `Game`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `game_id` | `INT` | `NO` | `AUTO_INCREMENT` | `PRIMARY KEY` |
| `series_id` | `INT` | `NO` | — | `FK -> Match_Series(series_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `game_number` | `TINYINT` | `NO` | — | `CHECK (game_number BETWEEN 1 AND 5)` (`chk_game_number`) |
| `blue_team_id` | `INT` | `NO` | — | `FK -> Team(team_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `red_team_id` | `INT` | `NO` | — | `FK -> Team(team_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `winner_id` | `INT` | `YES` | `NULL` | Nullable `FK -> Team(team_id)` (`NULL` for `REMAKE`) |
| `status` | `ENUM('COMPLETED','REMAKE','FORFEIT')` | `NO` | `'COMPLETED'` | `REMAKE` excluded from series wins & analytics |
| `duration_sec` | `INT` | `NO` | — | `CHECK (duration_sec >= 0)` (`chk_game_duration`) |
| `played_at` | `DATETIME` | `NO` | — | Match timestamp |

- **Table-Level Constraints:**
  - `UNIQUE KEY uq_game_series_number (series_id, game_number)`
  - `chk_game_distinct_teams`: `CHECK (blue_team_id <> red_team_id)`
  - `chk_game_winner_valid`: `CHECK (winner_id IS NULL OR winner_id IN (blue_team_id, red_team_id))`
  - `chk_game_winner_status`: `CHECK ((status = 'REMAKE' AND winner_id IS NULL) OR (status IN ('COMPLETED','FORFEIT') AND winner_id IS NOT NULL))`

### 3.10 `Game_Ban`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `game_id` | `INT` | `NO` | — | `PK (1/2)`, `FK -> Game(game_id)` (`ON DELETE CASCADE ON UPDATE CASCADE`) |
| `ban_turn` | `TINYINT` | `NO` | — | `PK (2/2)`, `CHECK (ban_turn BETWEEN 1 AND 10)` (`chk_ban_turn`) |
| `team_id` | `INT` | `NO` | — | `FK -> Team(team_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `champion_id` | `INT` | `NO` | — | `FK -> Champion(champion_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |

- **Table-Level Constraints:** `PRIMARY KEY (game_id, ban_turn)`, `UNIQUE KEY uq_ban_game_champion (game_id, champion_id)` (prevents banning the same champion twice in one game).

### 3.11 `Player_Game_Stats`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `game_id` | `INT` | `NO` | — | `PK (1/2)`, `FK -> Game(game_id)` (`ON DELETE CASCADE ON UPDATE CASCADE`) |
| `player_id` | `INT` | `NO` | — | `PK (2/2)`, `FK -> Player(player_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `team_id` | `INT` | `NO` | — | `FK -> Team(team_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `champion_id` | `INT` | `NO` | — | `FK -> Champion(champion_id)` (`ON DELETE RESTRICT ON UPDATE CASCADE`) |
| `position` | `ENUM('TOP','JNG','MID','BOT','SUP')` | `NO` | — | In-game lane position (supports subs in any lane) |
| `kills` | `SMALLINT` | `NO` | `0` | `CHECK (kills >= 0)` |
| `deaths` | `SMALLINT` | `NO` | `0` | `CHECK (deaths >= 0)` |
| `assists` | `SMALLINT` | `NO` | `0` | `CHECK (assists >= 0)` |
| `gold_earned` | `INT` | `NO` | `0` | `CHECK (gold_earned >= 0)` |
| `minion_kills` | `INT` | `NO` | `0` | `CHECK (minion_kills >= 0)` |
| `monster_kills` | `INT` | `NO` | `0` | `CHECK (monster_kills >= 0)` |
| `damage_to_champions` | `INT` | `NO` | `0` | `CHECK (damage_to_champions >= 0)` |
| `vision_score` | `INT` | `NO` | `0` | `CHECK (vision_score >= 0)` |

- **Table-Level Constraints:**
  - `PRIMARY KEY (game_id, player_id)`
  - `UNIQUE KEY uq_pgs_game_champion (game_id, champion_id)` (prevents picking the same champion twice in one game)
  - `UNIQUE KEY uq_pgs_game_team_pos (game_id, team_id, position)` (enforces at most one player per lane per team per game)

### 3.12 `Audit_Log`

| Column | MySQL Data Type | Null | Default / Extra | Constraints |
| :--- | :--- | :--- | :--- | :--- |
| `log_id` | `BIGINT` | `NO` | `AUTO_INCREMENT` | `PK (1/2)` |
| `changed_at` | `DATETIME` | `NO` | `CURRENT_TIMESTAMP` | `PK (2/2)`, Range partition key `YEAR(changed_at)` |
| `table_name` | `VARCHAR(64)` | `NO` | — | Audited operational table |
| `record_id` | `VARCHAR(64)` | `NO` | — | Serialized PK of modified row |
| `action_type` | `ENUM('INSERT','UPDATE','DELETE')` | `NO` | — | DML event type |
| `changed_by` | `VARCHAR(100)` | `NO` | — | `COALESCE(@app_user_id, CURRENT_USER())` |
| `details` | `JSON` | `YES` | `NULL` | Structured before/after snapshot |

- **Table-Level Constraints:** `PRIMARY KEY (log_id, changed_at)` — **zero foreign keys** (required by InnoDB partitioning).

### 3.13 Cross-Table Business Rules Enforced via Triggers (Beyond MySQL `CHECK`)

Because MySQL `CHECK` constraints cannot run subqueries across tables, the following rules are enforced in `database/02_views_procs_triggers.sql`:

1. **Finalized Series Guard (`trg_game_before_insert`):** Blocks inserting a new `Game` into a `Match_Series` whose status is already `COMPLETED`, `WALKOVER`, or `CANCELLED`, and verifies `blue_team_id` and `red_team_id` match `{team1_id, team2_id}` of the parent series.
2. **Roster Eligibility (`trg_pgs_before_insert`):** Verifies that `(tournament_id, team_id, player_id)` exists in `Roster` for the tournament associated with `Game.series_id`, and that `team_id` is either `blue_team_id` or `red_team_id` of that game.
3. **Cross-Table Draft Integrity (`trg_pgs_draft_check`, `trg_ban_draft_check`):** Prevents picking a champion already recorded in `Game_Ban` for the same `game_id` (and vice versa).
4. **Fearless Draft Enforcement (`trg_pgs_fearless_check`):** When `Tournament.draft_mode = 'FEARLESS'`, blocks picking any `champion_id` already picked in an earlier `COMPLETED` game of the same `series_id`.

---

## 4. Composite B-Tree Indexing Plan

InnoDB automatically creates clustered indexes on every `PRIMARY KEY` and B-Tree indexes on `UNIQUE` and `FOREIGN KEY` constraints. To accelerate analytical views, multi-filter dashboard queries, and `sp_record_game_result`, we add targeted composite B-Tree indexes ordered by filter selectivity and the leftmost-prefix rule:

| Index Name | Table | Indexed Columns (Order Matters) | Target Queries / Views | Expected `EXPLAIN` Gain |
| :--- | :--- | :--- | :--- | :--- |
| `idx_pgs_champ_pos` | `Player_Game_Stats` | `(champion_id, position)` | `v_champion_pos_stats`, `v_lane_matchups`, champion/lane dashboard filters | Replaces full table scan (`ALL`) with `ref` index lookup on champion+lane pairs. |
| `idx_pgs_team_game` | `Player_Game_Stats` | `(team_id, game_id)` | `v_team_standings`, `v_champion_synergy`, team-filtered telemetry | Enables fast team-scoped joins and covering index scans for team win-rate queries. |
| `uq_pgs_game_team_pos` *(existing UNIQUE)* | `Player_Game_Stats` | `(game_id, team_id, position)` | `v_champion_synergy` (`JNG+MID`, `BOT+SUP` self-join), `v_lane_matchups` | Serves dual purpose: enforces 5-role uniqueness and accelerates same-game role self-joins (`eq_ref`). |
| `idx_ban_champ_game` | `Game_Ban` | `(champion_id, game_id)` | Champion ban-rate and Pick/Ban presence in `v_champion_pos_stats` & cross-year meta trends | Avoids scanning `(game_id, ban_turn)` PK when aggregating bans by champion. |
| `idx_game_status_played` | `Game` | `(status, played_at)` | Cross-year/patch meta trends, daily/monthly window queries excluding `REMAKE` | Range scan (`range`) on `status = 'COMPLETED'` ordered by `played_at`. |
| `idx_game_series_status` | `Game` | `(series_id, status, winner_id)` | `sp_record_game_result` series win counter, `v_team_standings` | Covering index (`Using index`) for counting `COMPLETED` wins per series without touching table rows. |
| `idx_series_stage_status` | `Match_Series` | `(stage_id, status, scheduled_date)` | Stage-filtered standings and upcoming/completed series lookups | Eliminates filesort and full scan when filtering by stage and excluding `CANCELLED` series. |
| `idx_audit_table_time` | `Audit_Log` | `(table_name, changed_at)` | Admin Audit Log viewer filtered by entity table and date range | Combines partition pruning with `range` lookup inside the active year partition. |

---

## 5. `Audit_Log` Range Partitioning Strategy

### 5.1 Design Rationale & InnoDB Constraints

`Audit_Log` grows continuously with every admin `INSERT`, `UPDATE`, and `DELETE` across operational tables (and scales to 100,000+ rows during Activity 4 benchmarking). Partitioning `Audit_Log` by year yields two concrete benefits:

1. **Partition Pruning:** Date-bounded admin audit queries (e.g., inspecting Worlds 2026 changes) scan only the matching yearly partition instead of the entire log history.
2. **Instant Archival / Retention:** Dropping an expired year requires an $O(1)$ metadata operation (`ALTER TABLE Audit_Log DROP PARTITION p2024`) rather than a costly row-by-row `DELETE` that fragments InnoDB pages.

To comply with MySQL 8.0 InnoDB partitioning rules:
- **No Foreign Keys:** `Audit_Log` has zero inbound or outbound foreign keys (`changed_by` stores the resolved user identifier from `COALESCE(@app_user_id, CURRENT_USER())`).
- **Partition Key in Primary Key:** Because every `PRIMARY KEY` / `UNIQUE` index on a partitioned table must include all columns referenced by the partitioning function, the primary key is defined as `PRIMARY KEY (log_id, changed_at)`.

### 5.2 Partition Definition Specification

```sql
PARTITION BY RANGE (YEAR(changed_at)) (
    PARTITION p2024    VALUES LESS THAN (2025),
    PARTITION p2025    VALUES LESS THAN (2026),
    PARTITION p2026    VALUES LESS THAN (2027),
    PARTITION p_future VALUES LESS THAN MAXVALUE
);
```

### 5.3 Verification Plan (Activity 2 & Activity 4)

After deploying `01_schema_ddl.sql` and running `06_benchmark_seed.py`, partitioning will be verified using:

```sql
-- 1. Confirm physical partitions and per-partition row counts
SELECT PARTITION_NAME, TABLE_ROWS
FROM information_schema.PARTITIONS
WHERE TABLE_SCHEMA = DATABASE() AND TABLE_NAME = 'Audit_Log';

-- 2. Confirm partition pruning (partitions column should show only 'p2026')
EXPLAIN SELECT log_id, table_name, action_type, changed_by, changed_at
FROM Audit_Log
WHERE changed_at >= '2026-01-01 00:00:00'
  AND changed_at <  '2027-01-01 00:00:00';
```
