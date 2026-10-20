# =============================================================================
# Export half-hourly transit job accessibility for the Svelte web map
# Origins: populated 2020 census blocks (POP20 > 0)
# 5:00 AM – 11:00 PM, every 30 min, Monday 2026-10-26
# Run from the RStudio project root. Writes web/public/data/*.geojson
# =============================================================================

options(java.parameters = "-Xmx4G")

# install.packages("purrr")
library(r5r)
library(tigris)
library(sf)
library(dplyr)
library(tidyr)
library(purrr)

options(tigris_use_cache = TRUE)
sf_use_s2(FALSE)

# --- Parameters (same as portland_accessibility.R) ---------------------------
counties_fips <- c("005", "023")
day           <- "2026-10-26"
time_window   <- 30   # = slider step, so each slot averages its own half hour
decay_median  <- 45
decay_sd      <- 10
max_trip      <- 120

# --- Network (reuses r5r_network/network.dat built by the main script) -------
r5r_net <- build_network(data_path = "r5r_network")
stopifnot(inherits(r5r_net, "r5r_network"))

# --- Census blocks (2020 TIGER files include population as POP20) -----------
blocks_sf <- blocks(state = "ME", county = counties_fips, year = 2020) |>
  st_transform(4326)

# --- Origins: populated blocks only ------------------------------------------
pop_blocks <- blocks_sf |> filter(POP20 > 0)
origins <- pop_blocks |> st_point_on_surface() |> transmute(id = GEOID20)
message(nrow(origins), " populated blocks (of ", nrow(blocks_sf), ")")

# --- Destinations: blocks with jobs ------------------------------------------
jobs <- read.csv("me_wac_S000_JT00_2023.csv/me_wac_S000_JT00_2023.csv",
                 colClasses = c(w_geocode = "character")) |>
  select(w_geocode, jobs = C000) |>
  filter(substr(w_geocode, 3, 5) %in% counties_fips, jobs > 0)

destinations <- blocks_sf |>
  inner_join(jobs, by = c("GEOID20" = "w_geocode")) |>
  st_point_on_surface() |>
  transmute(id = GEOID20, jobs)

# --- Accessibility for every half hour ---------------------------------------
times <- seq(as.POSIXct(paste(day, "05:00:00")),
             as.POSIXct(paste(day, "23:00:00")), by = "30 min")

# Each slot is saved as it finishes, so if R stops you can re-run and it
# picks up where it left off. Delete the folder to recompute from scratch.
cache_dir <- "acc_cache_blocks"
dir.create(cache_dir, showWarnings = FALSE)

acc <- map_dfr(seq_along(times), function(i) {
  dt <- times[i]
  f  <- file.path(cache_dir, format(dt, "slot_%H%M.rds"))
  if (file.exists(f)) return(readRDS(f))
  t0 <- Sys.time()
  res <- accessibility(
    r5r_net,
    origins                = origins,
    destinations           = destinations,
    opportunities_colnames = "jobs",
    mode                   = c("WALK", "TRANSIT"),
    departure_datetime     = dt,
    time_window            = time_window,
    percentiles            = 50,
    decay_function         = "logistic",
    cutoffs                = decay_median,
    decay_value            = decay_sd,
    max_trip_duration      = max_trip,
    max_walk_time          = 30,
    progress               = FALSE
  ) |>
    transmute(id, slot = format(dt, "acc_%H%M"), accessibility = round(accessibility))
  saveRDS(res, f)
  message(sprintf("[%d/%d] %s done in %.1f min", i, length(times), format(dt, "%H:%M"),
                  as.numeric(difftime(Sys.time(), t0, units = "mins"))))
  res
})

# --- Walk-only baseline: jobs reachable on foot (same every time of day) -----
walk_file <- file.path(cache_dir, "walk.rds")
if (file.exists(walk_file)) {
  acc_walk <- readRDS(walk_file)
} else {
  acc_walk <- accessibility(
    r5r_net,
    origins                = origins,
    destinations           = destinations,
    opportunities_colnames = "jobs",
    mode                   = "WALK",
    departure_datetime     = times[1],
    decay_function         = "logistic",
    cutoffs                = decay_median,
    decay_value            = decay_sd,
    max_trip_duration      = max_trip,
    max_walk_time          = 30,       # same walking limit as the transit runs
    progress               = FALSE
  ) |>
    transmute(id, acc_walk = round(accessibility))
  saveRDS(acc_walk, walk_file)
}

# --- Per-block summaries -----------------------------------------------------
bus_flags <- acc |>
  left_join(acc_walk, by = "id") |>
  mutate(acc_walk = replace_na(acc_walk, 0)) |>
  group_by(id) |>
  summarise(acc_walk     = first(acc_walk),
            acc_max      = max(accessibility),
            bus_gain_max = max(accessibility - acc_walk), .groups = "drop") |>
  # no_bus = bus never adds more than 10 jobs or 1% over walking, at any time of day
  mutate(no_bus = as.integer(bus_gain_max < pmax(10, 0.01 * acc_walk)))

# --- Wide table: one column per slot (acc_0500 ... acc_2300) -----------------
wide <- pivot_wider(acc, names_from = slot, values_from = accessibility)

web <- pop_blocks |>
  transmute(GEOID = GEOID20,
            county = ifelse(COUNTYFP20 == "005", "Cumberland", "Sagadahoc"),
            pop = POP20) |>
  inner_join(wide, by = c("GEOID" = "id")) |>            # drops blocks off the street network
  inner_join(select(bus_flags, id, acc_walk, acc_max, no_bus), by = c("GEOID" = "id")) |>
  filter(acc_max > 0) |>                                 # drop blocks with 0 jobs all day
  select(-acc_max)

message(nrow(web), " blocks kept (", nrow(pop_blocks) - nrow(web),
        " populated blocks dropped: off the network or 0 jobs all day); ",
        sum(web$no_bus), " have no useful bus service")

# Full-resolution block outlines are large; simplify if rmapshaper is installed
# (install.packages("rmapshaper") — keeps shared borders between blocks intact)
if (requireNamespace("rmapshaper", quietly = TRUE)) {
  web <- rmapshaper::ms_simplify(web, keep = 0.2, keep_shapes = TRUE)
} else {
  message("rmapshaper not installed: writing unsimplified block outlines (larger file)")
}

maine <- counties(state = "ME", cb = TRUE, year = 2020) |>
  st_transform(4326) |>
  select(NAME)

# --- Write for the website ---------------------------------------------------
dir.create("web/public/data", recursive = TRUE, showWarnings = FALSE)
st_write(web,   "web/public/data/access.geojson", delete_dsn = TRUE,
         layer_options = "COORDINATE_PRECISION=5", quiet = TRUE)
st_write(maine, "web/public/data/maine.geojson",  delete_dsn = TRUE,
         layer_options = "COORDINATE_PRECISION=5", quiet = TRUE)

# --- Lakes and rivers ---------------------------------------------------------
# Moved to its own script so it can be run on its own
source("export_water.R")
# --- end water ----------------------------------------------------------------

# --- Bus routes (from the GTFS route shapes) ----------------------------------
# Also runs on its own. Writes web/public/data/routes.geojson
gtfs   <- "mdb-2642-202610190025"
trips  <- read.csv(file.path(gtfs, "trips.txt"), colClasses = "character") |>
  filter(service_id == "School Day", shape_id != "")
routes <- read.csv(file.path(gtfs, "routes.txt"), colClasses = "character")

bus_routes <- read.csv(file.path(gtfs, "shapes.txt"), colClasses = c(shape_id = "character")) |>
  filter(shape_id %in% trips$shape_id) |>
  arrange(shape_id, shape_pt_sequence) |>
  st_as_sf(coords = c("shape_pt_lon", "shape_pt_lat"), crs = 4326) |>
  group_by(shape_id) |>
  summarise(do_union = FALSE) |>                 # keep point order
  st_cast("LINESTRING") |>
  left_join(distinct(trips, shape_id, route_id), by = "shape_id") |>
  group_by(route_id) |>
  summarise(.groups = "drop") |>                  # one feature per route
  left_join(select(routes, route_id, route = route_short_name, name = route_long_name),
            by = "route_id") |>
  select(route, name)

st_write(bus_routes, "web/public/data/routes.geojson", delete_dsn = TRUE,
         layer_options = "COORDINATE_PRECISION=5", quiet = TRUE)
message("Bus routes: ", nrow(bus_routes))
# --- end bus routes -----------------------------------------------------------

message("Wrote ", nrow(web), " blocks x ", length(times), " time slots.")
message("File size: ", round(file.size("web/public/data/access.geojson") / 1e6, 1), " MB")

stop_r5(r5r_net)
