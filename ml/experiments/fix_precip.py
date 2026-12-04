import pandas as pd
import ee
from tqdm import tqdm
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

ee.Initialize(project="swarmify-16a5a")

def safe_img(collection, band, reducer):
    fallback = ee.Image.constant(0).rename(band)
    return ee.Image(ee.Algorithms.If(collection.size().gt(0), collection.reduce(reducer).rename(band), fallback))

df = pd.read_csv('data/tiles_features_2026.csv')

missing_precip = df['precip_90_60d'].isna()
indices = df[missing_precip].index.tolist()
print(f"Missing precip records to update: {len(indices)}")

def fetch_precip(idx):
    row = df.loc[idx]
    lat = row['TileLat']
    lon = row['TileLon']
    date_str = pd.to_datetime(row['Date']).strftime("%Y-%m-%d")
    
    date = ee.Date(date_str)
    geom = ee.Geometry.Point([float(lon), float(lat)])
    
    breed_start = date.advance(-90, "day")
    breed_end   = date.advance(-60, "day")
    
    precip_col = ee.ImageCollection("NASA/GPM_L3/IMERG_V07").filterDate(breed_start, breed_end).select("precipitation")
    precip_img = safe_img(precip_col, "precipitation", ee.Reducer.sum())
    precip_val = precip_img.reduceRegion(ee.Reducer.first(), geom, 11132).get("precipitation")
    
    for attempt in range(3):
        try:
            val = precip_val.getInfo()
            return idx, val
        except Exception as e:
            time.sleep(1)
    return idx, None

with ThreadPoolExecutor(max_workers=20) as executor:
    futures = {executor.submit(fetch_precip, idx): idx for idx in indices}
    for future in tqdm(as_completed(futures), total=len(futures)):
        idx, val = future.result()
        df.at[idx, 'precip_90_60d'] = val

df.to_csv('data/tiles_features_2026.csv', index=False)
print("Finished updating precip.")
