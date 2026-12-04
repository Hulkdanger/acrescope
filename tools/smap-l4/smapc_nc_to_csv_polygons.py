#!/usr/bin/env python3
import argparse, os, tempfile
import numpy as np
import pandas as pd
from tqdm import tqdm
import xarray as xr
import geopandas as gpd
import rioxarray as rxr
from rasterstats import zonal_stats

def main(args):
    # --- inputs
    nc_path     = args.nc
    polys_path  = args.polygons
    out_csv     = args.out
    var_surface = args.var_surface
    var_root    = args.var_root
    stat        = args.stat    # mean|median
    resample    = args.resample  # e.g., 1D

    # --- open data
    ds = xr.open_dataset(nc_path)
    # auto-detect variable names if not provided
    if var_surface is None:
        for cand in ["sm_surface","soil_moisture_surface","surface_soil_moisture"]:
            if cand in ds.data_vars: var_surface=cand; break
    if var_root is None:
        for cand in ["sm_rootzone","soil_moisture_rootzone","root_zone_soil_moisture"]:
            if cand in ds.data_vars: var_root=cand; break
    if var_surface not in ds.data_vars or var_root not in ds.data_vars:
        raise ValueError(f"Could not find variables. Have: {list(ds.data_vars)}")

    ds = ds[[var_surface, var_root]]

    # --- resample time to daily (or whatever user passed)
    if "time" not in ds.dims and "time" not in ds.coords:
        raise ValueError("No 'time' dimension found in NetCDF.")
    ds_res = ds.resample(time=resample).mean(skipna=True)

    # --- pick CRS to match raster grid
    # If coords are lat/lon -> 4326; else assume EASE-Grid 2.0 -> 6933
    latlon = ("lat" in ds_res.coords and "lon" in ds_res.coords)
    target_crs = "EPSG:4326" if latlon else "EPSG:6933"

    # --- load polygons, ensure region_id field and CRS
    gdf = gpd.read_file(polys_path)
    id_field = args.id_field
    if id_field not in gdf.columns:
        # try common fallbacks
        for cand in ["region_id","id","NAME","name"]:
            if cand in gdf.columns:
                id_field = cand
                break
    if id_field not in gdf.columns:
        raise ValueError(f"'{args.id_field}' column not found in polygons. Columns: {list(gdf.columns)}")
    gdf = gdf.to_crs(target_crs)
    gdf = gdf[[id_field, "geometry"]].rename(columns={id_field: "region_id"})

    # --- iterate over days and compute zonal stats
    times = pd.to_datetime(ds_res.time.values).date
    # initialize output
    first_write = not os.path.exists(out_csv)
    if first_write:
        pd.DataFrame(columns=["region_id","date","sm_surface","sm_rootzone"]).to_csv(out_csv, index=False)

    for d in tqdm(times, desc="Processing days"):
        day = np.datetime64(d)
        da_surf = ds_res[var_surface].sel(time=day)
        da_root = ds_res[var_root].sel(time=day)

        # write CRS and rasterize to temp GeoTIFFs
        da_surf = da_surf.rio.write_crs(target_crs)
        da_root = da_root.rio.write_crs(target_crs)
        with tempfile.TemporaryDirectory() as tmp:
            t_surf = os.path.join(tmp, "surf.tif")
            t_root = os.path.join(tmp, "root.tif")
            da_surf.rio.to_raster(t_surf)
            da_root.rio.to_raster(t_root)

            stats = ["mean"] if stat == "mean" else ["median"]
            zs_surf = zonal_stats(gdf, t_surf, stats=stats, nodata=None, geojson_out=False)
            zs_root = zonal_stats(gdf, t_root, stats=stats, nodata=None, geojson_out=False)

        rows = []
        for i in range(len(gdf)):
            rows.append({
                "region_id": gdf.iloc[i]["region_id"],
                "date": d,
                "sm_surface": zs_surf[i][stat],
                "sm_rootzone": zs_root[i][stat],
            })
        pd.DataFrame(rows).to_csv(out_csv, mode="a", header=False, index=False)

    print(f"Done. Wrote {out_csv}")

if __name__ == "__main__":
    p = argparse.ArgumentParser(description="SMAP L4 NetCDF → per-polygon daily CSV")
    p.add_argument("--nc", required=True, help="Path to NetCDF (.nc)")
    p.add_argument("--polygons", required=True, help="Path to polygons (GeoJSON/SHP/GeoPackage)")
    p.add_argument("--out", required=True, help="Output CSV path")
    p.add_argument("--id_field", default="region_id", help="Polygon field to use as region id")
    p.add_argument("--var_surface", default=None, help="Name of surface SM var (default: auto-detect)")
    p.add_argument("--var_root", default=None, help="Name of root-zone SM var (default: auto-detect)")
    p.add_argument("--stat", default="mean", choices=["mean","median"], help="Zonal statistic")
    p.add_argument("--resample", default="1D", help="Pandas offset alias for time resample (default 1D)")
    args = p.parse_args()
    main(args)

