# 🏆 LoL Worlds Esports Operations & Analytics System (2024–2026)

**Course:** COMP3030 – Databases and Database Systems (Fall 2026)  
**Institution:** VinUniversity  
**Repository Naming Convention:** `VinUni-database-project-worldsdb`  

---

## 📄 Brief Description

### Overview
The **LoL Worlds Esports Operations & Analytics System** is a MySQL-backed information system and web platform designed to manage tournament logistics, team rosters, match series, game results, and granular champion/player performance statistics across the **League of Legends World Championship (Worlds 2024–2026)**.

### Problem Statement
Competitive esports tournaments generate complex, interrelated relational data spanning multi-stage formats (Play-In, Swiss, and Knockout stages), Best-of-1/Best-of-3/Best-of-5 series, role-specific rosters, draft bans, and detailed per-player gameplay telemetry. Managing this data in flat spreadsheets leads to update anomalies, inconsistent win-rate aggregations, and slow meta-analysis across patches and years. Our system solves this by enforcing a normalized (3NF) MySQL relational schema with automated triggers, stored procedures, role-based access control, and an interactive web dashboard for live operations and multi-year analytics.

---

## 🎯 Functional & Non-Functional Requirements

### Functional Requirements
1. **Entities Management (CRUD & Search):**
   - Full Create, Read, Update, and Delete (CRUD) operations with search, filtering, and sorting for core entities: `Tournament`, `Team`, `Player`, `Roster`, `Champion`, `Match_Series`, and `Game`.
2. **Match & Series Automation:**
   - Stored procedures to record individual game outcomes (`sp_record_game_result`) and automatically update parent `Match_Series` scores and winners once majority wins are reached (e.g., 2 wins in Bo3, 3 wins in Bo5).
   - Database triggers to enforce draft/roster integrity and log administrative edits into an `Audit_Log` table.
3. **Champion & Gameplay Analytics:**
   - Dynamic SQL Views (`v_champion_pos_stats`, `v_team_standings`) computing champion Win Rate, Loss Rate, Pick/Ban Presence, KDA, CS/min, Damage/min, and Vision Score/min grouped by lane position (`TOP`, `JNG`, `MID`, `BOT`, `SUP`).
   - Time-series reporting using `GROUP BY` and SQL Window Functions (`RANK()`, `OVER`) to analyze daily, monthly, and annual match trends across Worlds 2024, 2025, and 2026.
4. **Role-Based Web Interface:**
   - Interactive web application allowing administrators and referees to manage tournament data and enabling analysts/fans to explore leaderboards, champion tier lists, and tournament statistics.

### Non-Functional Requirements
1. **Security & Access Control:**
   - Least-privilege MySQL user accounts (`worlds_admin`, `match_referee`, `public_viewer`) with granular `GRANT` permissions.
   - Protection against SQL injection via parameterized queries / prepared statements across all backend endpoints, and password hashing using MySQL encryption functions (`SHA2`).
2. **Performance & Scalability:**
   - Range partitioning on high-volume gameplay tables (`PARTITION BY RANGE (YEAR(played_at))` for 2024, 2025, and 2026) and composite indexing on frequent filter/join keys (`tournament_id`, `champion_id`, `position`), verified with `EXPLAIN` execution plan benchmarks.
3. **Data Integrity & Normalization:**
   - Strict adherence to Third Normal Form (3NF) with `PRIMARY KEY`, `FOREIGN KEY`, `UNIQUE`, and `CHECK` constraints to prevent orphaned records or invalid gameplay metrics.
4. **Reproducibility:**
   - Complete SQL DDL/DML scripts, seed datasets, and setup instructions documented in GitHub for one-command database reproduction.

---

## 🧱 Planned Core Entities (3NF Preliminary Schema)

| Entity | Primary Key | Key Attributes & Foreign Keys | Description |
| :--- | :--- | :--- | :--- |
| **`System_User`** | `user_id` | `username`, `password_hash`, `role` (`ADMIN`, `REFEREE`, `VIEWER`), `created_at` | Stores application accounts mapped to MySQL RBAC roles. |
| **`Tournament`** | `tournament_id` | `name` (e.g., *Worlds 2024*), `year`, `host_region`, `patch_version`, `draft_mode` | Top-level World Championship edition metadata. |
| **`Tournament_Stage`** | `stage_id` | `tournament_id` (FK), `stage_name` (`Play-In`, `Swiss`, `Knockout`), `format` | Distinguishes competition phases within each Worlds event. |
| **`Team`** | `team_id` | `team_name`, `team_tag` (e.g., `T1`, `GEN`, `BLG`), `region` (`LCK`, `LPL`, `LEC`, etc.) | Participating esports organizations. |
| **`Player`** | `player_id` | `ign` (In-Game Name), `real_name`, `nationality`, `primary_role` | Individual pro competitors. |
| **`Roster`** | `(tournament_id, team_id, player_id)` | `assigned_role` (`TOP`, `JNG`, `MID`, `BOT`, `SUP`), `is_starter` | Links players to their official Worlds team roster per year. |
| **`Champion`** | `champion_id` | `champion_name`, `primary_class`, `damage_type`, `release_patch` | Static champion reference metadata (aggregates computed via Views). |
| **`Match_Series`** | `series_id` | `stage_id` (FK), `team1_id` (FK), `team2_id` (FK), `best_of` (1, 3, 5), `winner_id` (FK), `scheduled_date` | Represents a scheduled Bo1, Bo3, or Bo5 matchup. |
| **`Game`** | `game_id` | `series_id` (FK), `game_number`, `blue_team_id` (FK), `red_team_id` (FK), `winner_id` (FK), `duration_sec`, `played_at` | Individual map played within a series; partitioned by `YEAR(played_at)`. |
| **`Game_Ban`** | `(game_id, ban_turn)` | `team_id` (FK), `champion_id` (FK), `ban_turn` (1–10) | Records banned champions per game to calculate Pick/Ban presence. |
| **`Player_Game_Stats`** | `(game_id, player_id)` | `team_id` (FK), `champion_id` (FK), `position`, `win`, `kills`, `deaths`, `assists`, `gold_earned`, `minion_kills`, `monster_kills`, `damage_to_champions`, `vision_score` | Granular per-player gameplay box score (10 rows per game). |
| **`Audit_Log`** | `log_id` | `table_name`, `record_id`, `action_type`, `changed_by`, `changed_at`, `details` | Populated automatically by triggers on critical table updates/deletes. |

---

## 🔧 Tech Stack

- **Database Management System:** MySQL 8.0+ (MySQL Workbench & CLI)
- **Backend Framework:** Python (Flask or FastAPI) / Node.js (Express) with `mysql-connector` / `mysql2` using prepared statements
- **Frontend:** HTML5, CSS3 (Bootstrap / Tailwind CSS), JavaScript (Chart.js for Winrate/KDA/Time-series visualizations)
- **Data Source:** Official Worlds 2024–2026 match & player telemetry datasets (Oracle's Elixir / Riot Data Dragon)
- **Version Control & Design:** Git & GitHub, dbdiagram.io / MySQL Workbench (for ERD modeling)

---

## 👥 Team Members and Roles

| Member Name | Student ID | GitHub Handle | Primary Role & Responsibilities |
| :--- | :--- | :--- | :--- |
| **Do Phuong Linh** | `V202502939` | `@username1` | **Project Lead & Database Architect** — ERD design, 3NF normalization, DDL scripts, indexing & partitioning. |
| **Nguyen Ha My** | `V202502445` | `@username2` | **Database Logic & Security Engineer** — Stored procedures, triggers, views, MySQL RBAC users, and data seeding. |
| **Le Cong Duy** | `[ID]` | `@username3` | **Backend Developer** — REST API endpoints, prepared SQL queries, authentication, and OLTP performance testing. |

---

## 📅 Project Timeline

| Milestone / Activity | Target Date | Key Deliverables |
| :--- | :--- | :--- |
| **Milestone 1: Team & Topic Setup** | **Sun, Dec 13, 2026** | Form team, create public GitHub repo, publish `README.md`, submit link on Canvas. |
| **Milestone 2: Peer Review** | **Fri, Dec 18, 2026** | Evaluate peer teams' proposals and incorporate constructive feedback into schema scope. |
| **Milestone 3: Design Document** | **Fri, Dec 25, 2026** | Finalize 3NF ERD, complete SQL DDL scripts, table/index documentation, and task division. |
| **Milestone 4: Implementation & Testing** | **Sat, Dec 26, 2026** | Seed Worlds 2024–2026 data, deploy views/procedures/triggers, configure MySQL RBAC, run `EXPLAIN` benchmarks, and complete web UI integration. |
| **Milestone 5: Final Submission** | **Sun, Dec 27, 2026** | Push final reproducible code to GitHub; submit final project report (PDF) and slides (PDF) on Canvas. |
| **Milestone 6: Final Presentation** | **Mon, Dec 28, 2026** | Deliver 10–15 minute live demo (CRUD, analytics, admin security) and complete Q&A session. |

---

## 🚀 Planned Repository Structure

```text
VinUni-database-project-worldsdb/
├── database/
│   ├── 01_schema_ddl.sql          # Tables, constraints, indexes, and partitioning
│   ├── 02_views_procs_triggers.sql# Views, stored procedures, and audit triggers
│   ├── 03_security_rbac.sql       # MySQL user roles and least-privilege grants
│   ├── 04_seed_data.sql           # Worlds 2024–2026 sample/historical records
│   └── 05_analytics_queries.sql   # GROUP BY, window functions, and EXPLAIN tests
├── app/
│   ├── backend/                   # API routes & parameterized MySQL connection
│   └── frontend/                  # Web UI for CRUD operations & analytics dashboard
├── docs/
│   ├── ERD_diagram.png            # Conceptual & physical Entity-Relationship Diagram
│   └── Final_Report.pdf           # Complete COMP3030 project report
└── README.md
```
