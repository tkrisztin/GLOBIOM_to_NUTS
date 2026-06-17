# Script to map GLOBIOM crop areas and yields to NUTS2 regions
# This script loads local config, reads GDX data, and aggregates to NUTS2 level.

suppressPackageStartupMessages({
  library(gdxrrw)
  library(data.table)
})

# 1. Load Local Configuration
config_file <- "local_config.R"
if (!file.exists(config_file)) {
  stop(paste("Configuration file 'local_config.R' not found.",
             "Please copy 'local_config.R.template' to 'local_config.R' and set your paths."))
}
source(config_file)

if (!exists("gdx_path") || !file.exists(gdx_path)) {
  stop(paste("GDX file not found at path specified in config:", ifelse(exists("gdx_path"), gdx_path, "NULL")))
}

if (!exists("gams_dir") || !dir.exists(gams_dir)) {
  stop(paste("GAMS directory not found at path specified in config:", ifelse(exists("gams_dir"), gams_dir, "NULL")))
}

# 2. Initialize GDX API
igdx(gams_dir)
if (!igdx()) {
  stop("Failed to initialize GDX library with specified GAMS directory.")
}

cat("Successfully initialized GDX reader using GAMS from:", gams_dir, "\n")
cat("Reading from GDX file:", gdx_path, "\n")

# 3. Read Mapping Files
cat("Loading mapping files...\n")
simu_cr_lu <- readRDS("mappings/SimU_CR_LU_map.rds")
simu_nuts <- readRDS("mappings/SimU_NUTS_weighted.rds")

setDT(simu_cr_lu)
setDT(simu_nuts)

# Convert mapping columns to appropriate types
simu_cr_lu[, SimUID := as.integer(SimUID)]
simu_cr_lu[, ALLCOLROW := as.character(ALLCOLROW)]
simu_cr_lu[, AezClass := as.character(AezClass)]
simu_cr_lu[, ALLCOUNTRY := as.character(ALLCOUNTRY)]

simu_nuts[, SimUID := as.integer(SimUID)]
simu_nuts[, NUTS_ID := as.character(NUTS_ID)]

# Filter NUTS mapping to NUTS2 (length 4)
simu_nuts2 <- simu_nuts[nchar(NUTS_ID) == 4]

# 4. Load and Clean GDX Datasets
cat("Reading crop area (ACR_COMPARE) and yields (CROP_DATA_COMPARE)...\n")

acr_raw <- rgdx.param(gdx_path, "ACR_COMPARE")
crop_raw <- rgdx.param(gdx_path, "CROP_DATA_COMPARE")

setDT(acr_raw)
setDT(crop_raw)

# Convert factor columns to character for safety and speed
for (col in colnames(acr_raw)) {
  if (is.factor(acr_raw[[col]])) acr_raw[, (col) := as.character(get(col))]
}
for (col in colnames(crop_raw)) {
  if (is.factor(crop_raw[[col]])) crop_raw[, (col) := as.character(get(col))]
}

# Filter years to 2000, 2010, 2020
target_years <- c("2000", "2010", "2020")
acr_raw <- acr_raw[AllScenYear %in% target_years]
crop_raw <- crop_raw[ScenYear %in% target_years]

# Filter yield parameter to rows where ALLITEM == SPECIES (representing yield)
yields <- crop_raw[ALLITEM == SPECIES]

# Match crop technologies:
# GDX Area CROPTECH has HI, LI, SS, and IR split: IR_basin, IR_furrow, IR_drip, IR_sprink
# GDX Yield ALLTECH has HI, LI, SS, and IR
cat("Recoding crop technologies and aggregating area...\n")

# Recode specific irrigation technologies to IR in area
acr_raw[CROPTECH %in% c("IR_basin", "IR_furrow", "IR_drip", "IR_sprink"), CROPTECH := "IR"]

# Keep only the production systems SS, HI, LI, IR
target_techs <- c("SS", "HI", "LI", "IR")
acr_raw <- acr_raw[CROPTECH %in% target_techs]
yields <- yields[ALLTECH %in% target_techs]

# Aggregate area to sum up the split IR areas
# This aggregates area by Country, LUID, AEZ, Species, Tech, Scenario, and Year
area_agg <- acr_raw[, .(Area = sum(ACR_COMPARE)), by = .(
  COUNTRY, AllColRow, AEZCLASS, SPECIES, CROPTECH, ALLSCEN1, ALLSCEN2, ALLSCEN3, AllScenYear
)]

# 5. Join Area and Yield to Calculate Production
cat("Joining Area and Yield...\n")

# Select relevant yield columns for joining
yields_subset <- yields[, .(
  COUNTRY, AllColRow, AEZCLASS, SPECIES, ALLTECH, ALLSCEN1, ALLSCEN2, ALLSCEN3, ScenYear,
  Yield = CROP_DATA_COMPARE
)]

# Join on Country, LUID, AEZ, Crop, Technology, Scenario, Year
merged_data <- merge(
  area_agg, yields_subset,
  by.x = c("COUNTRY", "AllColRow", "AEZCLASS", "SPECIES", "CROPTECH", "ALLSCEN1", "ALLSCEN2", "ALLSCEN3", "AllScenYear"),
  by.y = c("COUNTRY", "AllColRow", "AEZCLASS", "SPECIES", "ALLTECH", "ALLSCEN1", "ALLSCEN2", "ALLSCEN3", "ScenYear"),
  all.x = TRUE
)

# Replace missing yields with NA (if any crop area has no corresponding yield)
merged_data[is.na(Yield), Yield := 0]

# Calculate production in the grid cell
merged_data[, Production := Area * Yield]

# 6. Map LUID-level Data to SimUs
cat("Downscaling LUID data to SimUs...\n")

# Find SimUs mapping to each (AllColRow, AEZCLASS, COUNTRY) group
# We join on Country, ColRow, and AEZ
simu_matched <- merge(
  merged_data, simu_cr_lu,
  by.x = c("AllColRow", "AEZCLASS", "COUNTRY"),
  by.y = c("ALLCOLROW", "AezClass", "ALLCOUNTRY"),
  allow.cartesian = TRUE
)

# Count number of SimUs per group to distribute the area/production equally
simu_matched[, num_SimUIDs := .N, by = .(AllColRow, AEZCLASS, COUNTRY, SPECIES, CROPTECH, ALLSCEN1, ALLSCEN2, ALLSCEN3, AllScenYear)]

# Distribute area and production equally among SimUs within the same group
simu_matched[, SimU_Area := Area / num_SimUIDs]
simu_matched[, SimU_Production := Production / num_SimUIDs]

# 7. Map SimU Data to NUTS2 Regions
cat("Mapping SimU data to NUTS2 regions...\n")

# Replace NaN/NA/Inf in NUTS shares with 0 to prevent propagation of NaN values
simu_nuts2 <- copy(simu_nuts2)
simu_nuts2[is.na(area.share) | is.nan(area.share) | is.infinite(area.share), area.share := 0]

# Join with NUTS weighted shares
nuts2_mapped <- merge(
  simu_matched, simu_nuts2,
  by = "SimUID",
  allow.cartesian = TRUE
)

# Multiply by NUTS2 area share
nuts2_mapped[, NUTS2_Area := SimU_Area * area.share]
nuts2_mapped[, NUTS2_Production := SimU_Production * area.share]

# 8. Aggregate at NUTS2 level
cat("Aggregating to NUTS2 level...\n")
nuts2_agg <- nuts2_mapped[, .(
  Area = sum(NUTS2_Area, na.rm = TRUE),
  Production = sum(NUTS2_Production, na.rm = TRUE)
), by = .(
  NUTS_ID, SPECIES, CROPTECH, ALLSCEN1, ALLSCEN2, ALLSCEN3, AllScenYear
)]

# Calculate yield at NUTS2 level
nuts2_agg[, Yield := ifelse(Area > 0, Production / Area, 0)]

# 9. Save output
dir.create("output", showWarnings = FALSE)
output_rds <- "output/mapped_nuts2_data.rds"
output_csv <- "output/mapped_nuts2_data.csv"

cat("Saving mapped data to files...\n")
saveRDS(nuts2_agg, output_rds)
fwrite(nuts2_agg, output_csv)

cat("Success! Results written to:\n")
cat(" - RDS format:", output_rds, "\n")
cat(" - CSV format:", output_csv, "\n")

# Print some quick statistics/sample of mapped data
cat("\nSummary of mapped NUTS2 data:\n")
print(summary(nuts2_agg[, .(Area, Yield)]))
cat("\nSample of mapped NUTS2 data (first 10 rows):\n")
print(head(nuts2_agg, 10))
