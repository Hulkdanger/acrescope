import ee
import pandas as pd
import numpy as np
import onnxruntime as ort
import os
import time
import threading
import threading
from tqdm.auto import tqdm
import math

def get_wind_features_ee(df):
    ee.Initialize(project="swarmify-16a5a")
    print("Extracting wind features via Google Earth Engine...")
    
    if "wind_u_14d" not in df.columns:
        df["wind_u_14d"] = np.nan
        df["wind_v_14d"] = np.nan
        
    work = df.copy()
    work["Date"] = pd.to_datetime(work["Date"], utc=True)
    work["date_millis"] = work["Date"].astype("int64") // 10**6
    
    BATCH_SIZE = 500
    GETINFO_TIMEOUT = 120
    
    def _safe_img(collection, band, reducer):
        fallback = ee.Image.constant(0).rename(band).selfMask()
        return ee.Image(
            ee.Algorithms.If(collection.size().gt(0), collection.select(band).reduce(reducer).rename(band), fallback)
        )

    def _ee_extract_wind(feature):
        date = ee.Date(feature.get("date_millis"))
        geom = feature.geometry()
        attr_start = date.advance(-14, "day")

        era5_col = ee.ImageCollection("ECMWF/ERA5_LAND/HOURLY").filterDate(attr_start, date).select(["u_component_of_wind_10m", "v_component_of_wind_10m"])
        
        u_img = _safe_img(era5_col, "u_component_of_wind_10m", ee.Reducer.mean())
        v_img = _safe_img(era5_col, "v_component_of_wind_10m", ee.Reducer.mean())

        u_val = u_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("u_component_of_wind_10m")
        v_val = v_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("v_component_of_wind_10m")

        return feature.set({
            "wind_u_14d": u_val,
            "wind_v_14d": v_val,
        })

    def _getinfo_with_timeout(fc, timeout):
        result, error = [None], [None]
        def _worker():
            try:
                result[0] = fc.getInfo()
            except Exception as e:
                error[0] = e
        t = threading.Thread(target=_worker, daemon=True)
        t.start()
        t.join(timeout=timeout)
        if t.is_alive():
            raise TimeoutError(f"getInfo() hung for {timeout}s")
        if error[0] is not None:
            raise error[0]
        return result[0]

    n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE

    for b in tqdm(range(n_batches), desc="Batches"):
        chunk = work.iloc[b * BATCH_SIZE : (b + 1) * BATCH_SIZE]
        if chunk[["wind_u_14d"]].notna().all(axis=None):
            continue

        ee_features = [
            ee.Feature(
                ee.Geometry.Point([float(row.TileLon), float(row.TileLat)]),
                {"date_millis": int(row.date_millis), "idx": int(idx)},
            )
            for idx, row in chunk.iterrows()
        ]
        fc = ee.FeatureCollection(ee_features).map(_ee_extract_wind)

        result = None
        for attempt in range(4):
            try:
                result = _getinfo_with_timeout(fc, GETINFO_TIMEOUT)
                break
            except TimeoutError:
                time.sleep(2 ** (attempt + 1))
            except Exception as e:
                if attempt < 3:
                    time.sleep(2 ** (attempt + 1))
                else:
                    print(f"Error on batch {b}: {e}")

        if result is None:
            continue

        for feat in result["features"]:
            props = feat["properties"]
            idx = props["idx"]
            work.at[idx, "wind_u_14d"] = props.get("wind_u_14d")
            work.at[idx, "wind_v_14d"] = props.get("wind_v_14d")

        if (b + 1) % 5 == 0:
            work.drop(columns=["date_millis"]).to_csv("data/tiles_features_2026_with_uv.csv", index=False)

    work = work.drop(columns=["date_millis"])
    work.to_csv("data/tiles_features_2026_with_uv.csv", index=False)
    return work

def haversine_vectorized(lat1, lon1, lat2, lon2):
    R = 6371.0
    lat1, lon1, lat2, lon2 = map(np.radians, [lat1, lon1, lat2, lon2])
    dlat = lat2 - lat1
    dlon = lon2 - lon1
    a = np.sin(dlat/2)**2 + np.cos(lat1) * np.cos(lat2) * np.sin(dlon/2)**2
    c = 2 * np.arcsin(np.sqrt(a))
    return R * c

def compute_proximity_scores(df_test, df_history):
    print("\nComputing Proximity Heuristic Scores (Distance & Recency Only)...")
    df_history = df_history[df_history['locust_present'] == 1].copy()
    df_history['Date'] = pd.to_datetime(df_history['Date'], utc=True)
    df_test['Date'] = pd.to_datetime(df_test['Date'], utc=True)
    
    # Ensure history is sorted by Date
    df_history = df_history.sort_values('Date')
    
    heuristic_scores = []
    
    for idx, row in tqdm(df_test.iterrows(), total=len(df_test)):
        target_date = row['Date']
        lat = row['TileLat']
        lon = row['TileLon']
        
        # Filter past 180 days
        mask = (df_history['Date'] < target_date) & (df_history['Date'] >= target_date - pd.Timedelta(days=180))
        past_obs = df_history[mask]
        
        if len(past_obs) == 0:
            heuristic_scores.append(0.0)
            continue
            
        days_since = (target_date - past_obs['Date']).dt.total_seconds() / (24*3600)
        recency_decay = 2 ** (-days_since / 30.0)
        
        distances = haversine_vectorized(lat, lon, past_obs['Latitude'].values, past_obs['Longitude'].values)
        distance_decay = 2 ** (-distances / 100.0)
        
        risks = 100.0 * distance_decay * recency_decay
        max_risk = np.max(risks)
        
        if max_risk < 5.0:
            final_risk = 0.05
        elif max_risk >= 1.0:
            final_risk = round(max_risk) / 100.0
        else:
            final_risk = round(max_risk * 10) / 10.0 / 100.0
            
        heuristic_scores.append(final_risk)
        
    df_test['heuristic_score'] = heuristic_scores
    return df_test

def evaluate_model(features_df, df_history, model_path="model/acrescope_risk.onnx"):
    print("\nEvaluating ONNX model...")
    df_clean = features_df.dropna().copy()
    print(f"Valid records with full features: {len(df_clean)} / {len(features_df)}")
    if len(df_clean) == 0:
        return df_clean
        
    sess_opts = ort.SessionOptions()
    sess = ort.InferenceSession(model_path, sess_opts, providers=["CPUExecutionProvider"])
    inp_name = sess.get_inputs()[0].name
    
    # Compute seasonal boolean flags
    df_clean['is_winter'] = df_clean['month_of_year'].isin([12, 1, 2]).astype(int)
    df_clean['is_spring'] = df_clean['month_of_year'].isin([3, 4, 5]).astype(int)
    df_clean['is_summer'] = df_clean['month_of_year'].isin([6, 7, 8]).astype(int)
    df_clean['is_fall']   = df_clean['month_of_year'].isin([9, 10, 11]).astype(int)
    
    # Needs 10 features exactly as requested by ONNX
    feature_cols = ['precip_anomaly_mm', 'soil_moisture_90_60d', 'ndvi_14d', 'lst_anomaly_celsius', 'is_winter', 'is_spring', 'is_summer', 'is_fall', 'wind_u_14d', 'wind_v_14d']
    X = df_clean[feature_cols].astype(np.float32).values
    
    results = sess.run(None, {inp_name: X})
    probs = results[1][:, 1]
    df_clean['ml_score'] = probs
    
    # Now compute proximity
    df_clean = compute_proximity_scores(df_clean, df_history)
    
    return df_clean

def calculate_score(scored_df, ml_weight, heuristic_weight):
    scored_df['risk_score'] = (scored_df['ml_score'] * ml_weight + scored_df['heuristic_score'] * heuristic_weight).clip(0, 1)

    def categorize(score):
        if score < 0.15: return 'Low'
        elif score < 0.35: return 'Medium'
        else: return 'High'
            
    scored_df['risk_level'] = scored_df['risk_score'].apply(categorize)

    score = 0.0
    counts = {'High': 0, 'Medium': 0, 'Low': 0}
    
    for idx, row in scored_df.iterrows():
        level = row['risk_level']
        counts[level] += 1
        
        if level == 'High': score += 1.0
        elif level == 'Medium': score += 0.5
        elif level == 'Low': score -= 1.5
            
    max_score = len(scored_df) * 1.0
    
    print(f"\n--- RESULTS ({ml_weight}/{heuristic_weight} Split) ---")
    print(f"High Risk: {counts['High']}  Medium: {counts['Medium']}  Low: {counts['Low']}")
    print(f"Total Points: {score} / {max_score}")
    if max_score > 0:
        pct = (score / max_score) * 100
        print(f"Accuracy Score: {pct:.2f}%\n")
        
    return scored_df

if __name__ == "__main__":
    cache_path = "data/tiles_features_2026.csv"
    wind_cache_path = "data/tiles_features_2026_with_uv.csv"
    anomalies_cache_path = "data/tiles_features_2026_with_anomalies.csv"
    
    print("Loading fao_ramses_all.csv (Historical sightings)...")
    # Only load necessary columns to save memory
    df_history = pd.read_csv("data/fao_ramses_all.csv", usecols=['Latitude', 'Longitude', 'Date', 'locust_present'])
    
    if os.path.exists(anomalies_cache_path):
        features_df = pd.read_csv(anomalies_cache_path)
    elif os.path.exists(wind_cache_path):
        features_df = pd.read_csv(wind_cache_path)
    else:
        df = pd.read_csv(cache_path)
        features_df = get_wind_features_ee(df)
        
    scored_df = evaluate_model(features_df, df_history)
    
    # Test just the optimal 0.6/0.4 manual blend
    final_df = calculate_score(scored_df.copy(), 0.6, 0.4)
    
    print("Uploading to Firestore...")
    import firebase_admin
    from firebase_admin import firestore
    import datetime
    
    try:
        firebase_admin.initialize_app()
    except ValueError:
        pass
        
    db = firestore.client()
    batch = db.batch()
    batch_count = 0
    written = 0
    
    for idx, row in tqdm(final_df.iterrows(), total=len(final_df), desc="Uploading to Firestore"):
        lat = row['TileLat']
        lon = row['TileLon']
        score = row['risk_score']
        
        if score > 0.05:
            doc_id = f"{lat:.2f}_{lon:.2f}"
            doc_ref = db.collection("riskTiles").document(doc_id)
            batch.set(doc_ref, {
                "lat": float(lat),
                "lng": float(lon),
                "risk_score": float(round(score, 6)),
                "features": {
                    "precip": float(row.get('precip_anomaly_mm', 0.0)),
                    "soil_moisture": float(row.get('soil_moisture_90_60d', 0.0)),
                    "ndvi": float(row.get('ndvi_14d', 0.0)),
                    "lst": float(row.get('lst_anomaly_celsius', 0.0)),
                    "wind_u": float(row.get('wind_u_14d', 0.0)),
                    "wind_v": float(row.get('wind_v_14d', 0.0)),
                    "month_of_year": int(row.get('month_of_year', datetime.datetime.utcnow().month)),
                },
                "timestamp": datetime.datetime.utcnow(),
                "grid_date": datetime.datetime.utcnow().strftime("%Y-%m-%d"),
            })
            batch_count += 1
            
            if batch_count >= 500:
                batch.commit()
                written += batch_count
                batch = db.batch()
                batch_count = 0
                
    if batch_count > 0:
        batch.commit()
        written += batch_count
        
    print(f"Uploaded {written} high-risk tiles to Firestore.")

