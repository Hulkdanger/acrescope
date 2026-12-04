# AcreScope

[Download AcreScope on the App Store](https://apps.apple.com/us/app/acrescope/id6752820398)

AcreScope warns farmers when a desert locust swarm is likely to reach their fields. It covers the locust belt from Mauritania to Pakistan, runs in English, French, Arabic and Swahili, and shows a Low, Medium or High risk level for wherever the user is standing.

The risk level comes from a hybrid score. A gradient-boosted model reads satellite data (rainfall, soil moisture, vegetation, land temperature and wind) and estimates whether conditions suit locusts. A second score looks at recent locust sightings and decays with distance and time. I tuned the blend of the two on 2025 data and then tested it, untouched, on the first five months of 2026.

On the 2026 holdout, 86% of High-risk alerts matched real swarms and 93% of swarms were flagged as High or Medium.

This repo has the whole project: the ML pipeline, the Flutter app, the Firebase backend and the website. Most of this README is about the model.

## Results on held-out 2026 data

The test set is every FAO locust report from 1 January to 3 June 2026, snapped to a 0.25° grid (about 28 km), which gives 4,339 tile-days with locusts present. It also has 4,339 tile-days with no locusts. Those come from FAO survey teams that went out and found nothing, plus random land tiles inside locust-belt countries where the survey records ran short. A "swarm" in these numbers means an FAO field report of locusts on that tile on that day.

With the tuned settings, the score put 2,586 tiles in High. 2,231 of them were real (86.3%). Of the 3,423 swarm tiles, 2,231 landed in High and 965 in Medium, so 93.4% were flagged and 227 were missed as Low. Of the 3,096 tiles with no locusts, 355 were wrongly marked High, a false positive rate of 11.5%.

I also scored each half of the hybrid on its own, using the same High cutoff of 0.55:

| Score | ROC AUC | Precision at High | Recall at High |
|---|---|---|---|
| Satellite model only | 0.510 | 51.1% | 25.1% |
| Sighting score only | 0.870 | 84.5% | 73.9% |
| Hybrid (24.5% model, 75.5% sightings) | 0.845 | 86.3% | 65.2% |

The sighting score does most of the work. Adding the satellite model raises the precision of High alerts from 84.5% to 86.3% and moves some borderline tiles from High down to Medium. On its own, the satellite model generalizes weakly to new years, which comes down to how much training data was available (see next steps below). Blending the two gets the reliability of recent sightings plus an environmental signal that can flag areas before anyone reports a swarm there.

Both evaluation scripts are in the repo and need no API keys: `ml/pipeline/08_evaluate_2026.py` prints the confusion counts and `ml/pipeline/09_ablation_2026.py` prints the table above.

## How the score works

For a tile at time t:

```
sighting(t) = max over sightings i in the last 180 days of
              2^(-distance_i / 127.49 km) * 2^(-days_since_i / 7.81 days)

risk(t)     = 0.2448 * model(t) + 0.7552 * sighting(t)

Low < 0.15 <= Medium < 0.55 <= High
```

The sighting score halves every 127 km and every 7.8 days. A report 50 km away from yesterday scores about 0.70. A report 300 km away from two weeks ago scores about 0.06. Taking the maximum instead of a sum means one fresh, nearby report counts for more than a pile of old ones.

Only sightings strictly before the tile's date count, so a report can never vouch for itself.

## The satellite model

### Features

Desert locusts breed after rain. Eggs need damp sand, and the hoppers that hatch need green vegetation to grow into adults. That takes roughly two to three months, so the rainfall and soil moisture features look at the window 90 to 60 days before the date, and the vegetation, temperature and wind features look at the last 14 days.

| Feature | Source | Window |
|---|---|---|
| `precip_anomaly_mm` | NASA GPM IMERG, minus a 2010–2020 CHIRPS climatology for that month | days −90 to −60 |
| `soil_moisture_90_60d` | NASA GLDAS Noah, top 10 cm | days −90 to −60 |
| `ndvi_14d` | MODIS MOD13Q1 vegetation index | last 14 days |
| `lst_anomaly_celsius` | MODIS MOD11A1 daytime land temperature, minus a 2010–2020 MODIS climatology for that month | last 14 days |
| `wind_u_14d`, `wind_v_14d` | ERA5-Land 10 m wind components | last 14 days |
| `is_winter`, `is_spring`, `is_summer`, `is_fall` | from the date | |

Temperature and rainfall go in as anomalies against a 10-year baseline instead of raw values. Raw temperature mostly tells the model which latitude it's at. The anomaly tells it whether this place is unusually warm or wet for the time of year, and that's the signal that matters for breeding.

All features are pulled through Google Earth Engine. The extraction scripts send points in batches of 200 to 1,000, run each request on a thread with a 180-second timeout (Earth Engine's `getInfo()` sometimes hangs forever), retry with exponential backoff, and checkpoint to CSV every five batches so a crash costs minutes instead of hours.

### Training

The training set is 40,074 FAO RAMSES field reports from January 2023 to August 2024. I couldn't get access to FAO's older archive, so that's the whole window: 16,439 where survey teams found locusts and 23,635 where they looked and found none. I used real "absent" reports as negatives because I think random desert points would be too easy: survey teams mostly go to places that already look like locust habitat.

`ml/pipeline/04_train.py` trains with AutoGluon (`best_quality` preset, ROC AUC metric). The winner was an 8-fold bagged CatBoost model with a cross-validated AUC of 0.907.

### Export to ONNX

The production scorer is a Python Cloud Function, and exporting to ONNX means it only needs `onnxruntime`, not AutoGluon. `ml/pipeline/04b_export_onnx.py` pulls one fold's CatBoost model (8,282 trees), dumps it to CatBoost's JSON format, and rebuilds it as an ONNX `TreeEnsembleRegressor` followed by a sigmoid. The script then feeds the same random inputs to CatBoost and to ONNX Runtime and prints the largest difference between their probabilities. The exported file is `ml/model/acrescope_risk.onnx` (38 MB). Its input is a float32 array of the 10 features in the order of the table above.

## Tuning on 2025

`ml/pipeline/06_evaluate_2025.py` builds a 2025 test set from FAO reports on the same 0.25° grid: 13,068 tile-days, 4,374 with locusts. `ml/pipeline/07_tune_blend_2025.py` then runs 1,000 trials of random search over three parameters: the distance half-life (10 to 600 km), the time half-life (5 to 120 days) and the model weight (0 to 1).

Accuracy and AUC were the wrong target here. A farmer who gets a false alarm loses a morning, and one who misses a swarm can lose a season. So each trial is scored with an asymmetric point system:

```
swarm tile marked High      +1.0
swarm tile marked Medium    +0.5
swarm tile marked Low       -1.5   (missed swarm)
empty tile marked High      -0.25  (false alarm)
empty tile marked Low/Med    0
```

The best trial landed on 127.49 km, 7.81 days and a model weight of 0.2448. The next three trials sit between 73 and 145 km and between 5.6 and 8.7 days, so the optimum is a broad region and not a lucky spike. All 1,000 trials are saved in `ml/data/reoptimize_2025_results.csv`.

Nothing from 2026 was used to pick these three values; the 2026 script hard-codes them. The search used a High cutoff of 0.35, and the 2026 evaluation uses 0.55.

## Next steps

The satellite model is where the most accuracy is left to gain, and the main constraint has been data access. I wasn't able to get FAO's historical locust records from before 2023, so the model trained on about 20 months of reports. That's fewer than two seasonal cycles, and it misses the 2019–2021 upsurge, the largest in decades. FAO holds records going back much further, and a larger run on that archive would give the model many more breeding seasons to learn from. I expect that to raise the model's accuracy, and with it the hybrid's. The pipeline is ready for it: the extraction scripts work on any date range, so a bigger run only needs a bigger input file.

With more years of data I'd also validate by time or by spatial block instead of random folds. The model scored 0.907 AUC in AutoGluon's cross-validation and 0.60 and 0.51 on 2025 and 2026. FAO reports cluster in space and time, so random folds put close neighbours of each test row in training. A time-based split gives a more realistic number to tune against. Another direction is forecasting a few weeks ahead instead of the same day, which gives farmers more time to act.

Before a retrain I'd also put every dataset on the same feature definitions. Training and the 2026 set compute anomalies against the 2010–2020 climatology, while the 2025 tuning set uses the same weeks one year earlier. Training also used IMERG V06 precipitation, which NASA has since deprecated, so the evaluation sets moved to V07 (`05c_fix_negative_precip.py`).

## In production

A scheduled Cloud Function (`app/firebase/functions/python/main.py`) runs every day at 06:00 UTC. It builds a 0.5° grid from 10°N to 35°N and 17°W to 70°E (8,925 cells), pulls the satellite features for each cell from Earth Engine in batches of 500, scores them with the ONNX model, writes cells above 0.05 to Firestore for the map, sends push alerts to devices near cells above 0.45, and deletes tiles older than seven days.

The app computes the sighting score on the phone, in a background isolate, with the same 127.49 km and 7.81 day half-lives. It also weights each report by the maturity, behaviour and breeding state that FAO teams record (a laying swarm counts more than scattered immature hoppers).

A TypeScript Cloud Function in `backend/functions` pulls new FAO reports from the RAMSES ArcGIS feed on a schedule and stores them in Firestore. A separate service in `backend/risk-tiles` syncs them into PostGIS and serves vector tiles with Martin.

## Running the evaluation

```bash
cd ml
python -m venv venv && source venv/bin/activate
pip install -r requirements.txt

python pipeline/08_evaluate_2026.py   # 2026 holdout, confusion counts
python pipeline/09_ablation_2026.py   # model vs sightings vs hybrid
python pipeline/07_tune_blend_2025.py # rerun the 2025 search (slower)
```

These three only need the CSVs in `ml/data` and the ONNX model. Rebuilding the datasets from scratch (`01` to `05c`) needs a Google Earth Engine account, and retraining (`04_train.py`) writes several GB of AutoGluon models.

## Repository layout

```
ml/
  pipeline/      numbered scripts, data extraction through evaluation
  experiments/   earlier attempts (raw wind speed, 4:1 class weights, a first proximity sweep)
  data/          FAO history, training set, 2025 and 2026 test sets with features
  model/         acrescope_risk.onnx
app/             Flutter app (iOS, Android), Firestore rules, Python scoring function
backend/
  functions/     FAO ingestion, push notifications, impact stats (TypeScript)
  risk-tiles/    PostGIS schema, Firestore sync, Martin vector tile server
web/             marketing site (React, Vite)
tools/           one-off import scripts, SMAP soil moisture gridding
```

## Data

Locust reports come from the FAO Desert Locust Information Service through the RAMSES observations feed. Satellite and reanalysis data come from NASA GPM IMERG, NASA GLDAS, MODIS, ECMWF ERA5-Land and UCSB CHIRPS, all accessed through Google Earth Engine.
