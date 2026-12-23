-- =============================================================================
-- COMP3030 - Databases and Database Systems (Fall 2026, VinUniversity)
-- Project: LoL Worlds Esports Operations & Analytics System (2024-2026)
-- Team: Group Poro (Do Phuong Linh, Nguyen Ha My, Le Cong Duy)
-- File: database/05_analytics_queries.sql
-- Target DBMS: MySQL 8.0+ (InnoDB)
-- Description:
--   Task 9 Cross-Year / Cross-Patch Meta-Analysis Queries using CTEs,
--   Window Functions (RANK, DENSE_RANK, LAG, SUM OVER), and Section 3 Views.
-- =============================================================================

USE poro_worlds;
SET NAMES utf8mb4;

-- =============================================================================
-- Q1: Champion Pick/Ban Presence & Meta Tier Ranking per Worlds Edition
-- Uses CTEs + RANK() OVER (PARTITION BY tournament_year ORDER BY presence_pct DESC)
-- =============================================================================
WITH tournament_totals AS (
    SELECT
        t.tournament_id,
        t.year AS tournament_year,
        t.patch_version,
        t.draft_mode,
        COUNT(DISTINCT g.game_id) AS total_games
    FROM Tournament t
    JOIN Tournament_Stage ts ON ts.tournament_id = t.tournament_id
    JOIN Match_Series ms     ON ms.stage_id      = ts.stage_id
    JOIN Game g              ON g.series_id      = ms.series_id
    WHERE g.status = 'COMPLETED'
    GROUP BY t.tournament_id, t.year, t.patch_version, t.draft_mode
),
pick_stats AS (
    SELECT
        ts.tournament_id,
        pgs.champion_id,
        COUNT(*) AS picks,
        SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END) AS wins
    FROM Player_Game_Stats pgs
    JOIN Game g              ON g.game_id    = pgs.game_id
    JOIN Match_Series ms     ON ms.series_id = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id  = ms.stage_id
    WHERE g.status = 'COMPLETED'
    GROUP BY ts.tournament_id, pgs.champion_id
),
ban_stats AS (
    SELECT
        ts.tournament_id,
        gb.champion_id,
        COUNT(*) AS bans
    FROM Game_Ban gb
    JOIN Game g              ON g.game_id    = gb.game_id
    JOIN Match_Series ms     ON ms.series_id = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id  = ms.stage_id
    WHERE g.status = 'COMPLETED'
    GROUP BY ts.tournament_id, gb.champion_id
),
combined AS (
    SELECT
        tt.tournament_year,
        tt.patch_version,
        tt.draft_mode,
        c.champion_name,
        c.primary_class,
        COALESCE(ps.picks, 0) AS picks,
        COALESCE(bs.bans, 0)  AS bans,
        COALESCE(ps.wins, 0)  AS wins,
        tt.total_games,
        ROUND(100.0 * COALESCE(ps.picks, 0) / tt.total_games, 2) AS pick_rate_pct,
        ROUND(100.0 * COALESCE(bs.bans, 0)  / tt.total_games, 2) AS ban_rate_pct,
        ROUND(100.0 * (COALESCE(ps.picks, 0) + COALESCE(bs.bans, 0)) / tt.total_games, 2) AS presence_pct,
        ROUND(100.0 * COALESCE(ps.wins, 0) / NULLIF(COALESCE(ps.picks, 0), 0), 2) AS win_rate_pct
    FROM tournament_totals tt
    CROSS JOIN Champion c
    LEFT JOIN pick_stats ps ON ps.tournament_id = tt.tournament_id AND ps.champion_id = c.champion_id
    LEFT JOIN ban_stats bs  ON bs.tournament_id = tt.tournament_id AND bs.champion_id = c.champion_id
    WHERE COALESCE(ps.picks, 0) + COALESCE(bs.bans, 0) > 0
)
SELECT
    tournament_year,
    patch_version,
    draft_mode,
    RANK() OVER (PARTITION BY tournament_year ORDER BY presence_pct DESC, picks DESC) AS meta_rank,
    champion_name,
    primary_class,
    picks,
    bans,
    pick_rate_pct,
    ban_rate_pct,
    presence_pct,
    win_rate_pct
FROM combined
ORDER BY tournament_year DESC, meta_rank ASC
LIMIT 45;

-- =============================================================================
-- Q2: Year-over-Year Champion Meta Shift (2024 STANDARD -> 2025/2026 FEARLESS)
-- Uses LAG() OVER (PARTITION BY champion_id ORDER BY tournament_year)
-- =============================================================================
WITH champ_yearly AS (
    SELECT
        t.year AS tournament_year,
        t.patch_version,
        t.draft_mode,
        c.champion_id,
        c.champion_name,
        COUNT(DISTINCT pgs.game_id) AS picks,
        SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END) AS wins,
        ROUND(100.0 * SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END)
              / NULLIF(COUNT(DISTINCT pgs.game_id), 0), 2) AS win_rate_pct,
        ROUND(100.0 * COUNT(DISTINCT pgs.game_id) / yt.total_games, 2) AS pick_rate_pct
    FROM Player_Game_Stats pgs
    JOIN Game g              ON g.game_id       = pgs.game_id
    JOIN Match_Series ms     ON ms.series_id    = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
    JOIN Tournament t        ON t.tournament_id = ts.tournament_id
    JOIN Champion c          ON c.champion_id   = pgs.champion_id
    JOIN (
        SELECT ts2.tournament_id, COUNT(DISTINCT g2.game_id) AS total_games
        FROM Game g2
        JOIN Match_Series ms2     ON ms2.series_id = g2.series_id
        JOIN Tournament_Stage ts2 ON ts2.stage_id  = ms2.stage_id
        WHERE g2.status = 'COMPLETED'
        GROUP BY ts2.tournament_id
    ) yt ON yt.tournament_id = t.tournament_id
    WHERE g.status = 'COMPLETED'
    GROUP BY t.year, t.patch_version, t.draft_mode, c.champion_id, c.champion_name, yt.total_games
),
champ_shifts AS (
    SELECT
        champion_name,
        tournament_year,
        patch_version,
        draft_mode,
        picks,
        pick_rate_pct,
        LAG(pick_rate_pct) OVER (PARTITION BY champion_id ORDER BY tournament_year) AS prev_year_pick_rate_pct,
        ROUND(pick_rate_pct - LAG(pick_rate_pct) OVER (PARTITION BY champion_id ORDER BY tournament_year), 2) AS yoy_pick_rate_delta,
        win_rate_pct,
        ROUND(win_rate_pct - LAG(win_rate_pct) OVER (PARTITION BY champion_id ORDER BY tournament_year), 2) AS yoy_win_rate_delta
    FROM champ_yearly
)
SELECT *
FROM champ_shifts
WHERE picks >= 5
  AND yoy_pick_rate_delta IS NOT NULL
ORDER BY ABS(yoy_pick_rate_delta) DESC, tournament_year DESC
LIMIT 30;

-- =============================================================================
-- Q3: Standard Draft (2024) vs. Fearless Draft (2025-2026) Champion Pool Diversity
-- Measures total unique champions picked, average unique champions per Bo3/Bo5
-- series, and intra-series repeat picks (verifying 0 repeats under FEARLESS).
-- =============================================================================
WITH series_diversity AS (
    SELECT
        t.year AS tournament_year,
        t.draft_mode,
        ms.series_id,
        ms.best_of,
        COUNT(DISTINCT g.game_id)            AS games_in_series,
        COUNT(pgs.champion_id)               AS total_pick_slots,
        COUNT(DISTINCT pgs.champion_id)      AS unique_champs_in_series,
        COUNT(pgs.champion_id) - COUNT(DISTINCT pgs.champion_id) AS intra_series_repeats
    FROM Tournament t
    JOIN Tournament_Stage ts ON ts.tournament_id = t.tournament_id
    JOIN Match_Series ms     ON ms.stage_id      = ts.stage_id
    JOIN Game g              ON g.series_id      = ms.series_id
    JOIN Player_Game_Stats pgs ON pgs.game_id    = g.game_id
    WHERE g.status = 'COMPLETED'
    GROUP BY t.year, t.draft_mode, ms.series_id, ms.best_of
)
SELECT
    sd.tournament_year,
    sd.draft_mode,
    COUNT(*)                                                                   AS series_count,
    SUM(sd.games_in_series)                                                    AS completed_games,
    (
        SELECT COUNT(DISTINCT pgs2.champion_id)
        FROM Player_Game_Stats pgs2
        JOIN Game g2              ON g2.game_id       = pgs2.game_id
        JOIN Match_Series ms2     ON ms2.series_id    = g2.series_id
        JOIN Tournament_Stage ts2 ON ts2.stage_id     = ms2.stage_id
        JOIN Tournament t2        ON t2.tournament_id = ts2.tournament_id
        WHERE g2.status = 'COMPLETED' AND t2.year = sd.tournament_year
    )                                                                          AS unique_champs_tournament,
    ROUND(AVG(CASE WHEN sd.best_of >= 3 THEN sd.unique_champs_in_series END), 2) AS avg_unique_champs_bo3_bo5,
    SUM(sd.intra_series_repeats)                                               AS total_intra_series_repeats,
    ROUND(100.0 * SUM(sd.intra_series_repeats) / NULLIF(SUM(sd.total_pick_slots), 0), 2) AS repeat_pick_rate_pct
FROM series_diversity sd
GROUP BY sd.tournament_year, sd.draft_mode
ORDER BY sd.tournament_year;

-- =============================================================================
-- Q4: Top 3 Players per Role & Tournament Edition (Min. 3 Completed Games)
-- Uses DENSE_RANK() OVER (PARTITION BY tournament_year, position ORDER BY kda_ratio DESC)
-- =============================================================================
WITH player_perf AS (
    SELECT
        t.year AS tournament_year,
        pgs.position,
        p.player_id,
        p.ign,
        tm.team_tag,
        COUNT(*) AS games_played,
        SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END) AS wins,
        ROUND(100.0 * SUM(CASE WHEN pgs.team_id = g.winner_id THEN 1 ELSE 0 END) / COUNT(*), 2) AS win_rate_pct,
        ROUND((SUM(pgs.kills) + SUM(pgs.assists)) / GREATEST(SUM(pgs.deaths), 1), 2) AS kda_ratio,
        ROUND(AVG(pgs.damage_to_champions / NULLIF(g.duration_sec / 60.0, 0)), 1) AS avg_dpm,
        ROUND(AVG((pgs.minion_kills + pgs.monster_kills) / NULLIF(g.duration_sec / 60.0, 0)), 2) AS avg_cspm
    FROM Player_Game_Stats pgs
    JOIN Game g              ON g.game_id       = pgs.game_id
    JOIN Match_Series ms     ON ms.series_id    = g.series_id
    JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
    JOIN Tournament t        ON t.tournament_id = ts.tournament_id
    JOIN Player p            ON p.player_id     = pgs.player_id
    JOIN Team tm             ON tm.team_id      = pgs.team_id
    WHERE g.status = 'COMPLETED'
    GROUP BY t.year, pgs.position, p.player_id, p.ign, tm.team_tag
    HAVING COUNT(*) >= 3
),
ranked_players AS (
    SELECT
        *,
        DENSE_RANK() OVER (PARTITION BY tournament_year, position ORDER BY kda_ratio DESC, avg_dpm DESC) AS role_rank
    FROM player_perf
)
SELECT
    tournament_year,
    position,
    role_rank,
    ign,
    team_tag,
    games_played,
    wins,
    win_rate_pct,
    kda_ratio,
    avg_dpm,
    avg_cspm
FROM ranked_players
WHERE role_rank <= 3
ORDER BY tournament_year DESC, FIELD(position, 'TOP', 'JNG', 'MID', 'BOT', 'SUP'), role_rank ASC;

-- =============================================================================
-- Q5: Strongest Head-to-Head Lane Counter Picks (via v_lane_matchups)
-- Ranks lane matchups with >= 3 games by win rate and average gold differential.
-- =============================================================================
SELECT
    tournament_year,
    position,
    champ_name,
    opponent_champ_name,
    games_played,
    wins,
    losses,
    win_rate_pct,
    avg_gold_diff,
    avg_cs_diff,
    avg_damage_diff,
    RANK() OVER (PARTITION BY tournament_year, position ORDER BY win_rate_pct DESC, avg_gold_diff DESC) AS matchup_rank
FROM v_lane_matchups
WHERE games_played >= 3
ORDER BY tournament_year DESC, FIELD(position, 'TOP', 'JNG', 'MID', 'BOT', 'SUP'), matchup_rank ASC
LIMIT 30;

-- =============================================================================
-- Q6: Top Teammate Champion Synergies & Blue-vs-Red Side Win Rates by Stage
-- Demonstrates view consumption (v_champion_synergy) & stage side-selection bias.
-- =============================================================================
-- 6A. Top Champion Duos (min. 3 games together)
SELECT
    tournament_year,
    champ1_name,
    champ2_name,
    games_together,
    wins_together,
    losses_together,
    win_rate_pct,
    combined_kda_ratio
FROM v_champion_synergy
WHERE games_together >= 3
ORDER BY tournament_year DESC, win_rate_pct DESC, games_together DESC
LIMIT 20;

-- 6B. Blue Side vs. Red Side Win Rate by Tournament & Stage
SELECT
    t.year AS tournament_year,
    ts.stage_name,
    COUNT(*) AS completed_games,
    SUM(CASE WHEN g.winner_id = g.blue_team_id THEN 1 ELSE 0 END) AS blue_wins,
    SUM(CASE WHEN g.winner_id = g.red_team_id  THEN 1 ELSE 0 END) AS red_wins,
    ROUND(100.0 * SUM(CASE WHEN g.winner_id = g.blue_team_id THEN 1 ELSE 0 END) / COUNT(*), 2) AS blue_win_rate_pct,
    ROUND(100.0 * SUM(CASE WHEN g.winner_id = g.red_team_id  THEN 1 ELSE 0 END) / COUNT(*), 2) AS red_win_rate_pct,
    ROUND(AVG(g.duration_sec) / 60.0, 2) AS avg_duration_min
FROM Game g
JOIN Match_Series ms     ON ms.series_id    = g.series_id
JOIN Tournament_Stage ts ON ts.stage_id     = ms.stage_id
JOIN Tournament t        ON t.tournament_id = ts.tournament_id
WHERE g.status = 'COMPLETED'
GROUP BY t.year, ts.stage_name
ORDER BY t.year DESC, FIELD(ts.stage_name, 'Play-In', 'Swiss', 'Knockout');