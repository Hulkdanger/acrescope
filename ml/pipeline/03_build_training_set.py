import ee
import pandas as pd
import numpy as np
import time
import threading
from tqdm.auto import tqdm
import os

def build_dataset():
    print("Loading datasets...")
    SATELLITE_FEATURES = ["precip_90_60d", "soil_moisture_90_60d", "ndvi_14d", "lst_14d_celsius"]
    KEEP_COLS = ["Latitude", "Longitude", "Date", "locust_present"] + SATELLITE_FEATURES

    df_pos = pd.read_csv("data/fao_positives_features.csv")
    df_pos["locust_present"] = 1
    df_pos = df_pos[[c for c in KEEP_COLS if c in df_pos.columns]]
    df_pos["Date"] = pd.to_datetime(df_pos["Date"], utc=True, format="mixed", errors="coerce")
    df_pos = df_pos.dropna(subset=SATELLITE_FEATURES + ["Date"])
    
    df_neg = pd.read_csv("data/fao_negatives_features.csv")
    df_neg["locust_present"] = 0
    df_neg = df_neg[[c for c in KEEP_COLS if c in df_neg.columns]]
    df_neg["Date"] = pd.to_datetime(df_neg["Date"], utc=True, format="mixed", errors="coerce")
    df_neg = df_neg.dropna(subset=SATELLITE_FEATURES + ["Date"])
    
    df = pd.concat([df_pos, df_neg], ignore_index=True)
    df["month_of_year"] = df["Date"].dt.month.astype(float)
    df = df.sample(frac=1, random_state=42).reset_index(drop=True)
    
    print(f"Total Combined Dataset: {len(df)} rows")
    print(df["locust_present"].value_counts())
    
    return df

def get_wind_uv_ee(df, output_file="data/fao_training_ready_with_wind.csv"):
    ee.Initialize(project="swarmify-16a5a")
    print("Extracting wind U and V vectors via Google Earth Engine...")
    
    if os.path.exists(output_file):
        work = pd.read_csv(output_file)
        print(f"Loaded existing work file with {len(work)} rows")
    else:
        work = df.copy()
        work["wind_u_14d"] = np.nan
        work["wind_v_14d"] = np.nan
        
    work["Date"] = pd.to_datetime(work["Date"], utc=True)
    work["date_millis"] = work["Date"].astype("int64") // 10**6
    
    BATCH_SIZE = 1000
    GETINFO_TIMEOUT = 180
    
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
                ee.Geometry.Point([float(row.Longitude), float(row.Latitude)]),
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
                print(f"Timeout on batch {b}, attempt {attempt}")
                time.sleep(2 ** (attempt + 1))
            except Exception as e:
                if attempt < 3:
                    time.sleep(2 ** (attempt + 1))
                else:
                    print(f"Error on batch {b}: {e}")

        if result is None:
            print(f"Failed to fetch batch {b}")
            continue

        for feat in result["features"]:
            props = feat["properties"]
            idx = props["idx"]
            work.at[idx, "wind_u_14d"] = props.get("wind_u_14d")
            work.at[idx, "wind_v_14d"] = props.get("wind_v_14d")

        if (b + 1) % 5 == 0:
            work.drop(columns=["date_millis"], errors="ignore").to_csv(output_file, index=False)

    work = work.drop(columns=["date_millis"], errors="ignore")
    work.to_csv(output_file, index=False)
    print("Completed.")
    return work

if __name__ == "__main__":
    df = build_dataset()
    get_wind_uv_ee(df)
