# LoL Worlds Esports Operations & Analytics System (2024–2026)

**Course:** COMP3030 – Databases and Database Systems (Fall 2026)  
**Institution:** VinUniversity  
**Repository:** `VinUni-database-project-poro`

---

## 1. Brief Description

### Overview
The LoL Worlds Esports Operations & Analytics System is a MySQL-backed web application for managing tournament operations and running deep meta/draft analytics across the League of Legends World Championship (Worlds 2024–2026). It combines structured match administration (stages, rosters, series, games, drafts, and player telemetry) with analytical tools designed to compare champion synergies, lane matchups, and meta shifts across patches and years.

### Problem Statement
Esports tournaments produce tightly connected relational data across multi-stage formats (Play-In, Swiss, and Knockout), Best-of-1/3/5 series, team rosters with substitutes, champion drafts, and per-player match stats. Managing this in spreadsheets causes update anomalies, broken win-rate totals, and slow cross-year comparisons.

At the same time, most public esports stat sites focus on static individual champion tables. Our system addresses both sides: it enforces tournament and draft rules directly inside a normalized (3NF) MySQL database while providing interactive SQL-powered analytics for draft strategy (duo synergies and lane counter-picks), cross-year/patch meta evolution, and multi-filter exploration.

---

## 2. Project Scope & Business Rules

### Scope Boundaries
To stay realistic within our two-week development window, we define clear priorities:

**In Scope (Core Deliverables):**
- 3NF MySQL schema with constraints, triggers, stored procedures, views, indexing, and partitioning.
- Worlds 2024–2026 historical dataset plus a synthetic benchmark script for `EXPLAIN` performance testing.
- Core CRUD, search/filter/sort, automated series scoring, draft/roster validation, and audit logging.
- Distinctive analytics: Champion performance by lane, duo synergies & lane counter-picks, cross-year/patch meta shifts, and a multi-filter query dashboard.
- Two-role least-privilege security (`worlds_admin` and `public_viewer`) with a lightweight Flask + Chart.js web interface.

**Out of Scope:**
- Live Riot Game Client streaming or sub-second map/coordinate heatmaps.
- Public user sign-up, comments, or social features.
- Separate multi-tier referee approval workflows (merged into `worlds_admin` to avoid unnecessary complexity while keeping full RBAC enforcement).

### Key Business Rules

1. **Tournament Formats & Series Progression:**
   - Each `Tournament` contains multiple `Tournament_Stage` records (Play-In, Swiss, Knockout), and each `Match_Series` specifies `best_of` (1, 3, or 5) plus `series_round` (e.g., Swiss 2-1, Quarterfinals).
   - `sp_record_game_result` records a game inside a transaction, updates series progress, and automatically marks the `Match_Series` as `COMPLETED` and sets `winner_id` once a team reaches `CEIL(best_of / 2)` wins (1 for Bo1, 2 for Bo3, 3 for Bo5). A trigger blocks adding new games to an already decided series.

2. **Match Cancellations, Walkovers, and Remakes:**
   - `Match_Series.status` supports `SCHEDULED`, `IN_PROGRESS`, `COMPLETED`, `WALKOVER`, and `CANCELLED`. Cancelled series do not count toward team win/loss records; walkovers assign `winner_id` without requiring game rows.
   - `Game.status` supports `COMPLETED`, `REMAKE`, and `FORFEIT`. `REMAKE` games are kept for auditability but excluded from series win counts and champion/player analytics views.

3. **Roster Substitutions:**
   - A team registers 5 starters (`is_starter = TRUE`) plus optional substitutes (`is_starter = FALSE`) per tournament in `Roster`. A player can only belong to one team per tournament (`UNIQUE (tournament_id, player_id)`).
   - For each game, a trigger verifies that every player inserted into `Player_Game_Stats` belongs to that team's official `Roster` for that tournament and that each team fields exactly one player per role (`TOP`, `JNG`, `MID`, `BOT`, `SUP`), allowing substitutes to step into any lane.

4. **Draft Integrity (Standard & Fearless Draft):**
   - Within any single game, a champion cannot be banned twice, picked twice, or both banned and picked (enforced via `UNIQUE` constraints and triggers).
   - When `Tournament.draft_mode = 'FEARLESS'`, a trigger additionally prevents teams from picking a champion already played in an earlier `COMPLETED` game of the same `Match_Series`.

---

## 3. Functional & Non-Functional Requirements

### Functional Requirements

1. **Core Entity Management (CRUD & Search):**
   - Admin CRUD with search, filtering, and sorting for `Tournament`, `Tournament_Stage`, `Team`, `Player`, `Roster`, `Champion`, `Match_Series`, and `Game`.

2. **Match, Roster & Draft Automation:**
   - Stored procedure `sp_record_game_result` (transactional) to log game outcomes, bans, and player stats while automatically updating `Match_Series` status and `winner_id`.
   - Triggers to validate roster membership, enforce single-game and Fearless Draft rules, prevent edits to finalized/cancelled series, and write changes to `Audit_Log`.

3. **Distinctive Esports Analytics (Views & Window Functions):**
   - **Champion & Team Leaderboards (`v_champion_pos_stats`, `v_team_standings`):** Win rate, pick/ban presence, KDA, CS/min, Damage/min, and Vision/min by lane position.
   - **Draft Strategy Analysis (`v_champion_synergy`, `v_lane_matchups`):** Computes win rates for key duo combinations (e.g., `JNG + MID`, `BOT + SUP`) and head-to-head lane counter-picks with minimum sample-size filtering.
   - **Cross-Year & Cross-Patch Meta Trends:** Uses `GROUP BY` and window functions (`RANK()`, `LAG() OVER`) to track how champion pick/ban presence, win rates, and average game duration shift across Worlds 2024, 2025, and 2026 (daily match-day, monthly tournament window, and annual views).

4. **Multi-Filter Interactive Web Dashboard:**
   - Public read-only analytics portal with combined filters (tournament year, stage, patch version, team, champion, and lane position) and Chart.js visualizations.
   - Authenticated admin panel for managing entities, recording match results, and inspecting the audit log.

### Non-Functional Requirements

1. **Security & Access Control:**
   - Simplified two-role MySQL RBAC:
     - `worlds_admin`: Full CRUD privileges, `EXECUTE` on stored procedures, and read access to `Audit_Log`.
     - `public_viewer`: `SELECT`-only privileges on public tables and analytics views (no access to `System_User` or `Audit_Log`).
   - Parameterized queries / prepared statements on every Flask endpoint to prevent SQL injection.
   - Application-layer salted password hashing using Python `bcrypt` (or `werkzeug.security`) before storing `password_hash` in `System_User` (avoiding unsalted DB-side hashing and plaintext passwords in SQL logs).
   - Audit triggers capture the logged-in admin via a connection-scoped MySQL session variable (`@app_user_id`, reset per request) with fallback to `CURRENT_USER()`.

2. **Performance & Scalability:**
   - Composite B-Tree indexes on frequent filter/join columns in `Game`, `Game_Ban`, and `Player_Game_Stats` (e.g., `(champion_id, position)`, `(team_id, game_id)`).
   - Range partitioning (`PARTITION BY RANGE (YEAR(changed_at))`) applied to `Audit_Log` (which has no inbound/outbound foreign keys, avoiding InnoDB's restriction against combining foreign keys with partitioning) with composite primary key `(log_id, changed_at)`.
   - `EXPLAIN` / `EXPLAIN ANALYZE` execution plans and query timings documented before and after optimization using both the Worlds 2024–2026 dataset and a generated synthetic stress-test dataset (100,000+ rows).

3. **Data Integrity & Normalization:**
   - Strict 3NF compliance across all operational tables (no derived fields such as `win` or cached win rates stored in base tables), enforced with `PRIMARY KEY`, `FOREIGN KEY`, `UNIQUE`, and `CHECK` constraints.

4. **Reproducibility:**
   - Clean, ordered SQL scripts (`01` through `05`) and setup instructions in GitHub so the entire database and web app can be reproduced from scratch.

---

## 4. Planned Core Entities (3NF Preliminary Schema)

| Entity | Primary Key | Key Attributes & Foreign Keys | Description |
| :--- | :--- | :--- | :--- |
| **System_User** | `user_id` | `username` (UNIQUE), `password_hash`, `role` (ADMIN), `created_at` | Stores administrator accounts for the web management panel (public analytics requires no login). |
| **Tournament** | `tournament_id` | `name` (e.g., Worlds 2024), `year` (UNIQUE), `host_region`, `patch_version`, `draft_mode` (STANDARD, FEARLESS) | Top-level World Championship edition metadata. |
| **Tournament_Stage** | `stage_id` | `tournament_id` (FK), `stage_name` (Play-In, Swiss, Knockout), `format` | Distinguishes competition phases within each Worlds event. |
| **Team** | `team_id` | `team_name`, `team_tag` (UNIQUE, e.g., T1, GEN, BLG), `region` | Participating esports organizations. |
| **Player** | `player_id` | `ign` (In-Game Name), `real_name`, `nationality`, `primary_role` | Individual pro competitors. |
| **Roster** | `(tournament_id, team_id, player_id)` | `assigned_role` (TOP, JNG, MID, BOT, SUP), `is_starter` — plus `UNIQUE (tournament_id, player_id)` | Official Worlds team roster per year, supporting starters and substitutes without duplicating player records. |
| **Champion** | `champion_id` | `champion_name` (UNIQUE), `primary_class`, `damage_type`, `release_patch` | Static champion metadata (all stats/rates computed dynamically in views). |
| **Match_Series** | `series_id` | `stage_id` (FK), `series_round`, `team1_id` (FK), `team2_id` (FK), `best_of` (1, 3, 5), `status`, `winner_id` (FK, nullable), `scheduled_date` | Scheduled Bo1, Bo3, or Bo5 series with status tracking (`SCHEDULED`, `IN_PROGRESS`, `COMPLETED`, `WALKOVER`, `CANCELLED`). |
| **Game** | `game_id` | `series_id` (FK), `game_number`, `blue_team_id` (FK), `red_team_id` (FK), `winner_id` (FK, nullable), `status` (COMPLETED, REMAKE, FORFEIT), `duration_sec`, `played_at` | Individual map played in a series; `UNIQUE (series_id, game_number)` and `CHECK (blue_team_id <> red_team_id)`. |
| **Game_Ban** | `(game_id, ban_turn)` | `team_id` (FK), `champion_id` (FK), `ban_turn` (1–10) — plus `UNIQUE (game_id, champion_id)` | Records banned champions per game for Pick/Ban presence and draft validation. |
| **Player_Game_Stats** | `(game_id, player_id)` | `team_id` (FK), `champion_id` (FK), `position`, `kills`, `deaths`, `assists`, `gold_earned`, `minion_kills`, `monster_kills`, `damage_to_champions`, `vision_score` | Per-player box score (10 rows per completed game). Win/loss is derived from `Game.winner_id` to preserve 3NF. Enforces `UNIQUE (game_id, champion_id)` and `UNIQUE (game_id, team_id, position)`. |
| **Audit_Log** | `(log_id, changed_at)` | `table_name`, `record_id`, `action_type`, `changed_by`, `changed_at`, `details` | Append-only audit trail populated by triggers; range-partitioned by `YEAR(changed_at)` with no FKs. |

---

## 5. Tech Stack

- **Database:** MySQL 8.0+ (MySQL Workbench & CLI)
- **Backend:** Python 3.11+ with Flask and `mysql-connector-python` (prepared statements, `bcrypt` / `werkzeug.security` password hashing)
- **Frontend:** HTML5, Vanilla JavaScript, and Chart.js (interactive filters, tier lists, synergy tables, and trend charts)
- **Data Source:** Worlds 2024–2026 match and player telemetry datasets (Oracle's Elixir / Riot Data Dragon) + Python script for synthetic performance benchmark data
- **Version Control & Modeling:** Git & GitHub, MySQL Workbench / dbdiagram.io (ERD modeling)

---

## 6. Team Members and Roles

| Member Name | Student ID | GitHub Handle | Primary Role & Responsibilities |
| :--- | :--- | :--- | :--- |
| Do Phuong Linh | V202502939 | @plinh123 | Project Lead & Database Architect — ERD design, 3NF normalization, DDL scripts, indexing & partitioning, `EXPLAIN` benchmarks, and final report/slides coordination. |
| Nguyen Ha My | V202502445 | @Moriarty2011 | Database Logic & Analytics Engineer — Stored procedures (`sp_record_game_result`), draft/roster/audit triggers, analytical views (synergy, counter-picks, meta trends), MySQL RBAC, and Worlds 2024–2026 data seeding. |
| Le Cong Duy | V202502713 | @Dayellowthing | Full-Stack Web Developer & QA — Flask REST API with prepared statements and admin auth, HTML/JS + Chart.js dashboard (CRUD + multi-filter analytics UI), and end-to-end integration testing. |

All three members collaborate on schema review, test case verification, final documentation, and presentation prep.

---

## 7. Project Timeline & Execution Plan

To avoid bottlenecking implementation right before the deadline, design, database programming, and web development run in overlapping phases:

| Period / Milestone | Dates (Dec 2026) | Key Deliverables |
| :--- | :--- | :--- |
| M1: Team & Topic Setup | Dec 13 | Form team, create public GitHub repo, publish initial proposal `README.md`. |
| M2: Peer Review & Proposal Revision | Dec 14 – Dec 18 | Review peer proposal, incorporate Group 6 feedback (draft strategy/meta analytics, business rules, simplified RBAC, scope). |
| Phase 3A: Schema Freeze & Seeding | Dec 19 – Dec 21 | Finalize 3NF ERD, complete `01_schema_ddl.sql` (constraints, indexes, `Audit_Log` partitioning), clean and seed Worlds 2024–2026 data. |
| Phase 3B: DB Logic & Core API | Dec 21 – Dec 24 | Implement `sp_record_game_result`, draft/roster/audit triggers, synergy/counter/meta views, MySQL RBAC (`worlds_admin`, `public_viewer`), and Flask CRUD/analytics endpoints. |
| M3: Design Document & Frontend Integration | Dec 24 – Dec 25 | Submit finalized Design Document (ERD, 3NF proof, DDL, index plan) and connect Chart.js dashboard & multi-filter UI to Flask API. |
| M4: Testing & Performance Tuning | Dec 25 – Dec 26 | Run constraint/trigger/RBAC test suite, generate 100k+ synthetic benchmark rows, record before/after `EXPLAIN` timings, fix bugs. |
| M5: Final Submission | Dec 27 | Push reproducible scripts and code to GitHub; submit Final Report (PDF) and Slides (PDF) on Canvas. |
| M6: Final Presentation | Dec 28 | 10–15 minute live demo (CRUD, automated series/draft rules, synergy & meta analytics, RBAC security) and Q&A. |

---

## 8. Planned Repository Structure

```text
VinUni-database-project-poro/
├── data/
│   ├── raw/                        # Git-ignored: full 2024–2026 Oracle's Elixir CSVs
│   └── processed/
│       └── worlds_2024_2026.csv    # Filtered Worlds 2024–2026 dataset (288 games, 3,456 rows)
├── database/
│   ├── etl/
│   │   └── filter_worlds.py        # Filters WLDs by official Worlds patch & merges raw CSVs
│   ├── 01_schema_ddl.sql           # Tables, 3NF constraints, composite indexes, Audit_Log partitioning
│   ├── 02_views_procs_triggers.sql # Views (stats, synergy, matchups, meta), sp_record_game_result, triggers
│   ├── 03_security_rbac.sql        # MySQL roles (worlds_admin, public_viewer) and least-privilege grants
│   ├── 04_seed_data.sql            # Cleaned Worlds 2024–2026 dataset
│   ├── 05_analytics_queries.sql    # Cross-year/patch window queries & EXPLAIN before/after benchmarks
│   └── 06_benchmark_seed.py        # Synthetic 100k+ row generator for performance testing
├── app/
│   ├── backend/                    # Flask API, prepared MySQL queries, bcrypt admin auth
│   └── frontend/                   # HTML/CSS/JS CRUD admin panel & Chart.js analytics dashboard
├── docs/
│   ├── ERD_diagram.png             # Conceptual & physical Entity-Relationship Diagram
│   └── Final_Report.pdf            # Complete COMP3030 project report
├── .env.example                    # Template for DB credentials (never commit .env)
├── .gitignore                      # Ignores data/raw/, .env, and Python cache files
├── requirements.txt                # Pinned Python dependencies
└── README.md
```
