# =============================================================================
# Transit job accessibility — Cumberland & Sagadahoc Counties, Maine
# Greater Portland Metro bus + walking, Monday 9:00 AM, logistic decay
# Run from the RStudio project root ("Portland Accessability Analysis.Rproj")
# =============================================================================

# Give Java enough memory BEFORE loading r5r
options(java.parameters = "-Xmx4G")

# install.packages(c("r5r", "tigris", "sf", "dplyr", "tidyr", "ggplot2", "scales", "zip"))
library(r5r)
library(tigris)
library(sf)
library(dplyr)
library(tidyr)
library(ggplot2)
library(scales)

options(tigris_use_cache = TRUE)
sf_use_s2(FALSE)

# -----------------------------------------------------------------------------
# 1. Parameters
# -----------------------------------------------------------------------------
counties_fips <- c("005", "023")                     # Cumberland, Sagadahoc
departure     <- as.POSIXct("2026-10-26 09:00:00",   # a Monday inside the feed's
                            format = "%Y-%m-%d %H:%M:%S") # service dates (Oct 18–Nov 17, 2026)
time_window   <- 30   # minutes; averages departures 9:00–9:30 so results aren't
                      # driven by exactly when a bus leaves. Set to 1 for a strict 9:00 snapshot.
decay_median  <- 45   # logistic decay: travel time (min) where jobs count at 50%
decay_sd      <- 10   # logistic decay: steepness (standard deviation, min)
max_trip      <- 120  # ignore trips longer than this (min)

# -----------------------------------------------------------------------------
# 2. Build the r5r data folder (needs the .osm.pbf + a ZIPPED GTFS together)
# -----------------------------------------------------------------------------
data_path <- "r5r_network"
dir.create(data_path, showWarnings = FALSE)

pbf_src <- "planet_-70.559,43.536_-69.65,43.95.osm.pbf"
file.copy(pbf_src, file.path(data_path, "portland.osm.pbf"), overwrite = FALSE)

gtfs_dir <- "mdb-2642-202610190025"
gtfs_zip   <- file.path(normalizePath(data_path, winslash = "/"), "gpmetro_gtfs.zip")
gtfs_files <- list.files(gtfs_dir, pattern = "\\.txt$", full.names = TRUE)
stopifnot(length(gtfs_files) > 0)

# Rebuild the zip if it is missing or empty (an empty zip makes r5r return NULL)
zip_ok <- file.exists(gtfs_zip) && nrow(zip::zip_list(gtfs_zip)) == length(gtfs_files)
if (!zip_ok) {
  unlink(gtfs_zip)
  # "cherry-pick" stores each file under its bare name (agency.txt, stops.txt, ...)
  zip::zip(zipfile = gtfs_zip, files = normalizePath(gtfs_files), mode = "cherry-pick")
}
print(zip::zip_list(gtfs_zip)[, c("filename", "uncompressed_size")])
stopifnot(nrow(zip::zip_list(gtfs_zip)) == length(gtfs_files))

# NOTE: r5r caches the built network as network.dat in this folder.
# If you change the .pbf or GTFS, delete r5r_network/network.dat to rebuild.
r5r_net <- build_network(data_path = data_path, verbose = TRUE)
if (!inherits(r5r_net, "r5r_network")) {
  stop("Network build did not return an r5r_network (got: ",
       paste(class(r5r_net), collapse = "/"), "). See messages above; ",
       "try deleting r5r_network/network.dat and re-running.")
}
print(r5r_net)

# -----------------------------------------------------------------------------
# 3. Origins: block group points
# -----------------------------------------------------------------------------
bgs <- block_groups(state = "ME", county = counties_fips, year = 2020, cb = TRUE) |>
  st_transform(4326)

origins <- bgs |>
  st_point_on_surface() |>
  transmute(id = GEOID)

# -----------------------------------------------------------------------------
# 4. Destinations: census blocks with jobs (LODES WAC 2023, all jobs = C000)
# -----------------------------------------------------------------------------
jobs <- read.csv("me_wac_S000_JT00_2023.csv/me_wac_S000_JT00_2023.csv",
                 colClasses = c(w_geocode = "character")) |>
  select(w_geocode, jobs = C000) |>
  filter(substr(w_geocode, 3, 5) %in% counties_fips)

blocks_sf <- blocks(state = "ME", county = counties_fips, year = 2020) |>
  st_transform(4326)

destinations <- blocks_sf |>
  inner_join(jobs, by = c("GEOID20" = "w_geocode")) |>
  filter(jobs > 0) |>
  st_point_on_surface() |>
  transmute(id = GEOID20, jobs)

cat("Destination blocks:", nrow(destinations),
    "| Total jobs:", comma(sum(destinations$jobs)), "\n")

# -----------------------------------------------------------------------------
# 5. Accessibility with logistic decay
# -----------------------------------------------------------------------------
access <- accessibility(
  r5r_net,
  origins               = origins,
  destinations          = destinations,
  opportunities_colnames = "jobs",
  mode                  = c("WALK", "TRANSIT"),
  departure_datetime    = departure,
  time_window           = time_window,
  percentiles           = 50,
  decay_function        = "logistic",
  cutoffs               = decay_median,
  decay_value           = decay_sd,
  max_trip_duration     = max_trip,
  max_walk_time         = 30,
  progress              = TRUE
)

# Block groups outside the street network / with no transit get 0
bg_access <- bgs |>
  left_join(access |> select(id, accessibility), by = c("GEOID" = "id")) |>
  mutate(accessibility = replace_na(accessibility, 0),
         county = ifelse(substr(GEOID, 3, 5) == "005", "Cumberland", "Sagadahoc"))

write.csv(st_drop_geometry(bg_access) |> select(GEOID, county, accessibility),
          "bg_job_accessibility.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# 6. Map: block groups over a grey Maine
# -----------------------------------------------------------------------------
maine <- counties(state = "ME", cb = TRUE, year = 2020) |> st_transform(4326)

study_bbox <- st_bbox(bgs)
pad <- 0.05

p <- ggplot() +
  geom_sf(data = maine, fill = "grey85", color = "white", linewidth = 0.3) +
  geom_sf(data = bg_access, aes(fill = accessibility), color = NA) +
  geom_sf(data = filter(maine, COUNTYFP %in% counties_fips),
          fill = NA, color = "grey30", linewidth = 0.4) +
  scale_fill_viridis_c(option = "magma", direction = -1,
                       labels = comma, name = "Accessible jobs\n(decay-weighted)") +
  coord_sf(xlim = c(study_bbox["xmin"] - pad, study_bbox["xmax"] + pad),
           ylim = c(study_bbox["ymin"] - pad, study_bbox["ymax"] + pad),
           expand = FALSE) +
  labs(
    title    = "Jobs reachable by Greater Portland Metro bus",
    subtitle = sprintf("Cumberland & Sagadahoc block groups · Monday 9:00 AM (%d-min window) · logistic decay, median %d min, SD %d min",
                       time_window, decay_median, decay_sd),
    caption  = "Data: GP Metro GTFS, OpenStreetMap, LEHD LODES WAC 2023, US Census TIGER"
  ) +
  theme_void(base_size = 11) +
  theme(
    panel.background = element_rect(fill = "aliceblue", color = NA),  # water
    plot.background  = element_rect(fill = "white", color = NA),
    legend.position  = c(0.88, 0.25),
    plot.title       = element_text(face = "bold", size = 15),
    plot.subtitle    = element_text(size = 8.5, color = "grey30"),
    plot.caption     = element_text(size = 7, color = "grey40"),
    plot.margin      = margin(10, 10, 10, 10)
  )

print(p)
ggsave("portland_transit_job_access.png", p, width = 9, height = 9, dpi = 300)

# -----------------------------------------------------------------------------
stop_r5(r5r_net)
rJava::.jgc(R.gc = TRUE)
