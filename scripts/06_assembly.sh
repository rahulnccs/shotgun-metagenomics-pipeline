#!/usr/bin/env bash
# ==============================================================================
# Step 6 (Assembly Branch): De Novo Metagenome Assembly (MEGAHIT or metaSPAdes)
# Assembles clean paired-end reads into contigs (>= MIN_CONTIG_LEN bp).
# ==============================================================================
set -euo pipefail

CONFIG_FILE="${1:-config/config.env}"
source "$CONFIG_FILE"

TASK_ID="${SGE_TASK_ID:-${SLURM_ARRAY_TASK_ID:?Must run as an SGE or Slurm array job}}"
THREADS="${NSLOTS:-${SLURM_CPUS_PER_TASK:-$ASM_CPUS}}"
JOB_TAG="${JOB_ID:-${SLURM_JOB_ID:-local}}"

LINE_NUM=$((TASK_ID + 1))
IFS=$'\t' read -r SAMPLE _ _ < <(sed -n "${LINE_NUM}p" "$SAMPLESHEET")
[[ -z "${SAMPLE:-}" ]] && exit 0

OUT_DIR="${OUTPUT_DIR}/06_assembly/${SAMPLE}"
mkdir -p "$OUT_DIR"
FINAL_CONTIGS="${OUT_DIR}/${SAMPLE}_contigs.fa"

# Resume check
if [[ -s "$FINAL_CONTIGS" ]]; then
    echo "[$(date +'%F %T')] [SKIP] Assembly already completed for ${SAMPLE}"
    exit 0
fi

if [[ "${RUN_HOST_REMOVAL:-true}" == "true" ]]; then
    R1="${OUTPUT_DIR}/02_host_removed/${SAMPLE}_pure_1.fastq.gz"
    R2="${OUTPUT_DIR}/02_host_removed/${SAMPLE}_pure_2.fastq.gz"
else
    R1="${OUTPUT_DIR}/01_fastp/fastq/${SAMPLE}_filt_1.fastq.gz"
    R2="${OUTPUT_DIR}/01_fastp/fastq/${SAMPLE}_filt_2.fastq.gz"
fi
[[ ! -f "$R1" || ! -f "$R2" ]] && { echo "[ERROR] Missing paired inputs for ${SAMPLE}" >&2; exit 1; }

TMPDIR="${SCRATCH_ROOT}/${USER}_asm_${JOB_TAG}_${TASK_ID}"
mkdir -p "$TMPDIR"
trap 'rm -rf "$TMPDIR"' EXIT

[[ -n "${CONDA_MODULE:-}" ]] && module load "$CONDA_MODULE" 2>/dev/null || true
eval "$(conda shell.bash hook)"
conda activate "$ENV_MAG_ASSEMBLY"

ASSEMBLER_CHOICE="${ASSEMBLER:-megahit}"
MIN_LEN="${MIN_CONTIG_LEN:-1500}"

echo "[$(date +'%F %T')] Running ${ASSEMBLER_CHOICE} for ${SAMPLE} (${THREADS} threads, min len ${MIN_LEN} bp)"

if [[ "$ASSEMBLER_CHOICE" == "megahit" ]]; then
    megahit \
        -1 "$R1" -2 "$R2" \
        -t "$THREADS" \
        --min-contig-len "$MIN_LEN" \
        -o "${TMPDIR}/megahit_out"
    cp "${TMPDIR}/megahit_out/final.contigs.fa" "$FINAL_CONTIGS"
elif [[ "$ASSEMBLER_CHOICE" == "metaspades" ]]; then
    metaspades.py \
        -1 "$R1" -2 "$R2" \
        -t "$THREADS" \
        -o "${TMPDIR}/metaspades_out"
    # Filter contigs >= MIN_LEN bp
    awk -v min="$MIN_LEN" '
        /^>/ { if (seq && length(seq) >= min) print hdr "\n" seq; hdr=$0; seq=""; next }
        { seq = seq $0 }
        END { if (seq && length(seq) >= min) print hdr "\n" seq }
    ' "${TMPDIR}/metaspades_out/scaffolds.fasta" > "$FINAL_CONTIGS"
else
    echo "[ERROR] Unsupported ASSEMBLER='${ASSEMBLER_CHOICE}'. Use 'megahit' or 'metaspades'." >&2
    exit 1
fi

echo "[$(date +'%F %T')] Done assembly for ${SAMPLE} -> ${FINAL_CONTIGS}"
