# GLOBIOM to NUTS Mapping

This repository contains R scripts to map GLOBIOM crop areas (`ACR_COMPARE`) and crop yields (`CROP_DATA_COMPARE`) to NUTS2 statistical regions in Europe.

## Setup

1. **Local Configuration**:
   Copy the `local_config.R.template` file to create a `local_config.R` file:
   ```bash
   cp local_config.R.template local_config.R
   ```
   Edit the paths in `local_config.R` to match your local GDX file and GAMS installation directory:
   - `gdx_path`: Absolute path to your output GDX file (e.g. `C:/Users/.../Model/gdx/a6_r1.gdx`)
   - `gams_dir`: Absolute path to your GAMS system directory containing the DLLs/executables (e.g. `C:/GAMS/52`)

   *Note: `local_config.R` is ignored by Git and will not be committed to the repository.*

2. **Required R Packages**:
   Ensure you have the following R packages installed:
   ```R
   install.packages(c("gdxrrw", "data.table"))
   ```
   *Note: `gdxrrw` requires a local GAMS installation to load the GDX API.*

## Running the Mapping

Run the main mapping script using Rscript or inside R/RStudio:
```bash
Rscript map_to_nuts2.R
```

### What the script does:
1. **Loads configuration** and initializes the GAMS GDX reader.
2. **Loads mapping files** (`mappings/SimU_CR_LU_map.rds` and `mappings/SimU_NUTS_weighted.rds`).
3. **Reads and cleans GDX parameters**:
   - Subsets data to target years (`2000`, `2010`, `2020`).
   - Filters crop technologies (`SS`, `HI`, `LI`, `IR`).
   - Recodes and sums the split irrigated technologies (`IR_basin`, `IR_furrow`, `IR_drip`, `IR_sprink` -> `IR`) in `ACR_COMPARE`.
   - Filters `CROP_DATA_COMPARE` for yield rows where `ALLITEM == SPECIES`.
4. **Calculates Production** at the grid-cell level ($\text{Production} = \text{Area} \times \text{Yield}$).
5. **Maps to SimUs** by matching on Country, AEZ, and ColRow, distributing area and production equally among constituent SimUs.
6. **Maps to NUTS2 regions** using the NUTS shares from `SimU_NUTS_weighted.rds` (automatically handling and cleaning `NaN` values in the shares dataset).
7. **Aggregates** Area and Production to the NUTS2 level and calculates NUTS2 crop yields ($\text{Yield} = \text{Production} / \text{Area}$).
8. **Saves output files** to the `output/` folder.

## Outputs

The outputs are written to the `output/` directory in two formats:
- **`output/mapped_nuts2_data.rds`**: Native R serialized format.
- **`output/mapped_nuts2_data.csv`**: Delimiter-separated tabular format for spreadsheets or other software.

The output tables contain the following columns:
- `NUTS_ID`: 4-character NUTS2 region code.
- `SPECIES`: Crop name.
- `CROPTECH`: Production technology (`SS`, `HI`, `LI`, `IR`).
- `ALLSCEN1`, `ALLSCEN2`, `ALLSCEN3`: Scenario identifiers.
- `AllScenYear`: Scenario year.
- `Area`: Mapped crop area (thousand hectares).
- `Production`: Mapped production.
- `Yield`: Mapped yield (tons/hectare).
