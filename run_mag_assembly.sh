#!/usr/bin/env bash
# ==============================================================================
# Pipeline B Launcher: De Novo Assembly & MAG Recovery
# Runs ONLY: fastp -> (optional host removal) -> MEGAHIT/metaSPAdes -> MetaBAT2 -> CheckM2 -> dRep + GTDB-Tk + CoverM
#
# Usage:
#   bash /path/to/shotgun-metagenomics-pipeline/run_mag_assembly.sh my_mag_assembly.env [--dry-run]
# ==============================================================================
set -euo pipefail

PIPELINE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${PIPELINE_DIR}/config/mag_assembly.env"
DRY_RUN=false

for arg in "$@"; do
    case "$arg" in
        --dry-run) DRY_RUN=true ;;
        *) CONFIG_FILE="$arg" ;;
    esac
done

[[ ! -f "$CONFIG_FILE" ]] && { echo "[ERROR] Config not found: ${CONFIG_FILE}" >&2; exit 1; }
CONFIG_FILE="$(cd "$(dirname "$CONFIG_FILE")" && pwd)/$(basename "$CONFIG_FILE")"
source "$CONFIG_FILE"

mkdir -p "$LOG_DIR" "$OUTPUT_DIR"

if [[ ! -f "$SAMPLESHEET" ]]; then
    if [[ -n "${RAW_FASTQ_DIR:-}" && -d "$RAW_FASTQ_DIR" ]]; then
        echo "[INFO] Generating samplesheet from ${RAW_FASTQ_DIR} -> ${SAMPLESHEET}"
        bash "${PIPELINE_DIR}/scripts/make_samplesheet.sh" "$RAW_FASTQ_DIR" "$SAMPLESHEET"
    else
        echo "[ERROR] Neither SAMPLESHEET (${SAMPLESHEET}) nor RAW_FASTQ_DIR (${RAW_FASTQ_DIR:-unset}) exists." >&2
        exit 1
    fi
fi

N_SAMPLES=$(awk 'NR > 1 && NF > 0 {count++} END {print count+0}' "$SAMPLESHEET")
[[ "$N_SAMPLES" -lt 1 ]] && { echo "[ERROR] No samples found in ${SAMPLESHEET}" >&2; exit 1; }

MAX_CONC="${MAX_CONCURRENT:-50}"

echo "============================================================"
echo " Pipeline     : ASSEMBLY & MAG RECOVERY (${ASSEMBLER:-megahit} + MetaBAT2 + CheckM2 + dRep/GTDB-Tk/CoverM)"
echo " Cohort       : ${COHORT_NAME}"
echo " Scheduler    : ${SCHEDULER} (max concurrent: ${MAX_CONC})"
echo " Samples      : ${N_SAMPLES} (from ${SAMPLESHEET})"
echo " Host Removal : ${RUN_HOST_REMOVAL:-true}"
echo " Output Dir   : ${OUTPUT_DIR}"
echo " Dry Run      : ${DRY_RUN}"
echo "============================================================"

submit_job() {
    local name="$1" script="$2" cpus="$3" mem="$4" walltime="$5" is_array="$6" dep_id="${7:-}"
    local cmd=()
    if [[ "$SCHEDULER" == "sge" ]]; then
        cmd=(qsub -terse -cwd -V -N "$name" -pe smp "$cpus" -l "mem_free=${mem}" -l "h_rt=${walltime}" -o "${LOG_DIR}/" -e "${LOG_DIR}/")
        [[ "$is_array" == "true" ]] && cmd+=(-t "1-${N_SAMPLES}" -tc "$MAX_CONC")
        [[ -n "$dep_id" ]] && cmd+=(-hold_jid "$dep_id")
        cmd+=("$script" "$CONFIG_FILE")
    elif [[ "$SCHEDULER" == "slurm" ]]; then
        cmd=(sbatch --parsable --job-name="$name" --cpus-per-task="$cpus" --mem="$mem" --time="$walltime"
             --output="${LOG_DIR}/${name}_%A_%a.log" --error="${LOG_DIR}/${name}_%A_%a.err")
        [[ "$is_array" == "true" ]] && cmd+=(--array="1-${N_SAMPLES}%${MAX_CONC}")
        [[ -n "$dep_id" ]] && cmd+=(--dependency="afterok:${dep_id}")
        cmd+=("$script" "$CONFIG_FILE")
    else
        echo "[ERROR] Unsupported SCHEDULER='${SCHEDULER}'. Use 'sge' or 'slurm'." >&2; exit 1
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        echo "[DRY-RUN] ${cmd[*]}" >&2
        echo "DRY_${name}"
    else
        local job_id
        job_id=$("${cmd[@]}" | cut -d'.' -f1)
        echo "[SUBMITTED] ${name} -> Job ID: ${job_id}" >&2
        echo "$job_id"
    fi
}

JID_FASTP=$(submit_job "${COHORT_NAME}_fastp" "${PIPELINE_DIR}/scripts/01_fastp.sh" "$FASTP_CPUS" "$FASTP_MEM" "$FASTP_TIME" "true")

if [[ "${RUN_HOST_REMOVAL:-true}" == "true" ]]; then
    JID_CLEAN=$(submit_job "${COHORT_NAME}_host" "${PIPELINE_DIR}/scripts/02_host_removal.sh" "$HOST_CPUS" "$HOST_MEM" "$HOST_TIME" "true" "$JID_FASTP")
else
    echo "[INFO] Skipping Step 2 (Host DNA removal disabled)" >&2
    JID_CLEAN="$JID_FASTP"
fi

JID_ASM=$(submit_job "${COHORT_NAME}_asm" "${PIPELINE_DIR}/scripts/06_assembly.sh" "$ASM_CPUS" "$ASM_MEM" "$ASM_TIME" "true" "$JID_CLEAN")
JID_BIN=$(submit_job "${COHORT_NAME}_bin" "${PIPELINE_DIR}/scripts/07_binning.sh" "$BIN_CPUS" "$BIN_MEM" "$BIN_TIME" "true" "$JID_ASM")
JID_CHK=$(submit_job "${COHORT_NAME}_checkm2" "${PIPELINE_DIR}/scripts/08_checkm2.sh" "$MAG_QC_CPUS" "$MAG_QC_MEM" "$MAG_QC_TIME" "false" "$JID_BIN")
JID_MAG=$(submit_job "${COHORT_NAME}_magcat" "${PIPELINE_DIR}/scripts/09_drep_gtdb_coverm.sh" "$MAG_QC_CPUS" "$MAG_QC_MEM" "$MAG_QC_TIME" "false" "$JID_CHK")

echo "============================================================"
echo " MAG Assembly Pipeline submitted! Final catalog job: ${JID_MAG}"
echo "============================================================"
