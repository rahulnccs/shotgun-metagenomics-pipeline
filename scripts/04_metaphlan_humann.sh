#!/usr/bin/env bash
# ==============================================================================
# Step 4: Taxonomic (MetaPhlAn 4) & Functional (HUMAnN 4) Profiling
# Uses node-local scratch with automatic cleanup on exit/failure.
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/config.env}"
source "$CONFIG_FILE"

TASK_ID="${SGE_TASK_ID:-${SLURM_ARRAY_TASK_ID:?Must run as an SGE or Slurm array job}}"
THREADS="${NSLOTS:-${SLURM_CPUS_PER_TASK:-$BIOBAKERY_CPUS}}"
JOB_TAG="${JOB_ID:-${SLURM_JOB_ID:-local}}"

LINE_NUM=$((TASK_ID + 1))
IFS=$'\t' read -r SAMPLE _ _ < <(sed -n "${LINE_NUM}p" "$SAMPLESHEET")
[[ -z "${SAMPLE:-}" ]] && exit 0

MPA_DIR="${OUTPUT_DIR}/04_metaphlan"
HUM_DIR="${OUTPUT_DIR}/04_humann/${SAMPLE}"
mkdir -p "$MPA_DIR" "$HUM_DIR"

MPA_OUT="${MPA_DIR}/${SAMPLE}_metaphlan.tsv"
DONE_FLAG="${HUM_DIR}/.completed"

# Resume check: if this sample finished previously, skip immediately
if [[ -f "$DONE_FLAG" ]]; then
    echo "[$(date +'%F %T')] [SKIP] MetaPhlAn + HUMAnN already completed for ${SAMPLE}"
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

# Node-local scratch directory with guaranteed cleanup even on error
TMPDIR="${SCRATCH_ROOT}/${USER}_${JOB_TAG}_${TASK_ID}"
mkdir -p "$TMPDIR"
trap 'rm -rf "$TMPDIR"' EXIT

[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_BIOBAKERY"

# Merge paired reads into uncompressed temp FASTQ for bioBakery
MERGED_FASTQ="${TMPDIR}/${SAMPLE}_merged.fastq"
if [[ -f "$R2" ]]; then
    gzip -dc "$R1" "$R2" > "$MERGED_FASTQ"
else
    gzip -dc "$R1" > "$MERGED_FASTQ"
fi

# --- 3A. MetaPhlAn 4 ---
if [[ ! -s "$MPA_OUT" ]]; then
    echo "[$(date +'%F %T')] Running MetaPhlAn 4 for ${SAMPLE} (${THREADS} threads)"
    metaphlan \
        "$MERGED_FASTQ" \
        --input_type fastq \
        --db_dir "$METAPHLAN_DB" \
        -t rel_ab_w_read_stats \
        --stat_q "$MPA_STAT_Q" \
        --perc_nonzero "$MPA_PERC_NONZERO" \
        --read_min_len "$MPA_READ_MIN_LEN" \
        --min_mapq_val "$MPA_MIN_MAPQ" \
        --nproc "$THREADS" \
        --mapout "${TMPDIR}/${SAMPLE}.bowtie2.bz2" \
        -o "$MPA_OUT"
else
    echo "[$(date +'%F %T')] [SKIP] MetaPhlAn output already exists for ${SAMPLE}"
fi

# --- 3B. HUMAnN 4 (reuses MetaPhlAn profile) ---
echo "[$(date +'%F %T')] Running HUMAnN 4 for ${SAMPLE} (${THREADS} threads)"
humann \
    -i "$MERGED_FASTQ" \
    -o "$HUM_DIR" \
    --threads "$THREADS" \
    --taxonomic-profile "$MPA_OUT" \
    --nucleotide-database "$CHOCOPHLAN_DB" \
    --protein-database "$UNIREF_DB"

# Split per-sample stratified tables if present
for suffix in genefamilies pathabundance pathcoverage; do
    for f in "${HUM_DIR}"/*"${suffix}.tsv"; do
        [[ -f "$f" ]] && humann_split_stratified_table --input "$f" --output "$HUM_DIR"
    done
done

touch "$DONE_FLAG"
echo "[$(date +'%F %T')] Done MetaPhlAn + HUMAnN for ${SAMPLE}"
