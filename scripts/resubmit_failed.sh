#!/usr/bin/env bash
# ==============================================================================
# Targeted Failed-Sample Resubmission Helper
# Finds samples missing outputs for a given step, writes a failed_samples.tsv,
# and resubmits ONLY those failed samples with escalated RAM / wall time.
#
# Usage:
#   bash scripts/resubmit_failed.sh my_config.env --step biobakery --mem 64G --time 72:00:00 [--dry-run]
# Steps: fastp | host | microbecensus | biobakery | assembly | binning
# ==============================================================================
set -euo pipefail

PIPELINE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE=""
STEP="biobakery"
NEW_MEM=""
NEW_TIME=""
DRY_RUN=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --step) STEP="$2"; shift 2 ;;
        --mem) NEW_MEM="$2"; shift 2 ;;
        --time) NEW_TIME="$2"; shift 2 ;;
        --dry-run) DRY_RUN=true; shift ;;
        *) CONFIG_FILE="$1"; shift ;;
    esac
done

[[ -z "$CONFIG_FILE" || ! -f "$CONFIG_FILE" ]] && {
    echo "Usage: bash $0 <config.env> --step <fastp|host|microbecensus|biobakery> [--mem 64G] [--time 72:00:00] [--dry-run]" >&2
    exit 1
}

CONFIG_FILE="$(cd "$(dirname "$CONFIG_FILE")" && pwd)/$(basename "$CONFIG_FILE")"
source "$CONFIG_FILE"

[[ ! -f "$SAMPLESHEET" ]] && { echo "[ERROR] Samplesheet not found: ${SAMPLESHEET}" >&2; exit 1; }

FAILED_TSV="${OUTPUT_DIR}/failed_${STEP}_samples.tsv"
FAILED_CFG="${OUTPUT_DIR}/failed_${STEP}_config.env"
head -n 1 "$SAMPLESHEET" > "$FAILED_TSV"

failed_count=0
while IFS=$'\t' read -r SAMPLE R1 R2; do
    [[ -z "${SAMPLE:-}" ]] && continue
    done_ok=false
    case "$STEP" in
        fastp)
            [[ -s "${OUTPUT_DIR}/01_fastp/fastq/${SAMPLE}_filt_1.fastq.gz" ]] && done_ok=true ;;
        host)
            [[ -s "${OUTPUT_DIR}/02_host_removed/${SAMPLE}_pure_1.fastq.gz" ]] && done_ok=true ;;
        microbecensus)
            [[ -s "${OUTPUT_DIR}/03_microbecensus/${SAMPLE}_microbecensus.txt" ]] && done_ok=true ;;
        biobakery)
            [[ -f "${OUTPUT_DIR}/04_humann/${SAMPLE}/.completed" ]] && done_ok=true ;;
        assembly)
            [[ -s "${OUTPUT_DIR}/06_assembly/${SAMPLE}/${SAMPLE}_contigs.fa" ]] && done_ok=true ;;
        binning)
            [[ -f "${OUTPUT_DIR}/07_bins/${SAMPLE}/.completed" ]] && done_ok=true ;;
        *)
            echo "[ERROR] Unknown step '${STEP}'. Choose: fastp, host, microbecensus, biobakery, assembly, or binning." >&2
            exit 1 ;;
    esac

    if [[ "$done_ok" == "false" ]]; then
        printf "%s\t%s\t%s\n" "$SAMPLE" "$R1" "$R2" >> "$FAILED_TSV"
        failed_count=$((failed_count + 1))
    fi
done < <(tail -n +2 "$SAMPLESHEET")

if [[ "$failed_count" -eq 0 ]]; then
    echo "[OK] All samples already completed for step '${STEP}'! Nothing to resubmit."
    rm -f "$FAILED_TSV"
    exit 0
fi

echo "[INFO] Found ${failed_count} incomplete sample(s) for '${STEP}' -> ${FAILED_TSV}"

# Create a temporary retry config pointing to the failed-only samplesheet
cp "$CONFIG_FILE" "$FAILED_CFG"
echo "SAMPLESHEET=\"${FAILED_TSV}\"" >> "$FAILED_CFG"

case "$STEP" in
    fastp)
        SCRIPT="${PIPELINE_DIR}/scripts/01_fastp.sh"
        CPUS="$FASTP_CPUS"; MEM="${NEW_MEM:-$FASTP_MEM}"; WALL="${NEW_TIME:-$FASTP_TIME}" ;;
    host)
        SCRIPT="${PIPELINE_DIR}/scripts/02_host_removal.sh"
        CPUS="$HOST_CPUS"; MEM="${NEW_MEM:-$HOST_MEM}"; WALL="${NEW_TIME:-$HOST_TIME}" ;;
    microbecensus)
        SCRIPT="${PIPELINE_DIR}/scripts/03_microbecensus.sh"
        CPUS="$MC_CPUS"; MEM="${NEW_MEM:-$MC_MEM}"; WALL="${NEW_TIME:-$MC_TIME}" ;;
    biobakery)
        SCRIPT="${PIPELINE_DIR}/scripts/04_metaphlan_humann.sh"
        CPUS="$BIOBAKERY_CPUS"; MEM="${NEW_MEM:-$BIOBAKERY_MEM}"; WALL="${NEW_TIME:-$BIOBAKERY_TIME}" ;;
    assembly)
        SCRIPT="${PIPELINE_DIR}/scripts/06_assembly.sh"
        CPUS="$ASM_CPUS"; MEM="${NEW_MEM:-$ASM_MEM}"; WALL="${NEW_TIME:-$ASM_TIME}" ;;
    binning)
        SCRIPT="${PIPELINE_DIR}/scripts/07_binning.sh"
        CPUS="$BIN_CPUS"; MEM="${NEW_MEM:-$BIN_MEM}"; WALL="${NEW_TIME:-$BIN_TIME}" ;;
esac

if [[ "$SCHEDULER" == "sge" ]]; then
    cmd=(qsub -cwd -V -N "${COHORT_NAME}_${STEP}_retry"
         -pe smp "$CPUS" -l "mem_free=${MEM}" -l "h_rt=${WALL}"
         -o "${LOG_DIR}/" -e "${LOG_DIR}/" -t "1-${failed_count}"
         "$SCRIPT" "$FAILED_CFG")
else
    cmd=(sbatch --job-name="${COHORT_NAME}_${STEP}_retry"
         --cpus-per-task="$CPUS" --mem="$MEM" --time="$WALL"
         --output="${LOG_DIR}/${COHORT_NAME}_${STEP}_retry_%A_%a.log"
         --error="${LOG_DIR}/${COHORT_NAME}_${STEP}_retry_%A_%a.err"
         --array="1-${failed_count}"
         "$SCRIPT" "$FAILED_CFG")
fi

if [[ "$DRY_RUN" == "true" ]]; then
    echo "[DRY-RUN] ${cmd[*]}"
else
    "${cmd[@]}"
fi
