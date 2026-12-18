#!/usr/bin/env bash
# ==============================================================================
# Step 5: Cohort-Level Aggregation (Gather Step)
# Joins per-sample HUMAnN tables, regroups UniRef90 -> KO, unstratifies & renames
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/read_based.env}"
source "$CONFIG_FILE"

HUM_DIR="${OUTPUT_DIR}/04_humann"
COMB_DIR="${OUTPUT_DIR}/05_combined"
TEMP_FLAT="${COMB_DIR}/.tmp_flat_links"
mkdir -p "$COMB_DIR" "$TEMP_FLAT"
trap 'rm -rf "$TEMP_FLAT"' EXIT

[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_BIOBAKERY"

echo "[$(date +'%F %T')] Collecting per-sample HUMAnN tables for ${COHORT_NAME}..."
find "$(cd "$HUM_DIR" && pwd)" -type f -name "*pathabundance.tsv" ! -name "*stratified*" \
    -exec ln -sf {} "$TEMP_FLAT/" \;
find "$(cd "$HUM_DIR" && pwd)" -type f -name "*genefamilies.tsv" ! -name "*stratified*" \
    -exec ln -sf {} "$TEMP_FLAT/" \;

echo "[$(date +'%F %T')] Joining pathway abundance tables..."
humann_join_tables \
    --input "$TEMP_FLAT" \
    --output "${COMB_DIR}/${COHORT_NAME}_pathabundance.tsv" \
    --file_name "pathabundance.tsv"

echo "[$(date +'%F %T')] Joining gene family tables..."
humann_join_tables \
    --input "$TEMP_FLAT" \
    --output "${COMB_DIR}/${COHORT_NAME}_genefamilies.tsv" \
    --file_name "genefamilies.tsv"

echo "[$(date +'%F %T')] Regrouping UniRef90 -> KEGG Orthologs (KO)..."
humann_regroup_table \
    --input "${COMB_DIR}/${COHORT_NAME}_genefamilies.tsv" \
    --custom "$HUMANN_UTILITY_MAP" \
    --output "${COMB_DIR}/${COHORT_NAME}_KO_stratified.tsv"

echo "[$(date +'%F %T')] Splitting stratified & unstratified tables..."
humann_split_stratified_table \
    --input "${COMB_DIR}/${COHORT_NAME}_pathabundance.tsv" \
    --output "$COMB_DIR"

humann_split_stratified_table \
    --input "${COMB_DIR}/${COHORT_NAME}_KO_stratified.tsv" \
    --output "$COMB_DIR"

echo "[$(date +'%F %T')] Adding human-readable KO names..."
humann_rename_table \
    --input "${COMB_DIR}/${COHORT_NAME}_KO_stratified_unstratified.tsv" \
    --names kegg-orthology \
    --output "${COMB_DIR}/${COHORT_NAME}_KO_unstratified_named.tsv"

echo "[$(date +'%F %T')] Done! Final R-ready tables are in ${COMB_DIR}"
