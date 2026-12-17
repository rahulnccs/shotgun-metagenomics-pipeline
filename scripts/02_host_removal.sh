#!/usr/bin/env bash
# ==============================================================================
# Step 2: Host DNA Removal (BMTagger via MetaWRAP read_qc)
# Decompresses fastp outputs onto node-local /scratch, removes host reads,
# compresses clean non-host reads back to OUTPUT_DIR/02_host_removed/.
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/config.env}"
source "$CONFIG_FILE"

TASK_ID="${SGE_TASK_ID:-${SLURM_ARRAY_TASK_ID:?Must run as an SGE or Slurm array job}}"
THREADS="${NSLOTS:-${SLURM_CPUS_PER_TASK:-$HOST_CPUS}}"
JOB_TAG="${JOB_ID:-${SLURM_JOB_ID:-local}}"

LINE_NUM=$((TASK_ID + 1))
IFS=$'\t' read -r SAMPLE _ _ < <(sed -n "${LINE_NUM}p" "$SAMPLESHEET")
[[ -z "${SAMPLE:-}" ]] && exit 0

FILT_DIR="${OUTPUT_DIR}/01_fastp/fastq"
OUT_DIR="${OUTPUT_DIR}/02_host_removed"
mkdir -p "$OUT_DIR"

OUT_R1="${OUT_DIR}/${SAMPLE}_pure_1.fastq.gz"
OUT_R2="${OUT_DIR}/${SAMPLE}_pure_2.fastq.gz"

# Resume check: skip if already finished
if [[ -s "$OUT_R1" && -s "$OUT_R2" ]]; then
    echo "[$(date +'%F %T')] [SKIP] Host removal already completed for ${SAMPLE}"
    exit 0
fi

IN_R1="${FILT_DIR}/${SAMPLE}_filt_1.fastq.gz"
IN_R2="${FILT_DIR}/${SAMPLE}_filt_2.fastq.gz"

if [[ ! -f "$IN_R1" || ! -f "$IN_R2" ]]; then
    echo "[$(date +'%F %T')] [ERROR] Missing paired fastp outputs for ${SAMPLE}: ${IN_R1}, ${IN_R2}" >&2
    exit 1
fi

# Node-local scratch with guaranteed cleanup on exit or error
TMPDIR="${SCRATCH_ROOT}/${USER}_host_${JOB_TAG}_${TASK_ID}"
mkdir -p "$TMPDIR"
trap 'rm -rf "$TMPDIR"' EXIT

[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_HOST_REMOVAL"

echo "[$(date +'%F %T')] Decompressing reads to scratch for ${SAMPLE}..."
if command -v pigz >/dev/null 2>&1; then
    pigz -dc -p "$THREADS" "$IN_R1" > "${TMPDIR}/${SAMPLE}_1.fastq"
    pigz -dc -p "$THREADS" "$IN_R2" > "${TMPDIR}/${SAMPLE}_2.fastq"
else
    gzip -dc "$IN_R1" > "${TMPDIR}/${SAMPLE}_1.fastq"
    gzip -dc "$IN_R2" > "${TMPDIR}/${SAMPLE}_2.fastq"
fi

echo "[$(date +'%F %T')] Running BMTagger (metawrap read_qc) for ${SAMPLE} (${THREADS} threads)..."
metawrap read_qc \
    --skip-trimming \
    --skip-pre-qc-report \
    --skip-post-qc-report \
    -t "$THREADS" \
    -1 "${TMPDIR}/${SAMPLE}_1.fastq" \
    -2 "${TMPDIR}/${SAMPLE}_2.fastq" \
    -o "${TMPDIR}/nohuman"

echo "[$(date +'%F %T')] Compressing non-host reads for ${SAMPLE}..."
if command -v pigz >/dev/null 2>&1; then
    pigz -p "$THREADS" -c "${TMPDIR}/nohuman/final_pure_reads_1.fastq" > "$OUT_R1"
    pigz -p "$THREADS" -c "${TMPDIR}/nohuman/final_pure_reads_2.fastq" > "$OUT_R2"
else
    gzip -c "${TMPDIR}/nohuman/final_pure_reads_1.fastq" > "$OUT_R1"
    gzip -c "${TMPDIR}/nohuman/final_pure_reads_2.fastq" > "$OUT_R2"
fi

echo "[$(date +'%F %T')] Done host removal for ${SAMPLE}"
