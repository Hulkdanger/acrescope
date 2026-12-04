import pandas as pd
import numpy as np
from autogluon.tabular import TabularPredictor

def main():
    print("Starting AutoGluon Training with Class Weights")
    df_train = pd.read_csv("data/acrescope_training_data_with_wind.csv")
    df_train = df_train.dropna(subset=["wind_speed_14d", "wind_direction_14d", "precip_90_60d", "soil_moisture_90_60d", "ndvi_14d", "lst_14d_celsius"])
    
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
        time_limit=3600,
        presets="best_quality",
        excluded_model_types=["NN_TORCH", "FASTAI"],
        ag_args_fit={"num_gpus": 0},
        ag_args_ensemble={"fold_fitting_strategy": "sequential_local"},
        dynamic_stacking=False
    )

    print("\n" + "=" * 70)
    print("MODEL LEADERBOARD")
    print("=" * 70)
    leaderboard = predictor.leaderboard(silent=True)
    print(leaderboard.to_string())

if __name__ == "__main__":
    main()
