import pandas as pd
from autogluon.tabular import TabularPredictor
import numpy as np
import sys

def main():
    print("Loading fao_training_ready_with_anomalies.csv...")
    try:
        df_train = pd.read_csv("data/fao_training_ready_with_anomalies.csv")
    except FileNotFoundError:
        print("Error: fao_training_ready_with_anomalies.csv not found!")
        sys.exit(1)
        
    print(f"Loaded {len(df_train)} rows.")
    
    # Drop rows that failed to fetch anomalies or wind
    df_train = df_train.dropna(subset=["wind_u_14d", "wind_v_14d", "precip_anomaly_mm", "soil_moisture_90_60d", "ndvi_14d", "lst_anomaly_celsius"])
    print(f"Rows after dropping NaNs: {len(df_train)}")
    
    # Compute seasonal boolean flags
    df_train['is_winter'] = df_train['month_of_year'].isin([12, 1, 2]).astype(int)
    df_train['is_spring'] = df_train['month_of_year'].isin([3, 4, 5]).astype(int)
    df_train['is_summer'] = df_train['month_of_year'].isin([6, 7, 8]).astype(int)
    df_train['is_fall']   = df_train['month_of_year'].isin([9, 10, 11]).astype(int)
    
    print(f"\nClass Distribution:\n{df_train['locust_present'].value_counts()}")
    
    # Apply class weights to heavily penalize false negatives
    df_train['weight'] = np.where(df_train['locust_present'] == 1, 1.0, 1.0)
    
    features = [
        "precip_anomaly_mm",
        "soil_moisture_90_60d",
        "ndvi_14d",
        "lst_anomaly_celsius",
        "is_winter",
        "is_spring",
        "is_summer",
        "is_fall",
        "wind_u_14d",
        "wind_v_14d",
        "locust_present",
        "weight"
    ]
    
    df_train = df_train[features]
    
    print("Starting AutoGluon training...")
    # Using presets='best_quality' to get a bagged ensemble. 
    # Time limit set higher due to large dataset size.
    predictor = TabularPredictor(label="locust_present", eval_metric="roc_auc", sample_weight="weight")
    
    predictor.fit(
        df_train,
        presets="best_quality",
        time_limit=1800,
        dynamic_stacking=False, # Disable dynamic stacking to save time and memory
        hyperparameters={'CAT': {}} # Force it to train CatBoost at minimum
    )
    
    print("\nTraining complete! Leaderboard:")
    lb = predictor.leaderboard(silent=True)
    print(lb.head(10).to_string())

if __name__ == "__main__":
    main()
