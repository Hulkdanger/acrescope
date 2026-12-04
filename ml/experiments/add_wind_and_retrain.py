import pandas as pd
import numpy as np
import ee
from datetime import timedelta
import time
import threading
from tqdm.auto import tqdm
from autogluon.tabular import TabularPredictor

def main():
    ee.Initialize(project="swarmify-16a5a")

    df = pd.read_csv("data/acrescope_training_data.csv")
    df["Date"] = pd.to_datetime(df["Date"], utc=True)
    print(f"Loaded {len(df)} rows from acrescope_training_data.csv")
    
    # Check if we already extracted wind to avoid re-running if script fails
    if "wind_speed_14d" not in df.columns:
        df["wind_speed_14d"] = np.nan
        df["wind_direction_14d"] = np.nan

    work = df.copy()
    work["date_millis"] = work["Date"].astype("int64") // 10**6
    
    BATCH_SIZE = 500
    GETINFO_TIMEOUT = 120
    COOLDOWN = 1.0

    def _safe_img(collection, band, reducer):
        fallback = ee.Image.constant(0).rename(band).selfMask()
        return ee.Image(
            ee.Algorithms.If(collection.size().gt(0), collection.select(band).reduce(reducer).rename(band), fallback)
        )

    def _ee_extract_wind(feature):
        date = ee.Date(feature.get("date_millis"))
        geom = feature.geometry()
        attr_start = date.advance(-14, "day")

        # ERA5 Hourly or Daily
        era5_col = ee.ImageCollection("ECMWF/ERA5_LAND/HOURLY").filterDate(attr_start, date).select(["u_component_of_wind_10m", "v_component_of_wind_10m"])
        
        # Calculate wind speed and direction
        def add_wind_bands(image):
            u = image.select("u_component_of_wind_10m")
            v = image.select("v_component_of_wind_10m")
            ws = u.pow(2).add(v.pow(2)).sqrt().rename("wind_speed")
            # atan2(u, v) in degrees
            wd = u.atan2(v).multiply(180 / np.pi).rename("wind_direction")
            return image.addBands([ws, wd])
        
        era5_col = era5_col.map(add_wind_bands)
        
        ws_img = _safe_img(era5_col, "wind_speed", ee.Reducer.mean())
        wd_img = _safe_img(era5_col, "wind_direction", ee.Reducer.mean())

        ws_val = ws_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("wind_speed")
        wd_val = wd_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("wind_direction")

        return feature.set({
            "wind_speed_14d": ws_val,
            "wind_direction_14d": wd_val,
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

    # Batch extraction
    n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE
    errors = []

    for b in tqdm(range(n_batches), desc="Batches"):
        chunk = work.iloc[b * BATCH_SIZE : (b + 1) * BATCH_SIZE]
        
        # skip if already done
        if chunk[["wind_speed_14d"]].notna().all(axis=None):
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
                time.sleep(2 ** (attempt + 1))
            except Exception as e:
                if attempt < 3:
                    time.sleep(2 ** (attempt + 1))
                else:
                    errors.append((b, str(e)))

        if result is None:
            continue

        for feat in result["features"]:
            props = feat["properties"]
            idx = props["idx"]
            work.at[idx, "wind_speed_14d"] = props.get("wind_speed_14d")
            work.at[idx, "wind_direction_14d"] = props.get("wind_direction_14d")

        if (b + 1) % 5 == 0:
            work.drop(columns=["date_millis"]).to_csv("data/acrescope_training_data_with_wind.csv", index=False)

        time.sleep(COOLDOWN)

    work = work.drop(columns=["date_millis"])
    work.to_csv("data/acrescope_training_data_with_wind.csv", index=False)
    print("Saved acrescope_training_data_with_wind.csv")
    
    # ── AutoGluon Training ──
    print("\nStarting AutoGluon Training with Class Weights")
    df_train = pd.read_csv("data/acrescope_training_data_with_wind.csv")
    df_train = df_train.dropna(subset=["wind_speed_14d", "wind_direction_14d", "precip_90_60d", "soil_moisture_90_60d", "ndvi_14d", "lst_14d_celsius"])
    
    # Add sample_weight
    # 4:1 ratio -> weight=4 for positive (locust_present=1), 1 for negative
    df_train["sample_weight"] = np.where(df_train["locust_present"] == 1, 4.0, 1.0)
    
    leak_cols = ["Latitude", "Longitude", "Date"]
    df_train = df_train.drop(columns=leak_cols)
    
    label = "locust_present"
    
    predictor = TabularPredictor(
        label=label, 
        eval_metric="roc_auc",
        sample_weight="sample_weight"
    )

    predictor.fit(
        train_data=df_train,
        time_limit=600,
        presets="best_quality",
        excluded_model_types=["NN_TORCH", "FASTAI"],
        ag_args_fit={"num_gpus": 0},
        ag_args_ensemble={"fold_fitting_strategy": "sequential_local"},
    )

    print("\n" + "=" * 70)
    print("MODEL LEADERBOARD")
    print("=" * 70)
    leaderboard = predictor.leaderboard(silent=True)
    print(leaderboard.to_string())

if __name__ == "__main__":
    main()
