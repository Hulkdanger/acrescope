#!/usr/bin/env python3
"""
SMAP L4 NetCDF (.nc) → per-polygon daily CSV
- Handles cftime calendars (Julian/360_day/etc.)
- Works with:
  (A) lat/lon as 1-D coords, or
  (B) x/y (EASE-Grid), or
  (C) 2-D lat/lon on "fakedim" grids (pass --lat_name/--lon_name)
- Resamples to daily means and writes rows incrementally.

Example:
  python3 smap_nc_to_csv_polygons.py \
    --nc "$HOME/Desktop/Soil_moisture.nc" \
    --polygons ./regions.geojson \
    --out out/smap_l4_regions_daily.csv \
    --var_surface Geophysical_Data_sm_surface \
    --var_root Geophysical_Data_sm_rootzone \
    --lat_name lat --lon_name lon
"""

import argparse, os, tempfile
import numpy as np
import pandas as pd
import xarray as xr
import geopandas as gpd
import rioxarray as rxr  # enables .rio
from rasterstats import zonal_stats
from rasterio.transform import from_origin
from tqdm import tqdm

def parse_args():
    p = argparse.ArgumentParser(description="SMAP L4 NetCDF → per-polygon daily CSV")
    p.add_argument("--nc", required=True, help="Path to NetCDF (.nc)")
    p.add_argument("--polygons", required=True, help="Path to polygons (GeoJSON/SHP/GPKG)")
    p.add_argument("--out", required=True, help="Output CSV")
    p.add_argument("--id_field", default="region_id", help="Polygon ID field (default: region_id)")
    p.add_argument("--var_surface", default=None, help="Surface SM var name")
    p.add_argument("--var_root",    default=None, help="Root-zone SM var name")
    p.add_argument("--stat", choices=["mean","median"], default="mean", help="Zonal stat")
    p.add_argument("--resample", default="1D", help="Time resample (e.g., 1D, 1W)")
    p.add_argument("--start_date", default=None, help="Filter start date (YYYY-MM-DD)")
    p.add_argument("--end_date",   default=None, help="Filter end date (YYYY-MM-DD)")
    # For 2-D lat/lon grids (dims like fakedim0,fakedim1):
    p.add_argument("--lat_name", default=None, help="Name of 2-D latitude variable (e.g., lat)")
    p.add_argument("--lon_name", default=None, help="Name of 2-D longitude variable (e.g., lon)")
    return p.parse_args()
# add to parse_args():
p.add_argument("--y_dim", default=None, help="Name of Y dimension when no lat/lon exist (e.g., fakedim0)")
p.add_argument("--x_dim", default=None, help="Name of X dimension when no lat/lon exist (e.g., fakedim1)")
p.add_argument("--assume_epsg", default=None, help="CRS to assume for rectified grid (e.g., 6933 for EASE-Grid)")

# then, where we “Figure out spatial dimensions + georeferencing”:
if args.y_dim and args.x_dim:
    # treat as rectified grid in a known CRS
    ydim, xdim = args.y_dim, args.x_dim
    target_crs = f"EPSG:{args.assume_epsg}" if args.assume_epsg else "EPSG:6933"
    latlon_case = "xy"
    transform = None
elif "lat" in ds_res.coords and "lon" in ds_res.coords and ds_res["lat"].ndim == 1 and ds_res["lon"].ndim == 1:
    target_crs, ydim, xdim = "EPSG:4326", "lat", "lon"
    latlon_case = "1d"
    transform = None
elif "x" in ds_res.dims and "y" in ds_res.dims:
    target_crs, ydim, xdim = "EPSG:6933", "y", "x"
    latlon_case = "xy"
    transform = None
else:
    # 2-D lat/lon case (unchanged)
    ...

def pick_var(ds, candidates):
    for c in candidates:
        if c in ds.data_vars:
            return c
    return None

def iso_date_from_cftime(t):
    # robust for cftime or numpy datetime
    y = int(getattr(t, "year", pd.Timestamp(t).year))
    m = int(getattr(t, "month", pd.Timestamp(t).month))
    d = int(getattr(t, "day", pd.Timestamp(t).day))
    return f"{y:04d}-{m:02d}-{d:02d}"

def derive_transform_from_2d_latlon(lat2d, lon2d):
    """
    Given 2-D lat/lon arrays on a rectilinear grid, derive an affine transform.
    Assumes lon increases along x and lat decreases along y (north-up).
    """
    # take first row/col
    x_coords = np.asarray(lon2d[0, :])
    y_coords = np.asarray(lat2d[:, 0])

    # check monotonicity (basic)
    if not (np.all(np.diff(x_coords) > 0) or np.all(np.diff(x_coords) < 0)):
        raise ValueError("Cannot derive transform: longitudes not monotonic along x.")
    if not (np.all(np.diff(y_coords) > 0) or np.all(np.diff(y_coords) < 0)):
        raise ValueError("Cannot derive transform: latitudes not monotonic along y.")

    # resolution (median spacing)
    resx = float(np.median(np.diff(x_coords)))
    resy = float(np.median(np.diff(y_coords)))

    # top-left corner and pixel sizes
    west = float(x_coords.min()) if resx > 0 else float(x_coords.max())
    north = float(y_coords.max()) if resy > 0 else float(y_coords.min())

    # y pixel size must be positive in from_origin; we'll use abs and rely on north
    transform = from_origin(west, north, abs(resx), abs(resy))
    return transform

def main():
    args = parse_args()

    # Open with cftime enabled (warning about use_cftime is harmless)
    ds = xr.open_dataset(args.nc, decode_times=True, use_cftime=True)

    # Pick variables
    var_surface = args.var_surface or pick_var(ds, [
        "sm_surface","Geophysical_Data_sm_surface",
        "soil_moisture_surface","surface_soil_moisture"
    ])
    var_root = args.var_root or pick_var(ds, [
        "sm_rootzone","Geophysical_Data_sm_rootzone",
        "soil_moisture_rootzone","root_zone_soil_moisture"
    ])
    if var_surface is None or var_root is None:
        raise ValueError(f"Could not find variables. Have: {list(ds.data_vars)}")

    ds = ds[[var_surface, var_root]]

    # Time → daily (or user choice)
    if "time" not in ds.dims and "time" not in ds.coords:
        raise ValueError("No 'time' dimension found.")
    ds_res = ds.resample(time=args.resample).mean(skipna=True)
    if args.start_date or args.end_date:
        start = args.start_date or str(ds_res.time.values[0])
        end   = args.end_date   or str(ds_res.time.values[-1])
        ds_res = ds_res.sel(time=slice(start, end))

    # Figure out spatial dimensions + georeferencing
    # Case A: 1-D lat/lon coords
    if "lat" in ds_res.coords and "lon" in ds_res.coords and ds_res["lat"].ndim == 1 and ds_res["lon"].ndim == 1:
        target_crs, ydim, xdim = "EPSG:4326", "lat", "lon"
        latlon_case = "1d"
        transform = None

    # Case B: x/y dims (EASE-Grid)
    elif "x" in ds_res.dims and "y" in ds_res.dims:
        target_crs, ydim, xdim = "EPSG:6933", "y", "x"
        latlon_case = "xy"
        transform = None

    # Case C: 2-D lat/lon with fakedim grid → need --lat_name/--lon_name
    else:
        if not args.lat_name or not args.lon_name or args.lat_name not in ds_res.variables or args.lon_name not in ds_res.variables:
            raise ValueError(
                "Unsupported spatial dims. For 2-D lat/lon grids, pass --lat_name and --lon_name "
                f"(available vars: {list(ds_res.variables)[:20]} ...)"
            )
        lat2d = ds_res[args.lat_name]
        lon2d = ds_res[args.lon_name]
        if lat2d.ndim != 2 or lon2d.ndim != 2:
            raise ValueError("lat_name/lon_name must refer to 2-D variables.")

        # assume the data vars use the same two spatial dims (order may be [time, y, x])
        dims = ds_res[var_surface].dims
        # pick the last two as spatial
        ydim, xdim = dims[-2], dims[-1]
        target_crs = "EPSG:4326"
        transform = derive_transform_from_2d_latlon(lat2d.transpose(ydim, xdim).values,
                                                    lon2d.transpose(ydim, xdim).values)
        latlon_case = "2d"

    # Load polygons & ensure CRS
    gdf = gpd.read_file(args.polygons)
    id_field = args.id_field if args.id_field in gdf.columns else None
    if id_field is None:
        for c in ["region_id","id","NAME","name"]:
            if c in gdf.columns:
                id_field = c
                break
    if id_field is None:
        raise ValueError(f"ID field not found in polygons. Columns: {list(gdf.columns)}")
    gdf = gdf.to_crs(target_crs)
    gdf = gdf[[id_field, "geometry"]].rename(columns={id_field: "region_id"})

    # Prepare output
    first_write = not os.path.exists(args.out)
    if first_write:
        pd.DataFrame(columns=["region_id","date","sm_surface","sm_rootzone"]).to_csv(args.out, index=False)

    times = list(ds_res["time"].values)
    stat_list = ["mean"] if args.stat == "mean" else ["median"]

    for idx, t in enumerate(tqdm(times, desc="Processing days")):
        date_str = iso_date_from_cftime(t)

        da_surf = ds_res[var_surface].isel(time=idx)
        da_root = ds_res[var_root].isel(time=idx)

        # Georeference for writing GeoTIFFs (case-dependent)
        if latlon_case == "1d":
            da_surf = (da_surf
                       .rio.set_spatial_dims(x_dim=xdim, y_dim=ydim, inplace=False)
                       .rio.write_crs(target_crs, inplace=False))
            da_root = (da_root
                       .rio.set_spatial_dims(x_dim=xdim, y_dim=ydim, inplace=False)
                       .rio.write_crs(target_crs, inplace=False))
        elif latlon_case == "xy":
            da_surf = da_surf.rio.set_spatial_dims(x_dim=xdim, y_dim=ydim, inplace=False).rio.write_crs(target_crs, inplace=False)
            da_root = da_root.rio.set_spatial_dims(x_dim=xdim, y_dim=ydim, inplace=False).rio.write_crs(target_crs, inplace=False)
        else:  # "2d" with derived transform
            # rename spatial dims to 'y','x' so rioxarray can accept a transform
            da_surf = (da_surf.rename({ydim: "y", xdim: "x"})
                               .rio.write_crs(target_crs, inplace=False)
                               .rio.write_transform(transform, inplace=False)
                               .rio.set_spatial_dims(x_dim="x", y_dim="y", inplace=False))
            da_root = (da_root.rename({ydim: "y", xdim: "x"})
                               .rio.write_crs(target_crs, inplace=False)
                               .rio.write_transform(transform, inplace=False)
                               .rio.set_spatial_dims(x_dim="x", y_dim="y", inplace=False))

        # Zonal stats via tiny temp GeoTIFFs
        with tempfile.TemporaryDirectory() as tmp:
            tif_surf = os.path.join(tmp, "surf.tif")
            tif_root = os.path.join(tmp, "root.tif")
            da_surf.rio.to_raster(tif_surf)
            da_root.rio.to_raster(tif_root)

            zs_surf = zonal_stats(gdf, tif_surf, stats=stat_list, nodata=None, geojson_out=False)
            zs_root = zonal_stats(gdf, tif_root, stats=stat_list, nodata=None, geojson_out=False)

        rows = []
        for i in range(len(gdf)):
            rows.append({
                "region_id": gdf.iloc[i]["region_id"],
                "date": date_str,  # 'YYYY-MM-DD'
                "sm_surface": zs_surf[i][args.stat],
                "sm_rootzone": zs_root[i][args.stat],
            })
        pd.DataFrame(rows).to_csv(args.out, mode="a", header=False, index=False)

    print(f"Done. Wrote {args.out}")

if __name__ == "__main__":
    main()

