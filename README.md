# Shotgun Metagenomics HPC Pipeline (Read-Based + Assembly/MAG)

A modular, reproducible HPC pipeline for paired-end shotgun metagenomics—supporting **both** **Read-Based Profiling** (`MicrobeCensus` + `MetaPhlAn 4` + `HUMAnN 4`) and **De Novo Assembly & MAG Recovery** (`MEGAHIT`/`metaSPAdes` → `Bowtie2` → `MetaBAT2` → `CheckM2` → `dRep` → `GTDB-Tk` → `CoverM`) from a single configuration file.

Designed to run cleanly on **both SGE (`qsub`) and Slurm (`sbatch`)** HPC clusters without editing pipeline scripts between cohorts.

---

## Workflow Architecture

```text
RAW_FASTQ_DIR (on /scratch)
   │
   ▼  Auto-discovers paired FASTQs -> generates samples.tsv
   │
   ▼  Step 1: 01_fastp.sh              (Adapter removal & Q20 read trimming)
   │
   ▼  Step 2: 02_host_removal.sh       (Optional: BMTagger host DNA removal)
   │
   ├─────────────────────────────────────────────┬──────────────────────────────────────────┐
   │  BRANCH A: Read-Based (RUN_READ_BASED)      │  BRANCH B: Assembly / MAGs (RUN_MAG_PIPELINE)
   │                                             │
   ▼  Step 3: 03_microbecensus.sh                ▼  Step 6: 06_assembly.sh
   │  (Avg genome size / RPKG)                   │  (MEGAHIT or metaSPAdes contigs)
   │                                             │
   ▼  Step 4: 04_metaphlan_humann.sh             ▼  Step 7: 07_binning.sh
   │  (MetaPhlAn 4 + HUMAnN 4)                   │  (Bowtie2 depth + MetaBAT2 bins)
   │                                             │
   ▼  Step 5: 05_humann_aggregate.sh             ▼  Step 8: 08_checkm2.sh
      (Join -> UniRef90 to KO -> Rename)         │  (CheckM2 MIMAG QC filtering)
                                                 │
                                                 ▼  Step 9: 09_drep_gtdb_coverm.sh
                                                    (dRep 95% ANI -> GTDB-Tk -> CoverM)
```

---

## Step-by-Step Guide (What Each Stage Does & Why)

### Shared Preprocessing (Steps 1–2)

#### Step 1 — Adapter Trimming & Quality Filtering (`scripts/01_fastp.sh`)
- **Tool:** `fastp` (`--detect_adapter_for_pe --cut_front --cut_tail --cut_window_size 4 --cut_mean_quality 20 --length_required 60`)
- **What it does:** Automatically detects and removes Illumina adapters, trims low-quality bases (Phred < Q20) from read ends using a 4 bp sliding window, and discards short fragments (<60 bp).
- **Why it matters:** Prevents adapter sequences and low-quality tails from creating chimeric contigs during assembly or false-positive alignments in MetaPhlAn/HUMAnN.
- **Output:** `01_fastp/fastq/<sample>_filt_{1,2}.fastq.gz` + per-sample HTML/JSON QC reports.

#### Step 2 — Host DNA Removal (`scripts/02_host_removal.sh`, toggleable via `RUN_HOST_REMOVAL`)
- **Tool:** `BMTagger` via `MetaWRAP read_qc` (`--skip-trimming`)
- **What it does:** Decompresses filtered reads onto node-local `/scratch`, identifies and removes host (e.g., human/mouse) reads, and re-compresses clean microbial reads.
- **Why it matters:** Removes host contamination before taxonomic profiling/assembly (and is required for privacy/PHI compliance in human clinical cohorts). Set `RUN_HOST_REMOVAL="false"` in `config.env` for soil, water, or environmental samples.
- **Output:** `02_host_removed/<sample>_pure_{1,2}.fastq.gz`

---

### Branch A: Read-Based Taxonomic & Functional Profiling (`RUN_READ_BASED="true"`)

#### Step 3 — Average Genome Size & Genome Equivalents (`scripts/03_microbecensus.sh`)
- **Tool:** `MicrobeCensus` (`run_microbe_census.py`)
- **What it does:** Estimates each sample's Average Genome Size (AGS) and number of microbial **genome equivalents** using universal single-copy marker genes.
- **Why it matters:** Enables **RPKG** (Reads Per Kilobase per Genome Equivalent) normalization—correcting for differences in average genome size across communities (e.g., soil vs. gut) when comparing gene abundances.
- **Output:** `03_microbecensus/<sample>_microbecensus.txt`

#### Step 4 — Taxonomic & Functional Profiling (`scripts/04_metaphlan_humann.sh`)
- **Tools:** `MetaPhlAn 4` → `HUMAnN 4`
- **What it does:**
  1. **MetaPhlAn 4** maps reads to clade-specific marker genes to estimate species-level (SGB) relative abundances (`-t rel_ab_w_read_stats --stat_q 0.2 --perc_nonzero 0.33 --read_min_len 70 --min_mapq_val 5`).
  2. **HUMAnN 4** reuses the MetaPhlAn profile (`--taxonomic-profile`) to perform tiered nucleotide (`ChocoPhlAn`) + translated protein (`UniRef90`) searches, quantifying gene families and MetaCyc pathways per species and community-wide.
- **Why it matters:** Fast, sensitive profiling of known taxa and metabolic pathways—ideal for large cohorts where rare species may not assemble into MAGs.
- **Output:** `04_metaphlan/<sample>_metaphlan.tsv` and `04_humann/<sample>/*_{genefamilies,pathabundance,pathcoverage}.tsv`

#### Step 5 — Cohort-Level Functional Aggregation (`scripts/05_humann_aggregate.sh`)
- **Tools:** `humann_join_tables` → `humann_regroup_table` → `humann_split_stratified_table` → `humann_rename_table`
- **What it does:** Runs once after all Step 4 array jobs complete: merges per-sample tables across the entire cohort, regroups `UniRef90` gene families into **KEGG Orthologs (KO)**, splits stratified (species-resolved) vs. unstratified (community-total) tables, and appends human-readable KO names.
- **Output:** `05_combined/<cohort>_KO_unstratified_named.tsv` and `<cohort>_pathabundance_unstratified.tsv` (ready for R / `CLR` / `MaAsLin 3`).

---

### Branch B: De Novo Assembly & MAG Recovery (`RUN_MAG_PIPELINE="true"`)

#### Step 6 — De Novo Metagenome Assembly (`scripts/06_assembly.sh`)
- **Tools:** `MEGAHIT` (default: fast, memory-efficient, great for complex soil/gut communities) or `metaSPAdes` (toggle via `ASSEMBLER="metaspades"` for higher contiguity on high-RAM nodes).
- **What it does:** Stitches short paired-end reads into longer contiguous sequences (**contigs**), retaining contigs `>= 1,500 bp` (`MIN_CONTIG_LEN`).
- **Why it matters:** Enables discovery of **novel, uncultivated microbes** and full biosynthetic/metabolic operons that are missing from reference databases like MetaPhlAn/ChocoPhlAn.
- **Output:** `06_assembly/<sample>/<sample>_contigs.fa`

#### Step 7 — Read Mapping & Genome Binning (`scripts/07_binning.sh`)
- **Tools:** `Bowtie2` + `samtools` → `jgi_summarize_bam_contig_depths` → `MetaBAT2`
- **What it does:** Maps each sample's clean reads back to its assembled contigs to calculate per-contig coverage depth, then clusters contigs sharing similar **tetranucleotide frequency (composition)** and **coverage depth** into putative **Metagenome-Assembled Genomes (MAGs)**.
- **Output:** `07_bins/<sample>/<sample>_bin.*.fa`

#### Step 8 — MAG Quality Control (`scripts/08_checkm2.sh`)
- **Tool:** `CheckM2` (`checkm2 predict`)
- **What it does:** Evaluates every MAG bin across the cohort using machine-learning models of genomic completeness and contamination, then filters bins against **MIMAG (Minimum Information about a MAG)** standards:
  - **High-Quality (HQ):** `> 90%` completeness and `< 5%` contamination (+ rRNAs & ≥18 tRNAs)
  - **Medium-Quality (MQ, default filter):** `>= 50%` completeness and `<= 10%` contamination
- **Output:** `08_checkm2/checkm2_out/quality_report.tsv` and `08_checkm2/passed_bins/`

#### Step 9 — Cohort Dereplication, Taxonomy & Abundance (`scripts/09_drep_gtdb_coverm.sh`)
- **Tools:** `dRep` → `GTDB-Tk` → `CoverM`
- **What it does:**
  1. **`dRep` (95% ANI):** Collapses redundant MAGs recovered across multiple samples into one highest-quality **species-level representative genome** per cluster.
  2. **`GTDB-Tk` (`classify_wf`):** Places each dereplicated MAG onto the Genome Taxonomy Database reference tree for standardized bacterial/archaeal taxonomy.
  3. **`CoverM` (`coverm genome`):** Maps all samples' clean reads against the non-redundant MAG catalog (`>= 95%` read identity, `>= 10%` genome breadth / covered fraction) to generate a cohort-wide MAG abundance matrix (`relative_abundance`, `TPM`, `trimmed_mean`, `covered_fraction`).
- **Why it matters:** Produces a clean, non-redundant MAG × Sample matrix ready for **CLR + LMM** longitudinal modeling and **SPIEC-EASI** network inference.
- **Output:** `09_mag_catalog/drep/`, `09_mag_catalog/gtdbtk/`, and `09_mag_catalog/coverm/<cohort>_mag_abundance.tsv`

---

## Quick Start (For Labmates & Collaborators)

### 1. One-Time Setup on the HPC Login Node
```bash
mkdir -p ~/pipelines && cd ~/pipelines
git clone https://github.com/rahulnccs/shotgun-metagenomics-pipeline.git
cd shotgun-metagenomics-pipeline

# Create Conda environments for the branches you need
conda env create -f envs/qc_env.yml
conda env create -f envs/host_removal_env.yml      # if RUN_HOST_REMOVAL="true"
conda env create -f envs/microbecensus_env.yml     # if RUN_READ_BASED="true"
conda env create -f envs/biobakery4_env.yml        # if RUN_READ_BASED="true"
conda env create -f envs/mag_assembly_env.yml      # if RUN_MAG_PIPELINE="true"
conda env create -f envs/mag_qc_tax_env.yml        # if RUN_MAG_PIPELINE="true"
```

### 2. Per-Project Setup (Edit Only ONE Config File)
```bash
cd /scratch/$USER/my_project
cp ~/pipelines/shotgun-metagenomics-pipeline/config/config.env my_config.env
```
Edit `my_config.env` to set `COHORT_NAME`, `RAW_FASTQ_DIR`, `OUTPUT_DIR`, database paths, and your branch toggles (`RUN_HOST_REMOVAL`, `RUN_READ_BASED`, `RUN_MAG_PIPELINE`).

### 3. Preview and Launch
```bash
# Preview exact qsub/sbatch commands without submitting
bash ~/pipelines/shotgun-metagenomics-pipeline/run_pipeline.sh my_config.env --dry-run

# Submit all enabled stages with automatic job dependencies
bash ~/pipelines/shotgun-metagenomics-pipeline/run_pipeline.sh my_config.env
```

### 4. Resubmit Only Failed Samples (With Escalated RAM/Time)
```bash
bash ~/pipelines/shotgun-metagenomics-pipeline/scripts/resubmit_failed.sh \
  my_config.env --step assembly --mem 32G --time 72:00:00
```
Supported `--step` values: `fastp`, `host`, `microbecensus`, `biobakery`, `assembly`, `binning`.
