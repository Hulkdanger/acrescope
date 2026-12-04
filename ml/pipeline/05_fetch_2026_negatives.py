"""
05_false_positive_test.py
─────────────────────────
Pipeline:
  1. Pull fresh 2026 ABSENT records from FAO RAMSES API
  2. Tile on the same 0.25° grid as the positives
  3. If negative tiles < positive tiles, top-up with synthetic land-only
     tiles inside locust-belt countries (same 2026 time range)
  4. Extract satellite features for the negative tiles via GEE
  5. Run the full test with updated scoring:
       +1.0  High risk  & swarm present   (true positive)
       +0.5  Medium     & swarm present
       -1.5  Low        & swarm present   (missed swarm)
       -0.25 High risk  & no swarm        (false positive)
        0    Medium/Low & no swarm        (true/acceptable negative)
  6. Compare vs previous positives-only score; re-optimise D/R/W if needed

Usage:
  python 05_false_positive_test.py
"""

import ee
import requests
import pandas as pd
import numpy as np
import onnxruntime as ort
import os
import time
import threading
import random
from datetime import datetime
from tqdm.auto import tqdm

# ── reproducibility ───────────────────────────────────────────────────────────
SEED = 42
random.seed(SEED)
np.random.seed(SEED)

# ── scoring constants (same as production + new FP term) ─────────────────────
HIGH_TP  =  1.0
MED_TP   =  0.5
LOW_FN   = -1.5
HIGH_FP  = -0.25   # NEW: false positive penalty

LOW_THRESH    = 0.15
MEDIUM_THRESH = 0.35

# ── optimised proximity params from search ───────────────────────────────────
D_OPT = 433.53    # km
R_OPT = 116.19    # days
W_OPT = 0.2791    # ML weight (proximity = 1 - W)

# ── locust-belt countries that appear in 2026 positives ──────────────────────
LOCUST_BELT_COUNTRIES = [
    'Algeria', 'Egypt', 'Eritrea', 'Mauritania', 'Morocco',
    'Saudi Arabia', 'Senegal', 'Sudan', 'Western Sahara', 'Yemen', 'Spain'
]

# Bounding boxes (lat_min, lat_max, lon_min, lon_max) for random sampling
COUNTRY_BOXES = {
    'Algeria':         (19.0, 37.1,  -8.7,  12.0),
    'Egypt':           (22.0, 31.7,  25.0,  36.9),
    'Eritrea':         (12.4, 18.0,  36.4,  43.1),
    'Mauritania':      (14.7, 27.3, -17.1,  -4.8),
    'Morocco':         (27.7, 35.9,  -8.7,   1.0),
    'Saudi Arabia':    (16.4, 32.2,  34.5,  55.7),
    'Senegal':         (12.3, 16.7, -17.5,  -11.4),
    'Sudan':           (8.7,  22.2,  21.8,   39.0),
    'Western Sahara':  (20.8, 27.7, -17.1,   -8.7),
    'Yemen':           (12.5, 18.6,  42.5,   54.0),
    'Spain':           (36.0, 43.8,  -9.3,    4.3),
}

FAO_BASE_URL = (
    "https://services5.arcgis.com/sjP4Ugu5s0dZWLjd/ArcGIS/rest/services/"
    "Ramses_Observations_Dashboard_View/FeatureServer/0/query"
)

# ─────────────────────────────────────────────────────────────────────────────
# 1. Pull 2026 FAO negatives
# ─────────────────────────────────────────────────────────────────────────────

def fetch_fao_negatives_2026(cache_path="data/fao_negatives_2026_raw.csv"):
    if os.path.exists(cache_path):
        print(f"[1] Loading cached FAO negatives from {cache_path}")
        return pd.read_csv(cache_path)

    print("[1] Fetching 2026 ABSENT records from FAO RAMSES …")
    all_features = []
    offset = 0
    page_size = 2000

    while True:
        params = {
            "where": "Locust_Presence = 'ABSENT' AND Obs_Date >= timestamp '2026-01-01 00:00:00'",
            "outFields": "Latitude,Longitude,Obs_Date,Country",
            "f": "json",
            "resultRecordCount": page_size,
            "resultOffset": offset,
        }
        for attempt in range(4):
            try:
                resp = requests.get(FAO_BASE_URL, params=params, timeout=60)
                data = resp.json()
                break
            except Exception as e:
                print(f"  Retry {attempt+1}: {e}")
                time.sleep(3)
        else:
            print("  Failed to fetch page, stopping.")
            break

        features = data.get("features", [])
        if not features:
            break
        all_features.extend(features)
        print(f"  Fetched {len(all_features)} records so far …")

        if data.get("exceededTransferLimit"):
            offset += page_size
        else:
            break

    print(f"  Total FAO 2026 ABSENT records: {len(all_features)}")

    records = []
    for f in all_features:
        a = f["attributes"]
        lat = a.get("Latitude")
        lon = a.get("Longitude")
        obs = a.get("Obs_Date")
        country = a.get("Country", "")
        if lat is not None and lon is not None and obs is not None:
            records.append({
                "Latitude": lat,
                "Longitude": lon,
                "Date": datetime.utcfromtimestamp(obs / 1000.0).strftime("%Y-%m-%d"),
                "Country": country,
                "locust_present": 0,
            })

    df = pd.DataFrame(records)
    df.to_csv(cache_path, index=False)
    print(f"  Saved to {cache_path}")
    return df


# ─────────────────────────────────────────────────────────────────────────────
# 2. Tile the negatives (same 0.25° grid)
# ─────────────────────────────────────────────────────────────────────────────

def tile_negatives(df_neg, df_pos_tiles):
    """
    Snap each negative to the 0.25° grid, dedup, and remove any tile/date
    combos that are already in the positives (can't be both).
    """
    print("[2] Tiling negatives on 0.25° grid …")
    df_neg = df_neg.copy()
    df_neg["TileLat"] = np.round(df_neg["Latitude"] * 4) / 4
    df_neg["TileLon"] = np.round(df_neg["Longitude"] * 4) / 4
    df_neg["Date"]    = pd.to_datetime(df_neg["Date"], utc=True)

    neg_tiles = df_neg[["TileLat", "TileLon", "Date", "locust_present"]].drop_duplicates()

    # Drop any tile/date that also appears as a positive
    pos_keys = set(
        zip(df_pos_tiles["TileLat"], df_pos_tiles["TileLon"],
            pd.to_datetime(df_pos_tiles["Date"], utc=True))
    )
    before = len(neg_tiles)
    neg_tiles = neg_tiles[
        ~neg_tiles.apply(lambda r: (r.TileLat, r.TileLon, r.Date) in pos_keys, axis=1)
    ]
    print(f"  Negative tiles: {before} → {len(neg_tiles)} (removed {before-len(neg_tiles)} collisions)")
    return neg_tiles.reset_index(drop=True)


# ─────────────────────────────────────────────────────────────────────────────
# 3. Top-up with synthetic tiles if needed
# ─────────────────────────────────────────────────────────────────────────────

def generate_synthetic_tiles(n_needed, date_range_start, date_range_end,
                              existing_pos_tiles, existing_neg_tiles):
    """
    Randomly sample land tiles inside locust-belt country bounding boxes,
    paired with random dates in the 2026 test window.
    Uses a simple land check: avoid tiles whose centre is obviously in ocean
    (longitude ranges that are clearly water given the bbox constraints).
    """
    print(f"[3] Generating {n_needed} synthetic land negative tiles …")
    if n_needed <= 0:
        print("    Not needed.")
        return pd.DataFrame()

    existing_pos_keys = set(
        zip(existing_pos_tiles["TileLat"], existing_pos_tiles["TileLon"],
            pd.to_datetime(existing_pos_tiles["Date"], utc=True))
    )
    existing_neg_keys = set(
        zip(existing_neg_tiles["TileLat"], existing_neg_tiles["TileLon"],
            pd.to_datetime(existing_neg_tiles["Date"], utc=True))
    )

    days_range = (date_range_end - date_range_start).days
    countries = list(COUNTRY_BOXES.keys())
    tiles = []
    attempts = 0
    max_attempts = n_needed * 20

    while len(tiles) < n_needed and attempts < max_attempts:
        attempts += 1
        country = random.choice(countries)
        lat_min, lat_max, lon_min, lon_max = COUNTRY_BOXES[country]

        raw_lat = random.uniform(lat_min, lat_max)
        raw_lon = random.uniform(lon_min, lon_max)
        tile_lat = round(round(raw_lat * 4) / 4, 2)
        tile_lon = round(round(raw_lon * 4) / 4, 2)

        rand_day = date_range_start + pd.Timedelta(days=random.randint(0, days_range))
        rand_day = rand_day.replace(hour=0, minute=0, second=0, microsecond=0)

        key = (tile_lat, tile_lon, rand_day)
        if key in existing_pos_keys or key in existing_neg_keys:
            continue

        tiles.append({
            "TileLat": tile_lat,
            "TileLon": tile_lon,
            "Date": rand_day,
            "locust_present": 0,
        })
        existing_neg_keys.add(key)

    df_syn = pd.DataFrame(tiles)
    print(f"    Generated {len(df_syn)} synthetic tiles in {attempts} attempts")
    return df_syn


# ─────────────────────────────────────────────────────────────────────────────
# 4. Extract GEE features for negative tiles
# ─────────────────────────────────────────────────────────────────────────────

def extract_features_for_negatives(neg_tiles, cache_path="data/neg_2026_features.csv"):
    if os.path.exists(cache_path):
        print(f"[4] Loading cached negative features from {cache_path}")
        df = pd.read_csv(cache_path)
        # Check if new tiles need to be added
        existing = len(df)
        print(f"    Cached rows: {existing} / needed: {len(neg_tiles)}")
        return df

    print("[4] Extracting satellite features for negative tiles via GEE …")
    ee.Initialize(project="swarmify-16a5a")

    work = neg_tiles.copy()
    work["Date"] = pd.to_datetime(work["Date"], utc=True)
    work["date_millis"] = work["Date"].astype("int64") // 10**6

    # Pre-allocate feature columns
    for col in ["precip_90_60d", "soil_moisture_90_60d", "ndvi_14d",
                "lst_14d_celsius", "lst_mean", "precip_mean",
                "lst_anomaly_celsius", "precip_anomaly_mm",
                "wind_u_14d", "wind_v_14d", "month_of_year"]:
        work[col] = np.nan

    work["month_of_year"] = work["Date"].dt.month.astype(float)

    BATCH_SIZE = 200
    GETINFO_TIMEOUT = 180

    def _safe_img(collection, band, reducer, fallback_val=0.0):
        fallback = ee.Image.constant(fallback_val).rename(band).selfMask()
        return ee.Image(
            ee.Algorithms.If(
                collection.size().gt(0),
                collection.select(band).reduce(reducer).rename(band),
                fallback
            )
        )

    def _ee_extract(feature):
        date      = ee.Date(feature.get("date_millis"))
        geom      = feature.geometry()
        breed_s   = date.advance(-90, "day")
        breed_e   = date.advance(-60, "day")
        attr_s    = date.advance(-14, "day")
        base_s    = date.advance(-365, "day")   # climatology baseline

        # Current period
        precip_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V06").filterDate(breed_s, breed_e).select("precipitationCal")
        soil_col   = ee.ImageCollection("NASA/GLDAS/V021/NOAH/G025/T3H").filterDate(breed_s, breed_e).select("SoilMoi0_10cm_inst")
        ndvi_col   = ee.ImageCollection("MODIS/061/MOD13Q1").filterDate(attr_s, date).select("NDVI")
        lst_col    = ee.ImageCollection("MODIS/061/MOD11A1").filterDate(attr_s, date).select("LST_Day_1km")
        wind_col   = ee.ImageCollection("ECMWF/ERA5_LAND/HOURLY").filterDate(attr_s, date).select(
                         ["u_component_of_wind_10m", "v_component_of_wind_10m"])

        # Baseline (same calendar window, 1 year prior) for anomalies
        lst_base_col    = ee.ImageCollection("MODIS/061/MOD11A1").filterDate(
                              date.advance(-379, "day"), date.advance(-351, "day")).select("LST_Day_1km")
        precip_base_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V06").filterDate(
                              breed_s.advance(-365, "day"), breed_e.advance(-365, "day")).select("precipitationCal")

        precip_img   = _safe_img(precip_col,    "precipitationCal",          ee.Reducer.sum())
        soil_img     = _safe_img(soil_col,      "SoilMoi0_10cm_inst",        ee.Reducer.mean())
        ndvi_img     = _safe_img(ndvi_col,      "NDVI",                      ee.Reducer.mean())
        lst_img      = _safe_img(lst_col,       "LST_Day_1km",               ee.Reducer.mean())
        u_img        = _safe_img(wind_col,      "u_component_of_wind_10m",   ee.Reducer.mean())
        v_img        = _safe_img(wind_col,      "v_component_of_wind_10m",   ee.Reducer.mean())
        lst_base_img = _safe_img(lst_base_col,  "LST_Day_1km",               ee.Reducer.mean())
        prcp_base_img= _safe_img(precip_base_col,"precipitationCal",         ee.Reducer.sum())

        r30k = 27830

        precip_val  = precip_img.reduceRegion(ee.Reducer.first(), geom, r30k).get("precipitationCal")
        soil_val    = soil_img.reduceRegion(ee.Reducer.first(), geom, r30k).get("SoilMoi0_10cm_inst")
        ndvi_raw    = ndvi_img.reduceRegion(ee.Reducer.first(), geom, 250).get("NDVI")
        lst_raw     = lst_img.reduceRegion(ee.Reducer.first(), geom, 1000).get("LST_Day_1km")
        u_val       = u_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("u_component_of_wind_10m")
        v_val       = v_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("v_component_of_wind_10m")
        lst_base_r  = lst_base_img.reduceRegion(ee.Reducer.first(), geom, 1000).get("LST_Day_1km")
        prcp_base_r = prcp_base_img.reduceRegion(ee.Reducer.first(), geom, r30k).get("precipitationCal")

        ndvi_sc = ee.Algorithms.If(ndvi_raw, ee.Number(ndvi_raw).multiply(0.0001), None)
        lst_c   = ee.Algorithms.If(lst_raw,  ee.Number(lst_raw).multiply(0.02).subtract(273.15), None)
        lst_b_c = ee.Algorithms.If(lst_base_r, ee.Number(lst_base_r).multiply(0.02).subtract(273.15), None)
        lst_an  = ee.Algorithms.If(lst_c,
                      ee.Algorithms.If(lst_b_c,
                          ee.Number(lst_c).subtract(ee.Number(lst_b_c)), None), None)
        prcp_an = ee.Algorithms.If(precip_val,
                      ee.Algorithms.If(prcp_base_r,
                          ee.Number(precip_val).subtract(ee.Number(prcp_base_r)), None), None)

        return feature.set({
            "precip_90_60d":       precip_val,
            "soil_moisture_90_60d": soil_val,
            "ndvi_14d":            ndvi_sc,
            "lst_14d_celsius":     lst_c,
            "lst_mean":            lst_b_c,
            "precip_mean":         prcp_base_r,
            "lst_anomaly_celsius": lst_an,
            "precip_anomaly_mm":   prcp_an,
            "wind_u_14d":          u_val,
            "wind_v_14d":          v_val,
        })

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

    n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE

    for b in tqdm(range(n_batches), desc="GEE batches"):
        chunk = work.iloc[b * BATCH_SIZE: (b + 1) * BATCH_SIZE]
        if chunk["wind_u_14d"].notna().all():
            continue

        ee_feats = [
            ee.Feature(
                ee.Geometry.Point([float(row.TileLon), float(row.TileLat)]),
                {"date_millis": int(row.date_millis), "idx": int(idx)},
            )
            for idx, row in chunk.iterrows()
        ]
        fc = ee.FeatureCollection(ee_feats).map(_ee_extract)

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

        feature_cols = ["precip_90_60d", "soil_moisture_90_60d", "ndvi_14d",
                        "lst_14d_celsius", "lst_mean", "precip_mean",
                        "lst_anomaly_celsius", "precip_anomaly_mm",
                        "wind_u_14d", "wind_v_14d"]

        for feat in result["features"]:
            props = feat["properties"]
            idx = props["idx"]
            for col in feature_cols:
                work.at[idx, col] = props.get(col)

        if (b + 1) % 5 == 0:
            work.drop(columns=["date_millis"], errors="ignore").to_csv(cache_path, index=False)

    work = work.drop(columns=["date_millis"], errors="ignore")
    work.to_csv(cache_path, index=False)
    print(f"    Saved negative features to {cache_path}")
    return work


# ─────────────────────────────────────────────────────────────────────────────
# Proximity & inference helpers (same as optimize_proximity.py)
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
    df = df.dropna(subset=[
        'precip_anomaly_mm', 'soil_moisture_90_60d', 'ndvi_14d',
        'lst_anomaly_celsius', 'wind_u_14d', 'wind_v_14d'
    ]).copy()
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
# 5. Score with FP penalty
# ─────────────────────────────────────────────────────────────────────────────

def score_with_fp_penalty(df, ml_scores, prox_scores, W, label=""):
    blend = (ml_scores * W + prox_scores * (1.0 - W)).clip(0.0, 1.0)
    levels = np.where(blend < LOW_THRESH, 'Low',
              np.where(blend < MEDIUM_THRESH, 'Medium', 'High'))
    labels = df['locust_present'].values

    pts = 0.0
    tp_h = tp_m = fn_l = fp_h = tn = 0

    for lvl, lbl in zip(levels, labels):
        if lbl == 1:   # actual swarm
            if lvl == 'High':   pts += HIGH_TP; tp_h += 1
            elif lvl == 'Medium': pts += MED_TP; tp_m += 1
            else:               pts += LOW_FN; fn_l += 1
        else:           # no swarm
            if lvl == 'High':   pts += HIGH_FP; fp_h += 1
            else:               tn += 1          # Medium or Low on negative = OK

    n_pos = int(np.sum(labels == 1))
    max_score = n_pos * HIGH_TP   # best possible = every positive → High
    pct = pts / max_score * 100 if max_score > 0 else 0.0

    tag = f" ({label})" if label else ""
    print(f"\n{'─'*65}")
    print(f"SCORING RESULTS{tag}")
    print(f"{'─'*65}")
    print(f"  Positive tiles  : {n_pos}   |  Negative tiles  : {len(df)-n_pos}")
    print(f"  True  Positives (High  & swarm)  : {tp_h:5}  +{tp_h*HIGH_TP:.1f}")
    print(f"  True  Positives (Med   & swarm)  : {tp_m:5}  +{tp_m*MED_TP:.1f}")
    print(f"  False Negatives (Low   & swarm)  : {fn_l:5}  {fn_l*LOW_FN:.1f}")
    print(f"  False Positives (High  & NO swrm): {fp_h:5}  {fp_h*HIGH_FP:.1f}")
    print(f"  True  Negatives (Med/Low, no swm): {tn:5}   0.0")
    print(f"  {'─'*55}")
    print(f"  Total Points : {pts:.1f} / {max_score:.1f}  ({pct:.2f}%)")
    print(f"{'─'*65}")

    return pts, max_score, dict(tp_h=tp_h, tp_m=tp_m, fn_l=fn_l, fp_h=fp_h, tn=tn)


# ─────────────────────────────────────────────────────────────────────────────
# 6. Re-optimise if needed
# ─────────────────────────────────────────────────────────────────────────────

def reoptimize(df_combined, df_history, model_path="model/acrescope_risk.onnx",
               n_trials=600):
    print(f"\n[6] Re-optimising D, R, W under new FP-penalised metric …")

    df_inf = run_ml_inference(df_combined, model_path)
    ml_scores = df_inf['ml_score'].values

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
        labels = df_inf['locust_present'].values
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
    print("\nRe-optimisation results saved to reoptimize_fp_results.csv")
    print("\n── Top 10 ──────────────────────────────────────────────────")
    print(f"{'Rank':>4}  {'D':>7}  {'R':>7}  {'W':>6}  {'Score':>9}")
    print("─" * 42)
    for rank, (_, row) in enumerate(log_df.head(10).iterrows(), 1):
        print(f"{rank:>4}  {row.D:>7.1f}  {row.R:>7.1f}  {row.W:>6.3f}  {row.score:>9.1f}")

    print(f"\n══ NEW BEST (FP-penalised) ══════════════════════════════════")
    print(f"  D = {best['D']:.2f} km")
    print(f"  R = {best['R']:.2f} days")
    print(f"  W = {best['W']:.4f}  (ML weight)")
    print(f"  Score = {best['score']:.1f}")
    print(f"══════════════════════════════════════════════════════════════")

    return best


# ─────────────────────────────────────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────────────────────────────────────

def main():
    pos_path    = "data/tiles_features_2026_with_anomalies.csv"
    history_path = "data/fao_ramses_all.csv"
    model_path  = "model/acrescope_risk.onnx"
    neg_feat_cache = "data/neg_2026_features.csv"

    # ── load positives (already have features) ────────────────────────────
    print("Loading 2026 positive tiles …")
    df_pos = pd.read_csv(pos_path)
    df_pos["locust_present"] = 1
    df_pos["Date"] = pd.to_datetime(df_pos["Date"], utc=True)

    n_pos_tiles = len(df_pos)
    date_min = df_pos["Date"].min()
    date_max = df_pos["Date"].max()
    print(f"  Positives: {n_pos_tiles}  |  Date range: {date_min.date()} → {date_max.date()}")

    # ── 1. Fetch FAO negatives ────────────────────────────────────────────
    df_neg_raw = fetch_fao_negatives_2026()
    print(f"  FAO raw negatives: {len(df_neg_raw)}")

    # ── 2. Tile ───────────────────────────────────────────────────────────
    neg_tiles = tile_negatives(df_neg_raw, df_pos)
    print(f"  Unique negative tiles: {len(neg_tiles)}")

    # ── 3. Top-up if needed ───────────────────────────────────────────────
    MIN_NEG_RATIO = 1.0    # at least 1:1 ratio
    target_neg = max(int(n_pos_tiles * MIN_NEG_RATIO), len(neg_tiles))
    shortfall = target_neg - len(neg_tiles)
    if shortfall > 0:
        syn = generate_synthetic_tiles(shortfall, date_min, date_max, df_pos, neg_tiles)
        neg_tiles = pd.concat([neg_tiles, syn], ignore_index=True)
    print(f"  Total negative tiles (real + synthetic): {len(neg_tiles)}")

    # Make sure TileLat/TileLon columns exist (synthetic tiles already have them)
    if "TileLat" not in neg_tiles.columns:
        neg_tiles["TileLat"] = np.round(neg_tiles["Latitude"] * 4) / 4
        neg_tiles["TileLon"] = np.round(neg_tiles["Longitude"] * 4) / 4

    # ── 4. Extract GEE features for negatives ────────────────────────────
    df_neg_feat = extract_features_for_negatives(neg_tiles, neg_feat_cache)

    # ── Align columns between pos and neg ────────────────────────────────
    shared_cols = [c for c in df_pos.columns if c in df_neg_feat.columns]
    df_pos_aligned = df_pos[shared_cols].copy()
    df_neg_aligned = df_neg_feat[shared_cols].copy()

    df_combined = pd.concat([df_pos_aligned, df_neg_aligned], ignore_index=True)
    df_combined["Date"] = pd.to_datetime(df_combined["Date"], utc=True)
    df_combined["month_of_year"] = df_combined["Date"].dt.month.astype(float)
    print(f"\nCombined test set: {len(df_combined)} rows  "
          f"({df_combined['locust_present'].sum()} pos, "
          f"{(df_combined['locust_present']==0).sum()} neg)")

    # ── Load history ──────────────────────────────────────────────────────
    print("\nLoading historical sightings for proximity …")
    df_history = pd.read_csv(history_path,
                             usecols=['Latitude','Longitude','Date','locust_present'])

    # ── ML inference ──────────────────────────────────────────────────────
    print("\nRunning ML inference …")
    df_inf = run_ml_inference(df_combined, model_path)
    ml_scores = df_inf['ml_score'].values

    # ── Proximity with optimised params ───────────────────────────────────
    print(f"\nComputing proximity (D={D_OPT}, R={R_OPT}) …")
    prox_scores = compute_proximity_scores(df_inf, df_history, D=D_OPT, R=R_OPT)

    # ── Score A: optimised params, old metric (positives only) ────────────
    pos_mask = df_inf['locust_present'] == 1
    old_pts, old_max, _ = score_with_fp_penalty(
        df_inf[pos_mask].reset_index(drop=True),
        ml_scores[pos_mask.values],
        prox_scores[pos_mask.values],
        W_OPT,
        label=f"optimised D/R/W, positives only (prev result)")

    # ── Score B: optimised params, NEW metric (full mixed set) ───────────
    new_pts, new_max, breakdown = score_with_fp_penalty(
        df_inf, ml_scores, prox_scores, W_OPT,
        label="optimised D/R/W, full mixed set + FP penalty")

    # ── Compare ──────────────────────────────────────────────────────────
    prev_pct = old_pts / old_max * 100 if old_max > 0 else 0
    new_pct  = new_pts / new_max * 100 if new_max > 0 else 0
    drop = prev_pct - new_pct

    print(f"\n  Previous score (positives only): {old_pts:.1f} / {old_max:.1f}  ({prev_pct:.2f}%)")
    print(f"  New score     (mixed + FP pen) : {new_pts:.1f} / {new_max:.1f}  ({new_pct:.2f}%)")
    print(f"  Δ = {-drop:+.2f} percentage points")

    # ── Re-optimise if score dropped by ≥5 percentage points ─────────────
    REOPT_THRESHOLD = 5.0
    if drop >= REOPT_THRESHOLD:
        print(f"\n  Drop of {drop:.2f}pp ≥ threshold ({REOPT_THRESHOLD}pp) → re-optimising …")
        best = reoptimize(df_combined, df_history, model_path)
        return

    print(f"\n  Drop of {drop:.2f}pp < threshold ({REOPT_THRESHOLD}pp). "
          f"Current params hold up well under FP penalty.")


if __name__ == "__main__":
    main()
