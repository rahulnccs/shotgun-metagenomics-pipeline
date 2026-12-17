#!/usr/bin/env bash
# ==============================================================================
# Step 9 (Assembly Branch): Cohort Dereplication (dRep), Taxonomy (GTDB-Tk)
#                           & MAG Abundance Quantification (CoverM)
# 1. dRep collapses redundant MAGs across samples into species-level reps (95% ANI)
# 2. GTDB-Tk assigns standardized bacterial/archaeal taxonomy
# 3. CoverM maps all samples' clean reads to the non-redundant MAG catalog
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/config.env}"
source "$CONFIG_FILE"

THREADS="${NSLOTS:-${SLURM_CPUS_PER_TASK:-$MAG_QC_CPUS}}"
PASS_BINS_DIR="${OUTPUT_DIR}/08_checkm2/passed_bins"
FINAL_DIR="${OUTPUT_DIR}/09_mag_catalog"
DREP_DIR="${FINAL_DIR}/drep"
GTDB_DIR="${FINAL_DIR}/gtdbtk"
COVERM_DIR="${FINAL_DIR}/coverm"
mkdir -p "$DREP_DIR" "$GTDB_DIR" "$COVERM_DIR"

[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_MAG_QC_TAX"

# --- 9A. Dereplicate MAGs at 95% ANI (species-level representatives) ---
echo "[$(date +'%F %T')] Running dRep (ANI=${DREP_ANI:-0.95}) on passed MAGs..."
dRep dereplicate "$DREP_DIR" \
    -g "${PASS_BINS_DIR}"/*.fa \
    -p "$THREADS" \
    -sa "${DREP_ANI:-0.95}" \
    -comp "${MAG_MIN_COMPLETENESS:-50}" \
    -con "${MAG_MAX_CONTAMINATION:-10}"

DEREP_GENOMES="${DREP_DIR}/dereplicated_genomes"

# --- 9B. Taxonomic Classification (GTDB-Tk) ---
echo "[$(date +'%F %T')] Running GTDB-Tk classify_wf on dereplicated MAGs..."
export GTDBTK_DATA_PATH="$GTDBTK_DB"
gtdbtk classify_wf \
    --genome_dir "$DEREP_GENOMES" \
    --out_dir "$GTDB_DIR" \
    --extension fa \
    --cpus "$THREADS"

# --- 9C. Cohort-Wide MAG Abundance Quantification (CoverM) ---
conda activate "$ENV_MAG_ASSEMBLY"

if [[ "${RUN_HOST_REMOVAL:-true}" == "true" ]]; then
    READ_GLOB_R1=("${OUTPUT_DIR}/02_host_removed/"*_pure_1.fastq.gz)
    READ_GLOB_R2=("${OUTPUT_DIR}/02_host_removed/"*_pure_2.fastq.gz)
else
    READ_GLOB_R1=("${OUTPUT_DIR}/01_fastp/fastq/"*_filt_1.fastq.gz)
    READ_GLOB_R2=("${OUTPUT_DIR}/01_fastp/fastq/"*_filt_2.fastq.gz)
fi

echo "[$(date +'%F %T')] Quantifying MAG abundances across all samples with CoverM..."
coverm genome \
    -1 "${READ_GLOB_R1[@]}" \
    -2 "${READ_GLOB_R2[@]}" \
    --genome-fasta-directory "$DEREP_GENOMES" \
    --genome-fasta-extension fa \
    --methods relative_abundance tpm trimmed_mean covered_fraction \
    --min-read-percent-identity 95 \
    --min-covered-fraction 0.10 \
    --threads "$THREADS" \
    > "${COVERM_DIR}/${COHORT_NAME}_mag_abundance.tsv"

echo "[$(date +'%F %T')] Done! Non-redundant MAG catalog, GTDB-Tk taxonomy, and CoverM abundance table are in ${FINAL_DIR}"
