-- =============================================================================
-- COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
-- Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
-- Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
-- File: database/02_views_procs_triggers.sql
-- Target DBMS: MySQL 8.0+ (InnoDB)
-- Description:
--   Section 1 (Task 7): Transactional Stored Procedures
--     - sp_record_game_result         : Atomic Game + Bans + Stats + Auto Series Progression
--     - sp_add_roster_entry           : Add Tournament Roster Entry (Starter/Sub Validation)
--     - sp_update_match_series_status : Walkover / Cancellation / Status Lifecycle Update
--   Section 2 (Task 8): Validation & Audit Triggers
--     - Validation (7 triggers)       : Finalized-series guard, game team/number checks,
--                                       roster eligibility, ban/pick conflict, Fearless Draft
--     - Audit Trail (11 triggers)     : AFTER INSERT/UPDATE/DELETE -> Audit_Log via @app_user_id
--   Section 3 (Task 9): Analytical Views (4 views)
--     - v_champion_pos_stats : Champion performance by tournament, patch & lane
--     - v_team_standings     : Series/game W-L standings & Blue/Red side splits
--     - v_champion_synergy   : Teammate champion duo win rate & combined KDA
--     - v_lane_matchups      : Head-to-head lane counter win rate & gold/CS/DMG diffs
-- =============================================================================

USE poro_worlds;
SET NAMES utf8mb4;

-- =============================================================================
-- SECTION 1: STORED PROCEDURES (TASK 7)
-- =============================================================================

DROP PROCEDURE IF EXISTS sp_record_game_result;
DROP PROCEDURE IF EXISTS sp_add_roster_entry;
DROP PROCEDURE IF EXISTS sp_update_match_series_status;

DELIMITER $$

-- -----------------------------------------------------------------------------
-- 1.1 sp_record_game_result
-- Atomically logs a game, its draft bans (JSON array), and player box scores
-- (JSON array), then recalculates series wins (excluding REMAKE games) and
-- auto-completes Match_Series when a team reaches CEIL(best_of / 2) wins.
--
-- Expected JSON schemas:
--   p_bans_json  : [{"ban_turn":1,"team_id":1,"champion_id":10}, ...] (0..10 items)
--   p_stats_json : [{"player_id":1,"team_id":1,"champion_id":20,"position":"TOP",
--                    "kills":3,"deaths":1,"assists":5,"gold_earned":12500,
--                    "minion_kills":240,"monster_kills":12,
--                    "damage_to_champions":18000,"vision_score":28}, ...] (10 items for COMPLETED)
-- -----------------------------------------------------------------------------
CREATE PROCEDURE sp_record_game_result (
    IN  p_series_id    INT,
    IN  p_game_number  TINYINT,
    IN  p_blue_team_id INT,
    IN  p_red_team_id  INT,
    IN  p_winner_id    INT,
    IN  p_status       ENUM('COMPLETED', 'REMAKE', 'FORFEIT'),
    IN  p_duration_sec INT,
    IN  p_played_at    DATETIME,
    IN  p_bans_json    JSON,
    IN  p_stats_json   JSON,
    OUT p_new_game_id  INT
)
BEGIN
    DECLARE v_series_status  ENUM('SCHEDULED', 'IN_PROGRESS', 'COMPLETED', 'WALKOVER', 'CANCELLED');
    DECLARE v_team1_id       INT;
    DECLARE v_team2_id       INT;
    DECLARE v_best_of        TINYINT;
    DECLARE v_wins_needed    TINYINT;
    DECLARE v_team1_wins     INT DEFAULT 0;
    DECLARE v_team2_wins     INT DEFAULT 0;
    DECLARE v_final_winner   INT DEFAULT NULL;
    DECLARE v_final_status   ENUM('SCHEDULED', 'IN_PROGRESS', 'COMPLETED', 'WALKOVER', 'CANCELLED');

    -- Roll back entire transaction on any constraint, trigger, or SQL error
    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    -- 1. Lock parent Match_Series row to prevent concurrent race conditions
    SELECT status, team1_id, team2_id, best_of
      INTO v_series_status, v_team1_id, v_team2_id, v_best_of
      FROM Match_Series
     WHERE series_id = p_series_id
     FOR UPDATE;

    IF v_series_status IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Match_Series not found for the given series_id.';
    END IF;

    IF v_series_status IN ('COMPLETED', 'WALKOVER', 'CANCELLED') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot record a game for a series that is already COMPLETED, WALKOVER, or CANCELLED.';
    END IF;

    -- 2. Validate participating sides match the parent Match_Series teams
    IF NOT (
        (p_blue_team_id = v_team1_id AND p_red_team_id = v_team2_id)
        OR (p_blue_team_id = v_team2_id AND p_red_team_id = v_team1_id)
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'blue_team_id and red_team_id must match the two teams scheduled in Match_Series.';
    END IF;

    -- 3. Validate player telemetry count for COMPLETED games (must have 10 players)
    IF p_status = 'COMPLETED' THEN
        IF p_stats_json IS NULL OR JSON_TYPE(p_stats_json) <> 'ARRAY' OR JSON_LENGTH(p_stats_json) <> 10 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'COMPLETED games require exactly 10 player rows in p_stats_json.';
        END IF;
    END IF;

    -- 4. Insert Game row (CHECK constraints enforce winner_id NULL iff REMAKE)
    INSERT INTO Game (
        series_id, game_number, blue_team_id, red_team_id,
        winner_id, status, duration_sec, played_at
    ) VALUES (
        p_series_id, p_game_number, p_blue_team_id, p_red_team_id,
        IF(p_status = 'REMAKE', NULL, p_winner_id),
        p_status, p_duration_sec, COALESCE(p_played_at, CURRENT_TIMESTAMP)
    );

    SET p_new_game_id = LAST_INSERT_ID();

    -- 5. Insert Game_Ban rows if provided (0..10 bans)
    IF p_bans_json IS NOT NULL AND JSON_TYPE(p_bans_json) = 'ARRAY' AND JSON_LENGTH(p_bans_json) > 0 THEN
        INSERT INTO Game_Ban (game_id, ban_turn, team_id, champion_id)
        SELECT p_new_game_id, jt.ban_turn, jt.team_id, jt.champion_id
          FROM JSON_TABLE(
              p_bans_json,
              '$[*]' COLUMNS (
                  ban_turn    TINYINT PATH '$.ban_turn',
                  team_id     INT     PATH '$.team_id',
                  champion_id INT     PATH '$.champion_id'
              )
          ) AS jt;
    END IF;

    -- 6. Insert Player_Game_Stats rows if provided
    IF p_stats_json IS NOT NULL AND JSON_TYPE(p_stats_json) = 'ARRAY' AND JSON_LENGTH(p_stats_json) > 0 THEN
        INSERT INTO Player_Game_Stats (
            game_id, player_id, team_id, champion_id, position,
            kills, deaths, assists, gold_earned,
            minion_kills, monster_kills, damage_to_champions, vision_score
        )
        SELECT
            p_new_game_id, jt.player_id, jt.team_id, jt.champion_id, jt.position,
            COALESCE(jt.kills, 0), COALESCE(jt.deaths, 0), COALESCE(jt.assists, 0),
            COALESCE(jt.gold_earned, 0), COALESCE(jt.minion_kills, 0), COALESCE(jt.monster_kills, 0),
            COALESCE(jt.damage_to_champions, 0), COALESCE(jt.vision_score, 0)
          FROM JSON_TABLE(
              p_stats_json,
              '$[*]' COLUMNS (
                  player_id           INT         PATH '$.player_id',
                  team_id             INT         PATH '$.team_id',
                  champion_id         INT         PATH '$.champion_id',
                  position            VARCHAR(10) PATH '$.position',
                  kills               SMALLINT    PATH '$.kills',
                  deaths              SMALLINT    PATH '$.deaths',
                  assists             SMALLINT    PATH '$.assists',
                  gold_earned         INT         PATH '$.gold_earned',
                  minion_kills        INT         PATH '$.minion_kills',
                  monster_kills       INT         PATH '$.monster_kills',
                  damage_to_champions INT         PATH '$.damage_to_champions',
                  vision_score        INT         PATH '$.vision_score'
              )
          ) AS jt;
    END IF;

    -- 7. Recalculate series score (REMAKE games are excluded from win counts)
    SELECT
        COALESCE(SUM(CASE WHEN winner_id = v_team1_id THEN 1 ELSE 0 END), 0),
        COALESCE(SUM(CASE WHEN winner_id = v_team2_id THEN 1 ELSE 0 END), 0)
      INTO v_team1_wins, v_team2_wins
      FROM Game
     WHERE series_id = p_series_id
       AND status IN ('COMPLETED', 'FORFEIT');

    SET v_wins_needed = CEIL(v_best_of / 2);

    IF v_team1_wins >= v_wins_needed THEN
        SET v_final_status = 'COMPLETED';
        SET v_final_winner = v_team1_id;
    ELSEIF v_team2_wins >= v_wins_needed THEN
        SET v_final_status = 'COMPLETED';
        SET v_final_winner = v_team2_id;
    ELSE
        SET v_final_status = 'IN_PROGRESS';
        SET v_final_winner = NULL;
    END IF;

    -- 8. Update Match_Series lifecycle status & winner atomically
    UPDATE Match_Series
       SET status    = v_final_status,
           winner_id = v_final_winner
     WHERE series_id = p_series_id;

    COMMIT;

    -- Return concise execution summary for Flask / client consumption
    SELECT
        p_new_game_id   AS game_id,
        p_series_id     AS series_id,
        v_team1_wins    AS team1_wins,
        v_team2_wins    AS team2_wins,
        v_final_status  AS series_status,
        v_final_winner  AS series_winner_id;
END$$

-- -----------------------------------------------------------------------------
-- 1.2 sp_add_roster_entry
-- Registers a player onto a team's official tournament roster (starter or sub).
-- Enforces 1 team per player per tournament and prevents duplicate starters in
-- the same lane role for a team.
-- -----------------------------------------------------------------------------
CREATE PROCEDURE sp_add_roster_entry (
    IN p_tournament_id INT,
    IN p_team_id       INT,
    IN p_player_id     INT,
    IN p_assigned_role ENUM('TOP', 'JNG', 'MID', 'BOT', 'SUP'),
    IN p_is_starter    BOOLEAN
)
BEGIN
    DECLARE v_exists          INT DEFAULT 0;
    DECLARE v_starter_exists  INT DEFAULT 0;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    -- Verify parent entities exist
    SELECT COUNT(*) INTO v_exists FROM Tournament WHERE tournament_id = p_tournament_id;
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Tournament not found.';
    END IF;

    SELECT COUNT(*) INTO v_exists FROM Team WHERE team_id = p_team_id;
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Team not found.';
    END IF;

    SELECT COUNT(*) INTO v_exists FROM Player WHERE player_id = p_player_id;
    IF v_exists = 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Player not found.';
    END IF;

    -- Prevent registering two starters for the same (tournament, team, role)
    IF p_is_starter = TRUE THEN
        SELECT COUNT(*)
          INTO v_starter_exists
          FROM Roster
         WHERE tournament_id = p_tournament_id
           AND team_id       = p_team_id
           AND assigned_role = p_assigned_role
           AND is_starter    = TRUE;

        IF v_starter_exists > 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'A starter is already registered for this team and role in this tournament. Register as substitute (is_starter = FALSE) or update the existing starter first.';
        END IF;
    END IF;

    -- Insert roster entry (UNIQUE (tournament_id, player_id) blocks multi-team membership)
    INSERT INTO Roster (tournament_id, team_id, player_id, assigned_role, is_starter)
    VALUES (p_tournament_id, p_team_id, p_player_id, p_assigned_role, COALESCE(p_is_starter, TRUE));

    COMMIT;

    SELECT
        p_tournament_id AS tournament_id,
        p_team_id       AS team_id,
        p_player_id     AS player_id,
        p_assigned_role AS assigned_role,
        COALESCE(p_is_starter, TRUE) AS is_starter;
END$$

-- -----------------------------------------------------------------------------
-- 1.3 sp_update_match_series_status
-- Updates Match_Series status for WALKOVER, CANCELLED, SCHEDULED, IN_PROGRESS,
-- or COMPLETED transitions while enforcing winner_id consistency rules.
-- -----------------------------------------------------------------------------
CREATE PROCEDURE sp_update_match_series_status (
    IN p_series_id  INT,
    IN p_new_status ENUM('SCHEDULED', 'IN_PROGRESS', 'COMPLETED', 'WALKOVER', 'CANCELLED'),
    IN p_winner_id  INT
)
BEGIN
    DECLARE v_cur_status ENUM('SCHEDULED', 'IN_PROGRESS', 'COMPLETED', 'WALKOVER', 'CANCELLED');
    DECLARE v_team1_id   INT;
    DECLARE v_team2_id   INT;
    DECLARE v_resolved_winner INT DEFAULT NULL;

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    START TRANSACTION;

    SELECT status, team1_id, team2_id
      INTO v_cur_status, v_team1_id, v_team2_id
      FROM Match_Series
     WHERE series_id = p_series_id
     FOR UPDATE;

    IF v_cur_status IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Match_Series not found.';
    END IF;

    -- Block modifying already finalized or cancelled series
    IF v_cur_status IN ('COMPLETED', 'WALKOVER', 'CANCELLED') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot modify a Match_Series that is already COMPLETED, WALKOVER, or CANCELLED.';
    END IF;

    -- Enforce winner_id rules per target status
    IF p_new_status IN ('COMPLETED', 'WALKOVER') THEN
        IF p_winner_id IS NULL OR p_winner_id NOT IN (v_team1_id, v_team2_id) THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'COMPLETED and WALKOVER series require a valid winner_id matching team1_id or team2_id.';
        END IF;
        SET v_resolved_winner = p_winner_id;
    ELSE
        -- SCHEDULED, IN_PROGRESS, CANCELLED must have NULL winner_id
        SET v_resolved_winner = NULL;
    END IF;

    UPDATE Match_Series
       SET status    = p_new_status,
           winner_id = v_resolved_winner
     WHERE series_id = p_series_id;

    COMMIT;

    SELECT
        p_series_id       AS series_id,
        v_cur_status      AS previous_status,
        p_new_status      AS current_status,
        v_resolved_winner AS winner_id;
END$$

DELIMITER ;

-- =============================================================================
-- SECTION 2: VALIDATION & AUDIT TRIGGERS (TASK 8)
-- =============================================================================

-- Drop existing triggers for idempotent re-runs
DROP TRIGGER IF EXISTS trg_series_bu_validate;
DROP TRIGGER IF EXISTS trg_game_bi_validate;
DROP TRIGGER IF EXISTS trg_game_bu_validate;
DROP TRIGGER IF EXISTS trg_game_ban_bi_validate;
DROP TRIGGER IF EXISTS trg_game_ban_bu_validate;
DROP TRIGGER IF EXISTS trg_pgs_bi_validate;
DROP TRIGGER IF EXISTS trg_pgs_bu_validate;

DROP TRIGGER IF EXISTS trg_series_ai_audit;
DROP TRIGGER IF EXISTS trg_series_au_audit;
DROP TRIGGER IF EXISTS trg_series_ad_audit;
DROP TRIGGER IF EXISTS trg_game_ai_audit;
DROP TRIGGER IF EXISTS trg_game_au_audit;
DROP TRIGGER IF EXISTS trg_game_ad_audit;
DROP TRIGGER IF EXISTS trg_roster_ai_audit;
DROP TRIGGER IF EXISTS trg_roster_au_audit;
DROP TRIGGER IF EXISTS trg_roster_ad_audit;
DROP TRIGGER IF EXISTS trg_pgs_au_audit;
DROP TRIGGER IF EXISTS trg_pgs_ad_audit;

DELIMITER $$

-- -----------------------------------------------------------------------------
-- 2.1 VALIDATION TRIGGERS
-- -----------------------------------------------------------------------------

-- Prevent tampering with finalized (COMPLETED, WALKOVER, CANCELLED) series
CREATE TRIGGER trg_series_bu_validate
BEFORE UPDATE ON Match_Series
FOR EACH ROW
BEGIN
    IF OLD.status IN ('COMPLETED', 'WALKOVER', 'CANCELLED') THEN
        IF NEW.status <> OLD.status
           OR NOT (NEW.winner_id <=> OLD.winner_id)
           OR NEW.team1_id <> OLD.team1_id
           OR NEW.team2_id <> OLD.team2_id
           OR NEW.best_of  <> OLD.best_of THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Finalized Match_Series (COMPLETED, WALKOVER, or CANCELLED) cannot be modified.';
        END IF;
    END IF;
END$$

-- Validate Game INSERT: parent series not finalized, teams match series, game_number <= best_of
CREATE TRIGGER trg_game_bi_validate
BEFORE INSERT ON Game
FOR EACH ROW
BEGIN
    DECLARE v_series_status ENUM('SCHEDULED', 'IN_PROGRESS', 'COMPLETED', 'WALKOVER', 'CANCELLED');
    DECLARE v_team1_id      INT;
    DECLARE v_team2_id      INT;
    DECLARE v_best_of       TINYINT;

    SELECT status, team1_id, team2_id, best_of
      INTO v_series_status, v_team1_id, v_team2_id, v_best_of
      FROM Match_Series
     WHERE series_id = NEW.series_id;

    IF v_series_status IS NULL THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Referenced Match_Series does not exist.';
    END IF;

    IF v_series_status IN ('COMPLETED', 'WALKOVER', 'CANCELLED') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot insert a Game into a finalized or cancelled Match_Series.';
    END IF;

    IF NOT (
        (NEW.blue_team_id = v_team1_id AND NEW.red_team_id = v_team2_id)
        OR (NEW.blue_team_id = v_team2_id AND NEW.red_team_id = v_team1_id)
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Game blue_team_id and red_team_id must match the teams in Match_Series.';
    END IF;

    IF NEW.game_number > v_best_of THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Game game_number exceeds the best_of limit of the parent Match_Series.';
    END IF;
END$$

-- Validate Game UPDATE: teams match series, game_number <= best_of, cannot move into finalized series
CREATE TRIGGER trg_game_bu_validate
BEFORE UPDATE ON Game
FOR EACH ROW
BEGIN
    DECLARE v_series_status ENUM('SCHEDULED', 'IN_PROGRESS', 'COMPLETED', 'WALKOVER', 'CANCELLED');
    DECLARE v_team1_id      INT;
    DECLARE v_team2_id      INT;
    DECLARE v_best_of       TINYINT;

    SELECT status, team1_id, team2_id, best_of
      INTO v_series_status, v_team1_id, v_team2_id, v_best_of
      FROM Match_Series
     WHERE series_id = NEW.series_id;

    IF NEW.series_id <> OLD.series_id AND v_series_status IN ('COMPLETED', 'WALKOVER', 'CANCELLED') THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Cannot reassign a Game into a finalized or cancelled Match_Series.';
    END IF;

    IF NOT (
        (NEW.blue_team_id = v_team1_id AND NEW.red_team_id = v_team2_id)
        OR (NEW.blue_team_id = v_team2_id AND NEW.red_team_id = v_team1_id)
    ) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Game blue_team_id and red_team_id must match the teams in Match_Series.';
    END IF;

    IF NEW.game_number > v_best_of THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Game game_number exceeds the best_of limit of the parent Match_Series.';
    END IF;
END$$

-- Validate Game_Ban INSERT: team plays in game + no cross-table ban/pick conflict
CREATE TRIGGER trg_game_ban_bi_validate
BEFORE INSERT ON Game_Ban
FOR EACH ROW
BEGIN
    DECLARE v_blue_team_id INT;
    DECLARE v_red_team_id  INT;
    DECLARE v_pick_exists  INT DEFAULT 0;

    SELECT blue_team_id, red_team_id
      INTO v_blue_team_id, v_red_team_id
      FROM Game
     WHERE game_id = NEW.game_id;

    IF NEW.team_id NOT IN (v_blue_team_id, v_red_team_id) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Banning team_id must be either blue_team_id or red_team_id of the Game.';
    END IF;

    SELECT COUNT(*)
      INTO v_pick_exists
      FROM Player_Game_Stats
     WHERE game_id     = NEW.game_id
       AND champion_id = NEW.champion_id;

    IF v_pick_exists > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Draft conflict: cannot ban a champion that is already picked in the same Game.';
    END IF;
END$$

-- Validate Game_Ban UPDATE: team plays in game + no cross-table ban/pick conflict
CREATE TRIGGER trg_game_ban_bu_validate
BEFORE UPDATE ON Game_Ban
FOR EACH ROW
BEGIN
    DECLARE v_blue_team_id INT;
    DECLARE v_red_team_id  INT;
    DECLARE v_pick_exists  INT DEFAULT 0;

    SELECT blue_team_id, red_team_id
      INTO v_blue_team_id, v_red_team_id
      FROM Game
     WHERE game_id = NEW.game_id;

    IF NEW.team_id NOT IN (v_blue_team_id, v_red_team_id) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Banning team_id must be either blue_team_id or red_team_id of the Game.';
    END IF;

    SELECT COUNT(*)
      INTO v_pick_exists
      FROM Player_Game_Stats
     WHERE game_id     = NEW.game_id
       AND champion_id = NEW.champion_id;

    IF v_pick_exists > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Draft conflict: cannot ban a champion that is already picked in the same Game.';
    END IF;
END$$

-- Validate Player_Game_Stats INSERT:
--   1. team_id participates in the Game
--   2. (tournament_id, team_id, player_id) exists in official Roster
--   3. champion_id is not banned in Game_Ban for the same Game
--   4. Fearless Draft: if Tournament.draft_mode = 'FEARLESS' and Game.status <> 'REMAKE',
--      champion_id cannot have been picked in another non-REMAKE Game of the same series
CREATE TRIGGER trg_pgs_bi_validate
BEFORE INSERT ON Player_Game_Stats
FOR EACH ROW
BEGIN
    DECLARE v_series_id         INT;
    DECLARE v_blue_team_id      INT;
    DECLARE v_red_team_id       INT;
    DECLARE v_game_status       ENUM('COMPLETED', 'REMAKE', 'FORFEIT');
    DECLARE v_tournament_id     INT;
    DECLARE v_draft_mode        ENUM('STANDARD', 'FEARLESS');
    DECLARE v_roster_ok         INT DEFAULT 0;
    DECLARE v_ban_exists        INT DEFAULT 0;
    DECLARE v_fearless_conflict INT DEFAULT 0;

    SELECT g.series_id, g.blue_team_id, g.red_team_id, g.status,
           ts.tournament_id, t.draft_mode
      INTO v_series_id, v_blue_team_id, v_red_team_id, v_game_status,
           v_tournament_id, v_draft_mode
      FROM Game g
      JOIN Match_Series ms     ON ms.series_id    = g.series_id
      JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
      JOIN Tournament t        ON t.tournament_id = ts.tournament_id
     WHERE g.game_id = NEW.game_id;

    -- 1. Team must participate in the game
    IF NEW.team_id NOT IN (v_blue_team_id, v_red_team_id) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Player_Game_Stats team_id must match blue_team_id or red_team_id of the Game.';
    END IF;

    -- 2. Roster eligibility check
    SELECT COUNT(*)
      INTO v_roster_ok
      FROM Roster
     WHERE tournament_id = v_tournament_id
       AND team_id       = NEW.team_id
       AND player_id     = NEW.player_id;

    IF v_roster_ok = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Roster eligibility error: player is not registered on this team for this tournament.';
    END IF;

    -- 3. Cross-table ban/pick conflict check
    SELECT COUNT(*)
      INTO v_ban_exists
      FROM Game_Ban
     WHERE game_id     = NEW.game_id
       AND champion_id = NEW.champion_id;

    IF v_ban_exists > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Draft conflict: cannot pick a champion that is already banned in the same Game.';
    END IF;

    -- 4. Fearless Draft enforcement (2025-2026+)
    IF v_draft_mode = 'FEARLESS' AND v_game_status <> 'REMAKE' THEN
        SELECT COUNT(*)
          INTO v_fearless_conflict
          FROM Player_Game_Stats pgs
          JOIN Game g ON g.game_id = pgs.game_id
         WHERE g.series_id     = v_series_id
           AND g.game_id      <> NEW.game_id
           AND g.status       <> 'REMAKE'
           AND pgs.champion_id = NEW.champion_id;

        IF v_fearless_conflict > 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Fearless Draft violation: champion was already picked in another game of this series.';
        END IF;
    END IF;
END$$

-- Validate Player_Game_Stats UPDATE: same 4 business rules
CREATE TRIGGER trg_pgs_bu_validate
BEFORE UPDATE ON Player_Game_Stats
FOR EACH ROW
BEGIN
    DECLARE v_series_id         INT;
    DECLARE v_blue_team_id      INT;
    DECLARE v_red_team_id       INT;
    DECLARE v_game_status       ENUM('COMPLETED', 'REMAKE', 'FORFEIT');
    DECLARE v_tournament_id     INT;
    DECLARE v_draft_mode        ENUM('STANDARD', 'FEARLESS');
    DECLARE v_roster_ok         INT DEFAULT 0;
    DECLARE v_ban_exists        INT DEFAULT 0;
    DECLARE v_fearless_conflict INT DEFAULT 0;

    SELECT g.series_id, g.blue_team_id, g.red_team_id, g.status,
           ts.tournament_id, t.draft_mode
      INTO v_series_id, v_blue_team_id, v_red_team_id, v_game_status,
           v_tournament_id, v_draft_mode
      FROM Game g
      JOIN Match_Series ms     ON ms.series_id    = g.series_id
      JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
      JOIN Tournament t        ON t.tournament_id = ts.tournament_id
     WHERE g.game_id = NEW.game_id;

    IF NEW.team_id NOT IN (v_blue_team_id, v_red_team_id) THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Player_Game_Stats team_id must match blue_team_id or red_team_id of the Game.';
    END IF;

    SELECT COUNT(*)
      INTO v_roster_ok
      FROM Roster
     WHERE tournament_id = v_tournament_id
       AND team_id       = NEW.team_id
       AND player_id     = NEW.player_id;

    IF v_roster_ok = 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Roster eligibility error: player is not registered on this team for this tournament.';
    END IF;

    SELECT COUNT(*)
      INTO v_ban_exists
      FROM Game_Ban
     WHERE game_id     = NEW.game_id
       AND champion_id = NEW.champion_id;

    IF v_ban_exists > 0 THEN
        SIGNAL SQLSTATE '45000'
            SET MESSAGE_TEXT = 'Draft conflict: cannot pick a champion that is already banned in the same Game.';
    END IF;

    IF v_draft_mode = 'FEARLESS' AND v_game_status <> 'REMAKE'
       AND (NEW.champion_id <> OLD.champion_id OR NEW.game_id <> OLD.game_id) THEN
        SELECT COUNT(*)
          INTO v_fearless_conflict
          FROM Player_Game_Stats pgs
          JOIN Game g ON g.game_id = pgs.game_id
         WHERE g.series_id     = v_series_id
           AND g.game_id      <> NEW.game_id
           AND g.status       <> 'REMAKE'
           AND pgs.champion_id = NEW.champion_id;

        IF v_fearless_conflict > 0 THEN
            SIGNAL SQLSTATE '45000'
                SET MESSAGE_TEXT = 'Fearless Draft violation: champion was already picked in another game of this series.';
        END IF;
    END IF;
END$$

-- -----------------------------------------------------------------------------
-- 2.2 APPEND-ONLY AUDIT TRAIL TRIGGERS -> Audit_Log
-- Actor attribution uses session variable @app_user_id (bound by Flask backend
-- per authenticated admin request) with fallback to MySQL CURRENT_USER().
-- -----------------------------------------------------------------------------

-- Match_Series Audit Triggers
CREATE TRIGGER trg_series_ai_audit
AFTER INSERT ON Match_Series
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Match_Series',
        CAST(NEW.series_id AS CHAR(64)),
        'INSERT',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'stage_id', NEW.stage_id,
            'series_round', NEW.series_round,
            'team1_id', NEW.team1_id,
            'team2_id', NEW.team2_id,
            'best_of', NEW.best_of,
            'status', NEW.status,
            'winner_id', NEW.winner_id,
            'scheduled_date', CAST(NEW.scheduled_date AS CHAR)
        )
    );
END$$

CREATE TRIGGER trg_series_au_audit
AFTER UPDATE ON Match_Series
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Match_Series',
        CAST(NEW.series_id AS CHAR(64)),
        'UPDATE',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'old_status', OLD.status,
            'new_status', NEW.status,
            'old_winner_id', OLD.winner_id,
            'new_winner_id', NEW.winner_id,
            'old_scheduled_date', CAST(OLD.scheduled_date AS CHAR),
            'new_scheduled_date', CAST(NEW.scheduled_date AS CHAR)
        )
    );
END$$

CREATE TRIGGER trg_series_ad_audit
AFTER DELETE ON Match_Series
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Match_Series',
        CAST(OLD.series_id AS CHAR(64)),
        'DELETE',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'stage_id', OLD.stage_id,
            'series_round', OLD.series_round,
            'team1_id', OLD.team1_id,
            'team2_id', OLD.team2_id,
            'status', OLD.status,
            'winner_id', OLD.winner_id
        )
    );
END$$

-- Game Audit Triggers
CREATE TRIGGER trg_game_ai_audit
AFTER INSERT ON Game
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Game',
        CAST(NEW.game_id AS CHAR(64)),
        'INSERT',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'series_id', NEW.series_id,
            'game_number', NEW.game_number,
            'blue_team_id', NEW.blue_team_id,
            'red_team_id', NEW.red_team_id,
            'winner_id', NEW.winner_id,
            'status', NEW.status,
            'duration_sec', NEW.duration_sec
        )
    );
END$$

CREATE TRIGGER trg_game_au_audit
AFTER UPDATE ON Game
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Game',
        CAST(NEW.game_id AS CHAR(64)),
        'UPDATE',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'series_id', NEW.series_id,
            'old_status', OLD.status,
            'new_status', NEW.status,
            'old_winner_id', OLD.winner_id,
            'new_winner_id', NEW.winner_id,
            'old_duration_sec', OLD.duration_sec,
            'new_duration_sec', NEW.duration_sec
        )
    );
END$$

CREATE TRIGGER trg_game_ad_audit
AFTER DELETE ON Game
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Game',
        CAST(OLD.game_id AS CHAR(64)),
        'DELETE',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'series_id', OLD.series_id,
            'game_number', OLD.game_number,
            'winner_id', OLD.winner_id,
            'status', OLD.status
        )
    );
END$$

-- Roster Audit Triggers
CREATE TRIGGER trg_roster_ai_audit
AFTER INSERT ON Roster
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Roster',
        CONCAT(NEW.tournament_id, ':', NEW.team_id, ':', NEW.player_id),
        'INSERT',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'tournament_id', NEW.tournament_id,
            'team_id', NEW.team_id,
            'player_id', NEW.player_id,
            'assigned_role', NEW.assigned_role,
            'is_starter', NEW.is_starter
        )
    );
END$$

CREATE TRIGGER trg_roster_au_audit
AFTER UPDATE ON Roster
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Roster',
        CONCAT(NEW.tournament_id, ':', NEW.team_id, ':', NEW.player_id),
        'UPDATE',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'old_team_id', OLD.team_id,
            'new_team_id', NEW.team_id,
            'old_assigned_role', OLD.assigned_role,
            'new_assigned_role', NEW.assigned_role,
            'old_is_starter', OLD.is_starter,
            'new_is_starter', NEW.is_starter
        )
    );
END$$

CREATE TRIGGER trg_roster_ad_audit
AFTER DELETE ON Roster
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Roster',
        CONCAT(OLD.tournament_id, ':', OLD.team_id, ':', OLD.player_id),
        'DELETE',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'tournament_id', OLD.tournament_id,
            'team_id', OLD.team_id,
            'player_id', OLD.player_id,
            'assigned_role', OLD.assigned_role,
            'is_starter', OLD.is_starter
        )
    );
END$$

-- Player_Game_Stats Audit Triggers (post-match telemetry corrections & removals)
CREATE TRIGGER trg_pgs_au_audit
AFTER UPDATE ON Player_Game_Stats
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Player_Game_Stats',
        CONCAT(NEW.game_id, ':', NEW.player_id),
        'UPDATE',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'old_champion_id', OLD.champion_id,
            'new_champion_id', NEW.champion_id,
            'old_kda', CONCAT(OLD.kills, '/', OLD.deaths, '/', OLD.assists),
            'new_kda', CONCAT(NEW.kills, '/', NEW.deaths, '/', NEW.assists),
            'old_gold', OLD.gold_earned,
            'new_gold', NEW.gold_earned,
            'old_damage', OLD.damage_to_champions,
            'new_damage', NEW.damage_to_champions
        )
    );
END$$

CREATE TRIGGER trg_pgs_ad_audit
AFTER DELETE ON Player_Game_Stats
FOR EACH ROW
BEGIN
    INSERT INTO Audit_Log (table_name, record_id, action_type, changed_by, details)
    VALUES (
        'Player_Game_Stats',
        CONCAT(OLD.game_id, ':', OLD.player_id),
        'DELETE',
        CAST(COALESCE(@app_user_id, CURRENT_USER()) AS CHAR(100)),
        JSON_OBJECT(
            'game_id', OLD.game_id,
            'player_id', OLD.player_id,
            'team_id', OLD.team_id,
            'champion_id', OLD.champion_id,
            'position', OLD.position
        )
    );
END$$

DELIMITER ;

-- =============================================================================
-- SECTION 3: ANALYTICAL VIEWS (TASK 9)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 3.1 v_champion_pos_stats
-- Champion pick count, win rate, KDA, GPM, CSPM, DPM, and vision score grouped
-- by tournament edition, patch, draft mode, champion, and lane position.
-- Excludes REMAKE and FORFEIT games (only COMPLETED games have full telemetry).
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_champion_pos_stats AS
SELECT
    t.tournament_id,
    t.year                                                                     AS tournament_year,
    t.patch_version,
    t.draft_mode,
    c.champion_id,
    c.champion_name,
    c.primary_class,
    c.damage_type,
    pgs.position,
    COUNT(*)                                                                   AS games_picked,
    SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END)                 AS wins,
    SUM(CASE WHEN pgs.team_id <> g.winner_id THEN 1 ELSE 0 END)                AS losses,
    ROUND(100.0 * SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END)
          / NULLIF(COUNT(*), 0), 2)                                            AS win_rate_pct,
    ROUND(AVG(pgs.kills), 2)                                                   AS avg_kills,
    ROUND(AVG(pgs.deaths), 2)                                                  AS avg_deaths,
    ROUND(AVG(pgs.assists), 2)                                                 AS avg_assists,
    ROUND((SUM(pgs.kills) + SUM(pgs.assists))
          / GREATEST(SUM(pgs.deaths), 1), 2)                                   AS kda_ratio,
    ROUND(AVG(pgs.gold_earned / NULLIF(g.duration_sec / 60.0, 0)), 1)          AS avg_gold_per_min,
    ROUND(AVG((pgs.minion_kills + pgs.monster_kills)
              / NULLIF(g.duration_sec / 60.0, 0)), 2)                          AS avg_cs_per_min,
    ROUND(AVG(pgs.damage_to_champions / NULLIF(g.duration_sec / 60.0, 0)), 1)  AS avg_damage_per_min,
    ROUND(AVG(pgs.vision_score), 1)                                            AS avg_vision_score
FROM Player_Game_Stats pgs
JOIN Game g              ON g.game_id       = pgs.game_id
JOIN Match_Series ms     ON ms.series_id    = g.series_id
JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
JOIN Tournament t        ON t.tournament_id = ts.tournament_id
JOIN Champion c          ON c.champion_id   = pgs.champion_id
WHERE g.status = 'COMPLETED'
GROUP BY
    t.tournament_id,
    t.year,
    t.patch_version,
    t.draft_mode,
    c.champion_id,
    c.champion_name,
    c.primary_class,
    c.damage_type,
    pgs.position;

-- -----------------------------------------------------------------------------
-- 3.2 v_team_standings
-- Team-level tournament standings combining finalized series W-L records
-- (COMPLETED, WALKOVER) and non-REMAKE game W-L records with Blue/Red side splits.
-- Aggregated in separate derived tables to prevent series-to-game fan-out.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_team_standings AS
SELECT
    t.tournament_id,
    t.year                                                                     AS tournament_year,
    tm.team_id,
    tm.team_tag,
    tm.team_name,
    tm.region,
    COALESCE(s.series_played, 0)                                               AS series_played,
    COALESCE(s.series_wins, 0)                                                 AS series_wins,
    COALESCE(s.series_losses, 0)                                               AS series_losses,
    ROUND(100.0 * COALESCE(s.series_wins, 0)
          / NULLIF(COALESCE(s.series_played, 0), 0), 2)                        AS series_win_rate_pct,
    COALESCE(gm.games_played, 0)                                               AS games_played,
    COALESCE(gm.game_wins, 0)                                                  AS game_wins,
    COALESCE(gm.game_losses, 0)                                                AS game_losses,
    ROUND(100.0 * COALESCE(gm.game_wins, 0)
          / NULLIF(COALESCE(gm.games_played, 0), 0), 2)                        AS game_win_rate_pct,
    COALESCE(gm.blue_games, 0)                                                 AS blue_games,
    COALESCE(gm.blue_wins, 0)                                                  AS blue_wins,
    COALESCE(gm.red_games, 0)                                                  AS red_games,
    COALESCE(gm.red_wins, 0)                                                   AS red_wins,
    COALESCE(gm.avg_game_duration_min, 0.0)                                    AS avg_game_duration_min
FROM (
    SELECT DISTINCT tournament_id, team_id
    FROM Roster
) rt
JOIN Tournament t ON t.tournament_id = rt.tournament_id
JOIN Team tm      ON tm.team_id      = rt.team_id
LEFT JOIN (
    SELECT
        ts.tournament_id,
        sp.team_id,
        COUNT(*)                                                               AS series_played,
        SUM(CASE WHEN sp.winner_id = sp.team_id THEN 1 ELSE 0 END)             AS series_wins,
        SUM(CASE WHEN sp.winner_id <> sp.team_id THEN 1 ELSE 0 END)            AS series_losses
    FROM (
        SELECT stage_id, team1_id AS team_id, winner_id
        FROM Match_Series
        WHERE status IN ('COMPLETED', 'WALKOVER')
        UNION ALL
        SELECT stage_id, team2_id AS team_id, winner_id
        FROM Match_Series
        WHERE status IN ('COMPLETED', 'WALKOVER')
    ) sp
    JOIN Tournament_Stage ts ON ts.stage_id = sp.stage_id
    GROUP BY ts.tournament_id, sp.team_id
) s ON s.tournament_id = rt.tournament_id AND s.team_id = rt.team_id
LEFT JOIN (
    SELECT
        ts.tournament_id,
        gp.team_id,
        COUNT(*)                                                               AS games_played,
        SUM(CASE WHEN gp.winner_id = gp.team_id THEN 1 ELSE 0 END)             AS game_wins,
        SUM(CASE WHEN gp.winner_id <> gp.team_id THEN 1 ELSE 0 END)            AS game_losses,
        SUM(CASE WHEN gp.side = 'BLUE' THEN 1 ELSE 0 END)                      AS blue_games,
        SUM(CASE WHEN gp.side = 'BLUE' AND gp.winner_id = gp.team_id THEN 1 ELSE 0 END) AS blue_wins,
        SUM(CASE WHEN gp.side = 'RED' THEN 1 ELSE 0 END)                       AS red_games,
        SUM(CASE WHEN gp.side = 'RED' AND gp.winner_id = gp.team_id THEN 1 ELSE 0 END)  AS red_wins,
        ROUND(AVG(gp.duration_sec) / 60.0, 2)                                  AS avg_game_duration_min
    FROM (
        SELECT series_id, blue_team_id AS team_id, 'BLUE' AS side, winner_id, duration_sec
        FROM Game
        WHERE status IN ('COMPLETED', 'FORFEIT')
        UNION ALL
        SELECT series_id, red_team_id AS team_id, 'RED' AS side, winner_id, duration_sec
        FROM Game
        WHERE status IN ('COMPLETED', 'FORFEIT')
    ) gp
    JOIN Match_Series ms     ON ms.series_id = gp.series_id
    JOIN Tournament_Stage ts ON ts.stage_id  = ms.stage_id
    GROUP BY ts.tournament_id, gp.team_id
) gm ON gm.tournament_id = rt.tournament_id AND gm.team_id = rt.team_id;

-- -----------------------------------------------------------------------------
-- 3.3 v_champion_synergy
-- Teammate champion duo win rate and combined KDA per tournament edition.
-- Canonical ordering (a.champion_id < b.champion_id) eliminates mirrored pairs.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_champion_synergy AS
SELECT
    t.tournament_id,
    t.year                                                                     AS tournament_year,
    c1.champion_id                                                             AS champ1_id,
    c1.champion_name                                                           AS champ1_name,
    c2.champion_id                                                             AS champ2_id,
    c2.champion_name                                                           AS champ2_name,
    COUNT(*)                                                                   AS games_together,
    SUM(CASE WHEN a.team_id = g.winner_id THEN 1 ELSE 0 END)                   AS wins_together,
    SUM(CASE WHEN a.team_id <> g.winner_id THEN 1 ELSE 0 END)                  AS losses_together,
    ROUND(100.0 * SUM(CASE WHEN a.team_id = g.winner_id THEN 1 ELSE 0 END)
          / NULLIF(COUNT(*), 0), 2)                                            AS win_rate_pct,
    ROUND((SUM(a.kills + b.kills) + SUM(a.assists + b.assists))
          / GREATEST(SUM(a.deaths + b.deaths), 1), 2)                          AS combined_kda_ratio
FROM Player_Game_Stats a
JOIN Player_Game_Stats b ON b.game_id     = a.game_id
                        AND b.team_id     = a.team_id
                        AND a.champion_id < b.champion_id
JOIN Game g              ON g.game_id       = a.game_id
JOIN Match_Series ms     ON ms.series_id    = g.series_id
JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
JOIN Tournament t        ON t.tournament_id = ts.tournament_id
JOIN Champion c1         ON c1.champion_id  = a.champion_id
JOIN Champion c2         ON c2.champion_id  = b.champion_id
WHERE g.status = 'COMPLETED'
GROUP BY
    t.tournament_id,
    t.year,
    c1.champion_id,
    c1.champion_name,
    c2.champion_id,
    c2.champion_name;

-- -----------------------------------------------------------------------------
-- 3.4 v_lane_matchups
-- Head-to-head lane counter matrix (same game, same position, opposing teams)
-- with win rate and average gold, CS, and champion damage differentials.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW v_lane_matchups AS
SELECT
    t.tournament_id,
    t.year                                                                     AS tournament_year,
    a.position,
    c1.champion_id                                                             AS champ_id,
    c1.champion_name                                                           AS champ_name,
    c2.champion_id                                                             AS opponent_champ_id,
    c2.champion_name                                                           AS opponent_champ_name,
    COUNT(*)                                                                   AS games_played,
    SUM(CASE WHEN a.team_id = g.winner_id THEN 1 ELSE 0 END)                   AS wins,
    SUM(CASE WHEN a.team_id <> g.winner_id THEN 1 ELSE 0 END)                  AS losses,
    ROUND(100.0 * SUM(CASE WHEN a.team_id = g.winner_id THEN 1 ELSE 0 END)
          / NULLIF(COUNT(*), 0), 2)                                            AS win_rate_pct,
    ROUND(AVG(a.gold_earned - b.gold_earned), 0)                               AS avg_gold_diff,
    ROUND(AVG((a.minion_kills + a.monster_kills)
              - (b.minion_kills + b.monster_kills)), 1)                        AS avg_cs_diff,
    ROUND(AVG(a.damage_to_champions - b.damage_to_champions), 0)               AS avg_damage_diff
FROM Player_Game_Stats a
JOIN Player_Game_Stats b ON b.game_id  = a.game_id
                        AND b.position = a.position
                        AND b.team_id <> a.team_id
JOIN Game g              ON g.game_id       = a.game_id
JOIN Match_Series ms     ON ms.series_id    = g.series_id
JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
JOIN Tournament t        ON t.tournament_id = ts.tournament_id
JOIN Champion c1         ON c1.champion_id  = a.champion_id
JOIN Champion c2         ON c2.champion_id  = b.champion_id
WHERE g.status = 'COMPLETED'
GROUP BY
    t.tournament_id,
    t.year,
    a.position,
    c1.champion_id,
    c1.champion_name,
    c2.champion_id,
    c2.champion_name;

-- =============================================================================
-- QUICK TEST EXAMPLES (Optional: run manually to verify procedures, triggers & views)
-- =============================================================================
-- -- 1) List installed procedures, triggers, and views:
-- SHOW PROCEDURE STATUS WHERE Db = 'poro_worlds';
-- SHOW TRIGGERS FROM poro_worlds;
-- SHOW FULL TABLES IN poro_worlds WHERE TABLE_TYPE = 'VIEW';
--
-- -- 2) Spot-check analytical views:
-- SELECT * FROM v_champion_pos_stats WHERE tournament_year = 2026 ORDER BY games_picked DESC LIMIT 10;
-- SELECT * FROM v_team_standings WHERE tournament_year = 2026 ORDER BY series_wins DESC, game_win_rate_pct DESC;
-- SELECT * FROM v_champion_synergy WHERE tournament_year = 2026 AND games_together >= 3 ORDER BY win_rate_pct DESC, games_together DESC LIMIT 10;
-- SELECT * FROM v_lane_matchups WHERE tournament_year = 2026 AND position = 'MID' AND games_played >= 3 ORDER BY win_rate_pct DESC LIMIT 10;