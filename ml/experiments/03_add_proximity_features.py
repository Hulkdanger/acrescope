import pandas as pd
import numpy as np
from tqdm.auto import tqdm
import math

def haversine_vectorized(lat1, lon1, lat2, lon2):
    R = 6371.0
    lat1, lon1, lat2, lon2 = map(np.radians, [lat1, lon1, lat2, lon2])
    dlat = lat2 - lat1
    dlon = lon2 - lon1
    a = np.sin(dlat/2)**2 + np.cos(lat1) * np.cos(lat2) * np.sin(dlon/2)**2
    c = 2 * np.arcsin(np.sqrt(a))
    return R * c

def add_proximity_features():
    print("Loading datasets...")
    df_train = pd.read_csv("data/fao_training_ready_with_anomalies.csv")
    df_history = pd.read_csv("data/fao_ramses_all.csv", usecols=['Latitude', 'Longitude', 'Date', 'locust_present'])
    
    # Filter historical to actual sightings
    df_history = df_history[df_history['locust_present'] == 1].copy()
    
    print(f"Loaded {len(df_train)} training rows and {len(df_history)} historical records.")
    
    df_train['Date'] = pd.to_datetime(df_train['Date'], utc=True)
    df_history['Date'] = pd.to_datetime(df_history['Date'], utc=True)
    
    df_history = df_history.sort_values('Date')
    
    proximity_scores = []
    distances_to_nearest = []
    days_since_nearest = []
    
    print("Computing proximity features for training set...")
    for idx, row in tqdm(df_train.iterrows(), total=len(df_train)):
        target_date = row['Date']
        lat = row['Latitude']
        lon = row['Longitude']
        
        # Filter past 180 days (exclusive of current date to prevent predicting on itself if it's the exact same report)
        mask = (df_history['Date'] < target_date) & (df_history['Date'] >= target_date - pd.Timedelta(days=180))
        past_obs = df_history[mask]
        
        if len(past_obs) == 0:
            proximity_scores.append(0.0)
            distances_to_nearest.append(9999.0) # High default distance
            days_since_nearest.append(180.0)    # Max default days
            continue
            
        days_since = (target_date - past_obs['Date']).dt.total_seconds() / (24*3600)
        recency_decay = 2 ** (-days_since / 30.0)
        
        distances = haversine_vectorized(lat, lon, past_obs['Latitude'].values, past_obs['Longitude'].values)
        distance_decay = 2 ** (-distances / 100.0)
        
        risks = 100.0 * distance_decay * recency_decay
        max_idx = np.argmax(risks)
        max_risk = risks.iloc[max_idx]
        
        # Format the final proximity score
        if max_risk < 5.0:
            final_risk = 0.05
        elif max_risk >= 1.0:
            final_risk = round(max_risk) / 100.0
        else:
            final_risk = round(max_risk * 10) / 10.0 / 100.0
            
        proximity_scores.append(final_risk)
        distances_to_nearest.append(distances[max_idx])
        days_since_nearest.append(days_since.iloc[max_idx])
        
    df_train['proximity_score'] = proximity_scores
    df_train['distance_to_nearest'] = distances_to_nearest
    df_train['days_since_nearest'] = days_since_nearest
    
    output_path = "data/fao_training_ready_final.csv"
    df_train.to_csv(output_path, index=False)
    print(f"\nSaved finalized training set to {output_path}!")

if __name__ == "__main__":
    add_proximity_features()
