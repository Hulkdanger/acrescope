#!/usr/bin/env python
# coding: utf-8

# In[ ]:


# ── Cell 0: EE Auth & Connection Test ────────────────────────────────
import ee

ee.Authenticate()
ee.Initialize(project="swarmify-16a5a")

# Quick connection test: MODIS NDVI
collection = (
    ee.ImageCollection("MODIS/061/MOD13Q1")
    .filterDate("2023-01-01", "2023-01-17")
    .select("NDVI")
)

first_image = collection.first()
info = first_image.getInfo()

print("Connection successful!\n")
print(f"Image ID : {info['id']}")
print(f"Type     : {info['type']}")
print(f"Bands    : {[b['id'] for b in info['bands']]}")
print(f"CRS      : {info['bands'][0]['crs']}")
print(f"Properties:")
for key in sorted(info["properties"]):
    print(f"  {key}: {info['properties'][key]}")


# In[ ]:


# ── Cell 1: Load Data & Define Extraction Functions ──────────────────
import pandas as pd
import numpy as np
from datetime import timedelta

# ── Load FAO RAMSES positives (produced by Cell 14) ──────────────────
DATA_PATH = "data/fao_ramses_positives.csv"
df = pd.read_csv(DATA_PATH)
df["Date"] = pd.to_datetime(df["Date"], utc=True, format="mixed", errors="coerce")


# ═══════════════════════════════════════════════════════════════════════
#  BREEDING WINDOW  —  90 to 60 days prior to observation
#  Captures conditions that enabled egg-laying & hopper development.
# ═══════════════════════════════════════════════════════════════════════

def get_precip_breeding(row):
    """Sum GPM/IMERG precipitationCal 90-60 days before observation."""
    lat, lon, date = row["Latitude"], row["Longitude"], row["Date"]
    if pd.isna(lat) or pd.isna(lon) or pd.isna(date):
        return None
    point = ee.Geometry.Point([float(lon), float(lat)])
    start_date = (date - timedelta(days=90)).strftime("%Y-%m-%d")
    end_date   = (date - timedelta(days=60)).strftime("%Y-%m-%d")
    collection = (
        ee.ImageCollection("NASA/GPM_L3/IMERG_V06")
        .filterDate(start_date, end_date)
        .select("precipitationCal")
    )
    if collection.size().getInfo() == 0:
        return None
    summed = collection.sum()
    result = summed.reduceRegion(
        reducer=ee.Reducer.first(), geometry=point, scale=11132,
    ).get("precipitationCal")
    return result.getInfo()


def get_soil_moisture_breeding(row):
    """Mean GLDAS SoilMoi0_10cm_inst 90-60 days before observation."""
    lat, lon, date = row["Latitude"], row["Longitude"], row["Date"]
    if pd.isna(lat) or pd.isna(lon) or pd.isna(date):
        return None
    point = ee.Geometry.Point([float(lon), float(lat)])
    start_date = (date - timedelta(days=90)).strftime("%Y-%m-%d")
    end_date   = (date - timedelta(days=60)).strftime("%Y-%m-%d")
    collection = (
        ee.ImageCollection("NASA/GLDAS/V021/NOAH/G025/T3H")
        .filterDate(start_date, end_date)
        .select("SoilMoi0_10cm_inst")
    )
    if collection.size().getInfo() == 0:
        return None
    avg_image = collection.mean()
    result = avg_image.reduceRegion(
        reducer=ee.Reducer.first(), geometry=point, scale=27830,
    ).get("SoilMoi0_10cm_inst")
    return result.getInfo()


# ═══════════════════════════════════════════════════════════════════════
#  ATTRACTION WINDOW  —  14 days prior to observation
#  Captures current vegetation / thermal state that attracts swarms.
# ═══════════════════════════════════════════════════════════════════════

def get_ndvi_attraction(row):
    """Mean MODIS NDVI over the 14 days preceding observation."""
    lat, lon, date = row["Latitude"], row["Longitude"], row["Date"]
    if pd.isna(lat) or pd.isna(lon) or pd.isna(date):
        return None
    point = ee.Geometry.Point([float(lon), float(lat)])
    start_date = (date - timedelta(days=14)).strftime("%Y-%m-%d")
    end_date   = date.strftime("%Y-%m-%d")
    collection = (
        ee.ImageCollection("MODIS/061/MOD13Q1")
        .filterDate(start_date, end_date)
        .filterBounds(point)
        .select("NDVI")
    )
    if collection.size().getInfo() == 0:
        return None
    avg_image = collection.mean()
    result = avg_image.reduceRegion(
        reducer=ee.Reducer.first(), geometry=point, scale=250,
    ).get("NDVI")
    value = result.getInfo()
    if value is None:
        return None
    return value * 0.0001


def get_lst_attraction(row):
    """Mean MODIS LST_Day_1km over the 14 days preceding observation, in Celsius."""
    lat, lon, date = row["Latitude"], row["Longitude"], row["Date"]
    if pd.isna(lat) or pd.isna(lon) or pd.isna(date):
        return None
    point = ee.Geometry.Point([float(lon), float(lat)])
    start_date = (date - timedelta(days=14)).strftime("%Y-%m-%d")
    end_date   = date.strftime("%Y-%m-%d")
    collection = (
        ee.ImageCollection("MODIS/061/MOD11A1")
        .filterDate(start_date, end_date)
        .select("LST_Day_1km")
    )
    if collection.size().getInfo() == 0:
        return None
    avg_image = collection.mean()
    result = avg_image.reduceRegion(
        reducer=ee.Reducer.first(), geometry=point, scale=1000,
    ).get("LST_Day_1km")
    value = result.getInfo()
    if value is None:
        return None
    return value * 0.02 - 273.15


# ── Column-name registry (used by all extraction cells) ─────────────
FEATURE_SPEC = [
    (get_precip_breeding,        "precip_90_60d",        "Precipitation (Breeding 90-60d)"),
    (get_soil_moisture_breeding,  "soil_moisture_90_60d", "Soil Moisture (Breeding 90-60d)"),
    (get_ndvi_attraction,        "ndvi_14d",             "NDVI (Attraction 14d)"),
    (get_lst_attraction,         "lst_14d_celsius",      "LST (Attraction 14d)"),
]
FEATURE_COLS = [col for _, col, _ in FEATURE_SPEC]

print(f"Loaded {len(df)} rows  |  Date range: {df['Date'].min()} -> {df['Date'].max()}")
print(f"\nExtraction functions defined:")
print(f"  Breeding  Window (90->60 d prior):  get_precip_breeding, get_soil_moisture_breeding")
print(f"  Attraction Window (14 d prior):     get_ndvi_attraction, get_lst_attraction")
print(f"\nTarget columns: {FEATURE_COLS}")


# In[8]:


# ── Cell 2: Install Dependencies ─────────────────────────────────────
get_ipython().system('pip install -q tqdm')


# In[13]:


# ── Cell 3: Extract All Features — Server-Side Batch (POSITIVES) ─────
# Instead of one getInfo() per row (~144k calls), this maps all 4
# extractions over batches of BATCH_SIZE points server-side and calls
# getInfo() once per batch.  ~600x fewer API calls, no rate-limiting.

import os
import time as _time
import threading
from datetime import datetime as _dt
from tqdm.auto import tqdm

BATCH_SIZE       = 200
BACKUP_PATH      = "data/fao_positives_extraction_backup.csv"
FINAL_PATH       = "data/fao_positives_features.csv"
GETINFO_TIMEOUT  = 120   # kill a hung getInfo() after this many seconds
COOLDOWN         = 1.0   # sleep between batches to avoid GEE throttling

# ── Server-side extraction function (runs on GEE, not locally) ───────

def _safe_img(collection, band, reducer):
    """Return reduced image or a masked fallback so the band key always exists."""
    fallback = ee.Image.constant(0).rename(band).selfMask()
    return ee.Image(
        ee.Algorithms.If(collection.size().gt(0), collection.reduce(reducer).rename(band), fallback)
    )

def _ee_extract_all(feature):
    """Compute all 4 satellite features for a single point, server-side."""
    date = ee.Date(feature.get("date_millis"))
    geom = feature.geometry()

    breed_start = date.advance(-90, "day")
    breed_end   = date.advance(-60, "day")
    attr_start  = date.advance(-14, "day")

    precip_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V06").filterDate(breed_start, breed_end).select("precipitationCal")
    soil_col   = ee.ImageCollection("NASA/GLDAS/V021/NOAH/G025/T3H").filterDate(breed_start, breed_end).select("SoilMoi0_10cm_inst")
    ndvi_col   = ee.ImageCollection("MODIS/061/MOD13Q1").filterDate(attr_start, date).select("NDVI")
    lst_col    = ee.ImageCollection("MODIS/061/MOD11A1").filterDate(attr_start, date).select("LST_Day_1km")

    precip_img = _safe_img(precip_col, "precipitationCal", ee.Reducer.sum())
    soil_img   = _safe_img(soil_col,   "SoilMoi0_10cm_inst", ee.Reducer.mean())
    ndvi_img   = _safe_img(ndvi_col,   "NDVI", ee.Reducer.mean())
    lst_img    = _safe_img(lst_col,    "LST_Day_1km", ee.Reducer.mean())

    precip_val = precip_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("precipitationCal")
    soil_val   = soil_img.reduceRegion(ee.Reducer.first(), geom, 27830).get("SoilMoi0_10cm_inst")
    ndvi_raw   = ndvi_img.reduceRegion(ee.Reducer.first(), geom, 250).get("NDVI")
    lst_raw    = lst_img.reduceRegion(ee.Reducer.first(), geom, 1000).get("LST_Day_1km")

    ndvi_scaled = ee.Algorithms.If(ndvi_raw, ee.Number(ndvi_raw).multiply(0.0001), None)
    lst_celsius = ee.Algorithms.If(lst_raw,  ee.Number(lst_raw).multiply(0.02).subtract(273.15), None)

    return feature.set({
        "precip_90_60d":        precip_val,
        "soil_moisture_90_60d": soil_val,
        "ndvi_14d":             ndvi_scaled,
        "lst_14d_celsius":      lst_celsius,
    })

def _getinfo_with_timeout(fc, timeout):
    """Run fc.getInfo() in a daemon thread; raise TimeoutError if it hangs."""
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

# ── Build ee.Features from DataFrame (drop rows with missing coords/dates)
work = df.dropna(subset=["Latitude", "Longitude", "Date"]).copy()
work["date_millis"] = work["Date"].astype("int64") // 10**6
print(f"Rows to extract: {len(work)}")

# ── Pre-allocate result columns ──────────────────────────────────────
for col in FEATURE_COLS:
    if col not in work.columns:
        work[col] = np.nan

# ── Resume from backup if it exists ──────────────────────────────────
if os.path.exists(BACKUP_PATH):
    prev = pd.read_csv(BACKUP_PATH)
    if len(prev) == len(work):
        for col in FEATURE_COLS:
            if col in prev.columns:
                mask = work[col].isna() & prev[col].notna()
                work.loc[mask, col] = prev.loc[mask, col]
    already = work[FEATURE_COLS].notna().all(axis=1).sum()
    print(f"Resumed from {BACKUP_PATH}: {already}/{len(work)} rows already complete")

# ── Batch loop ───────────────────────────────────────────────────────
n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE
errors = []
skipped = 0

for b in tqdm(range(n_batches), desc="Batches"):
    chunk = work.iloc[b * BATCH_SIZE : (b + 1) * BATCH_SIZE]

    if chunk[FEATURE_COLS].notna().all(axis=None):
        skipped += 1
        continue

    ee_features = [
        ee.Feature(
            ee.Geometry.Point([float(row.Longitude), float(row.Latitude)]),
            {"date_millis": int(row.date_millis), "idx": int(idx)},
        )
        for idx, row in chunk.iterrows()
    ]
    fc = ee.FeatureCollection(ee_features).map(_ee_extract_all)

    result = None
    for attempt in range(4):
        try:
            result = _getinfo_with_timeout(fc, GETINFO_TIMEOUT)
            break
        except TimeoutError:
            wait = 2 ** (attempt + 1)
            tqdm.write(f"  [{_dt.now():%H:%M:%S}] Batch {b}: TIMEOUT ({GETINFO_TIMEOUT}s), retry {attempt+1} in {wait}s")
            _time.sleep(wait)
        except Exception as e:
            if attempt < 3:
                wait = 2 ** (attempt + 1)
                tqdm.write(f"  [{_dt.now():%H:%M:%S}] Batch {b}: retry {attempt+1} in {wait}s — {e}")
                _time.sleep(wait)
            else:
                tqdm.write(f"  [{_dt.now():%H:%M:%S}] Batch {b}: FAILED after 4 attempts — {e}")
                errors.append((b, str(e)))

    if result is None:
        continue

    for feat in result["features"]:
        props = feat["properties"]
        idx = props["idx"]
        work.at[idx, "precip_90_60d"]        = props.get("precip_90_60d")
        work.at[idx, "soil_moisture_90_60d"]  = props.get("soil_moisture_90_60d")
        work.at[idx, "ndvi_14d"]              = props.get("ndvi_14d")
        work.at[idx, "lst_14d_celsius"]       = props.get("lst_14d_celsius")

    if (b + 1) % 10 == 0:
        work.to_csv(BACKUP_PATH, index=False)
        tqdm.write(f"  [{_dt.now():%H:%M:%S}] Backup saved — {(b+1)*BATCH_SIZE}/{len(work)} done")

    _time.sleep(COOLDOWN)

if skipped:
    print(f"Skipped {skipped} already-complete batches (resumed from backup)")

# ── Final save ───────────────────────────────────────────────────────
work.to_csv(FINAL_PATH, index=False)
df = work

print("\n" + "=" * 60)
print(f"ALL DONE — saved {FINAL_PATH}")
print("=" * 60)
print(f"  Rows: {len(df)}")
for col in FEATURE_COLS:
    valid = df[col].notna().sum()
    print(f"  {col:30s}: {valid}/{len(df)} valid  ({df[col].isna().sum()} NaN)")
print(f"\n  Failed batches: {len(errors)}")
df[["Latitude", "Longitude", "Date"] + FEATURE_COLS].head(10)


# In[ ]:


# ── Cell 4: SKIP — Superseded by Cell 3 ──────────────────────────────
pass


# In[1]:


# ── Cell 5: SKIP — Superseded by Cell 3 ──────────────────────────────
pass


# In[ ]:


# ── Cell 6: SKIP — Superseded by Cell 3 ──────────────────────────────
pass


# In[ ]:


# ── Cell 7: SKIP — Generate Random Negatives (replaced by Cell 10) ──
import pandas as pd
import numpy as np

df = pd.read_csv("data/locust_final_dataset.csv")
df["locust_present"] = 1

df["Date"] = pd.to_datetime(df["Date"], utc=True)

lat_min, lat_max = df["Latitude"].min(), df["Latitude"].max()
lon_min, lon_max = df["Longitude"].min(), df["Longitude"].max()
date_min, date_max = df["Date"].min(), df["Date"].max()

print(f"Latitude  range: {lat_min:.4f} to {lat_max:.4f}")
print(f"Longitude range: {lon_min:.4f} to {lon_max:.4f}")
print(f"Date      range: {date_min} to {date_max}")

n = len(df)
rng = np.random.default_rng(seed=42)

rand_lats = rng.uniform(lat_min, lat_max, size=n)
rand_lons = rng.uniform(lon_min, lon_max, size=n)

date_range_seconds = int((date_max - date_min).total_seconds())
rand_offsets = rng.integers(0, date_range_seconds, size=n)
rand_dates = pd.to_datetime(
    [date_min + pd.Timedelta(seconds=int(s)) for s in rand_offsets], utc=True
)

neg_df = pd.DataFrame({
    "Latitude": rand_lats,
    "Longitude": rand_lons,
    "Date": rand_dates,
    "locust_present": 0,
})

neg_df.to_csv("data/locust_negatives_raw.csv", index=False)

print(f"\nPositive samples: {n}")
print(f"Negative samples: {len(neg_df)}")
print(f"\nSaved locust_negatives_raw.csv")
neg_df.head()


# In[ ]:


# ── Cell 8: SKIP — Extract Features for Raw Negatives (replaced by Cell 11)
import ee
import pandas as pd
import numpy as np
from datetime import timedelta
from concurrent.futures import ThreadPoolExecutor, as_completed
from tqdm.auto import tqdm
import threading

ee.Initialize(project="swarmify-16a5a")

# ── Config ────────────────────────────────────────────────────────────
INPUT_PATH  = "data/locust_negatives_raw.csv"
BACKUP_PATH = "data/locust_negatives_backup.csv"
FINAL_PATH  = "data/locust_negatives_complete.csv"
SAVE_EVERY  = 50
MAX_WORKERS = 10

df = pd.read_csv(INPUT_PATH)
df["Date"] = pd.to_datetime(df["Date"], utc=True, format="mixed", errors="coerce")
print(f"Loaded {len(df)} negative samples from {INPUT_PATH}")
print(df[["Latitude", "Longitude", "Date"]].head())


# ═══════════════════════════════════════════════════════════════════════
#  BREEDING WINDOW — 90 to 60 days prior to observation
# ═══════════════════════════════════════════════════════════════════════

def get_precip_breeding(row):
    """Sum GPM/IMERG precipitationCal 90-60 days before observation."""
    lat, lon, date = row["Latitude"], row["Longitude"], row["Date"]
    if pd.isna(lat) or pd.isna(lon) or pd.isna(date):
        return None
    point = ee.Geometry.Point([float(lon), float(lat)])
    start_date = (date - timedelta(days=90)).strftime("%Y-%m-%d")
    end_date   = (date - timedelta(days=60)).strftime("%Y-%m-%d")
    collection = (
        ee.ImageCollection("NASA/GPM_L3/IMERG_V06")
        .filterDate(start_date, end_date)
        .select("precipitationCal")
    )
    if collection.size().getInfo() == 0:
        return None
    summed = collection.sum()
    result = summed.reduceRegion(
        reducer=ee.Reducer.first(), geometry=point, scale=11132,
    ).get("precipitationCal")
    return result.getInfo()


def get_soil_moisture_breeding(row):
    """Mean GLDAS SoilMoi0_10cm_inst 90-60 days before observation."""
    lat, lon, date = row["Latitude"], row["Longitude"], row["Date"]
    if pd.isna(lat) or pd.isna(lon) or pd.isna(date):
        return None
    point = ee.Geometry.Point([float(lon), float(lat)])
    start_date = (date - timedelta(days=90)).strftime("%Y-%m-%d")
    end_date   = (date - timedelta(days=60)).strftime("%Y-%m-%d")
    collection = (
        ee.ImageCollection("NASA/GLDAS/V021/NOAH/G025/T3H")
        .filterDate(start_date, end_date)
        .select("SoilMoi0_10cm_inst")
    )
    if collection.size().getInfo() == 0:
        return None
    avg_image = collection.mean()
    result = avg_image.reduceRegion(
        reducer=ee.Reducer.first(), geometry=point, scale=27830,
    ).get("SoilMoi0_10cm_inst")
    return result.getInfo()


# ═══════════════════════════════════════════════════════════════════════
#  ATTRACTION WINDOW — 14 days prior to observation
# ═══════════════════════════════════════════════════════════════════════

def get_ndvi_attraction(row):
    """Mean MODIS NDVI over the 14 days preceding observation."""
    lat, lon, date = row["Latitude"], row["Longitude"], row["Date"]
    if pd.isna(lat) or pd.isna(lon) or pd.isna(date):
        return None
    point = ee.Geometry.Point([float(lon), float(lat)])
    start_date = (date - timedelta(days=14)).strftime("%Y-%m-%d")
    end_date   = date.strftime("%Y-%m-%d")
    collection = (
        ee.ImageCollection("MODIS/061/MOD13Q1")
        .filterDate(start_date, end_date)
        .filterBounds(point)
        .select("NDVI")
    )
    if collection.size().getInfo() == 0:
        return None
    avg_image = collection.mean()
    result = avg_image.reduceRegion(
        reducer=ee.Reducer.first(), geometry=point, scale=250,
    ).get("NDVI")
    value = result.getInfo()
    if value is None:
        return None
    return value * 0.0001


def get_lst_attraction(row):
    """Mean MODIS LST_Day_1km over the 14 days preceding observation, in Celsius."""
    lat, lon, date = row["Latitude"], row["Longitude"], row["Date"]
    if pd.isna(lat) or pd.isna(lon) or pd.isna(date):
        return None
    point = ee.Geometry.Point([float(lon), float(lat)])
    start_date = (date - timedelta(days=14)).strftime("%Y-%m-%d")
    end_date   = date.strftime("%Y-%m-%d")
    collection = (
        ee.ImageCollection("MODIS/061/MOD11A1")
        .filterDate(start_date, end_date)
        .select("LST_Day_1km")
    )
    if collection.size().getInfo() == 0:
        return None
    avg_image = collection.mean()
    result = avg_image.reduceRegion(
        reducer=ee.Reducer.first(), geometry=point, scale=1000,
    ).get("LST_Day_1km")
    value = result.getInfo()
    if value is None:
        return None
    return value * 0.02 - 273.15


# ═══════════════════════════════════════════════════════════════════════
#  Generic parallel runner (reused for each feature)
# ═══════════════════════════════════════════════════════════════════════

def parallel_extract(df, core_fn, col_name, desc):
    """Run core_fn over every row using ThreadPoolExecutor and store in col_name."""

    def _safe(idx_row):
        idx, row = idx_row
        try:
            result = core_fn(row)
            return idx, result if result is not None else np.nan, None
        except Exception as e:
            return idx, np.nan, str(e)

    total = len(df)
    values = [np.nan] * total
    errors_log = []
    completed = 0
    lock = threading.Lock()

    tasks = [(i, df.iloc[i]) for i in range(total)]

    with ThreadPoolExecutor(max_workers=MAX_WORKERS) as executor:
        futures = {executor.submit(_safe, t): t[0] for t in tasks}

        with tqdm(total=total, desc=desc) as pbar:
            for future in as_completed(futures):
                idx, value, error = future.result()
                values[idx] = value

                if error:
                    errors_log.append((idx, error))
                    tqdm.write(f"  ⚠ Row {idx}: {error}")

                with lock:
                    completed += 1
                    pbar.update(1)

                    if completed % SAVE_EVERY == 0:
                        df[col_name] = values
                        df.to_csv(BACKUP_PATH, index=False)
                        tqdm.write(f"  💾 Backup saved — {completed}/{total} done")

    df[col_name] = values
    print(f"  ✅ {desc} complete — {len(errors_log)} errors\n")
    return errors_log


# ═══════════════════════════════════════════════════════════════════════
#  Run all four extractions sequentially
# ═══════════════════════════════════════════════════════════════════════

FEATURE_SPEC_NEG = [
    (get_precip_breeding,        "precip_90_60d",        "Precipitation (Breeding 90-60d)"),
    (get_soil_moisture_breeding,  "soil_moisture_90_60d", "Soil Moisture (Breeding 90-60d)"),
    (get_ndvi_attraction,        "ndvi_14d",             "NDVI (Attraction 14d)"),
    (get_lst_attraction,         "lst_14d_celsius",      "LST (Attraction 14d)"),
]
FEATURE_COLS_NEG = [col for _, col, _ in FEATURE_SPEC_NEG]

all_errors = {}

for i, (fn, col, label) in enumerate(FEATURE_SPEC_NEG, 1):
    print("=" * 60)
    print(f"STEP {i} / {len(FEATURE_SPEC_NEG)} - {label}")
    print("=" * 60)
    all_errors[col] = parallel_extract(df, fn, col, f"Extracting {label}")

# ── Final save ────────────────────────────────────────────────────────
df.to_csv(FINAL_PATH, index=False)

print("\n" + "=" * 60)
print(f"ALL DONE — saved {FINAL_PATH}")
print("=" * 60)
print(f"  Rows: {len(df)}")
for col in FEATURE_COLS_NEG:
    valid = df[col].notna().sum()
    print(f"  {col:30s}: {valid}/{len(df)} valid  ({df[col].isna().sum()} NaN)")

print("\nError summary:")
for key, errs in all_errors.items():
    print(f"  {key}: {len(errs)} errors")

df.head(10)


# In[2]:


# ── Cell 9: Merge FAO Positives + FAO Negatives → Training CSV ───────
import pandas as pd

SATELLITE_FEATURES = ["precip_90_60d", "soil_moisture_90_60d", "ndvi_14d", "lst_14d_celsius"]
KEEP_COLS = ["Latitude", "Longitude", "Date", "locust_present"] + SATELLITE_FEATURES

# ── Load FAO positives (with extracted satellite features) ───────────
df_pos = pd.read_csv("data/fao_positives_features.csv")
df_pos["locust_present"] = 1
df_pos = df_pos[[c for c in KEEP_COLS if c in df_pos.columns]]
df_pos["Date"] = pd.to_datetime(df_pos["Date"], utc=True, format="mixed", errors="coerce")
df_pos = df_pos.dropna(subset=SATELLITE_FEATURES)
print(f"Positives after NaN drop: {len(df_pos)}")
print(f"  Month distribution:\n{df_pos['Date'].dt.month.value_counts().sort_index().to_string()}\n")

# ── Load FAO negatives (with extracted satellite features) ───────────
df_neg = pd.read_csv("data/fao_negatives_features.csv")
df_neg["locust_present"] = 0
df_neg = df_neg[[c for c in KEEP_COLS if c in df_neg.columns]]
df_neg["Date"] = pd.to_datetime(df_neg["Date"], utc=True, format="mixed", errors="coerce")
df_neg = df_neg.dropna(subset=SATELLITE_FEATURES)
print(f"Negatives after NaN drop: {len(df_neg)}")

# ── Merge, add month_of_year feature, shuffle ────────────────────────
df = pd.concat([df_pos, df_neg], ignore_index=True)
df["month_of_year"] = df["Date"].dt.month.astype(float)
df = df.sample(frac=1, random_state=42).reset_index(drop=True)

print(f"\nFinal dataset: {len(df)} rows")
print(f"  Features: {SATELLITE_FEATURES + ['month_of_year']}")
print(f"\nlocust_present value counts:\n{df['locust_present'].value_counts()}")

df.to_csv("data/acrescope_training_data.csv", index=False)
print(f"\nSaved acrescope_training_data.csv  ({len(df)} rows)")


# In[ ]:


# ── Cell 10: Generate Locust-Belt Negative Samples ───────────────────
# Negatives are sampled WITHIN the FAO desert-locust recession/invasion
# area so the model learns "conditions are ripe" vs "conditions are not
# ripe" — not just "this place is in the locust belt vs. Scandinavia."
import numpy as np
import pandas as pd
from global_land_mask import globe

# ── FAO desert-locust belt (recession + invasion zones) ──────────────
# Each box is (lat_min, lat_max, lon_min, lon_max).
# Covers: West Africa/Sahel, North Africa, East Africa/Horn,
#         Arabian Peninsula, Middle East, Iran–Pakistan–NW India.
LOCUST_BELT = [
    ( 10, 36, -18,  20),   # West Africa & Sahel
    ( -2, 36,  20,  52),   # North & East Africa (incl. Horn)
    ( 12, 38,  32,  60),   # Arabian Peninsula & Middle East
    ( 20, 38,  55,  78),   # Iran, Pakistan, NW India
]

# Pre-compute area-weights so we sample proportionally to zone area
_areas = [
    (b[1] - b[0]) * (b[3] - b[2]) for b in LOCUST_BELT
]
ZONE_WEIGHTS = np.array(_areas) / sum(_areas)

# ── Date range (satellite era only) ─────────────────────────────────
df_pos = pd.read_csv("data/locust_final_dataset.csv")

SATELLITE_ERA_START = pd.Timestamp("2000-06-01", tz="UTC")

raw_date_min = pd.to_datetime(df_pos["Date"], utc=True).min()
raw_date_max = pd.to_datetime(df_pos["Date"], utc=True).max()
date_min = max(raw_date_min, SATELLITE_ERA_START)
date_max = raw_date_max
date_range_days = (date_max - date_min).days

print("Locust-belt zones:")
for i, (la, lx, lo, lh) in enumerate(LOCUST_BELT):
    print(f"  Zone {i}: lat [{la:+3d}, {lx:+3d}]  lon [{lo:+4d}, {lh:+3d}]"
          f"  weight={ZONE_WEIGHTS[i]:.2%}")
print(f"\nDate range: {date_min.date()} → {date_max.date()} ({date_range_days} days)")
print(f"  (clamped to satellite era — original min was {raw_date_min.date()})")

# ── Minimum-distance filter ──────────────────────────────────────────
# Reject negatives that fall within ~50 km of any positive observation
# (rough degree proxy: 0.5°) to avoid mislabelling true positives.
MIN_DEG_SEP = 0.5
pos_coords = df_pos[["Latitude", "Longitude"]].values

def too_close_to_positive(lat, lon):
    diffs = np.abs(pos_coords - [lat, lon])
    return np.any((diffs[:, 0] < MIN_DEG_SEP) & (diffs[:, 1] < MIN_DEG_SEP))

# ── Generate negatives ───────────────────────────────────────────────
# Overshoot to ~6500 so that ~5000 survive the NaN drop in Cell 9
# (the EE feature extraction in Cell 11 returns NaN for ~20% of rows).
TARGET = 6_500
rng = np.random.default_rng(seed=42)
negatives = []

while len(negatives) < TARGET:
    zone_idx = rng.choice(len(LOCUST_BELT), p=ZONE_WEIGHTS)
    la, lx, lo, lh = LOCUST_BELT[zone_idx]

    lat = rng.uniform(la, lx)
    lon = rng.uniform(lo, lh)

    if not globe.is_land(lat, lon):
        continue

    if too_close_to_positive(lat, lon):
        continue

    random_day_offset = rng.integers(0, date_range_days + 1)
    date = (date_min + pd.Timedelta(days=int(random_day_offset))).strftime("%Y-%m-%d")

    negatives.append({
        "Latitude": round(lat, 5),
        "Longitude": round(lon, 5),
        "Date": date,
        "locust_present": 0,
    })

    if len(negatives) % 1000 == 0:
        print(f"  Generated {len(negatives):,} / {TARGET:,} belt points")

df_neg = pd.DataFrame(negatives)
df_neg.to_csv("data/locust_negatives_land_only.csv", index=False)

print(f"\nDone — saved locust_negatives_land_only.csv ({len(df_neg)} rows)")
df_neg.head(10)


# In[ ]:


# ── Cell 11: Extract All Features — Server-Side Batch (NEGATIVES) ────
# Same batched approach as Cell 3 but for negatives.
# 123k negatives is overkill — subsample to NEG_SAMPLE for speed.
# A 2:1 negative-to-positive ratio is plenty for training.

import os
import ee
import pandas as pd
import numpy as np
import time as _time
import threading
from datetime import datetime as _dt
from tqdm.auto import tqdm

ee.Initialize(project="swarmify-16a5a")

INPUT_PATH       = "data/fao_ramses_negatives.csv"
BACKUP_PATH      = "data/fao_negatives_extraction_backup.csv"
FINAL_PATH       = "data/fao_negatives_features.csv"
BATCH_SIZE       = 200
NEG_SAMPLE       = 50_000        # set to None to use all 123k (slow)
GETINFO_TIMEOUT  = 120   # kill a hung getInfo() after this many seconds
COOLDOWN         = 1.0   # sleep between batches to avoid GEE throttling

df = pd.read_csv(INPUT_PATH)
df["Date"] = pd.to_datetime(df["Date"], utc=True, format="mixed", errors="coerce")
print(f"Loaded {len(df)} FAO negative samples from {INPUT_PATH}")

if NEG_SAMPLE and len(df) > NEG_SAMPLE:
    df = df.sample(n=NEG_SAMPLE, random_state=42).reset_index(drop=True)
    print(f"Subsampled to {len(df)} negatives")

print(df[["Latitude", "Longitude", "Date"]].head())


# ── Server-side extraction (same function as Cell 3) ─────────────────

def _safe_img(collection, band, reducer):
    """Return reduced image or a masked fallback so the band key always exists."""
    fallback = ee.Image.constant(0).rename(band).selfMask()
    return ee.Image(
        ee.Algorithms.If(collection.size().gt(0), collection.reduce(reducer).rename(band), fallback)
    )

def _ee_extract_all(feature):
    """Compute all 4 satellite features for a single point, server-side."""
    date = ee.Date(feature.get("date_millis"))
    geom = feature.geometry()

    breed_start = date.advance(-90, "day")
    breed_end   = date.advance(-60, "day")
    attr_start  = date.advance(-14, "day")

    precip_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V06").filterDate(breed_start, breed_end).select("precipitationCal")
    soil_col   = ee.ImageCollection("NASA/GLDAS/V021/NOAH/G025/T3H").filterDate(breed_start, breed_end).select("SoilMoi0_10cm_inst")
    ndvi_col   = ee.ImageCollection("MODIS/061/MOD13Q1").filterDate(attr_start, date).select("NDVI")
    lst_col    = ee.ImageCollection("MODIS/061/MOD11A1").filterDate(attr_start, date).select("LST_Day_1km")

    precip_img = _safe_img(precip_col, "precipitationCal", ee.Reducer.sum())
    soil_img   = _safe_img(soil_col,   "SoilMoi0_10cm_inst", ee.Reducer.mean())
    ndvi_img   = _safe_img(ndvi_col,   "NDVI", ee.Reducer.mean())
    lst_img    = _safe_img(lst_col,    "LST_Day_1km", ee.Reducer.mean())

    precip_val = precip_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("precipitationCal")
    soil_val   = soil_img.reduceRegion(ee.Reducer.first(), geom, 27830).get("SoilMoi0_10cm_inst")
    ndvi_raw   = ndvi_img.reduceRegion(ee.Reducer.first(), geom, 250).get("NDVI")
    lst_raw    = lst_img.reduceRegion(ee.Reducer.first(), geom, 1000).get("LST_Day_1km")

    ndvi_scaled = ee.Algorithms.If(ndvi_raw, ee.Number(ndvi_raw).multiply(0.0001), None)
    lst_celsius = ee.Algorithms.If(lst_raw,  ee.Number(lst_raw).multiply(0.02).subtract(273.15), None)

    return feature.set({
        "precip_90_60d":        precip_val,
        "soil_moisture_90_60d": soil_val,
        "ndvi_14d":             ndvi_scaled,
        "lst_14d_celsius":      lst_celsius,
    })

def _getinfo_with_timeout(fc, timeout):
    """Run fc.getInfo() in a daemon thread; raise TimeoutError if it hangs."""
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


# ── Build ee.Features from DataFrame ─────────────────────────────────
FEATURE_COLS = ["precip_90_60d", "soil_moisture_90_60d", "ndvi_14d", "lst_14d_celsius"]

work = df.dropna(subset=["Latitude", "Longitude", "Date"]).copy()
work["date_millis"] = work["Date"].astype("int64") // 10**6
print(f"\nRows to extract: {len(work)}")

for col in FEATURE_COLS:
    if col not in work.columns:
        work[col] = np.nan

# ── Resume from backup if it exists ──────────────────────────────────
if os.path.exists(BACKUP_PATH):
    prev = pd.read_csv(BACKUP_PATH)
    if len(prev) == len(work):
        for col in FEATURE_COLS:
            if col in prev.columns:
                mask = work[col].isna() & prev[col].notna()
                work.loc[mask, col] = prev.loc[mask, col]
    already = work[FEATURE_COLS].notna().all(axis=1).sum()
    print(f"Resumed from {BACKUP_PATH}: {already}/{len(work)} rows already complete")

# ── Batch loop ───────────────────────────────────────────────────────
n_batches = (len(work) + BATCH_SIZE - 1) // BATCH_SIZE
errors = []
skipped = 0

for b in tqdm(range(n_batches), desc="Batches"):
    chunk = work.iloc[b * BATCH_SIZE : (b + 1) * BATCH_SIZE]

    if chunk[FEATURE_COLS].notna().all(axis=None):
        skipped += 1
        continue

    ee_features = [
        ee.Feature(
            ee.Geometry.Point([float(row.Longitude), float(row.Latitude)]),
            {"date_millis": int(row.date_millis), "idx": int(idx)},
        )
        for idx, row in chunk.iterrows()
    ]
    fc = ee.FeatureCollection(ee_features).map(_ee_extract_all)

    result = None
    for attempt in range(4):
        try:
            result = _getinfo_with_timeout(fc, GETINFO_TIMEOUT)
            break
        except TimeoutError:
            wait = 2 ** (attempt + 1)
            tqdm.write(f"  [{_dt.now():%H:%M:%S}] Batch {b}: TIMEOUT ({GETINFO_TIMEOUT}s), retry {attempt+1} in {wait}s")
            _time.sleep(wait)
        except Exception as e:
            if attempt < 3:
                wait = 2 ** (attempt + 1)
                tqdm.write(f"  [{_dt.now():%H:%M:%S}] Batch {b}: retry {attempt+1} in {wait}s — {e}")
                _time.sleep(wait)
            else:
                tqdm.write(f"  [{_dt.now():%H:%M:%S}] Batch {b}: FAILED after 4 attempts — {e}")
                errors.append((b, str(e)))

    if result is None:
        continue

    for feat in result["features"]:
        props = feat["properties"]
        idx = props["idx"]
        work.at[idx, "precip_90_60d"]        = props.get("precip_90_60d")
        work.at[idx, "soil_moisture_90_60d"]  = props.get("soil_moisture_90_60d")
        work.at[idx, "ndvi_14d"]              = props.get("ndvi_14d")
        work.at[idx, "lst_14d_celsius"]       = props.get("lst_14d_celsius")

    if (b + 1) % 10 == 0:
        work.to_csv(BACKUP_PATH, index=False)
        tqdm.write(f"  [{_dt.now():%H:%M:%S}] Backup saved — {(b+1)*BATCH_SIZE}/{len(work)} done")

    _time.sleep(COOLDOWN)

if skipped:
    print(f"Skipped {skipped} already-complete batches (resumed from backup)")

# ── Final save ────────────────────────────────────────────────────────
work.to_csv(FINAL_PATH, index=False)
df = work

print("\n" + "=" * 60)
print(f"ALL DONE — saved {FINAL_PATH}")
print("=" * 60)
print(f"  Rows: {len(df)}")
for col in FEATURE_COLS:
    valid = df[col].notna().sum()
    print(f"  {col:30s}: {valid}/{len(df)} valid  ({df[col].isna().sum()} NaN)")
print(f"\n  Failed batches: {len(errors)}")
df[["Latitude", "Longitude", "Date"] + FEATURE_COLS].head(10)


# In[ ]:


# ── Cell 12: AutoGluon Model Training ────────────────────────────────
import pandas as pd
from autogluon.tabular import TabularPredictor

df = pd.read_csv("data/acrescope_training_data.csv")
print(f"Loaded {len(df)} rows, {len(df.columns)} columns")
print(f"Columns: {list(df.columns)}\n")

leak_cols = ["Latitude", "Longitude", "Date"]
df = df.drop(columns=leak_cols)
print(f"Dropped {leak_cols} → {len(df.columns)} columns remain\n")

label = "locust_present"
print(f"Target: '{label}'  —  class distribution:\n{df[label].value_counts()}\n")

predictor = TabularPredictor(label=label, eval_metric="roc_auc")

predictor.fit(
    train_data=df,
    time_limit=600,
    presets="best_quality",
    excluded_model_types=["NN_TORCH", "FASTAI"],
    ag_args_fit={"num_gpus": 0},
    ag_args_ensemble={"fold_fitting_strategy": "sequential_local"},
)

leaderboard = predictor.leaderboard(silent=True)
print("\n" + "=" * 70)
print("MODEL LEADERBOARD")
print("=" * 70)
leaderboard


# In[19]:


# ── Cell 13: Feature Importance Analysis ─────────────────────────────
# Reuses the `predictor` object created by Cell 12 (no stale path needed).
import pandas as pd

df = pd.read_csv("data/acrescope_training_data.csv")
df = df.drop(columns=["Latitude", "Longitude", "Date"])

target_model = "CatBoost_r9_BAG_L1"

importance = predictor.feature_importance(
    data=df,
    model=target_model,
    num_shuffle_sets=10,
)

importance_sorted = importance.sort_values(by="importance", ascending=False)

print(f"Feature Importance — {target_model}")
print("(permutation-based, evaluated on holdout data, 10 shuffle sets)")
print("=" * 70)
importance_sorted


# In[ ]:


# ── Cell 13b: Pearson Correlation Heatmap (cyclical month encoding) ───
get_ipython().system('pip install -q seaborn')
import numpy as np
import seaborn as sns
import matplotlib.pyplot as plt

df["month_sin"] = np.sin(2 * np.pi * df["month_of_year"] / 12)
df["month_cos"] = np.cos(2 * np.pi * df["month_of_year"] / 12)

FEATURE_COLS = [
    "lst_14d_celsius",
    "month_sin",
    "month_cos",
    "ndvi_14d",
    "precip_90_60d",
    "soil_moisture_90_60d",
]

corr = df[FEATURE_COLS].corr(method="pearson")

mask = np.triu(np.ones_like(corr, dtype=bool))

fig, ax = plt.subplots(figsize=(9, 7))
sns.heatmap(
    corr,
    mask=mask,
    cmap="coolwarm",
    center=0,
    vmin=-1,
    vmax=1,
    annot=True,
    fmt=".2f",
    square=True,
    linewidths=0.5,
    cbar_kws={"shrink": 0.8, "label": "Pearson r"},
    ax=ax,
)
ax.set_title("Feature Correlation Matrix — CatBoost_r9_BAG_L1 inputs", fontsize=13)
plt.tight_layout()
plt.show()

# Collinearity check against both cyclical components
for comp in ["month_sin", "month_cos"]:
    r = corr.loc["lst_14d_celsius", comp]
    if abs(r) > 0.80:
        print(
            f"⚠️  WARNING: |r(lst_14d_celsius, {comp})| = {abs(r):.3f} > 0.80 — "
            "high collinearity may inflate importance for one or both features."
        )


# In[ ]:


# ── Cell 13c: Ablation A — No lst_14d_celsius ────────────────────────
import pandas as pd
from autogluon.tabular import TabularPredictor

ABL_LABEL  = "locust_present"
ABL_METRIC = "roc_auc"
ABL_TIME   = 600

df_abl_a = pd.read_csv("data/acrescope_training_data.csv")
df_abl_a = df_abl_a.drop(columns=["Latitude", "Longitude", "Date", "lst_14d_celsius"])

feats_a = [c for c in df_abl_a.columns if c != ABL_LABEL]
print("ABLATION A — No lst_14d_celsius")
print(f"Rows: {len(df_abl_a)}  |  Features ({len(feats_a)}): {feats_a}")
print(f"Class distribution:\n{df_abl_a[ABL_LABEL].value_counts()}\n")

pred_abl_a = TabularPredictor(
    label=ABL_LABEL,
    eval_metric=ABL_METRIC,
    path="AutogluonModels/ablation_no_lst",
)
pred_abl_a.fit(
    train_data=df_abl_a,
    time_limit=ABL_TIME,
    presets="best_quality",
    excluded_model_types=["NN_TORCH", "FASTAI"],
    ag_args_fit={"num_gpus": 0},
    ag_args_ensemble={"fold_fitting_strategy": "sequential_local"},
)

lb_abl_a = pred_abl_a.leaderboard(silent=True)
abl_a_best = lb_abl_a.iloc[0]["score_val"]
print(f"\n{'='*70}")
print(f"ABLATION A — Best val AUC: {abl_a_best:.6f}")
print(f"{'='*70}")
lb_abl_a.head(5)


# In[24]:


# ── Cell 13d: Ablation B — No month_of_year ──────────────────────────
import pandas as pd
from autogluon.tabular import TabularPredictor

ABL_LABEL  = "locust_present"
ABL_METRIC = "roc_auc"
ABL_TIME   = 600

df_abl_b = pd.read_csv("data/acrescope_training_data.csv")
df_abl_b = df_abl_b.drop(columns=["Latitude", "Longitude", "Date", "month_of_year"])

feats_b = [c for c in df_abl_b.columns if c != ABL_LABEL]
print("ABLATION B — No month_of_year (month_sin/month_cos proxy)")
print(f"Rows: {len(df_abl_b)}  |  Features ({len(feats_b)}): {feats_b}")
print(f"Class distribution:\n{df_abl_b[ABL_LABEL].value_counts()}\n")

pred_abl_b = TabularPredictor(
    label=ABL_LABEL,
    eval_metric=ABL_METRIC,
    path="AutogluonModels/ablation_no_month",
)
pred_abl_b.fit(
    train_data=df_abl_b,
    time_limit=ABL_TIME,
    presets="best_quality",
    excluded_model_types=["NN_TORCH", "FASTAI"],
    ag_args_fit={"num_gpus": 0},
    ag_args_ensemble={"fold_fitting_strategy": "sequential_local"},
)

lb_abl_b = pred_abl_b.leaderboard(silent=True)
abl_b_best = lb_abl_b.iloc[0]["score_val"]
print(f"\n{'='*70}")
print(f"ABLATION B — Best val AUC: {abl_b_best:.6f}")
print(f"{'='*70}")
lb_abl_b.head(5)


# In[ ]:


# ── Cell 13e: Ablation C — No lst_14d_celsius & No month_of_year ─────
import pandas as pd
from autogluon.tabular import TabularPredictor

ABL_LABEL  = "locust_present"
ABL_METRIC = "roc_auc"
ABL_TIME   = 600

df_abl_c = pd.read_csv("data/acrescope_training_data.csv")
df_abl_c = df_abl_c.drop(columns=["Latitude", "Longitude", "Date", "lst_14d_celsius", "month_of_year"])

feats_c = [c for c in df_abl_c.columns if c != ABL_LABEL]
print("ABLATION C — No lst_14d_celsius & No month_of_year")
print(f"Rows: {len(df_abl_c)}  |  Features ({len(feats_c)}): {feats_c}")
print(f"Class distribution:\n{df_abl_c[ABL_LABEL].value_counts()}\n")

pred_abl_c = TabularPredictor(
    label=ABL_LABEL,
    eval_metric=ABL_METRIC,
    path="AutogluonModels/ablation_no_lst_month",
)
pred_abl_c.fit(
    train_data=df_abl_c,
    time_limit=ABL_TIME,
    presets="best_quality",
    excluded_model_types=["NN_TORCH", "FASTAI"],
    ag_args_fit={"num_gpus": 0},
    ag_args_ensemble={"fold_fitting_strategy": "sequential_local"},
)

lb_abl_c = pred_abl_c.leaderboard(silent=True)
abl_c_best = lb_abl_c.iloc[0]["score_val"]
print(f"\n{'='*70}")
print(f"ABLATION C — Best val AUC: {abl_c_best:.6f}")
print(f"{'='*70}")
lb_abl_c.head(5)


# In[26]:


# ── Cell 13f: Ablation Comparison ─────────────────────────────────────
import pandas as pd

baseline_lb   = predictor.leaderboard(silent=True)
baseline_best = baseline_lb.iloc[0]["score_val"]

results = pd.DataFrame([
    {
        "scenario": "Baseline (all 5 features)",
        "features": "lst, month, ndvi, precip, soil_moisture",
        "best_val_auc": baseline_best,
    },
    {
        "scenario": "A — No lst_14d_celsius",
        "features": "month, ndvi, precip, soil_moisture",
        "best_val_auc": abl_a_best,
    },
    {
        "scenario": "B — No month_of_year",
        "features": "lst, ndvi, precip, soil_moisture",
        "best_val_auc": abl_b_best,
    },
    {
        "scenario": "C — No lst & No month",
        "features": "ndvi, precip, soil_moisture",
        "best_val_auc": abl_c_best,
    },
])

results["delta_vs_baseline"] = results["best_val_auc"] - baseline_best
results = results.sort_values("best_val_auc", ascending=False).reset_index(drop=True)

print("=" * 70)
print("ABLATION STUDY — Feature Drop Comparison (best model val AUC)")
print("=" * 70)
print()

for _, row in results.iterrows():
    delta = row["delta_vs_baseline"]
    sign  = "+" if delta >= 0 else ""
    print(f"  {row['scenario']:40s}  AUC = {row['best_val_auc']:.6f}  ({sign}{delta:.6f})")
    print(f"    Features: {row['features']}")
    print()

results


# In[ ]:


# ── Cell 13g: Partial Dependence Plots — Baseline Model ──────────────
import numpy as np
import pandas as pd
import matplotlib.pyplot as plt

# ── Configuration ─────────────────────────────────────────────────────
FEATURES = [
    "lst_14d_celsius",
    "month_of_year",
    "ndvi_14d",
    "precip_90_60d",
    "soil_moisture_90_60d",
]
LABEL       = "locust_present"
GRID_SIZE   = 50
MAX_SAMPLES = 3000   # subsample rows for speed; set None to use all

# ── Validate prerequisites ────────────────────────────────────────────
assert "predictor" in dir(), (
    "Run Cell 12 first — `predictor` not found in memory."
)

X = pd.read_csv("data/acrescope_training_data.csv")
X = X.drop(columns=["Latitude", "Longitude", "Date", LABEL])
missing = [f for f in FEATURES if f not in X.columns]
assert not missing, f"Missing columns in data: {missing}"
X = X[FEATURES]

if MAX_SAMPLES and len(X) > MAX_SAMPLES:
    X = X.sample(n=MAX_SAMPLES, random_state=42).reset_index(drop=True)

best_model = "CatBoost_r9_BAG_L1"
print(f"Data:  {len(X)} rows × {len(FEATURES)} features")
print(f"Model: {best_model}")
print(f"Grid:  {GRID_SIZE} points per feature")
print(f"Total predictions: {GRID_SIZE * len(FEATURES)} × {len(X)} rows\n")

# ── Compute PDPs (manual brute-force) ────────────────────────────────
pdp_results = {}

for feat in FEATURES:
    lo, hi = X[feat].min(), X[feat].max()
    grid = np.linspace(lo, hi, GRID_SIZE)
    mean_preds = np.empty(GRID_SIZE)

    for i, val in enumerate(grid):
        X_mod = X.copy()
        X_mod[feat] = val
        proba = predictor.predict_proba(X_mod, as_multiclass=True)
        if isinstance(proba, pd.DataFrame) and 1 in proba.columns:
            mean_preds[i] = proba[1].mean()
        elif isinstance(proba, pd.DataFrame):
            mean_preds[i] = proba.iloc[:, -1].mean()
        else:
            mean_preds[i] = np.asarray(proba).mean()

    pdp_results[feat] = (grid, mean_preds)
    print(f"  ✓ {feat}")

print("\nAll PDPs computed.\n")

# ── Plot — one figure per feature ────────────────────────────────────
for feat in FEATURES:
    grid, mean_preds = pdp_results[feat]

    fig, ax = plt.subplots(figsize=(8, 4.5))
    ax.plot(grid, mean_preds, color="#2563eb", linewidth=2.5)
    ax.fill_between(grid, mean_preds, alpha=0.10, color="#2563eb")
    ax.set_xlabel(feat, fontsize=12)
    ax.set_ylabel("Mean P(locust_present = 1)", fontsize=11)
    ax.set_title(f"Partial Dependence — {feat}", fontsize=13, fontweight="bold")
    ax.grid(True, alpha=0.3)
    plt.tight_layout()
    plt.show()

# ── Interpretation summary ───────────────────────────────────────────
print("=" * 70)
print("PDP INTERPRETATION SUMMARY")
print("=" * 70)
print(f"  {'Feature':<25s} {'Min risk':>10s} {'Max risk':>10s} {'Range':>10s}")
print(f"  {'-'*25} {'-'*10} {'-'*10} {'-'*10}")
for feat in FEATURES:
    grid, preds = pdp_results[feat]
    mn, mx = preds.min(), preds.max()
    print(f"  {feat:<25s} {mn:>10.4f} {mx:>10.4f} {mx - mn:>10.4f}")

print(f"\n  Interpretation:")
ranked = sorted(pdp_results.items(), key=lambda kv: kv[1][1].max() - kv[1][1].min(), reverse=True)
for rank, (feat, (grid, preds)) in enumerate(ranked, 1):
    idx_max = preds.argmax()
    idx_min = preds.argmin()
    print(
        f"    {rank}. {feat}: risk peaks at ~{grid[idx_max]:.2f}, "
        f"lowest at ~{grid[idx_min]:.2f} "
        f"(range {preds.max() - preds.min():.4f})"
    )


# In[29]:


# ── Cell 13h: ICE Plot — ndvi_14d (Individual Conditional Expectation) ──
# Diagnoses whether the PDP shape for ndvi_14d reflects a real global
# effect or is an averaging artifact driven by a few unusual subgroups.
import numpy as np
import pandas as pd
import matplotlib.pyplot as plt

# ── Configuration ─────────────────────────────────────────────────────
FEATURES = [
    "lst_14d_celsius",
    "month_of_year",
    "ndvi_14d",
    "precip_90_60d",
    "soil_moisture_90_60d",
]
LABEL        = "locust_present"
ICE_FEATURE  = "ndvi_14d"
GRID_SIZE    = 50
ICE_SAMPLES  = 200       # number of individual rows to plot
RANDOM_SEED  = 42

# ── Validate prerequisites ────────────────────────────────────────────
assert "predictor" in dir(), (
    "Run Cell 12 first — `predictor` not found in memory."
)

# ── Load and prepare data (same logic as PDP cell) ────────────────────
df = pd.read_csv("data/acrescope_training_data.csv")
df = df.drop(columns=["Latitude", "Longitude", "Date", LABEL])
missing = [f for f in FEATURES if f not in df.columns]
assert not missing, f"Missing columns in data: {missing}"
X = df[FEATURES].copy()

rng = np.random.default_rng(RANDOM_SEED)
sample_idx = rng.choice(len(X), size=min(ICE_SAMPLES, len(X)), replace=False)
X_sub = X.iloc[sample_idx].reset_index(drop=True)

lo, hi = X[ICE_FEATURE].min(), X[ICE_FEATURE].max()
grid = np.linspace(lo, hi, GRID_SIZE)

print(f"ICE feature : {ICE_FEATURE}")
print(f"Grid        : {GRID_SIZE} points  [{lo:.4f} → {hi:.4f}]")
print(f"ICE rows    : {len(X_sub)} (sampled from {len(X)})")
print()

# ── Helper: extract positive-class probability robustly ───────────────
def _get_positive_proba(predictor, X_in):
    """Return 1-D array of P(locust_present=1) regardless of output format."""
    proba = predictor.predict_proba(X_in, as_multiclass=True)
    if isinstance(proba, pd.DataFrame):
        if 1 in proba.columns:
            return proba[1].values
        return proba.iloc[:, -1].values
    arr = np.asarray(proba)
    if arr.ndim == 2:
        return arr[:, -1]
    return arr

# ── Compute ICE curves ────────────────────────────────────────────────
ice_matrix = np.empty((len(X_sub), GRID_SIZE))

for i, val in enumerate(grid):
    X_mod = X_sub.copy()
    X_mod[ICE_FEATURE] = val
    ice_matrix[:, i] = _get_positive_proba(predictor, X_mod)
    if (i + 1) % 10 == 0:
        print(f"  grid point {i + 1}/{GRID_SIZE} done")

mean_curve = ice_matrix.mean(axis=0)
print(f"\nAll {GRID_SIZE} grid points computed.\n")

# ── Plot ──────────────────────────────────────────────────────────────
fig, ax = plt.subplots(figsize=(10, 5.5))

for row in range(ice_matrix.shape[0]):
    ax.plot(grid, ice_matrix[row], color="#93c5fd", alpha=0.15, linewidth=0.7)

ax.plot(grid, mean_curve, color="#1e3a5f", linewidth=2.8, label="Mean ICE (≈ PDP)")

ax.set_xlabel(ICE_FEATURE, fontsize=13)
ax.set_ylabel("Predicted P(locust_present = 1)", fontsize=12)
ax.set_title(f"ICE Plot — {ICE_FEATURE}", fontsize=14, fontweight="bold")
ax.legend(fontsize=11)
ax.grid(True, alpha=0.3)
plt.tight_layout()
plt.show()

# ── Interpretation helper ─────────────────────────────────────────────
std_per_point = ice_matrix.std(axis=0)
avg_std = std_per_point.mean()
max_std = std_per_point.max()

range_per_row = ice_matrix.max(axis=1) - ice_matrix.min(axis=1)
avg_row_range = range_per_row.mean()

print("=" * 70)
print("ICE INTERPRETATION SUMMARY")
print("=" * 70)
print(f"  ICE rows plotted        : {len(X_sub)}")
print(f"  ndvi_14d grid           : [{lo:.4f}, {hi:.4f}]  ({GRID_SIZE} points)")
print(f"  Mean ICE curve range    : {mean_curve.max() - mean_curve.min():.4f}")
print(f"  Avg row-level range     : {avg_row_range:.4f}")
print(f"  Avg σ across grid pts   : {avg_std:.4f}")
print(f"  Max σ at any grid pt    : {max_std:.4f}")
print()
if avg_std > 0.10:
    print("  ⚠  HIGH heterogeneity — individual curves vary substantially.")
    print("     The PDP is likely an averaging artifact; subgroups respond")
    print("     very differently to ndvi_14d.")
elif avg_std > 0.05:
    print("  ⚡ MODERATE heterogeneity — some subgroups diverge from the mean.")
    print("     The PDP shape is roughly real but masks meaningful variation.")
else:
    print("  ✓  LOW heterogeneity — individual curves are fairly similar.")
    print("     The PDP shape reflects a genuine global effect of ndvi_14d.")


# In[ ]:


# ── Cell 13i: 2D Partial Dependence — ndvi_14d vs precip_90_60d ─────────
# Investigates whether the odd ndvi_14d PDP shape is driven by interaction
# with precipitation.  If the surface shows non-parallel contours, the two
# features interact; parallel contours imply mostly additive behaviour.
import numpy as np
import pandas as pd
import matplotlib.pyplot as plt
from matplotlib import cm

# ── Configuration ─────────────────────────────────────────────────────
FEATURES = [
    "lst_14d_celsius",
    "month_of_year",
    "ndvi_14d",
    "precip_90_60d",
    "soil_moisture_90_60d",
]
LABEL       = "locust_present"
FEAT_X      = "ndvi_14d"
FEAT_Y      = "precip_90_60d"
GRID_SIZE   = 30            # 30 × 30 = 900 grid cells
MAX_SAMPLES = 3000          # subsample rows for speed; set None to use all
RANDOM_SEED = 42

# ── Validate prerequisites ────────────────────────────────────────────
assert "predictor" in dir(), (
    "Run Cell 12 first — `predictor` not found in memory."
)

# ── Load and prepare data (same logic as PDP cell) ────────────────────
df = pd.read_csv("data/acrescope_training_data.csv")
df = df.drop(columns=["Latitude", "Longitude", "Date", LABEL])
missing = [f for f in FEATURES if f not in df.columns]
assert not missing, f"Missing columns in data: {missing}"
X = df[FEATURES].copy()

if MAX_SAMPLES and len(X) > MAX_SAMPLES:
    X = X.sample(n=MAX_SAMPLES, random_state=RANDOM_SEED).reset_index(drop=True)

print(f"Data       : {len(X)} rows × {len(FEATURES)} features")
print(f"2D grid    : {FEAT_X} × {FEAT_Y}  ({GRID_SIZE}×{GRID_SIZE} = {GRID_SIZE**2} cells)")
print(f"Predictions: {GRID_SIZE**2} × {len(X)} rows = {GRID_SIZE**2 * len(X):,} total\n")

# ── Helper: extract positive-class probability robustly ───────────────
def _get_positive_proba(predictor, X_in):
    """Return 1-D array of P(locust_present=1) regardless of output format."""
    proba = predictor.predict_proba(X_in, as_multiclass=True)
    if isinstance(proba, pd.DataFrame):
        if 1 in proba.columns:
            return proba[1].values
        return proba.iloc[:, -1].values
    arr = np.asarray(proba)
    if arr.ndim == 2:
        return arr[:, -1]
    return arr

# ── Build grids ───────────────────────────────────────────────────────
x_lo, x_hi = X[FEAT_X].min(), X[FEAT_X].max()
y_lo, y_hi = X[FEAT_Y].min(), X[FEAT_Y].max()
grid_x = np.linspace(x_lo, x_hi, GRID_SIZE)
grid_y = np.linspace(y_lo, y_hi, GRID_SIZE)

# ── Compute 2D PDP surface ────────────────────────────────────────────
surface = np.empty((GRID_SIZE, GRID_SIZE))   # surface[j, i] → y-index, x-index

for j, yval in enumerate(grid_y):
    for i, xval in enumerate(grid_x):
        X_mod = X.copy()
        X_mod[FEAT_X] = xval
        X_mod[FEAT_Y] = yval
        surface[j, i] = _get_positive_proba(predictor, X_mod).mean()
    pct = (j + 1) / GRID_SIZE * 100
    print(f"  row {j + 1}/{GRID_SIZE}  ({pct:5.1f}%)", end="\r")

print(f"\n2D PDP computed.  Surface shape: {surface.shape}\n")

# ── Plot: filled contour with optional data scatter ───────────────────
fig, ax = plt.subplots(figsize=(10, 7))

XX, YY = np.meshgrid(grid_x, grid_y)
levels = 25
cf = ax.contourf(XX, YY, surface, levels=levels, cmap="RdYlGn_r", alpha=0.92)
ct = ax.contour(XX, YY, surface, levels=12, colors="k", linewidths=0.4, alpha=0.45)

cbar = fig.colorbar(cf, ax=ax, pad=0.02)
cbar.set_label("Mean P(locust_present = 1)", fontsize=12)

# light scatter of actual observations for context
scatter_n = min(500, len(X))
rng = np.random.default_rng(RANDOM_SEED)
sc_idx = rng.choice(len(X), size=scatter_n, replace=False)
ax.scatter(
    X[FEAT_X].iloc[sc_idx], X[FEAT_Y].iloc[sc_idx],
    s=4, c="white", edgecolors="black", linewidths=0.3, alpha=0.35,
    zorder=5, label=f"data ({scatter_n} pts)",
)

ax.set_xlabel(FEAT_X, fontsize=13)
ax.set_ylabel(FEAT_Y, fontsize=13)
ax.set_title(
    f"2D Partial Dependence — {FEAT_X} vs {FEAT_Y}",
    fontsize=14, fontweight="bold",
)
ax.legend(loc="upper right", fontsize=10, framealpha=0.8)
plt.tight_layout()
plt.show()

# ── Interpretation helper ─────────────────────────────────────────────
flat_idx = surface.argmax()
jmax, imax = divmod(flat_idx, GRID_SIZE)
flat_idx_min = surface.argmin()
jmin, imin = divmod(flat_idx_min, GRID_SIZE)

# Interaction test: compare row-wise PDP range across the other axis.
# For each y-slice, compute the range of mean predictions across x.
# If the range varies a lot across y, that signals interaction.
row_ranges = surface.max(axis=1) - surface.min(axis=1)
col_ranges = surface.max(axis=0) - surface.min(axis=0)
row_range_cv = row_ranges.std() / (row_ranges.mean() + 1e-9)
col_range_cv = col_ranges.std() / (col_ranges.mean() + 1e-9)
interaction_cv = max(row_range_cv, col_range_cv)

print("=" * 70)
print(f"2D PDP INTERPRETATION — {FEAT_X} vs {FEAT_Y}")
print("=" * 70)
print(f"  Surface min risk  : {surface.min():.4f}"
      f"  at ({FEAT_X}={grid_x[imin]:.3f}, {FEAT_Y}={grid_y[jmin]:.3f})")
print(f"  Surface max risk  : {surface.max():.4f}"
      f"  at ({FEAT_X}={grid_x[imax]:.3f}, {FEAT_Y}={grid_y[jmax]:.3f})")
print(f"  Surface range     : {surface.max() - surface.min():.4f}")
print()
print(f"  Row-range CV (interaction along {FEAT_Y}) : {row_range_cv:.3f}")
print(f"  Col-range CV (interaction along {FEAT_X}) : {col_range_cv:.3f}")
print()
if interaction_cv > 0.40:
    print("  ⚠  STRONG interaction detected — the effect of one feature changes")
    print("     substantially depending on the value of the other.")
    print("     Non-parallel contours in the plot confirm this.")
elif interaction_cv > 0.15:
    print("  ⚡ MODERATE interaction — the contour lines are somewhat non-parallel.")
    print("     The two features are not purely additive, but the interaction")
    print("     is not dominant.")
else:
    print("  ✓  WEAK / NO interaction — contour lines are roughly parallel.")
    print("     The effect of each feature is approximately additive;")
    print("     the ndvi_14d PDP shape is not driven by precipitation interaction.")


# In[ ]:


# ── Cell 13j: 2D Partial Dependence — ndvi_14d vs soil_moisture_90_60d ──
# Same methodology as Cell 13i, now checking whether the ndvi_14d PDP
# shape is driven by interaction with soil moisture.
import numpy as np
import pandas as pd
import matplotlib.pyplot as plt
from matplotlib import cm

# ── Configuration ─────────────────────────────────────────────────────
FEATURES = [
    "lst_14d_celsius",
    "month_of_year",
    "ndvi_14d",
    "precip_90_60d",
    "soil_moisture_90_60d",
]
LABEL       = "locust_present"
FEAT_X      = "ndvi_14d"
FEAT_Y      = "soil_moisture_90_60d"
GRID_SIZE   = 30
MAX_SAMPLES = 3000
RANDOM_SEED = 42

# ── Validate prerequisites ────────────────────────────────────────────
assert "predictor" in dir(), (
    "Run Cell 12 first — `predictor` not found in memory."
)

# ── Load and prepare data (same logic as PDP cell) ────────────────────
df = pd.read_csv("data/acrescope_training_data.csv")
df = df.drop(columns=["Latitude", "Longitude", "Date", LABEL])
missing = [f for f in FEATURES if f not in df.columns]
assert not missing, f"Missing columns in data: {missing}"
X = df[FEATURES].copy()

if MAX_SAMPLES and len(X) > MAX_SAMPLES:
    X = X.sample(n=MAX_SAMPLES, random_state=RANDOM_SEED).reset_index(drop=True)

print(f"Data       : {len(X)} rows × {len(FEATURES)} features")
print(f"2D grid    : {FEAT_X} × {FEAT_Y}  ({GRID_SIZE}×{GRID_SIZE} = {GRID_SIZE**2} cells)")
print(f"Predictions: {GRID_SIZE**2} × {len(X)} rows = {GRID_SIZE**2 * len(X):,} total\n")

# ── Helper: extract positive-class probability robustly ───────────────
def _get_positive_proba(predictor, X_in):
    """Return 1-D array of P(locust_present=1) regardless of output format."""
    proba = predictor.predict_proba(X_in, as_multiclass=True)
    if isinstance(proba, pd.DataFrame):
        if 1 in proba.columns:
            return proba[1].values
        return proba.iloc[:, -1].values
    arr = np.asarray(proba)
    if arr.ndim == 2:
        return arr[:, -1]
    return arr

# ── Build grids ───────────────────────────────────────────────────────
x_lo, x_hi = X[FEAT_X].min(), X[FEAT_X].max()
y_lo, y_hi = X[FEAT_Y].min(), X[FEAT_Y].max()
grid_x = np.linspace(x_lo, x_hi, GRID_SIZE)
grid_y = np.linspace(y_lo, y_hi, GRID_SIZE)

# ── Compute 2D PDP surface ────────────────────────────────────────────
surface = np.empty((GRID_SIZE, GRID_SIZE))

for j, yval in enumerate(grid_y):
    for i, xval in enumerate(grid_x):
        X_mod = X.copy()
        X_mod[FEAT_X] = xval
        X_mod[FEAT_Y] = yval
        surface[j, i] = _get_positive_proba(predictor, X_mod).mean()
    pct = (j + 1) / GRID_SIZE * 100
    print(f"  row {j + 1}/{GRID_SIZE}  ({pct:5.1f}%)", end="\r")

print(f"\n2D PDP computed.  Surface shape: {surface.shape}\n")

# ── Plot: filled contour with optional data scatter ───────────────────
fig, ax = plt.subplots(figsize=(10, 7))

XX, YY = np.meshgrid(grid_x, grid_y)
levels = 25
cf = ax.contourf(XX, YY, surface, levels=levels, cmap="RdYlGn_r", alpha=0.92)
ct = ax.contour(XX, YY, surface, levels=12, colors="k", linewidths=0.4, alpha=0.45)

cbar = fig.colorbar(cf, ax=ax, pad=0.02)
cbar.set_label("Mean P(locust_present = 1)", fontsize=12)

scatter_n = min(500, len(X))
rng = np.random.default_rng(RANDOM_SEED)
sc_idx = rng.choice(len(X), size=scatter_n, replace=False)
ax.scatter(
    X[FEAT_X].iloc[sc_idx], X[FEAT_Y].iloc[sc_idx],
    s=4, c="white", edgecolors="black", linewidths=0.3, alpha=0.35,
    zorder=5, label=f"data ({scatter_n} pts)",
)

ax.set_xlabel(FEAT_X, fontsize=13)
ax.set_ylabel(FEAT_Y, fontsize=13)
ax.set_title(
    f"2D Partial Dependence — {FEAT_X} vs {FEAT_Y}",
    fontsize=14, fontweight="bold",
)
ax.legend(loc="upper right", fontsize=10, framealpha=0.8)
plt.tight_layout()
plt.show()

# ── Interpretation helper ─────────────────────────────────────────────
flat_idx = surface.argmax()
jmax, imax = divmod(flat_idx, GRID_SIZE)
flat_idx_min = surface.argmin()
jmin, imin = divmod(flat_idx_min, GRID_SIZE)

row_ranges = surface.max(axis=1) - surface.min(axis=1)
col_ranges = surface.max(axis=0) - surface.min(axis=0)
row_range_cv = row_ranges.std() / (row_ranges.mean() + 1e-9)
col_range_cv = col_ranges.std() / (col_ranges.mean() + 1e-9)
interaction_cv = max(row_range_cv, col_range_cv)

print("=" * 70)
print(f"2D PDP INTERPRETATION — {FEAT_X} vs {FEAT_Y}")
print("=" * 70)
print(f"  Surface min risk  : {surface.min():.4f}"
      f"  at ({FEAT_X}={grid_x[imin]:.3f}, {FEAT_Y}={grid_y[jmin]:.3f})")
print(f"  Surface max risk  : {surface.max():.4f}"
      f"  at ({FEAT_X}={grid_x[imax]:.3f}, {FEAT_Y}={grid_y[jmax]:.3f})")
print(f"  Surface range     : {surface.max() - surface.min():.4f}")
print()
print(f"  Row-range CV (interaction along {FEAT_Y}) : {row_range_cv:.3f}")
print(f"  Col-range CV (interaction along {FEAT_X}) : {col_range_cv:.3f}")
print()
if interaction_cv > 0.40:
    print("  ⚠  STRONG interaction detected — the effect of one feature changes")
    print("     substantially depending on the value of the other.")
    print("     Non-parallel contours in the plot confirm this.")
elif interaction_cv > 0.15:
    print("  ⚡ MODERATE interaction — the contour lines are somewhat non-parallel.")
    print("     The two features are not purely additive, but the interaction")
    print("     is not dominant.")
else:
    print("  ✓  WEAK / NO interaction — contour lines are roughly parallel.")
    print("     The effect of each feature is approximately additive;")
    print("     the ndvi_14d PDP shape is not driven by soil moisture interaction.")


# In[5]:


# ── Cell 14: Download FAO RAMSES Desert Locust Observations ──────────
# Replaces GBIF as the primary data source.  The FAO DLIS RAMSES dataset
# contains ~160 k field-verified observations (2023-2026, updated live)
# with both PRESENT and ABSENT labels — real negatives from trained
# survey officers, not synthetic random points.
#
# Data source: FAO Locust Hub  (public ArcGIS Feature Service)
# https://locust-hub-hqfao.hub.arcgis.com/

import requests
import pandas as pd
import time

BASE_URL = (
    "https://services5.arcgis.com/sjP4Ugu5s0dZWLjd/arcgis/rest/services/"
    "Ramses_Observations_Dashboard_View/FeatureServer/0/query"
)

FIELDS = [
    "Latitude", "Longitude", "Obs_Date", "Day", "Year", "Month",
    "Country", "Region", "District",
    "Locust_Presence", "Locust_Type", "RAMSES_Locust_Type", "Locust_Phase",
    "Presence_Type", "Dominant_Maturity", "Colour", "Behaviour", "Cohesion",
    "Breeding", "Vegetation_Density", "Vegetation_State",
    "Soil_Moisture", "Soil_Type", "Topography",
    "Swarm_Size_Description", "Band_Size_Description",
    "Density_Description",
]

PAGE_SIZE = 1000

# ── Paginated download ───────────────────────────────────────────────

all_features = []
offset = 0

print("Downloading FAO RAMSES observations …")
while True:
    params = {
        "where": "1=1",
        "outFields": ",".join(FIELDS),
        "resultOffset": offset,
        "resultRecordCount": PAGE_SIZE,
        "f": "json",
    }
    for attempt in range(5):
        try:
            r = requests.get(BASE_URL, params=params, timeout=60)
            r.raise_for_status()
            data = r.json()
            break
        except Exception as e:
            if attempt < 4:
                time.sleep(2 ** attempt)
            else:
                raise RuntimeError(f"Failed after 5 retries at offset {offset}: {e}")

    features = data.get("features", [])
    if not features:
        break

    for feat in features:
        row = feat["attributes"]
        geom = feat.get("geometry", {})
        row["geo_lon"] = geom.get("x")
        row["geo_lat"] = geom.get("y")
        all_features.append(row)

    offset += len(features)
    if offset % 10_000 < PAGE_SIZE:
        print(f"  {offset:>7,} records downloaded …")

    if not data.get("exceededTransferLimit", False):
        break

print(f"\nTotal downloaded: {len(all_features):,}")

# ── Build DataFrame ──────────────────────────────────────────────────

df_fao = pd.DataFrame(all_features)

# Use Obs_Date (epoch ms) as primary date; fall back to Day field
df_fao["Date"] = pd.to_datetime(df_fao["Obs_Date"], unit="ms", utc=True, errors="coerce")
mask = df_fao["Date"].isna()
if mask.any():
    df_fao.loc[mask, "Date"] = pd.to_datetime(
        df_fao.loc[mask, "Day"], unit="ms", utc=True, errors="coerce"
    )

# Prefer attribute Lat/Lon; fall back to geometry
df_fao["Latitude"]  = df_fao["Latitude"].fillna(df_fao["geo_lat"])
df_fao["Longitude"] = df_fao["Longitude"].fillna(df_fao["geo_lon"])
df_fao.drop(columns=["geo_lat", "geo_lon", "Obs_Date", "Day"], inplace=True)

# Binary label
df_fao["locust_present"] = (df_fao["Locust_Presence"] == "PRESENT").astype(int)

# ── Summary ──────────────────────────────────────────────────────────

n_pos = (df_fao["locust_present"] == 1).sum()
n_neg = (df_fao["locust_present"] == 0).sum()
print(f"\n{'='*60}")
print(f"FAO RAMSES DATASET SUMMARY")
print(f"{'='*60}")
print(f"  Total records:    {len(df_fao):>8,}")
print(f"  Positives:        {n_pos:>8,}")
print(f"  Negatives:        {n_neg:>8,}")
print(f"  Date range:       {df_fao['Date'].min()} → {df_fao['Date'].max()}")
print(f"  Countries:        {df_fao['Country'].nunique()}")

print(f"\nRAMSES Locust Type breakdown:")
print(df_fao["RAMSES_Locust_Type"].value_counts().to_string())

print(f"\nPositives by country (top 10):")
print(
    df_fao[df_fao["locust_present"] == 1]["Country"]
    .value_counts().head(10).to_string()
)

print(f"\nPositives by year:")
print(
    df_fao[df_fao["locust_present"] == 1]["Year"]
    .value_counts().sort_index().to_string()
)

# ── Save ─────────────────────────────────────────────────────────────

FULL_PATH = "data/fao_ramses_all.csv"
POS_PATH  = "data/fao_ramses_positives.csv"
NEG_PATH  = "data/fao_ramses_negatives.csv"

df_fao.to_csv(FULL_PATH, index=False)
df_fao[df_fao["locust_present"] == 1].to_csv(POS_PATH, index=False)
df_fao[df_fao["locust_present"] == 0].to_csv(NEG_PATH, index=False)

print(f"\nSaved:")
print(f"  {FULL_PATH:40s} ({len(df_fao):,} rows)")
print(f"  {POS_PATH:40s} ({n_pos:,} rows)")
print(f"  {NEG_PATH:40s} ({n_neg:,} rows)")

