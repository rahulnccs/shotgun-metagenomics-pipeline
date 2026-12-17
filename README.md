# Shotgun Metagenomics HPC Pipeline

A modular, reproducible HPC pipeline for paired-end shotgun metagenomics profiling—covering adapter removal & read QC (`fastp`), optional host DNA removal (`BMTagger` via `MetaWRAP read_qc`), average genome size / RPKG normalization (`MicrobeCensus`), taxonomic and functional profiling (`MetaPhlAn 4` + `HUMAnN 4`), and cohort-level KEGG Ortholog (KO) aggregation.

Designed to run cleanly on **both SGE (`qsub`) and Slurm (`sbatch`)** HPC clusters without editing pipeline scripts between cohorts.

## Workflow Overview

```text
RAW_FASTQ_DIR (on /scratch)
   │
   ▼  Auto-discovers paired FASTQs -> generates samples.tsv
   │
   ▼  01_fastp.sh                  (adapter removal & Q20 quality trimming)
   │
   ▼  02_host_removal.sh           (optional: BMTagger host DNA depletion; toggle in config.env)
   ├──────────────────────────┐
   ▼                          ▼
03_microbecensus.sh     04_metaphlan_humann.sh
(RPKG / genome size)    (MetaPhlAn 4 + HUMAnN 4 on node-local /scratch)
                              │
                              ▼  (automatic job dependency wait)
                        05_humann_aggregate.sh
                        (join tables -> UniRef90 to KO -> unstratify -> rename)
```

---

## Quick Start (For Labmates & Collaborators)

### 1. One-Time Setup on the HPC Login Node
Clone this repository once into your home directory (keep **code** separate from your **FASTQ data**):
```bash
mkdir -p ~/pipelines && cd ~/pipelines
git clone https://github.com/rahulnccs/shotgun-metagenomics-pipeline.git
cd shotgun-metagenomics-pipeline

# Create Conda environments (skip if using shared lab Conda environments)
conda env create -f envs/qc_env.yml
conda env create -f envs/host_removal_env.yml
conda env create -f envs/microbecensus_env.yml
conda env create -f envs/biobakery4_env.yml
```
*(Later, whenever pipeline updates are pushed to GitHub, run `git pull` inside `~/pipelines/shotgun-metagenomics-pipeline`.)*

### 2. Per-Project Setup (Edit Only ONE Config File)
Move into your project directory (e.g., on `/scratch`), copy the template config, and point it to your FASTQs and output folder:
```bash
cd /scratch/$USER/my_project
cp ~/pipelines/shotgun-metagenomics-pipeline/config/config.env my_config.env
```
Edit `my_config.env` to set:
- `COHORT_NAME` (e.g., `"study_A"`)
- `RAW_FASTQ_DIR` (path to your raw `*.fastq.gz` folder on `/scratch`)
- `RUN_HOST_REMOVAL` (`"true"` for human/host gut samples; `"false"` for soil/environmental samples)
- `OUTPUT_DIR` and `LOG_DIR`
- `SCHEDULER` (`"sge"` or `"slurm"`), `MAX_CONCURRENT`, and your cluster's database paths

### 3. Preview and Submit the Full Pipeline
```bash
# Preview the exact qsub/sbatch commands without submitting
bash ~/pipelines/shotgun-metagenomics-pipeline/run_pipeline.sh my_config.env --dry-run

# Submit all stages with automatic sample counting & job dependencies
bash ~/pipelines/shotgun-metagenomics-pipeline/run_pipeline.sh my_config.env
```

---

## Resubmitting Only Failed Samples (No Script Duplication!)
If a handful of large samples run out of memory (OOM) or hit wall-time limits, automatically detect and resubmit **only** the incomplete samples with higher resources:
```bash
bash ~/pipelines/shotgun-metagenomics-pipeline/scripts/resubmit_failed.sh \
  my_config.env --step biobakery --mem 64G --time 72:00:00
```
Supported `--step` values: `fastp`, `host`, `microbecensus`, `biobakery`.

## Key Engineering Features
- **Code separated from data:** Clone once, run from any project directory via `my_config.env`.
- **Automatic sample discovery & counting:** Reads `RAW_FASTQ_DIR`, creates `samples.tsv`, and sets array bounds (`-t 1-N -tc 50` / `--array=1-N%50`) automatically.
- **Toggleable Host DNA Removal:** Turn `RUN_HOST_REMOVAL="true"` for host-associated cohorts or `"false"` for environmental/soil metagenomes.
- **Built-in resume & targeted retries:** Completed samples are skipped automatically; `resubmit_failed.sh` retries only incomplete tasks with escalated RAM/time.
- **Safe `/scratch` hygiene:** Uses `trap 'rm -rf "$TMPDIR"' EXIT` so temporary uncompressed FASTQs are always cleaned up even on error.
- **Scheduler-agnostic:** Works on both SGE (`qsub`, `$SGE_TASK_ID`, `$NSLOTS`) and Slurm (`sbatch`, `$SLURM_ARRAY_TASK_ID`, `$SLURM_CPUS_PER_TASK`).
