import ee
import pandas as pd
import numpy as np
import requests
from datetime import datetime
import onnxruntime as ort
import os
import time

def fetch_ramses_data_2026():
    print("Fetching FAO RAMESES data for 2026...")
    base_url = "https://services5.arcgis.com/sjP4Ugu5s0dZWLjd/ArcGIS/rest/services/Ramses_Observations_Dashboard_View/FeatureServer/0/query"
    
    # We only care about data from Jan 1, 2026 onwards
    start_date = "2026-01-01 00:00:00"
    
    all_features = []
    offset = 0
    page_size = 2000
    
    while True:
        params = {
            "where": f"Obs_Date >= timestamp '{start_date}'",
            "outFields": "Latitude,Longitude,Obs_Date",
            "f": "json",
            "resultRecordCount": page_size,
            "resultOffset": offset
        }
        resp = requests.get(base_url, params=params)
        data = resp.json()
        
        features = data.get("features", [])
        if not features:
            break
            
        all_features.extend(features)
        
        if data.get("exceededTransferLimit"):
            offset += page_size
        else:
            break
            
    print(f"Fetched {len(all_features)} records.")
    
    records = []
    for f in all_features:
        attrs = f["attributes"]
        lat = attrs.get("Latitude")
        lon = attrs.get("Longitude")
        obsdat = attrs.get("Obs_Date")
        if lat is not None and lon is not None and obsdat is not None:
            # ArcGIS timestamp is ms since epoch
            date_obj = datetime.utcfromtimestamp(obsdat / 1000.0)
            records.append({
                "Latitude": lat,
                "Longitude": lon,
                "Date": date_obj
            })
            
    df = pd.DataFrame(records)
    df['Date'] = pd.to_datetime(df['Date']).dt.date
    return df

def get_tiles(df):
    # Group by 0.25 x 0.25 degree tiles
    print("Grouping into 0.25 x 0.25 degree tiles...")
    df['TileLat'] = np.round(df['Latitude'] * 4) / 4
    df['TileLon'] = np.round(df['Longitude'] * 4) / 4
    
    # Unique events: TileLat, TileLon, Date
    tiles_df = df[['TileLat', 'TileLon', 'Date']].drop_duplicates().reset_index(drop=True)
    print(f"Total unique tile events: {len(tiles_df)}")
    return tiles_df

def safe_img(collection, band, reducer):
    fallback = ee.Image.constant(0).rename(band).selfMask()
    return ee.Image(ee.Algorithms.If(collection.size().gt(0), collection.reduce(reducer).rename(band), fallback))

def extract_features_ee(tiles_df):
    ee.Initialize(project="swarmify-16a5a")
    print("Extracting satellite features via Google Earth Engine...")
    
    # Process in small batches
    features = []
    
    for idx, row in tiles_df.iterrows():
        lat = row['TileLat']
        lon = row['TileLon']
        date_str = row['Date'].strftime("%Y-%m-%d")
        
        # We need dates for GEE
        date = ee.Date(date_str)
        geom = ee.Geometry.Point([float(lon), float(lat)])
        
        breed_start = date.advance(-90, "day")
        breed_end   = date.advance(-60, "day")
        attr_start  = date.advance(-14, "day")
        
        precip_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V06").filterDate(breed_start, breed_end).select("precipitationCal")
        soil_col   = ee.ImageCollection("NASA/GLDAS/V021/NOAH/G025/T3H").filterDate(breed_start, breed_end).select("SoilMoi0_10cm_inst")
        ndvi_col   = ee.ImageCollection("MODIS/061/MOD13Q1").filterDate(attr_start, date).select("NDVI")
        lst_col    = ee.ImageCollection("MODIS/061/MOD11A1").filterDate(attr_start, date).select("LST_Day_1km")
        
        precip_img = safe_img(precip_col, "precipitationCal", ee.Reducer.sum())
        soil_img   = safe_img(soil_col,   "SoilMoi0_10cm_inst", ee.Reducer.mean())
        ndvi_img   = safe_img(ndvi_col,   "NDVI", ee.Reducer.mean())
        lst_img    = safe_img(lst_col,    "LST_Day_1km", ee.Reducer.mean())
        
        precip_val = precip_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("precipitationCal")
        soil_val   = soil_img.reduceRegion(ee.Reducer.first(), geom, 27830).get("SoilMoi0_10cm_inst")
        ndvi_raw   = ndvi_img.reduceRegion(ee.Reducer.first(), geom, 250).get("NDVI")
        lst_raw    = lst_img.reduceRegion(ee.Reducer.first(), geom, 1000).get("LST_Day_1km")
        
        ndvi_scaled = ee.Algorithms.If(ndvi_raw, ee.Number(ndvi_raw).multiply(0.0001), None)
        lst_celsius = ee.Algorithms.If(lst_raw,  ee.Number(lst_raw).multiply(0.02).subtract(273.15), None)
        
        feature_dict = ee.Dictionary({
            "precip": precip_val,
            "soil": soil_val,
            "ndvi": ndvi_scaled,
            "lst": lst_celsius,
            "month": row['Date'].month
        })
        
        max_retries = 3
        for attempt in range(max_retries):
            try:
                res = feature_dict.getInfo()
                
                features.append({
                    "TileLat": lat,
                    "TileLon": lon,
                    "Date": row['Date'],
                    "precip_90_60d": res.get("precip"),
                    "soil_moisture_90_60d": res.get("soil"),
                    "ndvi_14d": res.get("ndvi"),
                    "lst_14d_celsius": res.get("lst"),
                    "month_of_year": res.get("month")
                })
                break
            except Exception as e:
                print(f"Error on row {idx}, attempt {attempt+1}: {e}")
                time.sleep(2)
        
        if (idx + 1) % 10 == 0:
            print(f"Processed {idx + 1}/{len(tiles_df)} tiles...")
            
    return pd.DataFrame(features)

def evaluate_model(features_df, model_path="model/acrescope_risk.onnx"):
    print("Evaluating ONNX model...")
    # Handle NaNs (model requires complete data)
    df_clean = features_df.dropna().copy()
    print(f"Valid records with full features: {len(df_clean)}")
    if len(df_clean) == 0:
        return df_clean
        
    sess_opts = ort.SessionOptions()
    sess = ort.InferenceSession(model_path, sess_opts, providers=["CPUExecutionProvider"])
    inp_name = sess.get_inputs()[0].name
    
    X = df_clean[['precip_90_60d', 'soil_moisture_90_60d', 'ndvi_14d', 'lst_14d_celsius']].astype(np.float32).values
    
    results = sess.run(None, {inp_name: X})
    # probability of positive class (index 1)
    probs = results[1][:, 1]
    df_clean['risk_score'] = probs
    
    # Categorize Risk
    def categorize(score):
        if score < 0.15:
            return 'Low'
        elif score < 0.35:
            return 'Medium'
        else:
            return 'High'
            
    df_clean['risk_level'] = df_clean['risk_score'].apply(categorize)
    return df_clean

def calculate_score(scored_df):
    score = 0.0
    counts = {'High': 0, 'Medium': 0, 'Low': 0}
    
    for idx, row in scored_df.iterrows():
        level = row['risk_level']
        counts[level] += 1
        
        if level == 'High':
            score += 1.0
        elif level == 'Medium':
            score += 0.5
        elif level == 'Low':
            score -= 1.5
            
    max_score = len(scored_df) * 1.0
    
    print("\n--- RESULTS ---")
    print(f"Total evaluated tiles with sightings: {len(scored_df)}")
    print(f"High Risk Tiles (>= 0.35):   {counts['High']}  (+{counts['High']*1.0} pts)")
    print(f"Medium Risk Tiles (0.15-0.35): {counts['Medium']}  (+{counts['Medium']*0.5} pts)")
    print(f"Low Risk Tiles (< 0.15):     {counts['Low']}  ({counts['Low']*-1.5} pts)")
    print("----------------")
    print(f"Total Points: {score} / {max_score}")
    
    if max_score > 0:
        pct = (score / max_score) * 100
        print(f"Accuracy Score: {pct:.2f}%")
    else:
        print("Accuracy Score: N/A")

if __name__ == "__main__":
    df = fetch_ramses_data_2026()
    if len(df) == 0:
        print("No sightings found for 2026.")
    else:
        tiles_df = get_tiles(df)
        
        # Save cache if needed
        cache_path = "data/tiles_features_2026.csv"
        if os.path.exists(cache_path):
            print("Loading features from cache...")
            features_df = pd.read_csv(cache_path)
        else:
            features_df = extract_features_ee(tiles_df)
            features_df.to_csv(cache_path, index=False)
            
        scored_df = evaluate_model(features_df)
        calculate_score(scored_df)
