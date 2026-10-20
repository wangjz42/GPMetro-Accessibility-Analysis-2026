# =============================================================================
# Lakes and rivers for the web map — Cumberland & Sagadahoc Counties only
# Standalone (no r5r needed). Run from the RStudio project root.
# Writes web/public/data/lakes.geojson and web/public/data/rivers.geojson
# =============================================================================

library(tigris)
library(sf)
library(dplyr)
options(tigris_use_cache = TRUE)
sf_use_s2(FALSE)
dir.create("web/public/data", recursive = TRUE, showWarnings = FALSE)

water_counties <- c("005", "023")          # Cumberland, Sagadahoc

# Lakes, ponds, wide rivers, and bays as polygons (skip ponds under 4 ha)
lakes <- area_water(state = "ME", county = water_counties, year = 2020) |>
  filter(AWATER > 40000) |>
  st_transform(4326) |>
  transmute(name = FULLNAME)

# Rivers as lines. Census names abbreviate "River" as "Riv"
# (e.g. "Presumpscot Riv"), so match both. Brooks and streams are dropped.
rivers <- linear_water(state = "ME", county = water_counties, year = 2020) |>
  filter(MTFCC == "H3010", grepl("\\bRiv(er)?$", FULLNAME)) |>
  st_transform(4326) |>
  mutate(name = sub("\\bRiv$", "River", FULLNAME)) |>
  group_by(name) |>                        # one feature per river
  summarise(.groups = "drop")

st_write(lakes,  "web/public/data/lakes.geojson",  delete_dsn = TRUE,
         layer_options = "COORDINATE_PRECISION=5", quiet = TRUE)
st_write(rivers, "web/public/data/rivers.geojson", delete_dsn = TRUE,
         layer_options = "COORDINATE_PRECISION=5", quiet = TRUE)

message("Lakes/ponds: ", nrow(lakes))
message("Rivers (", nrow(rivers), "): ", paste(rivers$name, collapse = ", "))
bb <- st_bbox(lakes)
message(sprintf("Lakes extent: lon %.2f to %.2f (should be about -70.8 to -69.7)",
                bb["xmin"], bb["xmax"]))
