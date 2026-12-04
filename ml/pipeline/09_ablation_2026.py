"""Score the 2026 holdout with each half of the hybrid score on its own.

Run from ml/:  python pipeline/09_ablation_2026.py
"""
import importlib.util
import sys

import numpy as np
import pandas as pd
from sklearn.metrics import roc_auc_score

spec = importlib.util.spec_from_file_location("evaluate", "pipeline/06_evaluate_2025.py")
ev = importlib.util.module_from_spec(spec)
sys.modules["evaluate"] = ev
spec.loader.exec_module(ev)

D, R, W, HIGH = 127.49, 7.81, 0.2448, 0.55

pos = pd.read_csv("data/tiles_features_2026_with_anomalies.csv")
pos["locust_present"] = 1
neg = pd.read_csv("data/neg_2026_features.csv")
neg["locust_present"] = 0
df = pd.concat([pos, neg], ignore_index=True)
df["Date"] = pd.to_datetime(df["Date"], utc=True)

# Same history as 08_evaluate_2026.py: FAO archive plus earlier 2026 sightings.
hist = pd.read_csv("data/fao_ramses_all.csv", usecols=["Latitude", "Longitude", "Date", "locust_present"])
hist = pd.concat([hist, pos[["TileLat", "TileLon", "Date", "locust_present"]]
                  .rename(columns={"TileLat": "Latitude", "TileLon": "Longitude"})], ignore_index=True)

inf = ev.run_ml_inference(df, "model/acrescope_risk.onnx")
y = inf["locust_present"].values
ml = inf["ml_score"].values
prox = ev.compute_proximity_scores(inf, hist, D=D, R=R)
blend = (ml * W + prox * (1 - W)).clip(0, 1)

print(f"{'score':<10}{'ROC AUC':>9}{'precision@High':>16}{'recall@High':>13}")
for name, s in [("satellite", ml), ("sightings", prox), ("hybrid", blend)]:
    hi = s >= HIGH
    tp = np.sum(hi & (y == 1))
    print(f"{name:<10}{roc_auc_score(y, s):>9.3f}{tp / max(hi.sum(), 1):>16.3f}{tp / y.sum():>13.3f}")
