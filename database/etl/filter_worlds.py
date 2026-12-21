from pathlib import Path
import pandas as pd

RAW_DIR = Path("data/raw")
OUT_FILE = Path("data/processed/worlds_2024_2026.csv")

# Official World Championship patch per year (excludes Regional Qualifiers)
WORLDS_PATCH_BY_YEAR = {
    2024: 14.18,
    2025: 15.2,   # 15.20
    2026: 16.2,   # 16.20
}

csv_files = sorted(RAW_DIR.glob("*.csv"))
if not csv_files:
    raise FileNotFoundError(f"No CSV files found in {RAW_DIR.resolve()}")

frames = []
for path in csv_files:
    df = pd.read_csv(path, low_memory=False)
    is_wlds = df["league"].astype(str).str.upper() == "WLDS"
    patch_num = pd.to_numeric(df["patch"], errors="coerce")
    year_num = pd.to_numeric(df["year"], errors="coerce")

    mask = is_wlds & (patch_num == year_num.map(WORLDS_PATCH_BY_YEAR))
    worlds_df = df[mask].copy()
    print(f"{path.name}: {len(worlds_df)} rows ({worlds_df['gameid'].nunique()} games)")
    frames.append(worlds_df)

combined = (
    pd.concat(frames, ignore_index=True)
    .drop_duplicates(subset=["gameid", "participantid"])
    .sort_values(["year", "date", "gameid", "participantid"])
)

OUT_FILE.parent.mkdir(parents=True, exist_ok=True)
combined.to_csv(OUT_FILE, index=False)
print(f"\nSaved {len(combined)} total rows ({combined['gameid'].nunique()} games) to {OUT_FILE}")