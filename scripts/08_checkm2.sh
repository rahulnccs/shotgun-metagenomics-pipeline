#!/usr/bin/env bash
# ==============================================================================
# Step 8 (Assembly Branch): Cohort-Level MAG Quality Assessment (CheckM2)
# Evaluates completeness & contamination of all MAG bins across the cohort
# and filters bins meeting MIMAG Medium/High-Quality thresholds.
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/config.env}"
source "$CONFIG_FILE"

THREADS="${NSLOTS:-${SLURM_CPUS_PER_TASK:-$MAG_QC_CPUS}}"
BINS_ROOT="${OUTPUT_DIR}/07_bins"
QC_DIR="${OUTPUT_DIR}/08_checkm2"
ALL_BINS_DIR="${QC_DIR}/all_bins_links"
PASS_BINS_DIR="${QC_DIR}/passed_bins"
mkdir -p "$QC_DIR" "$ALL_BINS_DIR" "$PASS_BINS_DIR"

[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_MAG_QC_TAX"

echo "[$(date +'%F %T')] Collecting all MAG bins from ${BINS_ROOT}..."
find "$(cd "$BINS_ROOT" && pwd)" -type f -name "*.fa" -exec ln -sf {} "$ALL_BINS_DIR/" \;

BIN_COUNT=$(find "$ALL_BINS_DIR" -maxdepth 1 -name "*.fa" | wc -l | tr -d ' ')
if [[ "$BIN_COUNT" -lt 1 ]]; then
    echo "[WARN] No MAG bins found in ${BINS_ROOT}; exiting."
    exit 0
fi

echo "[$(date +'%F %T')] Running CheckM2 on ${BIN_COUNT} bins (${THREADS} threads)..."
checkm2 predict \
    --threads "$THREADS" \
    --input "$ALL_BINS_DIR" \
    --output-directory "${QC_DIR}/checkm2_out" \
    --database_path "$CHECKM2_DB" \
    --extension fa \
    --force

# Filter bins passing MIMAG thresholds (default: >=50% complete, <10% contamination)
MIN_COMP="${MAG_MIN_COMPLETENESS:-50}"
MAX_CONT="${MAG_MAX_CONTAMINATION:-10}"
REPORT="${QC_DIR}/checkm2_out/quality_report.tsv"

echo "[$(date +'%F %T')] Filtering MAGs (Completeness >= ${MIN_COMP}%, Contamination <= ${MAX_CONT}%)..."
awk -F'\t' -v comp="$MIN_COMP" -v cont="$MAX_CONT" \
    'NR > 1 && ($2 + 0) >= comp && ($3 + 0) <= cont { print $1 }' "$REPORT" \
    > "${QC_DIR}/passed_mag_ids.txt"

while read -r bin_name; do
    [[ -z "$bin_name" ]] && continue
    [[ -f "${ALL_BINS_DIR}/${bin_name}.fa" ]] && ln -sf "${ALL_BINS_DIR}/${bin_name}.fa" "${PASS_BINS_DIR}/${bin_name}.fa"
done < "${QC_DIR}/passed_mag_ids.txt"

PASS_COUNT=$(wc -l < "${QC_DIR}/passed_mag_ids.txt" | tr -d ' ')
echo "[$(date +'%F %T')] Done CheckM2! ${PASS_COUNT} / ${BIN_COUNT} bins passed MIMAG filter."
