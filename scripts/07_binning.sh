#!/usr/bin/env bash
# ==============================================================================
# Step 7 (Assembly Branch): Read Mapping (Bowtie2) & Genome Binning (MetaBAT2)
# Maps clean reads back to assembled contigs to compute depth profiles,
# then clusters contigs by tetranucleotide frequency + coverage into MAG bins.
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/config.env}"
source "$CONFIG_FILE"

TASK_ID="${SGE_TASK_ID:-${SLURM_ARRAY_TASK_ID:?Must run as an SGE or Slurm array job}}"
THREADS="${NSLOTS:-${SLURM_CPUS_PER_TASK:-$BIN_CPUS}}"
JOB_TAG="${JOB_ID:-${SLURM_JOB_ID:-local}}"

LINE_NUM=$((TASK_ID + 1))
IFS=$'\t' read -r SAMPLE _ _ < <(sed -n "${LINE_NUM}p" "$SAMPLESHEET")
[[ -z "${SAMPLE:-}" ]] && exit 0

CONTIGS="${OUTPUT_DIR}/06_assembly/${SAMPLE}/${SAMPLE}_contigs.fa"
BIN_DIR="${OUTPUT_DIR}/07_bins/${SAMPLE}"
DONE_FLAG="${BIN_DIR}/.completed"
mkdir -p "$BIN_DIR"

if [[ -f "$DONE_FLAG" ]]; then
    echo "[$(date +'%F %T')] [SKIP] Binning already completed for ${SAMPLE}"
    exit 0
fi

[[ ! -s "$CONTIGS" ]] && { echo "[ERROR] Missing contigs: ${CONTIGS}" >&2; exit 1; }

if [[ "${RUN_HOST_REMOVAL:-true}" == "true" ]]; then
    R1="${OUTPUT_DIR}/02_host_removed/${SAMPLE}_pure_1.fastq.gz"
    R2="${OUTPUT_DIR}/02_host_removed/${SAMPLE}_pure_2.fastq.gz"
else
    R1="${OUTPUT_DIR}/01_fastp/fastq/${SAMPLE}_filt_1.fastq.gz"
    R2="${OUTPUT_DIR}/01_fastp/fastq/${SAMPLE}_filt_2.fastq.gz"
fi

TMPDIR="${SCRATCH_ROOT}/${USER}_bin_${JOB_TAG}_${TASK_ID}"
mkdir -p "$TMPDIR"
trap 'rm -rf "$TMPDIR"' EXIT

[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_MAG_ASSEMBLY"

echo "[$(date +'%F %T')] Indexing contigs & mapping reads with Bowtie2 for ${SAMPLE}..."
bowtie2-build --threads "$THREADS" "$CONTIGS" "${TMPDIR}/contigs_idx"
bowtie2 -x "${TMPDIR}/contigs_idx" -1 "$R1" -2 "$R2" -p "$THREADS" --no-unal \
    | samtools sort -@ "$THREADS" -o "${TMPDIR}/${SAMPLE}.sorted.bam"
samtools index "${TMPDIR}/${SAMPLE}.sorted.bam"

echo "[$(date +'%F %T')] Computing contig coverage depth & binning with MetaBAT2..."
jgi_summarize_bam_contig_depths \
    --outputDepth "${TMPDIR}/${SAMPLE}_depth.txt" \
    "${TMPDIR}/${SAMPLE}.sorted.bam"

metabat2 \
    -i "$CONTIGS" \
    -a "${TMPDIR}/${SAMPLE}_depth.txt" \
    -o "${BIN_DIR}/${SAMPLE}_bin" \
    -m "${MIN_CONTIG_LEN:-1500}" \
    -t "$THREADS"

touch "$DONE_FLAG"
echo "[$(date +'%F %T')] Done MetaBAT2 binning for ${SAMPLE} -> ${BIN_DIR}"
