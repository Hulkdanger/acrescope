"""Firebase Gen 2 Cloud Function – Locust Risk Prediction via ONNX model.

Accepts JSON {lat, lon, date} and returns P(locust_present) derived from
satellite features (NDVI, LST, Soil Moisture, Precipitation) extracted via
Google Earth Engine plus a temporal feature (month_of_year).
"""

from __future__ import annotations

import json
import logging
import os
from datetime import datetime, timedelta
from pathlib import Path

import math

import ee
import firebase_admin
import numpy as np
import onnxruntime as ort
from firebase_admin import firestore as _fb_firestore, messaging
from firebase_functions import https_fn, options, scheduler_fn

# ---------------------------------------------------------------------------
# Firebase & Earth Engine initialisation
# ---------------------------------------------------------------------------

firebase_admin.initialize_app()

try:
    import google.auth
    credentials, project = google.auth.default(
        scopes=[
            "https://www.googleapis.com/auth/earthengine",
            "https://www.googleapis.com/auth/cloud-platform",
        ]
    )
    ee.Initialize(credentials=credentials, project=project)
except Exception as _ee_err:
    logging.getLogger(__name__).warning("EE init failed: %s", _ee_err)

# ---------------------------------------------------------------------------
# ONNX model (loaded once per cold‑start)
# ---------------------------------------------------------------------------

_MODEL_PATH = os.path.join(os.path.dirname(__file__), "acrescope_risk.onnx")
_session: ort.InferenceSession | None = None


def _get_session() -> ort.InferenceSession:
    global _session
    if _session is None:
        if not os.path.exists(_MODEL_PATH):
            raise FileNotFoundError(
                f"ONNX model not found at {_MODEL_PATH}. "
                "Copy ml/model/acrescope_risk.onnx next to main.py."
            )
        _session = ort.InferenceSession(
            str(_MODEL_PATH),
            providers=["CPUExecutionProvider"],
        )
    return _session


def _model_num_features() -> int:
    """Return the number of features the ONNX model expects."""
    return _get_session().get_inputs()[0].shape[1]


# ---------------------------------------------------------------------------
# Earth Engine feature extraction helpers
# ---------------------------------------------------------------------------

_FALLBACK_NDVI = 0.3
_FALLBACK_LST = 300.0        # Kelvin
_FALLBACK_SOIL_MOISTURE = 25.0
_FALLBACK_PRECIP = 2.0


def _safe_extract(info: dict, band: str, fallback: float) -> float:
    """Return a numeric value from an EE reduceRegion result or *fallback*."""
    val = info.get(band)
    if val is None or (isinstance(val, float) and np.isnan(val)):
        return fallback
    return float(val)


def _extract_ndvi(point: ee.Geometry, start: str, end: str) -> float:
    """Mean NDVI from MODIS Terra 16‑day composite (MOD13A2, 1 km)."""
    col = (
        ee.ImageCollection("MODIS/061/MOD13A2")
        .filterDate(start, end)
        .select("NDVI")
    )
    if col.size().getInfo() == 0:
        return _FALLBACK_NDVI

    mean_img = col.mean()
    info = mean_img.reduceRegion(
        reducer=ee.Reducer.mean(),
        geometry=point,
        scale=1000,
    ).getInfo()
    raw = _safe_extract(info, "NDVI", _FALLBACK_NDVI)
    # MODIS NDVI is scaled by 10 000
    return raw / 10_000.0 if abs(raw) > 10 else raw


def _extract_lst(point: ee.Geometry, start: str, end: str) -> float:
    """Mean daytime LST from MODIS Terra (MOD11A2, 1 km)."""
    col = (
        ee.ImageCollection("MODIS/061/MOD11A2")
        .filterDate(start, end)
        .select("LST_Day_1km")
    )
    if col.size().getInfo() == 0:
        return _FALLBACK_LST

    mean_img = col.mean()
    info = mean_img.reduceRegion(
        reducer=ee.Reducer.mean(),
        geometry=point,
        scale=1000,
    ).getInfo()
    raw = _safe_extract(info, "LST_Day_1km", _FALLBACK_LST)
    # MODIS LST is in Kelvin × 0.02 scale factor
    return raw * 0.02 if raw > 1000 else raw


def _extract_soil_moisture(point: ee.Geometry, start: str, end: str) -> float:
    """Mean soil moisture from NASA SMAP (10 km, SSM)."""
    col = (
        ee.ImageCollection("NASA/SMAP/SPL4SMGP/007")
        .filterDate(start, end)
        .select("sm_surface")
    )
    if col.size().getInfo() == 0:
        return _FALLBACK_SOIL_MOISTURE

    mean_img = col.mean()
    info = mean_img.reduceRegion(
        reducer=ee.Reducer.mean(),
        geometry=point,
        scale=11000,
    ).getInfo()
    return _safe_extract(info, "sm_surface", _FALLBACK_SOIL_MOISTURE)


def _extract_precip(point: ee.Geometry, start: str, end: str) -> float:
    """Total precipitation from IMERG V07 (10 km)."""
    col = (
        ee.ImageCollection("NASA/GPM_L3/IMERG_V07")
        .filterDate(start, end)
        .select("precipitation")
    )
    if col.size().getInfo() == 0:
        return _FALLBACK_PRECIP * 30

    sum_img = col.sum()
    info = sum_img.reduceRegion(
        reducer=ee.Reducer.sum(),
        geometry=point,
        scale=11132,
    ).getInfo()
    return _safe_extract(info, "precipitation", _FALLBACK_PRECIP * 30)



def _extract_climatology(point: ee.Geometry, month: int) -> tuple[float, float]:
    """Extract 10-year mean (2010-2020) for LST and Precip for the given month."""
    lst_col = ee.ImageCollection("MODIS/061/MOD11A1") \
        .filter(ee.Filter.calendarRange(2010, 2020, 'year')) \
        .filter(ee.Filter.calendarRange(month, month, 'month')) \
        .select("LST_Day_1km")
    
    lst_mean_raw = lst_col.mean()
    lst_mean_celsius = lst_mean_raw.multiply(0.02).subtract(273.15)
    
    precip_col = ee.ImageCollection("UCSB-CHG/CHIRPS/DAILY") \
        .filter(ee.Filter.calendarRange(2010, 2020, 'year')) \
        .filter(ee.Filter.calendarRange(month, month, 'month'))
    precip_daily_mean = precip_col.mean()
    precip_mean = precip_daily_mean.multiply(30)
    
    combined = lst_mean_celsius.addBands(precip_mean).rename(['lst_mean', 'precip_mean'])
    
    info = combined.reduceRegion(
        reducer=ee.Reducer.mean(),
        geometry=point,
        scale=1000
    ).getInfo()
    
    lst_val = _safe_extract(info, "lst_mean", _FALLBACK_LST - 273.15)
    precip_val = _safe_extract(info, "precip_mean", _FALLBACK_PRECIP * 30)
    return lst_val, precip_val


def _extract_wind(point: ee.Geometry, start: str, end: str) -> tuple[float, float]:
    """Extract mean u and v wind components from ERA5-Land over the 14 day window."""
    era5_col = ee.ImageCollection("ECMWF/ERA5_LAND/HOURLY") \
        .filterDate(start, end) \
        .select(["u_component_of_wind_10m", "v_component_of_wind_10m"])
        
    mean_img = era5_col.mean()
    info = mean_img.reduceRegion(
        reducer=ee.Reducer.mean(),
        geometry=point,
        scale=11132
    ).getInfo()
    
    u_val = _safe_extract(info, "u_component_of_wind_10m", 0.0)
    v_val = _safe_extract(info, "v_component_of_wind_10m", 0.0)
    return u_val, v_val

# ---------------------------------------------------------------------------
# Cloud Function entry‑point (Gen 2, HTTPS)
# ---------------------------------------------------------------------------

@https_fn.on_request(
    region="us-central1",
    memory=options.MemoryOption.GB_1,
    timeout_sec=120,
    cors=options.CorsOptions(cors_origins="*", cors_methods=["POST", "OPTIONS"]),
)
def predict_locust(req: https_fn.Request) -> https_fn.Response:
    """Return locust‑presence probability for a given location and date.

    Expects JSON body::

        {"lat": 12.34, "lon": 56.78, "date": "2025-06-15"}

    Returns::

        {"probability": 0.73, "features": {...}}
    """

    # --- CORS preflight ------------------------------------------------
    if req.method == "OPTIONS":
        return https_fn.Response("", status=204)

    # --- Parse & validate input ----------------------------------------
    try:
        body = req.get_json(silent=True)
        if body is None:
            return https_fn.Response(
                json.dumps({"error": "Request body must be valid JSON."}),
                status=400,
                content_type="application/json",
            )

        lat = body.get("lat")
        lon = body.get("lon")
        date_str = body.get("date")

        if lat is None or lon is None or date_str is None:
            return https_fn.Response(
                json.dumps({"error": "Missing required fields: lat, lon, date."}),
                status=400,
                content_type="application/json",
            )

        lat = float(lat)
        lon = float(lon)
        target_date = datetime.strptime(date_str, "%Y-%m-%d")
    except (ValueError, TypeError) as exc:
        return https_fn.Response(
            json.dumps({"error": f"Invalid input: {exc}"}),
            status=400,
            content_type="application/json",
        )

    # --- Feature engineering via Earth Engine ---------------------------
    point = ee.Geometry.Point([lon, lat])

    short_end = target_date.strftime("%Y-%m-%d")
    short_start = (target_date - timedelta(days=14)).strftime("%Y-%m-%d")
    long_end = (target_date - timedelta(days=60)).strftime("%Y-%m-%d")
    long_start = (target_date - timedelta(days=90)).strftime("%Y-%m-%d")

    month_of_year = target_date.month  # 1‑12
    try:
        ndvi = _extract_ndvi(point, short_start, short_end)
        lst = _extract_lst(point, short_start, short_end)
        soil_moisture = _extract_soil_moisture(point, long_start, long_end)
        precip = _extract_precip(point, long_start, long_end)
        
        # New features
        lst_mean, precip_mean = _extract_climatology(point, month_of_year)
        wind_u, wind_v = _extract_wind(point, short_start, short_end)
        
        lst_anomaly = lst - lst_mean
        precip_anomaly = precip - precip_mean
        
        is_winter = float(month_of_year in [12, 1, 2])
        is_spring = float(month_of_year in [3, 4, 5])
        is_summer = float(month_of_year in [6, 7, 8])
        is_fall = float(month_of_year in [9, 10, 11])
        
    except Exception as exc:
        return https_fn.Response(
            json.dumps({
                "error": "Earth Engine feature extraction failed.",
                "detail": str(exc),
            }),
            status=502,
            content_type="application/json",
        )

    features = {
        "ndvi": ndvi,
        "lst": lst,
        "soil_moisture": soil_moisture,
        "precipitation": precip,
        "month_of_year": month_of_year,
    }

    # --- ONNX inference ------------------------------------------------
    # Build the feature vector to match the model's expected input size.
    # 4-feature model: [precip, soil_moisture, ndvi, lst]
    # 5-feature model: [precip, soil_moisture, ndvi, lst, month_of_year]
    try:
        session = _get_session()
        input_name = session.get_inputs()[0].name
        n_feats = _model_num_features()

        # 10-feature model: [precip_anomaly, soil_moisture, ndvi, lst_anomaly, winter, spring, summer, fall, wind_u, wind_v]
        feat_row = [
            precip_anomaly,
            soil_moisture,
            ndvi,
            lst_anomaly,
            is_winter,
            is_spring,
            is_summer,
            is_fall,
            wind_u,
            wind_v
        ]

        input_array = np.array([feat_row], dtype=np.float32)
        outputs = session.run(None, {input_name: input_array})

        probabilities = outputs[1]  # shape [1, 2]
        probability = float(probabilities[0, 1])  # P(locust_present)

    except FileNotFoundError as exc:
        return https_fn.Response(
            json.dumps({"error": str(exc)}),
            status=500,
            content_type="application/json",
        )
    except Exception as exc:
        return https_fn.Response(
            json.dumps({
                "error": "ONNX inference failed.",
                "detail": str(exc),
            }),
            status=500,
            content_type="application/json",
        )

    # --- Success response ----------------------------------------------
    return https_fn.Response(
        json.dumps({
            "probability": round(probability, 6),
            "features": features,
        }),
        status=200,
        content_type="application/json",
    )


@https_fn.on_request(
    region="us-central1",
    memory=options.MemoryOption.GB_1,
    timeout_sec=120,
    cors=options.CorsOptions(cors_origins="*", cors_methods=["POST", "OPTIONS"]),
)
def predict_locust_v2(req: https_fn.Request) -> https_fn.Response:
    """Return locust‑presence probability for a given location and date.

    Expects JSON body::

        {"lat": 12.34, "lon": 56.78, "date": "2025-06-15"}

    Returns::

        {"probability": 0.73, "features": {...}}
    """

    # --- CORS preflight ------------------------------------------------
    if req.method == "OPTIONS":
        return https_fn.Response("", status=204)

    # --- Parse & validate input ----------------------------------------
    try:
        body = req.get_json(silent=True)
        if body is None:
            return https_fn.Response(
                json.dumps({"error": "Request body must be valid JSON."}),
                status=400,
                content_type="application/json",
            )

        lat = body.get("lat")
        lon = body.get("lon")
        date_str = body.get("date")

        if lat is None or lon is None or date_str is None:
            return https_fn.Response(
                json.dumps({"error": "Missing required fields: lat, lon, date."}),
                status=400,
                content_type="application/json",
            )

        lat = float(lat)
        lon = float(lon)
        target_date = datetime.strptime(date_str, "%Y-%m-%d")
    except (ValueError, TypeError) as exc:
        return https_fn.Response(
            json.dumps({"error": f"Invalid input: {exc}"}),
            status=400,
            content_type="application/json",
        )

    # --- Feature engineering via Earth Engine ---------------------------
    point = ee.Geometry.Point([lon, lat])

    short_end = target_date.strftime("%Y-%m-%d")
    short_start = (target_date - timedelta(days=14)).strftime("%Y-%m-%d")
    long_end = (target_date - timedelta(days=60)).strftime("%Y-%m-%d")
    long_start = (target_date - timedelta(days=90)).strftime("%Y-%m-%d")

    month_of_year = target_date.month  # 1‑12
    try:
        ndvi = _extract_ndvi(point, short_start, short_end)
        lst = _extract_lst(point, short_start, short_end)
        soil_moisture = _extract_soil_moisture(point, long_start, long_end)
        precip = _extract_precip(point, long_start, long_end)
        
        # New features
        lst_mean, precip_mean = _extract_climatology(point, month_of_year)
        wind_u, wind_v = _extract_wind(point, short_start, short_end)
        
        lst_anomaly = lst - lst_mean
        precip_anomaly = precip - precip_mean
        
        is_winter = float(month_of_year in [12, 1, 2])
        is_spring = float(month_of_year in [3, 4, 5])
        is_summer = float(month_of_year in [6, 7, 8])
        is_fall = float(month_of_year in [9, 10, 11])
        
    except Exception as exc:
        return https_fn.Response(
            json.dumps({
                "error": "Earth Engine feature extraction failed.",
                "detail": str(exc),
            }),
            status=502,
            content_type="application/json",
        )

    features = {
        "ndvi": ndvi,
        "lst": lst,
        "soil_moisture": soil_moisture,
        "precipitation": precip,
        "month_of_year": month_of_year,
    }

    # --- ONNX inference ------------------------------------------------
    # Build the feature vector to match the model's expected input size.
    # 4-feature model: [precip, soil_moisture, ndvi, lst]
    # 5-feature model: [precip, soil_moisture, ndvi, lst, month_of_year]
    try:
        session = _get_session()
        input_name = session.get_inputs()[0].name
        n_feats = _model_num_features()

        # 10-feature model: [precip_anomaly, soil_moisture, ndvi, lst_anomaly, winter, spring, summer, fall, wind_u, wind_v]
        feat_row = [
            precip_anomaly,
            soil_moisture,
            ndvi,
            lst_anomaly,
            is_winter,
            is_spring,
            is_summer,
            is_fall,
            wind_u,
            wind_v
        ]

        input_array = np.array([feat_row], dtype=np.float32)
        outputs = session.run(None, {input_name: input_array})

        probabilities = outputs[1]  # shape [1, 2]
        probability = float(probabilities[0, 1])  # P(locust_present)

    except FileNotFoundError as exc:
        return https_fn.Response(
            json.dumps({"error": str(exc)}),
            status=500,
            content_type="application/json",
        )
    except Exception as exc:
        return https_fn.Response(
            json.dumps({
                "error": "ONNX inference failed.",
                "detail": str(exc),
            }),
            status=500,
            content_type="application/json",
        )

    # --- Success response ----------------------------------------------
    return https_fn.Response(
        json.dumps({
            "probability": round(probability, 6),
            "features": features,
        }),
        status=200,
        content_type="application/json",
    )


# ---------------------------------------------------------------------------
# Scheduled Grid Scoring – score_risk_grid
# ---------------------------------------------------------------------------

_logger = logging.getLogger("score_risk_grid")

# Desert locust belt grid: lat 10°N–35°N, lon 17°W–70°E, ~50 km spacing
_LAT_RANGE = (10.0, 35.0)
_LON_RANGE = (-17.0, 70.0)
_GRID_STEP_DEG = 0.5  # ≈ 55 km at the equator
_EE_BATCH_SIZE = 500
_RISK_THRESHOLD = 0.05
_FS_BATCH_LIMIT = 500
_STALE_DAYS = 7

_GRID_FEATURE_SPECS: list[dict] = [
    {
        "name": "precip",
        "collection": "NASA/GPM_L3/IMERG_V07",
        "band": "precipitation",
        "agg": "sum",
        "scale": 11132,
        "window": "long",
        "post_multiply": 1.0,
        "post_add": 0.0,
        "fallback": _FALLBACK_PRECIP * 30,
    },
    {
        "name": "wind_u",
        "collection": "ECMWF/ERA5_LAND/HOURLY",
        "band": "u_component_of_wind_10m",
        "agg": "mean",
        "scale": 11132,
        "window": "short",
        "post_multiply": 1.0,
        "post_add": 0.0,
        "fallback": 0.0,
    },
    {
        "name": "wind_v",
        "collection": "ECMWF/ERA5_LAND/HOURLY",
        "band": "v_component_of_wind_10m",
        "agg": "mean",
        "scale": 11132,
        "window": "short",
        "post_multiply": 1.0,
        "post_add": 0.0,
        "fallback": 0.0,
    },
    {
        "name": "soil_moisture",
        "collection": "NASA/GLDAS/V021/NOAH/G025/T3H",
        "band": "SoilMoi0_10cm_inst",
        "agg": "mean",
        "scale": 27830,
        "window": "long",
        "post_multiply": 1.0,
        "post_add": 0.0,
        "fallback": _FALLBACK_SOIL_MOISTURE,
    },
    {
        "name": "ndvi",
        "collection": "MODIS/061/MOD13Q1",
        "band": "NDVI",
        "agg": "mean",
        "scale": 250,
        "window": "short",
        "post_multiply": 0.0001,
        "post_add": 0.0,
        "fallback": _FALLBACK_NDVI,
    },
    {
        "name": "lst",
        "collection": "MODIS/061/MOD11A1",
        "band": "LST_Day_1km",
        "agg": "mean",
        "scale": 1000,
        "window": "short",
        "post_multiply": 0.02,
        "post_add": -273.15,
        "fallback": _FALLBACK_LST,
    },
]


# -- Grid helpers ----------------------------------------------------------

def _generate_grid() -> list[tuple[float, float]]:
    """Return (lat, lon) pairs covering the desert locust belt at ~50 km spacing."""
    lats = np.arange(_LAT_RANGE[0], _LAT_RANGE[1] + _GRID_STEP_DEG / 2, _GRID_STEP_DEG)
    lons = np.arange(_LON_RANGE[0], _LON_RANGE[1] + _GRID_STEP_DEG / 2, _GRID_STEP_DEG)
    return [
        (round(float(lat), 2), round(float(lon), 2))
        for lat in lats
        for lon in lons
    ]


def _make_ee_fc(points: list[tuple[float, float]]) -> ee.FeatureCollection:
    """Build an EE FeatureCollection of Point features."""
    return ee.FeatureCollection([
        ee.Feature(ee.Geometry.Point([lon, lat]), {"lat": lat, "lng": lon})
        for lat, lon in points
    ])


# -- Batched EE feature extraction -----------------------------------------

def _extract_grid_features(
    grid: list[tuple[float, float]],
    target_date: datetime,
) -> dict[tuple[float, float], dict[str, float]]:
    """Extract all 4 satellite features for every grid point.

    Uses server-side EE reduceRegions to process points in batches of
    ~500, keeping the number of getInfo() calls manageable.
    """
    short_end = target_date.strftime("%Y-%m-%d")
    short_start = (target_date - timedelta(days=14)).strftime("%Y-%m-%d")
    long_end = (target_date - timedelta(days=60)).strftime("%Y-%m-%d")
    long_start = (target_date - timedelta(days=90)).strftime("%Y-%m-%d")

    date_ranges = {
        "short": (short_start, short_end),
        "long": (long_start, long_end),
    }

    batches = [
        grid[i : i + _EE_BATCH_SIZE]
        for i in range(0, len(grid), _EE_BATCH_SIZE)
    ]

    all_features: dict[tuple[float, float], dict[str, float]] = {
        pt: {} for pt in grid
    }

    for spec in _GRID_FEATURE_SPECS:
        d_start, d_end = date_ranges[spec["window"]]

        col = (
            ee.ImageCollection(spec["collection"])
            .filterDate(d_start, d_end)
            .select(spec["band"])
        )
        image = col.sum() if spec["agg"] == "sum" else col.mean()

        if spec["post_multiply"] != 1.0:
            image = image.multiply(spec["post_multiply"])
        if spec["post_add"] != 0.0:
            image = image.add(spec["post_add"])

        band_name = spec["band"]
        # NOTE: Climatology means (lst_mean, precip_mean) are needed for anomalies.
        # We process them similarly, but they require a composite filter over 2010-2020.
        
        for batch_idx, batch in enumerate(batches):
            try:
                fc = _make_ee_fc(batch)
                reduced = image.reduceRegions(
                    collection=fc,
                    reducer=ee.Reducer.mean(),
                    scale=spec["scale"],
                )
                info = reduced.getInfo()
                _known_keys = {"lat", "lng"}

                for feat in info["features"]:
                    props = feat["properties"]
                    pt = (props["lat"], props["lng"])
                    val = props.get(band_name)
                    if val is None:
                        val = props.get("mean")
                    if val is None:
                        for k, v in props.items():
                            if k not in _known_keys and isinstance(v, (int, float)):
                                val = v
                                break
                    if val is None or (isinstance(val, float) and np.isnan(val)):
                        val = spec["fallback"]
                    all_features[pt][spec["name"]] = float(val)

            except Exception as exc:
                _logger.warning(
                    "Batch %d/%d for '%s' failed: %s — using fallbacks",
                    batch_idx + 1,
                    len(batches),
                    spec["name"],
                    exc,
                )
                for pt in batch:
                    all_features[pt].setdefault(spec["name"], spec["fallback"])

    # Extract climatology
    lst_col = ee.ImageCollection("MODIS/061/MOD11A1") \
        .filter(ee.Filter.calendarRange(2010, 2020, 'year')) \
        .filter(ee.Filter.calendarRange(target_date.month, target_date.month, 'month')) \
        .select("LST_Day_1km")
    lst_mean_celsius = lst_col.mean().multiply(0.02).subtract(273.15).rename('lst_mean')
    
    precip_col = ee.ImageCollection("UCSB-CHG/CHIRPS/DAILY") \
        .filter(ee.Filter.calendarRange(2010, 2020, 'year')) \
        .filter(ee.Filter.calendarRange(target_date.month, target_date.month, 'month'))
    precip_mean = precip_col.mean().multiply(30).rename('precip_mean')
    
    clim_img = lst_mean_celsius.addBands(precip_mean)
    
    for batch_idx, batch in enumerate(batches):
        try:
            fc = _make_ee_fc(batch)
            reduced = clim_img.reduceRegions(
                collection=fc,
                reducer=ee.Reducer.mean(),
                scale=11132,
            )
            info = reduced.getInfo()
            for feat in info["features"]:
                props = feat["properties"]
                pt = (props["lat"], props["lng"])
                all_features[pt]["lst_mean"] = _safe_extract(props, "lst_mean", _FALLBACK_LST - 273.15)
                all_features[pt]["precip_mean"] = _safe_extract(props, "precip_mean", _FALLBACK_PRECIP * 30)
        except Exception as exc:
            _logger.warning("Climatology batch failed: %s", exc)
            for pt in batch:
                all_features[pt]["lst_mean"] = _FALLBACK_LST - 273.15
                all_features[pt]["precip_mean"] = _FALLBACK_PRECIP * 30

    return all_features


# -- ONNX batch inference --------------------------------------------------

def _run_grid_inference(
    grid_features: dict[tuple[float, float], dict[str, float]],
    month: int,
) -> dict[tuple[float, float], float]:
    """Run ONNX model on all grid cells. Returns (lat,lon) → P(locust_present)."""
    session = _get_session()
    input_name = session.get_inputs()[0].name
    n_feats = _model_num_features()

    points = list(grid_features.keys())
    rows = []
    for pt in points:
        f = grid_features[pt]
        precip = f.get("precip", _FALLBACK_PRECIP * 30)
        soil_moisture = f.get("soil_moisture", _FALLBACK_SOIL_MOISTURE)
        ndvi = f.get("ndvi", _FALLBACK_NDVI)
        lst = f.get("lst", _FALLBACK_LST)
        
        precip_mean = _safe_extract(f, "precip_mean", _FALLBACK_PRECIP * 30)
        lst_mean = _safe_extract(f, "lst_mean", _FALLBACK_LST - 273.15)
        
        wind_u = f.get("wind_u", 0.0)
        wind_v = f.get("wind_v", 0.0)
        
        precip_anomaly = precip - precip_mean
        lst_anomaly = lst - lst_mean
        
        is_winter = float(month in [12, 1, 2])
        is_spring = float(month in [3, 4, 5])
        is_summer = float(month in [6, 7, 8])
        is_fall = float(month in [9, 10, 11])
        
        row = [
            precip_anomaly,
            soil_moisture,
            ndvi,
            lst_anomaly,
            is_winter,
            is_spring,
            is_summer,
            is_fall,
            wind_u,
            wind_v
        ]
        rows.append(row)

    input_array = np.array(rows, dtype=np.float32)
    outputs = session.run(None, {input_name: input_array})

    probs = np.asarray(outputs[1], dtype=np.float64)
    probs = np.nan_to_num(probs, nan=0.0)
    probs = np.clip(probs, 0.0, 1.0)

    return {pt: float(probs[i, 1]) for i, pt in enumerate(points)}


# -- Firestore writers -----------------------------------------------------

def _write_risk_tiles(
    db,
    scores: dict[tuple[float, float], float],
    grid_features: dict[tuple[float, float], dict[str, float]],
    month: int,
    grid_date_str: str,
    now: datetime,
) -> int:
    """Write high-risk tiles to Firestore ``riskTiles`` collection.

    Only tiles with risk_score > _RISK_THRESHOLD are persisted.
    Uses Firestore batch writes (max 500 per batch).
    Returns the number of documents written.
    """
    tiles = [
        (pt, score)
        for pt, score in scores.items()
        if score > _RISK_THRESHOLD
    ]

    written = 0
    batch = db.batch()
    batch_count = 0

    for pt, score in tiles:
        lat, lon = pt
        doc_id = f"{lat:.2f}_{lon:.2f}"
        doc_ref = db.collection("riskTiles").document(doc_id)
        f = grid_features[pt]
        batch.set(doc_ref, {
            "lat": lat,
            "lng": lon,
            "risk_score": round(score, 6),
            "features": {
                "precip": f.get("precip", 0.0),
                "soil_moisture": f.get("soil_moisture", 0.0),
                "ndvi": f.get("ndvi", 0.0),
                "lst": f.get("lst", 0.0),
                "wind_u": f.get("wind_u", 0.0),
                "wind_v": f.get("wind_v", 0.0),
                "month_of_year": month,
            },
            "timestamp": now,
            "grid_date": grid_date_str,
        })
        batch_count += 1

        if batch_count >= _FS_BATCH_LIMIT:
            batch.commit()
            written += batch_count
            batch = db.batch()
            batch_count = 0

    if batch_count > 0:
        batch.commit()
        written += batch_count

    return written


def _cleanup_stale_tiles(db) -> int:
    """Delete ``riskTiles`` documents with timestamp older than 7 days."""
    cutoff = datetime.utcnow() - timedelta(days=_STALE_DAYS)

    old_docs = (
        db.collection("riskTiles")
        .where("timestamp", "<", cutoff)
        .stream()
    )

    deleted = 0
    batch = db.batch()
    batch_count = 0

    for doc in old_docs:
        batch.delete(doc.reference)
        batch_count += 1
        if batch_count >= _FS_BATCH_LIMIT:
            batch.commit()
            deleted += batch_count
            batch = db.batch()
            batch_count = 0

    if batch_count > 0:
        batch.commit()
        deleted += batch_count

    return deleted


# -- Risk-spike push alerts ------------------------------------------------

_ALERT_RISK_THRESHOLD = 0.45
_FCM_BATCH_SIZE = 500


def _send_risk_alerts(
    db,
    scores: dict[tuple[float, float], float],
    grid_date_str: str,
) -> int:
    """Send FCM push notifications to devices near high-risk tiles.

    Rate-limited to one notification per device per calendar day via the
    ``lastAlertDate`` field on each Push_notifications document.
    """
    high_tiles = [
        (pt, score)
        for pt, score in scores.items()
        if score > _ALERT_RISK_THRESHOLD
    ]

    if not high_tiles:
        return 0

    devices_snap = list(db.collection("Push_notifications").stream())
    if not devices_snap:
        return 0

    devices = []
    for doc in devices_snap:
        d = doc.to_dict()
        d["_ref"] = doc.reference
        devices.append(d)

    messages: list[messaging.Message] = []
    refs_to_update: list = []

    for pt, score in high_tiles:
        tile_lat, tile_lon = pt
        tile_doc_id = f"{tile_lat:.2f}_{tile_lon:.2f}"
        deg_threshold_cache: dict[float, float] = {}

        for dev in devices:
            token = dev.get("fcmToken", "")
            if not token:
                continue

            last_alert = dev.get("lastAlertDate", "")
            if last_alert == grid_date_str:
                continue

            dev_lat = dev.get("latitude", 0.0)
            dev_lon = dev.get("longitude", 0.0)
            dist_km = dev.get("notificationDistanceKm", 50)

            deg_approx = dist_km / 111.0
            if abs(dev_lat - tile_lat) > deg_approx:
                continue
            if abs(dev_lon - tile_lon) > deg_approx:
                continue

            dlat = math.radians(dev_lat - tile_lat)
            dlon = math.radians(dev_lon - tile_lon)
            a = (
                math.sin(dlat / 2) ** 2
                + math.cos(math.radians(tile_lat))
                * math.cos(math.radians(dev_lat))
                * math.sin(dlon / 2) ** 2
            )
            actual_km = 6371.0 * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))

            if actual_km > dist_km:
                continue

            messages.append(
                messaging.Message(
                    notification=messaging.Notification(
                        title="Locust Risk Alert",
                        body=(
                            f"High risk ({int(score * 100)}%) detected "
                            f"{actual_km:.0f} km from your location"
                        ),
                    ),
                    data={
                        "docId": tile_doc_id,
                        "latitude": str(tile_lat),
                        "longitude": str(tile_lon),
                    },
                    token=token,
                )
            )
            refs_to_update.append(dev["_ref"])

            dev["lastAlertDate"] = grid_date_str

    sent = 0
    for i in range(0, len(messages), _FCM_BATCH_SIZE):
        batch = messages[i : i + _FCM_BATCH_SIZE]
        try:
            response = messaging.send_each(batch)
            sent += response.success_count
        except Exception as exc:
            _logger.warning("FCM send_each failed: %s", exc)

    for ref in refs_to_update:
        try:
            ref.update({"lastAlertDate": grid_date_str})
        except Exception:
            pass

    return sent


# -- Scheduled entry-point -------------------------------------------------

@scheduler_fn.on_schedule(
    schedule="every day 06:00",
    timezone="UTC",
    timeout_sec=540,
    memory=options.MemoryOption.GB_2,
    region="us-central1",
)
def score_risk_grid(event: scheduler_fn.ScheduledEvent) -> None:
    """Daily job: score locust risk across the desert-locust belt and persist
    high-risk tiles to Firestore for the Flutter front-end to consume."""

    now = datetime.utcnow()
    target_date = now
    grid_date_str = target_date.strftime("%Y-%m-%d")
    month = target_date.month

    _logger.info("score_risk_grid started for %s", grid_date_str)

    # 1. Generate grid
    grid = _generate_grid()
    _logger.info("Grid contains %d points", len(grid))

    # 2. Extract satellite features via Earth Engine
    grid_features = _extract_grid_features(grid, target_date)
    _logger.info("Feature extraction complete for %d points", len(grid_features))

    # 3. Run ONNX inference
    scores = _run_grid_inference(grid_features, month)
    above = sum(1 for s in scores.values() if s > _RISK_THRESHOLD)
    _logger.info(
        "Inference complete: %d / %d cells above %.2f threshold",
        above,
        len(scores),
        _RISK_THRESHOLD,
    )

    # 4. Write high-risk tiles to Firestore
    db = _fb_firestore.client()
    written = _write_risk_tiles(db, scores, grid_features, month, grid_date_str, now)
    _logger.info("Wrote %d risk tiles to Firestore", written)

    # 5. Send push alerts for high-risk tiles near registered devices
    try:
        alerts_sent = _send_risk_alerts(db, scores, grid_date_str)
        _logger.info("Sent %d risk-spike push alerts", alerts_sent)
    except Exception as exc:
        _logger.warning("Risk-spike alert step failed: %s", exc)

    # 6. Purge stale tiles (> 7 days old)
    try:
        deleted = _cleanup_stale_tiles(db)
        _logger.info("Cleaned up %d stale tiles", deleted)
    except Exception as exc:
        _logger.warning("Stale tile cleanup failed: %s", exc)

    _logger.info("score_risk_grid completed for %s", grid_date_str)
