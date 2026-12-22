-- =============================================================================
-- COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
-- Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
-- Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
-- File: database/01_schema_ddl.sql
-- Target DBMS: MySQL 8.0+ (InnoDB, utf8mb4, Strict 3NF)
-- Description:
--   Idempotent physical DDL creating all 12 core tables, PK/FK/UNIQUE/CHECK
--   constraints, composite B-Tree indexes, and Audit_Log range partitioning.
-- =============================================================================

CREATE DATABASE IF NOT EXISTS poro_worlds
    CHARACTER SET utf8mb4
    COLLATE utf8mb4_0900_ai_ci;

USE poro_worlds;

-- Ensure strict validation during deployment
SET NAMES utf8mb4;
SET FOREIGN_KEY_CHECKS = 0;

-- Drop tables in reverse dependency order for clean reproducible rebuilds
DROP TABLE IF EXISTS Audit_Log;
DROP TABLE IF EXISTS Player_Game_Stats;
DROP TABLE IF EXISTS Game_Ban;
DROP TABLE IF EXISTS Game;
DROP TABLE IF EXISTS Match_Series;
DROP TABLE IF EXISTS Roster;
DROP TABLE IF EXISTS Champion;
DROP TABLE IF EXISTS Player;
DROP TABLE IF EXISTS Team;
DROP TABLE IF EXISTS Tournament_Stage;
DROP TABLE IF EXISTS Tournament;
DROP TABLE IF EXISTS System_User;

SET FOREIGN_KEY_CHECKS = 1;

-- =============================================================================
-- 1. SECURITY & ADMIN AUTHENTICATION
-- =============================================================================

CREATE TABLE System_User (
    user_id       INT           NOT NULL AUTO_INCREMENT,
    username      VARCHAR(50)   NOT NULL,
    password_hash VARCHAR(255)  NOT NULL COMMENT 'Salted bcrypt / werkzeug.security hash',
    role          ENUM('ADMIN') NOT NULL DEFAULT 'ADMIN',
    created_at    DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT pk_system_user PRIMARY KEY (user_id),
    CONSTRAINT uq_user_username UNIQUE (username)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Admin accounts for web management panel; restricted from public_viewer role.';

-- =============================================================================
-- 2. TOURNAMENT METADATA
-- =============================================================================

CREATE TABLE Tournament (
    tournament_id INT                          NOT NULL AUTO_INCREMENT,
    name          VARCHAR(100)                 NOT NULL COMMENT 'e.g., Worlds 2024',
    year          SMALLINT                     NOT NULL,
    host_region   VARCHAR(50)                  NOT NULL,
    patch_version VARCHAR(20)                  NOT NULL COMMENT 'e.g., 14.18, 15.2, 16.2',
    draft_mode    ENUM('STANDARD', 'FEARLESS') NOT NULL DEFAULT 'STANDARD',

    CONSTRAINT pk_tournament PRIMARY KEY (tournament_id),
    CONSTRAINT uq_tournament_year UNIQUE (year),
    CONSTRAINT chk_tournament_year CHECK (year BETWEEN 2011 AND 2100)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Top-level League of Legends World Championship edition metadata.';

CREATE TABLE Tournament_Stage (
    stage_id      INT                                   NOT NULL AUTO_INCREMENT,
    tournament_id INT                                   NOT NULL,
    stage_name    ENUM('Play-In', 'Swiss', 'Knockout')  NOT NULL,
    format        VARCHAR(50)                           NOT NULL,

    CONSTRAINT pk_tournament_stage PRIMARY KEY (stage_id),
    CONSTRAINT uq_stage_tournament_name UNIQUE (tournament_id, stage_name),
    CONSTRAINT fk_stage_tournament FOREIGN KEY (tournament_id)
        REFERENCES Tournament (tournament_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Competition phases within each Worlds tournament.';

-- =============================================================================
-- 3. TEAMS, PLAYERS, ROSTERS & CHAMPIONS
-- =============================================================================

CREATE TABLE Team (
    team_id   INT          NOT NULL AUTO_INCREMENT,
    team_name VARCHAR(100) NOT NULL,
    team_tag  VARCHAR(10)  NOT NULL COMMENT 'Short tag e.g., T1, GEN, BLG',
    region    VARCHAR(20)  NOT NULL COMMENT 'e.g., LCK, LPL, LEC, LCS',

    CONSTRAINT pk_team PRIMARY KEY (team_id),
    CONSTRAINT uq_team_tag UNIQUE (team_tag)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Participating esports organizations.';

CREATE TABLE Player (
    player_id    INT                                  NOT NULL AUTO_INCREMENT,
    ign          VARCHAR(50)                          NOT NULL COMMENT 'In-Game Name',
    real_name    VARCHAR(100)                         NULL,
    nationality  VARCHAR(50)                          NULL,
    primary_role ENUM('TOP', 'JNG', 'MID', 'BOT', 'SUP') NOT NULL,

    CONSTRAINT pk_player PRIMARY KEY (player_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Individual professional League of Legends competitors.';

CREATE TABLE Roster (
    tournament_id INT                                  NOT NULL,
    team_id       INT                                  NOT NULL,
    player_id     INT                                  NOT NULL,
    assigned_role ENUM('TOP', 'JNG', 'MID', 'BOT', 'SUP') NOT NULL,
    is_starter    BOOLEAN                              NOT NULL DEFAULT TRUE,

    CONSTRAINT pk_roster PRIMARY KEY (tournament_id, team_id, player_id),
    CONSTRAINT uq_roster_tournament_player UNIQUE (tournament_id, player_id),
    CONSTRAINT fk_roster_tournament FOREIGN KEY (tournament_id)
        REFERENCES Tournament (tournament_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_roster_team FOREIGN KEY (team_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_roster_player FOREIGN KEY (player_id)
        REFERENCES Player (player_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Official Worlds team rosters per year; enforces 1 team per player per tournament.';

CREATE TABLE Champion (
    champion_id   INT                                 NOT NULL AUTO_INCREMENT,
    champion_name VARCHAR(50)                         NOT NULL,
    primary_class VARCHAR(30)                         NOT NULL,
    damage_type   ENUM('AD', 'AP', 'MIXED', 'TRUE')   NOT NULL,
    release_patch VARCHAR(20)                         NULL,

    CONSTRAINT pk_champion PRIMARY KEY (champion_id),
    CONSTRAINT uq_champion_name UNIQUE (champion_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Static champion metadata; all win rates and stats computed dynamically in views.';

-- =============================================================================
-- 4. MATCH SERIES, GAMES, DRAFTS & PLAYER TELEMETRY
-- =============================================================================

CREATE TABLE Match_Series (
    series_id      INT                                                                 NOT NULL AUTO_INCREMENT,
    stage_id       INT                                                                 NOT NULL,
    series_round   VARCHAR(50)                                                         NOT NULL COMMENT 'e.g., Swiss 2-1, Quarterfinals',
    team1_id       INT                                                                 NOT NULL,
    team2_id       INT                                                                 NOT NULL,
    best_of        TINYINT                                                             NOT NULL,
    status         ENUM('SCHEDULED', 'IN_PROGRESS', 'COMPLETED', 'WALKOVER', 'CANCELLED') NOT NULL DEFAULT 'SCHEDULED',
    winner_id      INT                                                                 NULL COMMENT 'NULL for SCHEDULED, IN_PROGRESS, or CANCELLED',
    scheduled_date DATE                                                                NOT NULL,

    CONSTRAINT pk_match_series PRIMARY KEY (series_id),
    -- Note: ON UPDATE RESTRICT is required by MySQL 8.0+ when FK columns appear in CHECK constraints
    CONSTRAINT fk_series_stage FOREIGN KEY (stage_id)
        REFERENCES Tournament_Stage (stage_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_series_team1 FOREIGN KEY (team1_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_series_team2 FOREIGN KEY (team2_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_series_winner FOREIGN KEY (winner_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    CONSTRAINT chk_series_best_of CHECK (best_of IN (1, 3, 5)),
    CONSTRAINT chk_series_distinct_teams CHECK (team1_id <> team2_id),
    CONSTRAINT chk_series_winner_valid CHECK (winner_id IS NULL OR winner_id IN (team1_id, team2_id)),
    CONSTRAINT chk_series_winner_status CHECK (
        (status IN ('COMPLETED', 'WALKOVER') AND winner_id IS NOT NULL)
        OR (status IN ('SCHEDULED', 'IN_PROGRESS', 'CANCELLED') AND winner_id IS NULL)
    )
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Scheduled Bo1/Bo3/Bo5 match series; auto-completed by sp_record_game_result.';

CREATE TABLE Game (
    game_id      INT                                   NOT NULL AUTO_INCREMENT,
    series_id    INT                                   NOT NULL,
    game_number  TINYINT                               NOT NULL,
    blue_team_id INT                                   NOT NULL,
    red_team_id  INT                                   NOT NULL,
    winner_id    INT                                   NULL COMMENT 'NULL for REMAKE games',
    status       ENUM('COMPLETED', 'REMAKE', 'FORFEIT') NOT NULL DEFAULT 'COMPLETED',
    duration_sec INT                                   NOT NULL,
    played_at    DATETIME                              NOT NULL,

    CONSTRAINT pk_game PRIMARY KEY (game_id),
    CONSTRAINT uq_game_series_number UNIQUE (series_id, game_number),
    CONSTRAINT fk_game_series FOREIGN KEY (series_id)
        REFERENCES Match_Series (series_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_game_blue_team FOREIGN KEY (blue_team_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_game_red_team FOREIGN KEY (red_team_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_game_winner FOREIGN KEY (winner_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    CONSTRAINT chk_game_number CHECK (game_number BETWEEN 1 AND 5),
    CONSTRAINT chk_game_distinct_teams CHECK (blue_team_id <> red_team_id),
    CONSTRAINT chk_game_duration CHECK (duration_sec >= 0),
    CONSTRAINT chk_game_winner_valid CHECK (winner_id IS NULL OR winner_id IN (blue_team_id, red_team_id)),
    CONSTRAINT chk_game_winner_status CHECK (
        (status = 'REMAKE' AND winner_id IS NULL)
        OR (status IN ('COMPLETED', 'FORFEIT') AND winner_id IS NOT NULL)
    )
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Individual map played in a series; REMAKE games retained for audit but excluded from analytics.';

CREATE TABLE Game_Ban (
    game_id     INT     NOT NULL,
    ban_turn    TINYINT NOT NULL,
    team_id     INT     NOT NULL,
    champion_id INT     NOT NULL,

    CONSTRAINT pk_game_ban PRIMARY KEY (game_id, ban_turn),
    CONSTRAINT uq_ban_game_champion UNIQUE (game_id, champion_id),
    CONSTRAINT fk_ban_game FOREIGN KEY (game_id)
        REFERENCES Game (game_id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT,
    CONSTRAINT fk_ban_team FOREIGN KEY (team_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_ban_champion FOREIGN KEY (champion_id)
        REFERENCES Champion (champion_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    CONSTRAINT chk_ban_turn CHECK (ban_turn BETWEEN 1 AND 10)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Draft bans per game (up to 10 turns); cross-table pick/ban conflicts blocked by trigger.';

CREATE TABLE Player_Game_Stats (
    game_id             INT                                  NOT NULL,
    player_id           INT                                  NOT NULL,
    team_id             INT                                  NOT NULL,
    champion_id         INT                                  NOT NULL,
    position            ENUM('TOP', 'JNG', 'MID', 'BOT', 'SUP') NOT NULL,
    kills               SMALLINT                             NOT NULL DEFAULT 0,
    deaths              SMALLINT                             NOT NULL DEFAULT 0,
    assists             SMALLINT                             NOT NULL DEFAULT 0,
    gold_earned         INT                                  NOT NULL DEFAULT 0,
    minion_kills        INT                                  NOT NULL DEFAULT 0,
    monster_kills       INT                                  NOT NULL DEFAULT 0,
    damage_to_champions INT                                  NOT NULL DEFAULT 0,
    vision_score        INT                                  NOT NULL DEFAULT 0,

    CONSTRAINT pk_player_game_stats PRIMARY KEY (game_id, player_id),
    CONSTRAINT uq_pgs_game_champion UNIQUE (game_id, champion_id),
    CONSTRAINT uq_pgs_game_team_pos UNIQUE (game_id, team_id, position),
    CONSTRAINT fk_pgs_game FOREIGN KEY (game_id)
        REFERENCES Game (game_id)
        ON DELETE CASCADE
        ON UPDATE RESTRICT,
    CONSTRAINT fk_pgs_player FOREIGN KEY (player_id)
        REFERENCES Player (player_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_pgs_team FOREIGN KEY (team_id)
        REFERENCES Team (team_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,
    CONSTRAINT fk_pgs_champion FOREIGN KEY (champion_id)
        REFERENCES Champion (champion_id)
        ON DELETE RESTRICT
        ON UPDATE RESTRICT,

    CONSTRAINT chk_pgs_kills CHECK (kills >= 0),
    CONSTRAINT chk_pgs_deaths CHECK (deaths >= 0),
    CONSTRAINT chk_pgs_assists CHECK (assists >= 0),
    CONSTRAINT chk_pgs_gold CHECK (gold_earned >= 0),
    CONSTRAINT chk_pgs_minions CHECK (minion_kills >= 0),
    CONSTRAINT chk_pgs_monsters CHECK (monster_kills >= 0),
    CONSTRAINT chk_pgs_damage CHECK (damage_to_champions >= 0),
    CONSTRAINT chk_pgs_vision CHECK (vision_score >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Per-player box score (10 rows per completed game); win/loss derived from Game.winner_id (3NF).';

-- =============================================================================
-- 5. APPEND-ONLY AUDIT LOG (NO FKs, RANGE PARTITIONED BY YEAR)
-- =============================================================================

CREATE TABLE Audit_Log (
    log_id      BIGINT                             NOT NULL AUTO_INCREMENT,
    changed_at  DATETIME                           NOT NULL DEFAULT CURRENT_TIMESTAMP,
    table_name  VARCHAR(64)                        NOT NULL,
    record_id   VARCHAR(64)                        NOT NULL,
    action_type ENUM('INSERT', 'UPDATE', 'DELETE') NOT NULL,
    changed_by  VARCHAR(100)                       NOT NULL COMMENT 'COALESCE(@app_user_id, CURRENT_USER())',
    details     JSON                               NULL,

    CONSTRAINT pk_audit_log PRIMARY KEY (log_id, changed_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
  COMMENT='Append-only audit trail populated by triggers; range-partitioned by YEAR(changed_at) with no FKs.'
PARTITION BY RANGE (YEAR(changed_at)) (
    PARTITION p2024    VALUES LESS THAN (2025),
    PARTITION p2025    VALUES LESS THAN (2026),
    PARTITION p2026    VALUES LESS THAN (2027),
    PARTITION p_future VALUES LESS THAN MAXVALUE
);

-- =============================================================================
-- 6. COMPOSITE B-TREE INDEXES FOR ANALYTICS & OLTP WORKLOADS
-- =============================================================================

-- Accelerates v_champion_pos_stats, v_lane_matchups, and champion/lane filters
CREATE INDEX idx_pgs_champ_pos
    ON Player_Game_Stats (champion_id, position);

-- Accelerates v_team_standings, v_champion_synergy, and team-scoped telemetry
CREATE INDEX idx_pgs_team_game
    ON Player_Game_Stats (team_id, game_id);

-- Accelerates champion ban-rate and Pick/Ban presence aggregations
CREATE INDEX idx_ban_champ_game
    ON Game_Ban (champion_id, game_id);

-- Accelerates meta-trend time-window queries excluding REMAKE games
CREATE INDEX idx_game_status_played
    ON Game (status, played_at);

-- Covering index for sp_record_game_result series win counting & standings
CREATE INDEX idx_game_series_status
    ON Game (series_id, status, winner_id);

-- Accelerates stage-filtered standings and active/completed series queries
CREATE INDEX idx_series_stage_status
    ON Match_Series (stage_id, status, scheduled_date);

-- Accelerates admin Audit_Log filtering by entity table and date range (with partition pruning)
CREATE INDEX idx_audit_table_time
    ON Audit_Log (table_name, changed_at);

-- =============================================================================
-- 7. POST-DEPLOYMENT VERIFICATION QUERIES (Optional: uncomment to inspect)
-- =============================================================================
-- SHOW TABLES;
-- SELECT TABLE_NAME, CONSTRAINT_NAME, CONSTRAINT_TYPE
-- FROM information_schema.TABLE_CONSTRAINTS
-- WHERE TABLE_SCHEMA = 'poro_worlds'
-- ORDER BY TABLE_NAME, CONSTRAINT_TYPE, CONSTRAINT_NAME;
-- SELECT PARTITION_NAME, PARTITION_EXPRESSION, PARTITION_DESCRIPTION, TABLE_ROWS
-- FROM information_schema.PARTITIONS
-- WHERE TABLE_SCHEMA = 'poro_worlds' AND TABLE_NAME = 'Audit_Log';