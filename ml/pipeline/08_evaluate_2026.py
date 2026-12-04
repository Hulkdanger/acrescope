import pandas as pd
import numpy as np
import importlib.util
import sys

def main():
    print("Loading 2026 Production Test Data...")
    pos = pd.read_csv('data/tiles_features_2026_with_anomalies.csv')
    pos['locust_present'] = 1
    
    neg = pd.read_csv('data/neg_2026_features.csv')
    if 'locust_present' not in neg.columns:
        neg['locust_present'] = 0
    else:
        neg['locust_present'] = 0 # Ensure it's 0
        
    df_feat = pd.concat([pos, neg], ignore_index=True)
    df_feat['Date'] = pd.to_datetime(df_feat['Date'], utc=True)
    print(f"Total 2026 samples: {len(df_feat)} ({len(pos)} Positives, {len(neg)} Negatives)")
    
    print("Loading evaluation module...")
    spec = importlib.util.spec_from_file_location('evaluate', 'pipeline/06_evaluate_2025.py')
    evaluate = importlib.util.module_from_spec(spec)
    sys.modules['evaluate'] = evaluate
    spec.loader.exec_module(evaluate)
    
    print("Loading historical data for proximity scores...")
    df_history = pd.read_csv('data/fao_ramses_all.csv', usecols=['Latitude','Longitude','Date','locust_present'])
    
    # CRITICAL FIX: The historical database only goes up to early 2026. 
    # We must add the 2026 positive test set into df_history so the system 
    # knows about swarms that happened earlier in the year when evaluating later dates.
    pos_hist = pos[['TileLat', 'TileLon', 'Date', 'locust_present']].rename(columns={'TileLat': 'Latitude', 'TileLon': 'Longitude'})
    df_history = pd.concat([df_history, pos_hist], ignore_index=True)
    
    print("Running ML Inference...")
    df_inf = evaluate.run_ml_inference(df_feat, 'model/acrescope_risk.onnx')
    ml_scores = df_inf['ml_score'].values
    labels = df_inf['locust_present'].values
    
    D_best = 127.49
    R_best = 7.81
    W_best = 0.2448
    
    print("Computing Proximity Scores...")
    prox_scores = evaluate.compute_proximity_scores(df_inf, df_history, D=D_best, R=R_best)
    
    blend = (ml_scores * W_best + prox_scores * (1.0 - W_best)).clip(0.0, 1.0)
    
    thresh_high = 0.55
    thresh_low = 0.15
    
    levels = np.where(blend < thresh_low, 'Low', np.where(blend < thresh_high, 'Medium', 'High'))
    
    tp_high = np.sum((levels == 'High') & (labels == 1))
    tp_med  = np.sum((levels == 'Medium') & (labels == 1))
    fn_low  = np.sum((levels == 'Low') & (labels == 1))
    fp_high = np.sum((levels == 'High') & (labels == 0))
    tn      = np.sum((levels != 'High') & (labels == 0))
    
    pts = (tp_high * 1.0) + (tp_med * 0.5) + (fn_low * -1.5) + (fp_high * -0.25)
    max_pts = np.sum(labels == 1) * 1.0
    score_pct = pts / max_pts * 100
    
    print("\n" + "="*50)
    print("2026 LIVE PRODUCTION TEST RESULTS")
    print("="*50)
    print(f"ML Weight: {W_best:.3f}")
    print(f"Prox Weight: {(1.0-W_best):.3f}")
    print(f"High Risk Threshold: >= {thresh_high:.2f}")
    print(f"Low Risk Threshold: < {thresh_low:.2f}")
    print("-" * 50)
    print(f"  True  Positives (High  & swarm)  : {tp_high}")
    print(f"  True  Positives (Med   & swarm)  : {tp_med}")
    print(f"  False Negatives (Low   & swarm)  : {fn_low}")
    print(f"  False Positives (High  & NO swrm): {fp_high}")
    print(f"  True  Negatives (Med/Low, no swm): {tn}")
    print("-" * 50)
    print(f"Total Points: {pts:.1f} / {max_pts:.1f} ({score_pct:.2f}%)")
    
    # Calculate False Positive Rate and False Discovery Rate
    total_negatives = fp_high + tn
    total_high_alarms = tp_high + fp_high
    
    fpr = (fp_high / total_negatives) * 100 if total_negatives > 0 else 0
    fdr = (fp_high / total_high_alarms) * 100 if total_high_alarms > 0 else 0
    
    print("-" * 50)
    print(f"False Positive Rate (FPR)  : {fpr:.1f}%")
    print(f"False Discovery Rate (FDR) : {fdr:.1f}%")
    print(f"High alerts that were real swarms : {tp_high / total_high_alarms * 100:.1f}%")
    print(f"Swarms flagged High or Medium     : {(tp_high + tp_med) / np.sum(labels == 1) * 100:.1f}%")
    print("=" * 50)

if __name__ == "__main__":
    main()
