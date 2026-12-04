# make_grid.py
import math, geopandas as gpd
from shapely.geometry import Polygon

# TODO: set your bbox (lon/lat) and cell size (degrees)
minx, miny, maxx, maxy = 30.0, -5.0, 55.0, 20.0   # example: East Africa & Arabian Sea
cell = 0.25  # 0.25° ≈ 27–28 km; use 0.1° for ~11 km

polys, ids = [], []
rows = int(math.ceil((maxy-miny)/cell))
cols = int(math.ceil((maxx-minx)/cell))

for r in range(rows):
    for c in range(cols):
        x0 = minx + c*cell; x1 = min(x0+cell, maxx)
        y0 = miny + r*cell; y1 = min(y0+cell, maxy)
        polys.append(Polygon([(x0,y0),(x1,y0),(x1,y1),(x0,y1)]))
        ids.append(f"r{r}_c{c}")

gdf = gpd.GeoDataFrame({"region_id": ids}, geometry=polys, crs="EPSG:4326")
gdf.to_file("regions.geojson", driver="GeoJSON")
print("Wrote regions.geojson with", len(gdf), "cells")

