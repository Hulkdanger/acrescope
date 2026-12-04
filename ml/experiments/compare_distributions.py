import pandas as pd
import numpy as np

features = ['precip_90_60d', 'soil_moisture_90_60d', 'ndvi_14d', 'lst_14d_celsius', 'month_of_year', 'wind_u_14d', 'wind_v_14d']

print("Loading datasets...")
try:
    df_train = pd.read_csv("data/fao_training_ready_with_wind.csv")
    print(f"Training dataset loaded: {len(df_train)} rows")
    
    df_test = pd.read_csv("data/tiles_features_2026_with_uv.csv")
    print(f"Testing dataset loaded: {len(df_test)} rows")
    
    print("\n=== TRAINING DATA DISTRIBUTION (Positives Only) ===")
    print(df_train[df_train['locust_present'] == 1][features].describe().T[['mean', 'std', 'min', 'max']])
    
    print("\n=== TRAINING DATA DISTRIBUTION (Negatives Only) ===")
    print(df_train[df_train['locust_present'] == 0][features].describe().T[['mean', 'std', 'min', 'max']])

    print("\n=== TESTING DATA DISTRIBUTION (2026 Positives) ===")
    print(df_test[features].describe().T[['mean', 'std', 'min', 'max']])
    
except Exception as e:
    print("Error:", e)
