"""
05c_fix_precip_and_score.py
───────────────────────────
1. Fix precip_90_60d for negative tiles using IMERG V07 (V06 is deprecated)
2. Recompute precip_anomaly_mm
3. Run the combined FP-penalised scoring test
4. Re-optimise if score drops significantly
"""

import ee
import pandas as pd
import numpy as np
import onnxruntime as ort
import time
import threading
import random
import os
from tqdm.auto import tqdm

SEED = 42
random.seed(SEED)
np.random.seed(SEED)

# ── Scoring constants ────────────────────────────────────────────────────────
HIGH_TP  =  1.0
MED_TP   =  0.5
LOW_FN   = -1.5
HIGH_FP  = -0.25

LOW_THRESH    = 0.15
MEDIUM_THRESH = 0.35

D_OPT = 433.53
R_OPT = 116.19
W_OPT = 0.2791

BATCH_SIZE      = 50    # small batches — IMERG is heavy
GETINFO_TIMEOUT = 180


# ─────────────────────────────────────────────────────────────────────────────
# GEE helpers
# ─────────────────────────────────────────────────────────────────────────────

def _safe_img(collection, band, reducer):
    fallback = ee.Image.constant(0).rename(band).selfMask()
    return ee.Image(
        ee.Algorithms.If(
            collection.size().gt(0),
            collection.select(band).reduce(reducer).rename(band),
            fallback
        )
    )

def _getinfo_timeout(fc, timeout):
    result, error = [None], [None]
    def _w():
        try:    result[0] = fc.getInfo()
        except Exception as e: error[0] = e
    t = threading.Thread(target=_w, daemon=True)
    t.start(); t.join(timeout=timeout)
    if t.is_alive(): raise TimeoutError(f"hung {timeout}s")
    if error[0]:     raise error[0]
    return result[0]


# ─────────────────────────────────────────────────────────────────────────────
# Step 1: Fix precipitation using IMERG V07
# ─────────────────────────────────────────────────────────────────────────────

def fix_precipitation(work):
    print("[1] Extracting precip_90_60d using IMERG V07 …")

    def _ee_extract_precip(feature):
        date = ee.Date(feature.get("date_millis"))
        geom = feature.geometry()
        breed_s = date.advance(-90, "day")
        breed_e = date.advance(-60, "day")

        precip_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V07") \
            .filterDate(breed_s, breed_e).select("precipitation")
        precip_img = _safe_img(precip_col, "precipitation", ee.Reducer.sum())
        precip_val = precip_img.reduceRegion(
            ee.Reducer.first(), geom, 11132
        ).get("precipitation")

        return feature.set({"precip_90_60d": precip_val})

    n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE

    for b in tqdm(range(n_batches), desc="Precip V07"):
        chunk = work.iloc[b * BATCH_SIZE : (b + 1) * BATCH_SIZE]
        if chunk["precip_90_60d"].notna().all():
            continue

        ee_feats = [
            ee.Feature(
                ee.Geometry.Point([float(row.TileLon), float(row.TileLat)]),
                {"date_millis": int(row.date_millis), "idx": int(idx)},
            )
            for idx, row in chunk.iterrows()
        ]
        fc = ee.FeatureCollection(ee_feats).map(_ee_extract_precip)

        result = None
        for attempt in range(4):
            try:
                result = _getinfo_timeout(fc, GETINFO_TIMEOUT)
                break
            except TimeoutError:
                time.sleep(2 ** (attempt + 1))
            except Exception as e:
                if attempt < 3: time.sleep(2 ** (attempt + 1))
                else: print(f"  Batch {b} failed: {e}")

        if result is None:
            continue

        for feat in result["features"]:
            p = feat["properties"]
            work.at[p["idx"], "precip_90_60d"] = p.get("precip_90_60d")

        if (b + 1) % 10 == 0:
            work.drop(columns=["date_millis"], errors="ignore").to_csv(
                "data/neg_2026_features.csv", index=False
            )

    return work


# ─────────────────────────────────────────────────────────────────────────────
# Proximity & ML helpers
# ─────────────────────────────────────────────────────────────────────────────

def haversine_vectorized(lat1, lon1, lat2_arr, lon2_arr):
    R = 6371.0
    lat1r, lon1r = np.radians(lat1), np.radians(lon1)
    a = (np.sin((np.radians(lat2_arr) - lat1r) / 2)**2
         + np.cos(lat1r) * np.cos(np.radians(lat2_arr))
         * np.sin((np.radians(lon2_arr) - lon1r) / 2)**2)
    return R * 2 * np.arcsin(np.sqrt(a))


def compute_proximity_scores(df_test, df_history, D, R):
    pos_hist = df_history[df_history['locust_present'] == 1].copy()
    pos_hist['Date'] = pd.to_datetime(pos_hist['Date'], utc=True)

    def to_ns(x):
        return pd.to_datetime(x, utc=True).view(np.int64)

    test_ns   = to_ns(df_test['Date'].values)
    test_lats = df_test['TileLat'].values
    test_lons = df_test['TileLon'].values
    hist_ns   = to_ns(pos_hist['Date'].values)
    hist_lats = pos_hist['Latitude'].values
    hist_lons = pos_hist['Longitude'].values
    win_ns    = int(180 * 24 * 3600 * 1e9)

    scores = np.zeros(len(df_test))
    for i in range(len(df_test)):
        td, cut = test_ns[i], test_ns[i] - win_ns
        mask = (hist_ns < td) & (hist_ns >= cut)
        if not mask.any():
            continue
        days = (td - hist_ns[mask]) / 1e9 / 86400.0
        dists = haversine_vectorized(test_lats[i], test_lons[i],
                                      hist_lats[mask], hist_lons[mask])
        scores[i] = np.max(2.0**(-dists / D) * 2.0**(-days / R))
    return np.clip(scores, 0.0, 1.0)


def run_ml_inference(df, model_path="model/acrescope_risk.onnx"):
    key_cols = ['precip_anomaly_mm', 'soil_moisture_90_60d', 'ndvi_14d',
                'lst_anomaly_celsius', 'wind_u_14d', 'wind_v_14d']
    before = len(df)
    df = df.dropna(subset=key_cols).copy()
    print(f"  ML inference: {len(df)} / {before} rows with complete features")

    df['is_winter'] = df['month_of_year'].isin([12, 1, 2]).astype(int)
    df['is_spring'] = df['month_of_year'].isin([3, 4, 5]).astype(int)
    df['is_summer'] = df['month_of_year'].isin([6, 7, 8]).astype(int)
    df['is_fall']   = df['month_of_year'].isin([9, 10, 11]).astype(int)

    feature_cols = [
        'precip_anomaly_mm', 'soil_moisture_90_60d', 'ndvi_14d',
        'lst_anomaly_celsius', 'is_winter', 'is_spring', 'is_summer', 'is_fall',
        'wind_u_14d', 'wind_v_14d'
    ]
    X = df[feature_cols].astype(np.float32).values
    sess = ort.InferenceSession(model_path, providers=['CPUExecutionProvider'])
    inp = sess.get_inputs()[0].name
    df['ml_score'] = sess.run(None, {inp: X})[1][:, 1]
    return df


# ─────────────────────────────────────────────────────────────────────────────
# Scoring
# ─────────────────────────────────────────────────────────────────────────────

def score_with_fp_penalty(df, ml_scores, prox_scores, W, label=""):
    blend = (ml_scores * W + prox_scores * (1.0 - W)).clip(0.0, 1.0)
    levels = np.where(blend < LOW_THRESH, 'Low',
              np.where(blend < MEDIUM_THRESH, 'Medium', 'High'))
    labels = df['locust_present'].values

    pts = 0.0
    tp_h = tp_m = fn_l = fp_h = tn = 0

    for lvl, lbl in zip(levels, labels):
        if lbl == 1:
            if lvl == 'High':   pts += HIGH_TP; tp_h += 1
            elif lvl == 'Medium': pts += MED_TP; tp_m += 1
            else:               pts += LOW_FN; fn_l += 1
        else:
            if lvl == 'High':   pts += HIGH_FP; fp_h += 1
            else:               tn += 1

    n_pos = int(np.sum(labels == 1))
    n_neg = int(np.sum(labels == 0))
    max_score = n_pos * HIGH_TP

    tag = f" ({label})" if label else ""
    print(f"\n{'─'*65}")
    print(f"SCORING RESULTS{tag}")
    print(f"{'─'*65}")
    print(f"  Positive tiles  : {n_pos}   |  Negative tiles  : {n_neg}")
    print(f"  True  Positives (High  & swarm)  : {tp_h:5}  +{tp_h*HIGH_TP:.1f}")
    print(f"  True  Positives (Med   & swarm)  : {tp_m:5}  +{tp_m*MED_TP:.1f}")
    print(f"  False Negatives (Low   & swarm)  : {fn_l:5}  {fn_l*LOW_FN:.1f}")
    print(f"  False Positives (High  & NO swrm): {fp_h:5}  {fp_h*HIGH_FP:.1f}")
    print(f"  True  Negatives (Med/Low, no swm): {tn:5}   0.0")
    print(f"  {'─'*55}")
    print(f"  Total Points : {pts:.1f} / {max_score:.1f}  ({pts/max_score*100:.2f}%)")
    print(f"{'─'*65}")
    return pts, max_score, dict(tp_h=tp_h, tp_m=tp_m, fn_l=fn_l, fp_h=fp_h, tn=tn)


# ─────────────────────────────────────────────────────────────────────────────
# Re-optimise
# ─────────────────────────────────────────────────────────────────────────────

def reoptimize(df_combined, df_history, model_path="model/acrescope_risk.onnx",
               n_trials=600):
    print(f"\n[RE-OPT] Running {n_trials} random trials with FP-penalised metric …")

    df_inf = run_ml_inference(df_combined, model_path)
    ml_scores = df_inf['ml_score'].values
    labels    = df_inf['locust_present'].values

    D_RANGE = (10, 500)
    R_RANGE = (5,  120)
    W_RANGE = (0.0, 1.0)

    trials = [(random.uniform(*D_RANGE),
               random.uniform(*R_RANGE),
               random.uniform(*W_RANGE))
              for _ in range(n_trials)]

    best = dict(score=-1e9, D=None, R=None, W=None)
    log = []

    for D, R, W in tqdm(trials, desc="Re-optimise"):
        prox = compute_proximity_scores(df_inf, df_history, D=D, R=R)
        blend = (ml_scores * W + prox * (1.0 - W)).clip(0.0, 1.0)
        levels = np.where(blend < LOW_THRESH, 'Low',
                  np.where(blend < MEDIUM_THRESH, 'Medium', 'High'))
        pts = sum(
            HIGH_TP if (lv == 'High'   and lb == 1) else
            MED_TP  if (lv == 'Medium' and lb == 1) else
            LOW_FN  if (lv == 'Low'    and lb == 1) else
            HIGH_FP if (lv == 'High'   and lb == 0) else 0.0
            for lv, lb in zip(levels, labels)
        )
        log.append({'D': D, 'R': R, 'W': W, 'score': pts})
        if pts > best['score']:
            best.update(score=pts, D=D, R=R, W=W)

    log_df = pd.DataFrame(log).sort_values('score', ascending=False)
    log_df.to_csv("data/reoptimize_fp_results.csv", index=False)
    print("\nResults saved to reoptimize_fp_results.csv")

    print(f"\n── Top 10 ──────────────────────────────────────────────────")
    print(f"{'Rank':>4}  {'D':>7}  {'R':>7}  {'W':>6}  {'Score':>9}")
    print("─" * 42)
    for rank, (_, row) in enumerate(log_df.head(10).iterrows(), 1):
        print(f"{rank:>4}  {row.D:>7.1f}  {row.R:>7.1f}  {row.W:>6.3f}  {row.score:>9.1f}")

    print(f"\n══ NEW BEST (FP-penalised) ══════════════════════════════════")
    print(f"  D = {best['D']:.2f} km")
    print(f"  R = {best['R']:.2f} days")
    print(f"  W = {best['W']:.4f}  (proximity weight = {1-best['W']:.4f})")
    print(f"  Score = {best['score']:.1f}")
    print(f"══════════════════════════════════════════════════════════════")

    # Run final scoring with new best params
    prox_best = compute_proximity_scores(df_inf, df_history, D=best['D'], R=best['R'])
    score_with_fp_penalty(df_inf, ml_scores, prox_best, best['W'],
                          label="RE-OPTIMISED final result")

    return best


# ─────────────────────────────────────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────────────────────────────────────

def main():
    ee.Initialize(project="swarmify-16a5a")

    # ── Load & fix negatives ──────────────────────────────────────────────
    neg = pd.read_csv("data/neg_2026_features.csv")
    neg["Date"] = pd.to_datetime(neg["Date"], utc=True)
    neg["date_millis"] = neg["Date"].astype("int64") // 10**6
    neg["month_of_year"] = neg["Date"].dt.month.astype(float)

    nan_pct = neg["precip_90_60d"].isna().mean()
    print(f"precip_90_60d NaN: {nan_pct*100:.0f}% — {'fixing' if nan_pct > 0.5 else 'OK'}")

    if nan_pct > 0.5:
        neg["precip_90_60d"] = np.nan   # reset
        neg = fix_precipitation(neg)

        # Recompute precip anomaly
        mask = neg["precip_90_60d"].notna() & neg["precip_mean"].notna()
        neg.loc[mask, "precip_anomaly_mm"] = (
            neg.loc[mask, "precip_90_60d"] - neg.loc[mask, "precip_mean"]
        )
        # For tiles where precip_mean is NaN but precip is available,
        # set anomaly = 0 (assume normal)
        mask2 = neg["precip_90_60d"].notna() & neg["precip_mean"].isna()
        neg.loc[mask2, "precip_anomaly_mm"] = 0.0

        neg.drop(columns=["date_millis"], errors="ignore").to_csv(
            "data/neg_2026_features.csv", index=False
        )

    # Report NaN status
    key_cols = ['precip_anomaly_mm', 'soil_moisture_90_60d', 'ndvi_14d',
                'lst_anomaly_celsius', 'wind_u_14d', 'wind_v_14d']
    valid_neg = neg.dropna(subset=key_cols)
    print(f"\nNegative tiles with complete features: {len(valid_neg)} / {len(neg)}")
    print("NaN per column:")
    print(neg[key_cols].isnull().sum())

    # ── Load positives ────────────────────────────────────────────────────
    pos = pd.read_csv("data/tiles_features_2026_with_anomalies.csv")
    pos["locust_present"] = 1
    pos["Date"] = pd.to_datetime(pos["Date"], utc=True)
    pos["month_of_year"] = pos["Date"].dt.month.astype(float)

    # ── Combine ───────────────────────────────────────────────────────────
    shared_cols = [c for c in pos.columns if c in neg.columns]
    df_combined = pd.concat([pos[shared_cols], neg[shared_cols]], ignore_index=True)
    df_combined["Date"] = pd.to_datetime(df_combined["Date"], utc=True)
    df_combined["month_of_year"] = df_combined["Date"].dt.month.astype(float)

    n_pos = int(df_combined["locust_present"].sum())
    n_neg = int((df_combined["locust_present"] == 0).sum())
    print(f"\nCombined: {len(df_combined)} rows ({n_pos} pos, {n_neg} neg)")

    # ── Load history ──────────────────────────────────────────────────────
    df_history = pd.read_csv("data/fao_ramses_all.csv",
                             usecols=['Latitude','Longitude','Date','locust_present'])

    # ── ML inference ──────────────────────────────────────────────────────
    print("\nRunning ML inference …")
    df_inf = run_ml_inference(df_combined)
    ml_scores = df_inf['ml_score'].values

    n_pos_inf = int(df_inf['locust_present'].sum())
    n_neg_inf = int((df_inf['locust_present'] == 0).sum())
    print(f"  After dropna: {n_pos_inf} pos, {n_neg_inf} neg")

    # ── Proximity ─────────────────────────────────────────────────────────
    print(f"\nComputing proximity (D={D_OPT}, R={R_OPT}) …")
    prox_scores = compute_proximity_scores(df_inf, df_history, D=D_OPT, R=R_OPT)

    # ── Score A: positives only (baseline) ────────────────────────────────
    pos_mask = df_inf['locust_present'] == 1
    old_pts, old_max, _ = score_with_fp_penalty(
        df_inf[pos_mask].reset_index(drop=True),
        ml_scores[pos_mask.values],
        prox_scores[pos_mask.values],
        W_OPT,
        label="positives only (baseline)")

    # ── Score B: full mixed set + FP penalty ──────────────────────────────
    new_pts, new_max, breakdown = score_with_fp_penalty(
        df_inf, ml_scores, prox_scores, W_OPT,
        label="mixed set + FP penalty")

    # ── Compare ───────────────────────────────────────────────────────────
    prev_pct = old_pts / old_max * 100 if old_max > 0 else 0
    new_pct  = new_pts / new_max * 100 if new_max > 0 else 0
    drop = prev_pct - new_pct

    print(f"\n  Previous (pos only) : {old_pts:.1f} / {old_max:.1f}  ({prev_pct:.2f}%)")
    print(f"  New (mixed + FP)    : {new_pts:.1f} / {new_max:.1f}  ({new_pct:.2f}%)")
    print(f"  Δ = {-drop:+.2f} pp")

    # ── Re-optimise if ≥5pp drop ──────────────────────────────────────────
    REOPT_THRESHOLD = 5.0
    if drop >= REOPT_THRESHOLD:
        print(f"\n  Drop {drop:.2f}pp ≥ {REOPT_THRESHOLD}pp → RE-OPTIMISING …")
        reoptimize(df_combined, df_history)
    else:
        print(f"\n  Drop {drop:.2f}pp < {REOPT_THRESHOLD}pp — params hold up well.")


if __name__ == "__main__":
    main()
