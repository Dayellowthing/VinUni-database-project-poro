-- =============================================================================
-- COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
-- Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
-- Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
-- File: database/03_security_rbac.sql
-- Target DBMS: MySQL 8.0+ (InnoDB)
-- Description:
--   Task 11: MySQL 8.0 Role-Based Access Control (RBAC) enforcing Least Privilege
--     - worlds_admin   : Operational CRUD on 11 tables, EXECUTE on 3 procedures,
--                        SELECT on 4 analytical views, and APPEND-ONLY (SELECT/INSERT)
--                        on Audit_Log (blocks UPDATE/DELETE tampering).
--     - public_viewer  : Strict READ-ONLY (SELECT) on 10 public esports tables and
--                        4 analytical views; ZERO access to System_User, Audit_Log,
--                        writes, or stored procedures.
--   Task 10 (Bottom Section): Ready-to-run verification queries for composite
--   B-Tree indexes, Audit_Log range partitions, and EXPLAIN partition pruning.
-- =============================================================================

USE poro_worlds;

-- =============================================================================
-- 1. IDEMPOTENT CLEANUP OF EXISTING ROLES & APPLICATION USERS
-- =============================================================================

DROP USER IF EXISTS 'poro_admin_app'@'localhost';
DROP USER IF EXISTS 'poro_viewer_app'@'localhost';

DROP ROLE IF EXISTS 'worlds_admin';
DROP ROLE IF EXISTS 'public_viewer';

-- =============================================================================
-- 2. CREATE ROLES
-- =============================================================================

CREATE ROLE 'worlds_admin';
CREATE ROLE 'public_viewer';

-- =============================================================================
-- 3. GRANT PRIVILEGES TO worlds_admin (Operational CRUD + Append-Only Audit)
-- =============================================================================

-- Full CRUD on the 11 operational & metadata tables
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.System_User       TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Tournament        TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Tournament_Stage  TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Team              TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Player            TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Roster            TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Champion          TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Match_Series      TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Game              TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Game_Ban          TO 'worlds_admin';
GRANT SELECT, INSERT, UPDATE, DELETE ON poro_worlds.Player_Game_Stats TO 'worlds_admin';

-- Append-only access on Audit_Log (NO UPDATE, NO DELETE, NO DROP/TRUNCATE)
GRANT SELECT, INSERT ON poro_worlds.Audit_Log TO 'worlds_admin';

-- Read access on all 4 analytical views
GRANT SELECT ON poro_worlds.v_champion_pos_stats TO 'worlds_admin';
GRANT SELECT ON poro_worlds.v_team_standings     TO 'worlds_admin';
GRANT SELECT ON poro_worlds.v_champion_synergy   TO 'worlds_admin';
GRANT SELECT ON poro_worlds.v_lane_matchups      TO 'worlds_admin';

-- Execute access on all 3 transactional stored procedures
GRANT EXECUTE ON PROCEDURE poro_worlds.sp_record_game_result         TO 'worlds_admin';
GRANT EXECUTE ON PROCEDURE poro_worlds.sp_add_roster_entry           TO 'worlds_admin';
GRANT EXECUTE ON PROCEDURE poro_worlds.sp_update_match_series_status TO 'worlds_admin';

-- =============================================================================
-- 4. GRANT PRIVILEGES TO public_viewer (Strict Read-Only, No Sensitive Tables)
-- =============================================================================

-- Read-only access on the 10 public esports tables
-- Explicitly EXCLUDES: System_User (password hashes) & Audit_Log (admin audit trail)
GRANT SELECT ON poro_worlds.Tournament        TO 'public_viewer';
GRANT SELECT ON poro_worlds.Tournament_Stage  TO 'public_viewer';
GRANT SELECT ON poro_worlds.Team              TO 'public_viewer';
GRANT SELECT ON poro_worlds.Player            TO 'public_viewer';
GRANT SELECT ON poro_worlds.Roster            TO 'public_viewer';
GRANT SELECT ON poro_worlds.Champion          TO 'public_viewer';
GRANT SELECT ON poro_worlds.Match_Series      TO 'public_viewer';
GRANT SELECT ON poro_worlds.Game              TO 'public_viewer';
GRANT SELECT ON poro_worlds.Game_Ban          TO 'public_viewer';
GRANT SELECT ON poro_worlds.Player_Game_Stats TO 'public_viewer';

-- Read-only access on all 4 analytical views
GRANT SELECT ON poro_worlds.v_champion_pos_stats TO 'public_viewer';
GRANT SELECT ON poro_worlds.v_team_standings     TO 'public_viewer';
GRANT SELECT ON poro_worlds.v_champion_synergy   TO 'public_viewer';
GRANT SELECT ON poro_worlds.v_lane_matchups      TO 'public_viewer';

-- =============================================================================
-- 5. CREATE FLASK BACKEND SERVICE ACCOUNTS & BIND DEFAULT ROLES
-- Note: Replace default dev passwords in .env before any non-local deployment.
-- =============================================================================

CREATE USER 'poro_admin_app'@'localhost'  IDENTIFIED BY 'PoroAdmin#2026!';
CREATE USER 'poro_viewer_app'@'localhost' IDENTIFIED BY 'PoroViewer#2026!';

GRANT 'worlds_admin'  TO 'poro_admin_app'@'localhost';
GRANT 'public_viewer' TO 'poro_viewer_app'@'localhost';

SET DEFAULT ROLE 'worlds_admin'  TO 'poro_admin_app'@'localhost';
SET DEFAULT ROLE 'public_viewer' TO 'poro_viewer_app'@'localhost';

FLUSH PRIVILEGES;

-- =============================================================================
-- 6. VERIFICATION QUERIES: TASK 11 (RBAC) & TASK 10 (INDEXING & PARTITIONING)
-- Run manually in MySQL Workbench or mysql.exe to capture verification evidence.
-- =============================================================================

-- -- 6.1 Verify Role & Service-Account Grants (Task 11)
-- SHOW GRANTS FOR 'worlds_admin';
-- SHOW GRANTS FOR 'public_viewer';
-- SHOW GRANTS FOR 'poro_admin_app'@'localhost'  USING 'worlds_admin';
-- SHOW GRANTS FOR 'poro_viewer_app'@'localhost' USING 'public_viewer';
--
-- -- 6.2 Verify All 7 Secondary Composite B-Tree Indexes (Task 10)
-- SELECT TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX, COLUMN_NAME, NON_UNIQUE, INDEX_TYPE
-- FROM information_schema.STATISTICS
-- WHERE TABLE_SCHEMA = 'poro_worlds'
--   AND INDEX_NAME LIKE 'idx_%'
-- ORDER BY TABLE_NAME, INDEX_NAME, SEQ_IN_INDEX;
--
-- -- 6.3 Verify Audit_Log Range Partitioning (p2024, p2025, p2026, p_future) (Task 10)
-- SELECT PARTITION_NAME, PARTITION_ORDINAL_POSITION, PARTITION_METHOD,
--        PARTITION_EXPRESSION, PARTITION_DESCRIPTION, TABLE_ROWS
-- FROM information_schema.PARTITIONS
-- WHERE TABLE_SCHEMA = 'poro_worlds'
--   AND TABLE_NAME   = 'Audit_Log'
-- ORDER BY PARTITION_ORDINAL_POSITION;
--
-- -- 6.4 Verify EXPLAIN Index Usage & Partition Pruning (Task 10)
-- EXPLAIN
-- SELECT * FROM Audit_Log
-- WHERE table_name = 'Match_Series'
--   AND changed_at >= '2026-01-01 00:00:00'
--   AND changed_at <  '2027-01-01 00:00:00';
-- -- Expected: partitions = 'p2026', key = 'idx_audit_table_time'
--
-- EXPLAIN
-- SELECT champion_id, position, COUNT(*)
-- FROM Player_Game_Stats
-- WHERE champion_id = 1 AND position = 'MID'
-- GROUP BY champion_id, position;
-- -- Expected: key = 'idx_pgs_champ_pos', Extra includes 'Using index'