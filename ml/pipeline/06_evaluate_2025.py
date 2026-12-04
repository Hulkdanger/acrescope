"""
06_evaluate_2025.py
───────────────────
Pipeline:
  1. Pull 2025 data (positive and negative) from fao_ramses_all.csv.
  2. Tile on a 0.25° grid.
  3. Ensure negatives don't overlap with positives. If negative tiles < positive tiles, 
     generate synthetic land-only negatives inside locust-belt countries.
  4. Extract satellite features (IMERG V07, GLDAS, MODIS, ERA5) + anomalies via GEE.
  5. Compute proximity score using D=433.53, R=116.19 and blend with ML (W=0.2791).
  6. Score using the strict FP-penalized metric.
"""

import ee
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

# ── scoring constants ────────────────────────────────────────────────────────
HIGH_TP  =  1.0
MED_TP   =  0.5
LOW_FN   = -1.5
HIGH_FP  = -0.25

LOW_THRESH    = 0.15
MEDIUM_THRESH = 0.35

D_OPT = 433.53    # km
R_OPT = 116.19    # days
W_OPT = 0.4       # ML weight (proximity = 1 - W)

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

def generate_synthetic_tiles(n_needed, date_range_start, date_range_end, existing_pos_tiles, existing_neg_tiles):
    print(f"[3] Generating {n_needed} synthetic land negative tiles …")
    if n_needed <= 0:
        return pd.DataFrame()

    existing_pos_keys = set(zip(existing_pos_tiles["TileLat"], existing_pos_tiles["TileLon"], existing_pos_tiles["Date"].dt.date))
    existing_neg_keys = set(zip(existing_neg_tiles["TileLat"], existing_neg_tiles["TileLon"], existing_neg_tiles["Date"].dt.date))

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

        key = (tile_lat, tile_lon, rand_day.date())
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

def extract_features_for_tiles(work, cache_path="data/features_2025_cache.csv"):
    if os.path.exists(cache_path):
        print(f"[4] Loading cached features from {cache_path}")
        df = pd.read_csv(cache_path)
        if len(df) == len(work):
            work = df
            work["Date"] = pd.to_datetime(work["Date"], utc=True)
        else:
            print(f"    Cache length {len(df)} != work length {len(work)}. Starting fresh.")

    work["Date"] = pd.to_datetime(work["Date"], utc=True)
    work["date_millis"] = work["Date"].astype("int64") // 10**6

    print("[4] Extracting satellite features for tiles via GEE …")
    ee.Initialize(project="swarmify-16a5a")

    # Pre-allocate feature columns
    for col in ["precip_90_60d", "soil_moisture_90_60d", "ndvi_14d",
                "lst_14d_celsius", "lst_mean", "precip_mean",
                "lst_anomaly_celsius", "precip_anomaly_mm",
                "wind_u_14d", "wind_v_14d", "month_of_year"]:
        if col not in work.columns:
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

        # Current period
        precip_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V07").filterDate(breed_s, breed_e).select("precipitation")
        soil_col   = ee.ImageCollection("NASA/GLDAS/V021/NOAH/G025/T3H").filterDate(breed_s, breed_e).select("SoilMoi0_10cm_inst")
        ndvi_col   = ee.ImageCollection("MODIS/061/MOD13Q1").filterDate(attr_s, date).select("NDVI")
        lst_col    = ee.ImageCollection("MODIS/061/MOD11A1").filterDate(attr_s, date).select("LST_Day_1km")
        wind_col   = ee.ImageCollection("ECMWF/ERA5_LAND/HOURLY").filterDate(attr_s, date).select(
                         ["u_component_of_wind_10m", "v_component_of_wind_10m"])

        # Baseline (same calendar window, 1 year prior) for anomalies
        lst_base_col    = ee.ImageCollection("MODIS/061/MOD11A1").filterDate(
                              date.advance(-379, "day"), date.advance(-351, "day")).select("LST_Day_1km")
        precip_base_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V07").filterDate(
                              breed_s.advance(-365, "day"), breed_e.advance(-365, "day")).select("precipitation")

        precip_img   = _safe_img(precip_col,    "precipitation",          ee.Reducer.sum())
        soil_img     = _safe_img(soil_col,      "SoilMoi0_10cm_inst",        ee.Reducer.mean())
        ndvi_img     = _safe_img(ndvi_col,      "NDVI",                      ee.Reducer.mean())
        lst_img      = _safe_img(lst_col,       "LST_Day_1km",               ee.Reducer.mean())
        u_img        = _safe_img(wind_col,      "u_component_of_wind_10m",   ee.Reducer.mean())
        v_img        = _safe_img(wind_col,      "v_component_of_wind_10m",   ee.Reducer.mean())
        
        lst_base_img = _safe_img(lst_base_col,  "LST_Day_1km",               ee.Reducer.mean())
        prcp_base_img= _safe_img(precip_base_col,"precipitation",         ee.Reducer.sum())

        r30k = 27830

        precip_val  = precip_img.reduceRegion(ee.Reducer.first(), geom, r30k).get("precipitation")
        soil_val    = soil_img.reduceRegion(ee.Reducer.first(), geom, r30k).get("SoilMoi0_10cm_inst")
        ndvi_raw    = ndvi_img.reduceRegion(ee.Reducer.first(), geom, 250).get("NDVI")
        lst_raw     = lst_img.reduceRegion(ee.Reducer.first(), geom, 1000).get("LST_Day_1km")
        u_val       = u_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("u_component_of_wind_10m")
        v_val       = v_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("v_component_of_wind_10m")
        lst_base_r  = lst_base_img.reduceRegion(ee.Reducer.first(), geom, 1000).get("LST_Day_1km")
        prcp_base_r = prcp_base_img.reduceRegion(ee.Reducer.first(), geom, r30k).get("precipitation")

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
    print(f"    Saved features to {cache_path}")
    return work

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
    max_score = n_pos * HIGH_TP
    pct = pts / max_score * 100 if max_score > 0 else 0.0

    print(f"\n{'─'*65}")
    print(f"SCORING RESULTS: {label}")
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

def main():
    print("Loading fao_ramses_all.csv ...")
    df_all = pd.read_csv("data/fao_ramses_all.csv")
    df_all["Date"] = pd.to_datetime(df_all["Date"], utc=True)
    df_all["Year"] = df_all["Date"].dt.year
    
    # Extract 2025 data
    df_2025 = df_all[df_all["Year"] == 2025].copy()
    pos_2025 = df_2025[df_2025["locust_present"] == 1].copy()
    neg_2025 = df_2025[df_2025["locust_present"] == 0].copy()
    
    print(f"2025 raw counts -> Positives: {len(pos_2025)}, Negatives: {len(neg_2025)}")
    
    # ── Tiling ───────────────────────────────────────────────────────────
    pos_2025["TileLat"] = np.round(pos_2025["Latitude"] * 4) / 4
    pos_2025["TileLon"] = np.round(pos_2025["Longitude"] * 4) / 4
    pos_tiles = pos_2025[["TileLat", "TileLon", "Date", "locust_present"]].drop_duplicates().reset_index(drop=True)
    
    neg_2025["TileLat"] = np.round(neg_2025["Latitude"] * 4) / 4
    neg_2025["TileLon"] = np.round(neg_2025["Longitude"] * 4) / 4
    neg_tiles = neg_2025[["TileLat", "TileLon", "Date", "locust_present"]].drop_duplicates()
    
    # Drop negative tiles that collide with positives
    pos_keys = set(zip(pos_tiles["TileLat"], pos_tiles["TileLon"], pos_tiles["Date"].dt.date))
    before = len(neg_tiles)
    neg_tiles = neg_tiles[~neg_tiles.apply(lambda r: (r.TileLat, r.TileLon, r.Date.date()) in pos_keys, axis=1)]
    print(f"Removed {before - len(neg_tiles)} negative tiles that overlapped with positives on same day")
    neg_tiles = neg_tiles.reset_index(drop=True)
    
    # Top up negative tiles
    target_neg = max(len(pos_tiles), len(neg_tiles))
    shortfall = target_neg - len(neg_tiles)
    if shortfall > 0:
        date_min = pos_tiles["Date"].min()
        date_max = pos_tiles["Date"].max()
        syn = generate_synthetic_tiles(shortfall, date_min, date_max, pos_tiles, neg_tiles)
        neg_tiles = pd.concat([neg_tiles, syn], ignore_index=True)
        
    df_combined = pd.concat([pos_tiles, neg_tiles], ignore_index=True)
    print(f"Total tiles to extract: {len(df_combined)} ({len(pos_tiles)} pos, {len(neg_tiles)} neg)")
    
    # ── GEE Extraction ───────────────────────────────────────────────────
    df_feat = extract_features_for_tiles(df_combined, "data/features_2025_cache.csv")
    
    # ── Inference and Proximity ──────────────────────────────────────────
    print("\nRunning ML inference …")
    df_inf = run_ml_inference(df_feat, "model/acrescope_risk.onnx")
    
    # History is everything before test dates
    df_history = pd.read_csv("data/fao_ramses_all.csv", usecols=['Latitude','Longitude','Date','locust_present'])
    
    print(f"\nComputing proximity (D={D_OPT}, R={R_OPT}) …")
    prox_scores = compute_proximity_scores(df_inf, df_history, D=D_OPT, R=R_OPT)
    
    score_with_fp_penalty(df_inf, df_inf['ml_score'].values, prox_scores, W_OPT, label="2025 Holdout Evaluation")

if __name__ == "__main__":
    main()
