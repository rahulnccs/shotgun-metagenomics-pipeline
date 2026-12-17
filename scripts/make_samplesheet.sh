#!/usr/bin/env bash
# ==============================================================================
# Auto-generate config/samples.tsv from a folder of paired-end FASTQ files.
# Usage: bash scripts/make_samplesheet.sh /path/to/fastq_dir [output_tsv]
# ==============================================================================
set -euo pipefail

if [[ $# -lt 1 ]]; then
    echo "Usage: bash $0 <fastq_dir> [output_tsv]"
    exit 1
fi

FASTQ_DIR="$(cd "$1" && pwd)"
OUT_TSV="${2:-config/samples.tsv}"
mkdir -p "$(dirname "$OUT_TSV")"

printf "sample_id\tfastq_r1\tfastq_r2\n" > "$OUT_TSV"

count=0
shopt -s nullglob
for r1 in "${FASTQ_DIR}"/*_R1_001.fastq.gz "${FASTQ_DIR}"/*_R1.fastq.gz "${FASTQ_DIR}"/*_1.fastq.gz; do
    fname="$(basename "$r1")"
    if [[ "$fname" == *_R1_001.fastq.gz ]]; then
        sample="${fname%_R1_001.fastq.gz}"
        r2="${FASTQ_DIR}/${sample}_R2_001.fastq.gz"
    elif [[ "$fname" == *_R1.fastq.gz ]]; then
        sample="${fname%_R1.fastq.gz}"
        r2="${FASTQ_DIR}/${sample}_R2.fastq.gz"
    else
        sample="${fname%_1.fastq.gz}"
        r2="${FASTQ_DIR}/${sample}_2.fastq.gz"
    fi

    if [[ ! -f "$r2" ]]; then
        echo "[WARN] No matching R2 found for ${sample} — recording single-end." >&2
        r2=""
    fi

    printf "%s\t%s\t%s\n" "$sample" "$r1" "$r2" >> "$OUT_TSV"
    count=$((count + 1))
done

echo "[$(date +'%F %T')] Wrote ${count} samples to ${OUT_TSV}"
