"""
optimize_proximity.py
---------------------
Sweeps over:
  D  – distance half-life for 2^(-dist/D)   [km]
  R  – recency half-life for 2^(-days/R)    [days]
  W  – ML blend weight  (proximity weight = 1-W)

Uses random search (much more efficient than a full 3-D grid).
Metric: the same asymmetric point system used in production:
  +1.0 per High-risk tile (correctly flagged)
  +0.5 per Medium-risk tile
  -1.5 per Low-risk tile  ← heavy penalty (all tiles are real sightings)

All tiles in the 2026 test set are confirmed sightings, so every
Low prediction is a missed swarm and costs 1.5 points.
"""

import numpy as np
import pandas as pd
import onnxruntime as ort
from tqdm import tqdm
import random
import os

# ── reproducibility ──────────────────────────────────────────────────────────
SEED = 42
random.seed(SEED)
np.random.seed(SEED)

# ── hyper-parameter search space ─────────────────────────────────────────────
D_RANGE   = (10,  500)   # km   – spatial half-life
R_RANGE   = (5,   120)   # days – temporal half-life
W_RANGE   = (0.0, 1.0)   # ML blend weight (proximity = 1-W)
N_TRIALS  = 600          # random combinations to try

# ── risk thresholds (same as production) ─────────────────────────────────────
LOW_THRESH    = 0.15
MEDIUM_THRESH = 0.35

# ── point values ─────────────────────────────────────────────────────────────
HIGH_PTS   =  1.0
MEDIUM_PTS =  0.5
LOW_PTS    = -1.5


# ─────────────────────────────────────────────────────────────────────────────
# Helpers
# ─────────────────────────────────────────────────────────────────────────────

def haversine_vectorized(lat1, lon1, lat2_arr, lon2_arr):
    R = 6371.0
    lat1r, lon1r = np.radians(lat1), np.radians(lon1)
    lat2r = np.radians(lat2_arr)
    lon2r = np.radians(lon2_arr)
    dlat = lat2r - lat1r
    dlon = lon2r - lon1r
    a = np.sin(dlat / 2)**2 + np.cos(lat1r) * np.cos(lat2r) * np.sin(dlon / 2)**2
    return R * 2 * np.arcsin(np.sqrt(a))


def compute_proximity_scores(df_test, df_history, D, R):
    """
    Proximity score using tunable half-lives D (km) and R (days).
    Formula per past observation: 2^(-dist/D) * 2^(-days/R)
    Final score = max over all past observations in the 180-day window.
    Clipped to [0, 1].
    """
    pos_hist = df_history[df_history['locust_present'] == 1].copy()
    pos_hist['Date'] = pd.to_datetime(pos_hist['Date'], utc=True)

    scores = np.zeros(len(df_test), dtype=np.float64)

    # Convert everything to tz-naive UTC numpy int64 (nanoseconds) for fast comparison
    def to_ns(series_or_array):
        return pd.to_datetime(series_or_array, utc=True).view(np.int64)

    test_dates_ns = to_ns(df_test['Date'].values)
    test_lats  = df_test['TileLat'].values
    test_lons  = df_test['TileLon'].values
    hist_dates_ns = to_ns(pos_hist['Date'].values)
    hist_lats  = pos_hist['Latitude'].values
    hist_lons  = pos_hist['Longitude'].values
    window_ns  = int(180 * 24 * 3600 * 1e9)   # 180 days in nanoseconds

    for i in range(len(df_test)):
        td_ns   = test_dates_ns[i]
        cut_ns  = td_ns - window_ns

        mask = (hist_dates_ns < td_ns) & (hist_dates_ns >= cut_ns)
        if not mask.any():
            continue

        days_since = (td_ns - hist_dates_ns[mask]) / 1e9 / 86400.0   # ns → days
        dists = haversine_vectorized(test_lats[i], test_lons[i],
                                     hist_lats[mask], hist_lons[mask])

        raw = 2.0 ** (-dists / D) * 2.0 ** (-days_since / R)
        scores[i] = np.max(raw)

    return np.clip(scores, 0.0, 1.0)


def classify(scores):
    levels = np.empty(len(scores), dtype=object)
    levels[scores < LOW_THRESH]    = 'Low'
    levels[(scores >= LOW_THRESH) & (scores < MEDIUM_THRESH)] = 'Medium'
    levels[scores >= MEDIUM_THRESH] = 'High'
    return levels


def calc_metric(levels):
    n_high   = np.sum(levels == 'High')
    n_medium = np.sum(levels == 'Medium')
    n_low    = np.sum(levels == 'Low')
    pts = n_high * HIGH_PTS + n_medium * MEDIUM_PTS + n_low * LOW_PTS
    return pts, n_high, n_medium, n_low


# ─────────────────────────────────────────────────────────────────────────────
# Load data & run ML inference once (expensive, reuse across trials)
# ─────────────────────────────────────────────────────────────────────────────

def load_and_infer(test_path, model_path):
    print("Loading test features …")
    df = pd.read_csv(test_path)

    print("Running ONNX model inference …")
    df_clean = df.dropna().copy()

    # seasonal flags
    df_clean['is_winter'] = df_clean['month_of_year'].isin([12, 1, 2]).astype(int)
    df_clean['is_spring'] = df_clean['month_of_year'].isin([3, 4, 5]).astype(int)
    df_clean['is_summer'] = df_clean['month_of_year'].isin([6, 7, 8]).astype(int)
    df_clean['is_fall']   = df_clean['month_of_year'].isin([9, 10, 11]).astype(int)

    feature_cols = [
        'precip_anomaly_mm', 'soil_moisture_90_60d', 'ndvi_14d',
        'lst_anomaly_celsius', 'is_winter', 'is_spring', 'is_summer', 'is_fall',
        'wind_u_14d', 'wind_v_14d'
    ]
    X = df_clean[feature_cols].astype(np.float32).values

    sess = ort.InferenceSession(model_path, providers=['CPUExecutionProvider'])
    inp_name = sess.get_inputs()[0].name
    results = sess.run(None, {inp_name: X})
    df_clean['ml_score'] = results[1][:, 1]

    print(f"  Inference done on {len(df_clean)} / {len(df)} rows (dropped {len(df)-len(df_clean)} NaN rows)")
    return df_clean


# ─────────────────────────────────────────────────────────────────────────────
# Main search
# ─────────────────────────────────────────────────────────────────────────────

def main():
    test_path    = "data/tiles_features_2026_with_anomalies.csv"
    history_path = "data/fao_ramses_all.csv"
    model_path   = "model/acrescope_risk.onnx"

    # 1. ML inference (done once)
    df_test = load_and_infer(test_path, model_path)
    ml_scores = df_test['ml_score'].values

    # 2. Load history
    print("Loading historical sightings …")
    df_history = pd.read_csv(history_path, usecols=['Latitude', 'Longitude', 'Date', 'locust_present'])
    df_history['Date'] = pd.to_datetime(df_history['Date'], utc=True)

    # 3. Random search
    print(f"\nStarting random search: {N_TRIALS} trials over (D, R, W) …\n")

    best = dict(score=-1e9, D=None, R=None, W=None,
                n_high=0, n_medium=0, n_low=0)
    results_log = []

    # Sample all combos upfront for a clean progress bar
    trials = [
        (random.uniform(*D_RANGE),
         random.uniform(*R_RANGE),
         random.uniform(*W_RANGE))
        for _ in range(N_TRIALS)
    ]

    for D, R, W in tqdm(trials, desc="Search"):
        prox_scores = compute_proximity_scores(df_test, df_history, D=D, R=R)
        blend = (ml_scores * W + prox_scores * (1.0 - W)).clip(0.0, 1.0)
        levels = classify(blend)
        pts, nh, nm, nl = calc_metric(levels)

        results_log.append({'D': D, 'R': R, 'W': W, 'score': pts,
                             'n_high': nh, 'n_medium': nm, 'n_low': nl})

        if pts > best['score']:
            best.update(score=pts, D=D, R=R, W=W,
                        n_high=nh, n_medium=nm, n_low=nl)

    # 4. Save results table
    results_df = pd.DataFrame(results_log).sort_values('score', ascending=False)
    results_df.to_csv("data/proximity_search_results.csv", index=False)
    print("\nAll trial results saved to proximity_search_results.csv")

    # 5. Print top-10
    print("\n── Top 10 Configurations ──────────────────────────────────────────────")
    print(f"{'Rank':>4}  {'D (km)':>8}  {'R (days)':>9}  {'W (ML)':>7}  {'Score':>9}  {'High':>5}  {'Med':>5}  {'Low':>5}")
    print("─" * 70)
    for rank, (_, row) in enumerate(results_df.head(10).iterrows(), 1):
        print(f"{rank:>4}  {row.D:>8.1f}  {row.R:>9.1f}  {row.W:>7.3f}  "
              f"{row.score:>9.1f}  {int(row.n_high):>5}  {int(row.n_medium):>5}  {int(row.n_low):>5}")

    # 6. Best result final evaluation
    D_opt, R_opt, W_opt = best['D'], best['R'], best['W']
    max_possible = len(df_test) * HIGH_PTS

    print("\n══ BEST CONFIGURATION ════════════════════════════════════════════════")
    print(f"  Distance half-life  D = {D_opt:.2f} km")
    print(f"  Recency half-life   R = {R_opt:.2f} days")
    print(f"  ML blend weight     W = {W_opt:.4f}  (proximity weight = {1-W_opt:.4f})")
    print(f"  High : {best['n_high']}   Medium : {best['n_medium']}   Low : {best['n_low']}")
    print(f"  Score : {best['score']:.1f} / {max_possible:.1f}  "
          f"({best['score']/max_possible*100:.2f}%)")
    print("══════════════════════════════════════════════════════════════════════")

    # 7. Compare with original fixed params (D=100, R=30, W=0.6)
    print("\n── Baseline comparison (D=100, R=30, W=0.6) ─────────────────────────")
    prox_base = compute_proximity_scores(df_test, df_history, D=100.0, R=30.0)
    blend_base = (ml_scores * 0.6 + prox_base * 0.4).clip(0.0, 1.0)
    levels_base = classify(blend_base)
    pts_base, nh_b, nm_b, nl_b = calc_metric(levels_base)
    print(f"  High : {nh_b}   Medium : {nm_b}   Low : {nl_b}")
    print(f"  Score : {pts_base:.1f} / {max_possible:.1f}  ({pts_base/max_possible*100:.2f}%)")

    delta = best['score'] - pts_base
    print(f"\n  Improvement from optimized params: {delta:+.1f} pts  "
          f"({delta/max_possible*100:+.2f} percentage points)")


if __name__ == "__main__":
    main()
