"""
05b_extract_neg_features.py
───────────────────────────
Re-extracts features for negative tiles using the SAME pipeline as the
positive tiles:
  Step A: base features (precip, soil, NDVI, LST, wind) via one batched GEE call
  Step B: 10-year CHIRPS+MODIS climatology means for anomaly computation

The original 05_false_positive_test.py extraction had a bug: it tried
to compute anomalies inline with a 1-year-prior baseline, and the IMERG
precipitation dataset returned nulls for many tiles. This script uses the
identical method as 02_production_evaluation.py + 03b_add_anomalies.py.
"""

import ee
import pandas as pd
import numpy as np
import time
import threading
import os
from tqdm.auto import tqdm

# ─────────────────────────────────────────────────────────────────────────────
BATCH_SIZE     = 200
GETINFO_TIMEOUT = 180
OUTPUT         = "data/neg_2026_features.csv"
INPUT          = "data/neg_2026_tiles_raw.csv"   # We'll create this from cached data

# ─────────────────────────────────────────────────────────────────────────────
# GEE helpers (identical to production pipeline)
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

def _getinfo_with_timeout(fc, timeout):
    result, error = [None], [None]
    def _worker():
        try:    result[0] = fc.getInfo()
        except Exception as e: error[0] = e
    t = threading.Thread(target=_worker, daemon=True)
    t.start(); t.join(timeout=timeout)
    if t.is_alive(): raise TimeoutError(f"hung {timeout}s")
    if error[0]:     raise error[0]
    return result[0]


# ─────────────────────────────────────────────────────────────────────────────
# Step A: base features (precip, soil, NDVI, LST, wind)
# ─────────────────────────────────────────────────────────────────────────────

def extract_base_features(work):
    """Same logic as 02_production_evaluation.py + run_production_test.py"""
    print("[A] Extracting base satellite features …")

    def _ee_extract(feature):
        date   = ee.Date(feature.get("date_millis"))
        geom   = feature.geometry()
        breed_s = date.advance(-90,  "day")
        breed_e = date.advance(-60,  "day")
        attr_s  = date.advance(-14,  "day")

        precip_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V06") \
            .filterDate(breed_s, breed_e).select("precipitationCal")
        soil_col   = ee.ImageCollection("NASA/GLDAS/V021/NOAH/G025/T3H") \
            .filterDate(breed_s, breed_e).select("SoilMoi0_10cm_inst")
        ndvi_col   = ee.ImageCollection("MODIS/061/MOD13Q1") \
            .filterDate(attr_s, date).select("NDVI")
        lst_col    = ee.ImageCollection("MODIS/061/MOD11A1") \
            .filterDate(attr_s, date).select("LST_Day_1km")
        wind_col   = ee.ImageCollection("ECMWF/ERA5_LAND/HOURLY") \
            .filterDate(attr_s, date) \
            .select(["u_component_of_wind_10m", "v_component_of_wind_10m"])

        precip_img = _safe_img(precip_col, "precipitationCal",        ee.Reducer.sum())
        soil_img   = _safe_img(soil_col,   "SoilMoi0_10cm_inst",      ee.Reducer.mean())
        ndvi_img   = _safe_img(ndvi_col,   "NDVI",                    ee.Reducer.mean())
        lst_img    = _safe_img(lst_col,    "LST_Day_1km",             ee.Reducer.mean())
        u_img      = _safe_img(wind_col,   "u_component_of_wind_10m", ee.Reducer.mean())
        v_img      = _safe_img(wind_col,   "v_component_of_wind_10m", ee.Reducer.mean())

        precip_val = precip_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("precipitationCal")
        soil_val   = soil_img.reduceRegion(ee.Reducer.first(), geom, 27830).get("SoilMoi0_10cm_inst")
        ndvi_raw   = ndvi_img.reduceRegion(ee.Reducer.first(), geom, 250).get("NDVI")
        lst_raw    = lst_img.reduceRegion(ee.Reducer.first(), geom, 1000).get("LST_Day_1km")
        u_val      = u_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("u_component_of_wind_10m")
        v_val      = v_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("v_component_of_wind_10m")

        ndvi_sc = ee.Algorithms.If(ndvi_raw, ee.Number(ndvi_raw).multiply(0.0001), None)
        lst_c   = ee.Algorithms.If(lst_raw,  ee.Number(lst_raw).multiply(0.02).subtract(273.15), None)

        return feature.set({
            "precip_90_60d":        precip_val,
            "soil_moisture_90_60d": soil_val,
            "ndvi_14d":             ndvi_sc,
            "lst_14d_celsius":      lst_c,
            "wind_u_14d":           u_val,
            "wind_v_14d":           v_val,
        })

    n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE
    for b in tqdm(range(n_batches), desc="Base features"):
        chunk = work.iloc[b * BATCH_SIZE : (b + 1) * BATCH_SIZE]

        # Skip if all base features already populated
        if chunk[["precip_90_60d", "wind_u_14d"]].notna().all(axis=None):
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
                result = _getinfo_with_timeout(fc, GETINFO_TIMEOUT)
                break
            except TimeoutError:
                print(f"  Timeout batch {b}, attempt {attempt}")
                time.sleep(2 ** (attempt + 1))
            except Exception as e:
                if attempt < 3: time.sleep(2 ** (attempt + 1))
                else: print(f"  Failed batch {b}: {e}")

        if result is None:
            continue

        for feat in result["features"]:
            p = feat["properties"]
            idx = p["idx"]
            for col in ["precip_90_60d", "soil_moisture_90_60d",
                        "ndvi_14d", "lst_14d_celsius",
                        "wind_u_14d", "wind_v_14d"]:
                work.at[idx, col] = p.get(col)

        if (b + 1) % 5 == 0:
            work.drop(columns=["date_millis"], errors="ignore").to_csv(OUTPUT, index=False)

    return work


# ─────────────────────────────────────────────────────────────────────────────
# Step B: 10-year CHIRPS + MODIS climatology (identical to 03b_add_anomalies.py)
# ─────────────────────────────────────────────────────────────────────────────

def build_climatology():
    start_year, end_year = 2010, 2020

    def compute_month_mean(m):
        m = ee.Number(m)
        lst_col = ee.ImageCollection("MODIS/061/MOD11A1") \
            .filter(ee.Filter.calendarRange(start_year, end_year, 'year')) \
            .filter(ee.Filter.calendarRange(m, m, 'month')) \
            .select("LST_Day_1km")
        lst_mean_celsius = lst_col.mean().multiply(0.02).subtract(273.15).rename('lst_mean')

        precip_col = ee.ImageCollection("UCSB-CHG/CHIRPS/DAILY") \
            .filter(ee.Filter.calendarRange(start_year, end_year, 'year')) \
            .filter(ee.Filter.calendarRange(m, m, 'month'))
        precip_mean = precip_col.mean().multiply(30).rename('precip_mean')

        return lst_mean_celsius.addBands(precip_mean).set('month', m)

    months = ee.List.sequence(1, 12)
    return ee.ImageCollection.fromImages(months.map(compute_month_mean))


def extract_climatology(work, climatology_ic):
    print("[B] Extracting 10-year climatology means …")

    def _ee_extract_clim(feature):
        geom  = feature.geometry()
        month = ee.Number(feature.get("month_int"))
        img   = ee.Image(climatology_ic.filter(ee.Filter.eq('month', month)).first())
        res   = img.reduceRegion(ee.Reducer.first(), geom, 1000)
        return feature.set({
            "lst_mean":    res.get("lst_mean"),
            "precip_mean": res.get("precip_mean"),
        })

    n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE
    for b in tqdm(range(n_batches), desc="Climatology"):
        chunk = work.iloc[b * BATCH_SIZE : (b + 1) * BATCH_SIZE]
        if chunk[["lst_mean", "precip_mean"]].notna().all(axis=None):
            continue

        ee_feats = [
            ee.Feature(
                ee.Geometry.Point([float(row.TileLon), float(row.TileLat)]),
                {"month_int": int(row.month_of_year), "idx": int(idx)},
            )
            for idx, row in chunk.iterrows()
        ]
        fc = ee.FeatureCollection(ee_feats).map(_ee_extract_clim)

        result = None
        for attempt in range(4):
            try:
                result = _getinfo_with_timeout(fc, GETINFO_TIMEOUT)
                break
            except TimeoutError:
                time.sleep(2 ** (attempt + 1))
            except Exception as e:
                if attempt < 3: time.sleep(2 ** (attempt + 1))
                else: print(f"  Clim batch {b} failed: {e}")

        if result is None:
            continue

        for feat in result["features"]:
            p = feat["properties"]
            idx = p["idx"]
            work.at[idx, "lst_mean"]    = p.get("lst_mean")
            work.at[idx, "precip_mean"] = p.get("precip_mean")

        if (b + 1) % 5 == 0:
            work.drop(columns=["date_millis"], errors="ignore").to_csv(OUTPUT, index=False)

    return work


# ─────────────────────────────────────────────────────────────────────────────
# Main
# ─────────────────────────────────────────────────────────────────────────────

def main():
    ee.Initialize(project="swarmify-16a5a")

    # Load the existing tiles (already have TileLat/TileLon/Date/locust_present)
    if os.path.exists(OUTPUT):
        work = pd.read_csv(OUTPUT)
        print(f"Resuming from {OUTPUT} ({len(work)} rows)")
    else:
        print(f"ERROR: {OUTPUT} not found. Run 05_false_positive_test.py first to create tile list.")
        return

    work["Date"] = pd.to_datetime(work["Date"], utc=True)
    work["date_millis"] = work["Date"].astype("int64") // 10**6
    work["month_of_year"] = work["Date"].dt.month.astype(float)

    # Reset the feature columns that were 100% NaN
    nan_pct = work["precip_90_60d"].isna().mean()
    if nan_pct > 0.9:
        print(f"precip_90_60d is {nan_pct*100:.0f}% NaN — resetting base features for re-extraction")
        for col in ["precip_90_60d", "soil_moisture_90_60d", "ndvi_14d",
                    "lst_14d_celsius", "wind_u_14d", "wind_v_14d"]:
            work[col] = np.nan

    # Reset climatology columns
    nan_pct_p = work["precip_mean"].isna().mean()
    if nan_pct_p > 0.9:
        print(f"precip_mean is {nan_pct_p*100:.0f}% NaN — resetting climatology for re-extraction")
        work["lst_mean"] = np.nan
        work["precip_mean"] = np.nan

    # Step A: base features
    work = extract_base_features(work)

    # Step B: climatology
    climatology_ic = build_climatology()
    work = extract_climatology(work, climatology_ic)

    # Step C: compute anomalies
    print("[C] Computing anomalies …")
    mask_lst = work["lst_14d_celsius"].notna() & work["lst_mean"].notna()
    work.loc[mask_lst, "lst_anomaly_celsius"] = (
        work.loc[mask_lst, "lst_14d_celsius"] - work.loc[mask_lst, "lst_mean"]
    )
    mask_prcp = work["precip_90_60d"].notna() & work["precip_mean"].notna()
    work.loc[mask_prcp, "precip_anomaly_mm"] = (
        work.loc[mask_prcp, "precip_90_60d"] - work.loc[mask_prcp, "precip_mean"]
    )

    # Save final
    work = work.drop(columns=["date_millis"], errors="ignore")
    work.to_csv(OUTPUT, index=False)

    # Report
    print(f"\nFinal negative features saved to {OUTPUT}")
    print(f"Total rows: {len(work)}")
    print("\nNaN counts:")
    print(work.isnull().sum())
    key_cols = ['precip_anomaly_mm', 'soil_moisture_90_60d', 'ndvi_14d',
                'lst_anomaly_celsius', 'wind_u_14d', 'wind_v_14d']
    valid = work.dropna(subset=key_cols)
    print(f"\nRows with complete features: {len(valid)} / {len(work)} ({len(valid)/len(work)*100:.1f}%)")


if __name__ == "__main__":
    main()
