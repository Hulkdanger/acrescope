import pandas as pd
import numpy as np
import random
import time
from tqdm.auto import tqdm
import importlib.util
import sys
import onnxruntime as ort

SEED = 42
random.seed(SEED)
np.random.seed(SEED)

HIGH_TP  =  1.0
MED_TP   =  0.5
LOW_FN   = -1.5
HIGH_FP  = -0.25

LOW_THRESH    = 0.15
MEDIUM_THRESH = 0.35

# Load evaluate module to reuse proximity computation
spec = importlib.util.spec_from_file_location('evaluate', 'pipeline/06_evaluate_2025.py')
evaluate = importlib.util.module_from_spec(spec)
sys.modules['evaluate'] = evaluate
spec.loader.exec_module(evaluate)

def main():
    print("Loading data...")
    df_feat = pd.read_csv('data/features_2025_cache.csv')
    df_feat['Date'] = pd.to_datetime(df_feat['Date'], utc=True)
    
    df_history = pd.read_csv('data/fao_ramses_all.csv', usecols=['Latitude','Longitude','Date','locust_present'])
    
    print("Running ML Inference...")
    df_inf = evaluate.run_ml_inference(df_feat, 'model/acrescope_risk.onnx')
    ml_scores = df_inf['ml_score'].values
    labels = df_inf['locust_present'].values
    
    print("Precomputing distances and days for proximity...")
    def to_ns(x): return pd.to_datetime(x, utc=True).view(np.int64)

    pos_hist = df_history[df_history['locust_present'] == 1].copy()
    pos_hist['Date'] = pd.to_datetime(pos_hist['Date'], utc=True)

    test_ns   = to_ns(df_inf['Date'].values)
    test_lats = df_inf['TileLat'].values
    test_lons = df_inf['TileLon'].values
    hist_ns   = to_ns(pos_hist['Date'].values)
    hist_lats = pos_hist['Latitude'].values
    hist_lons = pos_hist['Longitude'].values
    win_ns    = int(180 * 24 * 3600 * 1e9)
    
    precomputed = []
    for i in tqdm(range(len(df_inf)), desc="Precomputing"):
        td, cut = test_ns[i], test_ns[i] - win_ns
        mask = (hist_ns < td) & (hist_ns >= cut)
        if not mask.any():
            precomputed.append((None, None))
            continue
        days = (td - hist_ns[mask]) / 1e9 / 86400.0
        dists = evaluate.haversine_vectorized(test_lats[i], test_lons[i], hist_lats[mask], hist_lons[mask])
        precomputed.append((dists, days))

    n_trials = 1000
    print(f"Running {n_trials} random trials with FP-penalised metric...")
    
    D_RANGE = (10, 600)
    R_RANGE = (5, 120)
    W_RANGE = (0.0, 1.0)
    
    trials = [(random.uniform(*D_RANGE),
               random.uniform(*R_RANGE),
               random.uniform(*W_RANGE))
              for _ in range(n_trials)]
              
    best = dict(score=-1e9, D=None, R=None, W=None)
    log = []
    
    for D, R, W in tqdm(trials, desc="Optimize"):
        scores = np.zeros(len(df_inf))
        for i, (dists, days) in enumerate(precomputed):
            if dists is not None:
                scores[i] = np.max(2.0**(-dists / D) * 2.0**(-days / R))
        prox = np.clip(scores, 0.0, 1.0)
        
        blend = (ml_scores * W + prox * (1.0 - W)).clip(0.0, 1.0)
        levels = np.where(blend < LOW_THRESH, 'Low',
                  np.where(blend < MEDIUM_THRESH, 'Medium', 'High'))
                  
        pts = sum(
            HIGH_TP if (lv == 'High'   and lb == 1) else
            MED_TP  if (lv == 'Medium' and lb == 1) else
            LOW_FN  if (lv == 'Low'    and lb == 1) else
            HIGH_FP if (lv == 'High'   and lb == 0) else 0.0
            for lv, lb in zip(levels, labels)
        )
        
        log.append({'D': D, 'R': R, 'W': W, 'score': pts})
        if pts > best['score']:
            best.update(score=pts, D=D, R=R, W=W)
            
    log_df = pd.DataFrame(log).sort_values('score', ascending=False)
    log_df.to_csv("data/reoptimize_2025_results.csv", index=False)
    
    print("\n── Top 10 ──────────────────────────────────────────────────")
    print(f"{'Rank':>4}  {'D':>7}  {'R':>7}  {'W':>6}  {'Score':>9}")
    print("─" * 42)
    for rank, (_, row) in enumerate(log_df.head(10).iterrows(), 1):
        print(f"{rank:>4}  {row.D:>7.1f}  {row.R:>7.1f}  {row.W:>6.3f}  {row.score:>9.1f}")

    print("\n══ NEW BEST (FP-penalised) ══════════════════════════════════")
    print(f"  D = {best['D']:.2f} km")
    print(f"  R = {best['R']:.2f} days")
    print(f"  W = {best['W']:.4f}  (proximity weight = {1-best['W']:.4f})")
    print(f"  Score = {best['score']:.1f}")
    print("══════════════════════════════════════════════════════════════")
    
    print("\nFinal evaluation of best model:")
    prox_best = np.zeros(len(df_inf))
    for i, (dists, days) in enumerate(precomputed):
        if dists is not None:
            prox_best[i] = np.max(2.0**(-dists / best['D']) * 2.0**(-days / best['R']))
    prox_best = np.clip(prox_best, 0.0, 1.0)
    evaluate.score_with_fp_penalty(df_inf, ml_scores, prox_best, best['W'], label="BEST GRID SEARCH")

if __name__ == "__main__":
    main()
