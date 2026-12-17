#!/usr/bin/env bash
# ==============================================================================
# Step 1: Read QC & Adapter Trimming (fastp)
# Supports both SGE ($SGE_TASK_ID / $NSLOTS) and Slurm ($SLURM_ARRAY_TASK_ID)
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/config.env}"
source "$CONFIG_FILE"

TASK_ID="${SGE_TASK_ID:-${SLURM_ARRAY_TASK_ID:?Must run as an SGE or Slurm array job}}"
THREADS="${NSLOTS:-${SLURM_CPUS_PER_TASK:-$FASTP_CPUS}}"

# Row 1 is header, so sample TASK_ID is on line (TASK_ID + 1)
LINE_NUM=$((TASK_ID + 1))
IFS=$'\t' read -r SAMPLE R1 R2 < <(sed -n "${LINE_NUM}p" "$SAMPLESHEET")
[[ -z "${SAMPLE:-}" ]] && { echo "Empty row at line ${LINE_NUM}; exiting."; exit 0; }

FILT_DIR="${OUTPUT_DIR}/01_fastp/fastq"
REPORT_DIR="${OUTPUT_DIR}/01_fastp/reports"
mkdir -p "$FILT_DIR" "$REPORT_DIR"

OUT_R1="${FILT_DIR}/${SAMPLE}_filt_1.fastq.gz"
OUT_R2="${FILT_DIR}/${SAMPLE}_filt_2.fastq.gz"

# Resume check: skip if already finished
if [[ -s "$OUT_R1" && ( -z "${R2:-}" || -s "$OUT_R2" ) ]]; then
    echo "[$(date +'%F %T')] [SKIP] fastp already completed for ${SAMPLE}"
    exit 0
fi

if [[ ! -f "$R1" ]]; then
    echo "[$(date +'%F %T')] [ERROR] Missing R1 input for ${SAMPLE}: ${R1}" >&2
    exit 1
fi

# Activate Conda environment
[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_QC"

echo "[$(date +'%F %T')] Running fastp for ${SAMPLE} (${THREADS} threads)"

if [[ -n "${R2:-}" && -f "$R2" ]]; then
    fastp \
        --in1 "$R1" \
        --in2 "$R2" \
        --out1 "$OUT_R1" \
        --out2 "$OUT_R2" \
        --detect_adapter_for_pe \
        --cut_front \
        --cut_tail \
        --cut_window_size "$FASTP_WINDOW_SIZE" \
        --cut_mean_quality "$FASTP_MEAN_QUAL" \
        --length_required "$FASTP_MIN_LEN" \
        --json "${REPORT_DIR}/${SAMPLE}.json" \
        --html "${REPORT_DIR}/${SAMPLE}.html" \
        --thread "$THREADS"
else
    fastp \
        --in1 "$R1" \
        --out1 "$OUT_R1" \
        --cut_front \
        --cut_tail \
        --cut_window_size "$FASTP_WINDOW_SIZE" \
        --cut_mean_quality "$FASTP_MEAN_QUAL" \
        --length_required "$FASTP_MIN_LEN" \
        --json "${REPORT_DIR}/${SAMPLE}.json" \
        --html "${REPORT_DIR}/${SAMPLE}.html" \
        --thread "$THREADS"
fi

echo "[$(date +'%F %T')] Done fastp for ${SAMPLE}"
