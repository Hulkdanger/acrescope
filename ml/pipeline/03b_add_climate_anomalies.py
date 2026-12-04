import ee
import pandas as pd
import numpy as np
import time
import threading
from tqdm.auto import tqdm
import os

def process_anomalies(input_file="data/fao_training_ready_with_wind.csv", output_file="data/fao_training_ready_with_anomalies.csv"):
    print("Initializing Google Earth Engine...")
    ee.Initialize(project="swarmify-16a5a")
    
    if os.path.exists(output_file):
        work = pd.read_csv(output_file)
        print(f"Loaded existing work file with {len(work)} rows")
    else:
        work = pd.read_csv(input_file)
        work["lst_mean"] = np.nan
        work["precip_mean"] = np.nan
        
    # Build the 12-month climatology ONCE
    def build_climatology():
        start_year = 2010
        end_year = 2020
        
        def compute_month_mean(m):
            m = ee.Number(m)
            
            # MODIS LST (1km)
            lst_col = ee.ImageCollection("MODIS/061/MOD11A1") \
                .filter(ee.Filter.calendarRange(start_year, end_year, 'year')) \
                .filter(ee.Filter.calendarRange(m, m, 'month')) \
                .select("LST_Day_1km")
                
            lst_mean_raw = lst_col.mean()
            # Convert MODIS raw to Celsius: raw * 0.02 - 273.15
            lst_mean_celsius = lst_mean_raw.multiply(0.02).subtract(273.15).rename('lst_mean')
            
            # CHIRPS Precip (daily mean * 30 to match the 30-day sum feature precip_90_60d)
            precip_col = ee.ImageCollection("UCSB-CHG/CHIRPS/DAILY") \
                .filter(ee.Filter.calendarRange(start_year, end_year, 'year')) \
                .filter(ee.Filter.calendarRange(m, m, 'month'))
                
            precip_daily_mean = precip_col.mean()
            precip_mean = precip_daily_mean.multiply(30).rename('precip_mean')
            
            return lst_mean_celsius.addBands(precip_mean).set('month', m)
            
        months = ee.List.sequence(1, 12)
        return ee.ImageCollection.fromImages(months.map(compute_month_mean))

    climatology_ic = build_climatology()

    def _ee_extract_climatology(feature):
        geom = feature.geometry()
        month = ee.Number(feature.get("month_int"))
        
        # Get the climatology image for this specific month
        climate_img = ee.Image(climatology_ic.filter(ee.Filter.eq('month', month)).first())
        
        # Reduce at the point
        res = climate_img.reduceRegion(
            reducer=ee.Reducer.first(),
            geometry=geom,
            scale=1000
        )
        
        return feature.set({
            "lst_mean": res.get("lst_mean"),
            "precip_mean": res.get("precip_mean"),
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

    BATCH_SIZE = 200 # Smaller batch size because we are aggregating historical data
    GETINFO_TIMEOUT = 180
    n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE

    print("Extracting 10-year Climatology Means via Google Earth Engine...")
    for b in tqdm(range(n_batches), desc="Batches"):
        chunk = work.iloc[b * BATCH_SIZE : (b + 1) * BATCH_SIZE]
        
        # Skip if already extracted
        if chunk[["lst_mean", "precip_mean"]].notna().all(axis=None):
            continue

        ee_features = []
        for idx, row in chunk.iterrows():
            month_int = int(row.month_of_year)
            ee_features.append(
                ee.Feature(
                    ee.Geometry.Point([float(row.Longitude), float(row.Latitude)]),
                    {"month_int": month_int, "idx": int(idx)}
                )
            )
            
        fc = ee.FeatureCollection(ee_features).map(_ee_extract_climatology)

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
            work.at[idx, "lst_mean"] = props.get("lst_mean")
            work.at[idx, "precip_mean"] = props.get("precip_mean")

        if (b + 1) % 5 == 0:
            # Safely compute anomalies for the subset that has means
            mask = work["lst_mean"].notna() & work["lst_14d_celsius"].notna()
            work.loc[mask, "lst_anomaly_celsius"] = work.loc[mask, "lst_14d_celsius"] - work.loc[mask, "lst_mean"]
            
            mask2 = work["precip_mean"].notna() & work["precip_90_60d"].notna()
            work.loc[mask2, "precip_anomaly_mm"] = work.loc[mask2, "precip_90_60d"] - work.loc[mask2, "precip_mean"]
            
            work.to_csv(output_file, index=False)

    print("Finalizing anomalies...")
    # Final anomaly computation
    work["lst_anomaly_celsius"] = work["lst_14d_celsius"] - work["lst_mean"]
    work["precip_anomaly_mm"] = work["precip_90_60d"] - work["precip_mean"]
    work.to_csv(output_file, index=False)
    print(f"Completed! Dataset saved to {output_file}")

if __name__ == "__main__":
    process_anomalies()
