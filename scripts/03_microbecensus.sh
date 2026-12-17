#!/usr/bin/env bash
# ==============================================================================
# Step 3: Average Genome Size & Genome Equivalents (MicrobeCensus / RPKG)
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/config.env}"
source "$CONFIG_FILE"

TASK_ID="${SGE_TASK_ID:-${SLURM_ARRAY_TASK_ID:?Must run as an SGE or Slurm array job}}"
THREADS="${NSLOTS:-${SLURM_CPUS_PER_TASK:-$MC_CPUS}}"

LINE_NUM=$((TASK_ID + 1))
IFS=$'\t' read -r SAMPLE _ _ < <(sed -n "${LINE_NUM}p" "$SAMPLESHEET")
[[ -z "${SAMPLE:-}" ]] && exit 0

OUT_DIR="${OUTPUT_DIR}/03_microbecensus"
mkdir -p "$OUT_DIR"

OUT_FILE="${OUT_DIR}/${SAMPLE}_microbecensus.txt"
if [[ -s "$OUT_FILE" ]]; then
    echo "[$(date +'%F %T')] [SKIP] MicrobeCensus already completed for ${SAMPLE}"
    exit 0
fi

if [[ "${RUN_HOST_REMOVAL:-true}" == "true" ]]; then
    R1="${OUTPUT_DIR}/02_host_removed/${SAMPLE}_pure_1.fastq.gz"
    R2="${OUTPUT_DIR}/02_host_removed/${SAMPLE}_pure_2.fastq.gz"
else
    R1="${OUTPUT_DIR}/01_fastp/fastq/${SAMPLE}_filt_1.fastq.gz"
    R2="${OUTPUT_DIR}/01_fastp/fastq/${SAMPLE}_filt_2.fastq.gz"
fi
[[ ! -f "$R1" ]] && { echo "[ERROR] Missing input R1: ${R1}" >&2; exit 1; }

[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_MICROBECENSUS"

echo "[$(date +'%F %T')] Running MicrobeCensus for ${SAMPLE} (${THREADS} threads)"

if [[ -f "$R2" ]]; then
    run_microbe_census.py -v -t "$THREADS" "${R1},${R2}" "$OUT_FILE"
else
    run_microbe_census.py -v -t "$THREADS" "$R1" "$OUT_FILE"
fi

echo "[$(date +'%F %T')] Done MicrobeCensus for ${SAMPLE}"
