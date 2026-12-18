# Shotgun Metagenomics HPC Pipelines

[![Interactive Pipeline Explorer](https://img.shields.io/badge/Interactive%20Guide-GitHub%20Pages-2563eb?style=for-the-badge)](https://rahulnccs.github.io/shotgun-metagenomics-pipeline/)
[![Scheduler: SGE & Slurm](https://img.shields.io/badge/HPC-SGE%20%26%20Slurm-16a34a?style=for-the-badge)](#quick-start)

Two **independent, modular, reproducible HPC pipelines** for paired-end shotgun metagenomics—so users interested in **read-based profiling** run only Pipeline A, and users interested in **de novo assembly & MAG recovery** run only Pipeline B.

👉 **[Explore both workflows interactively (clickable step-by-step visual guide)](https://rahulnccs.github.io/shotgun-metagenomics-pipeline/)**

---

## Which Pipeline Should You Run?

| Feature | Pipeline A: Read-Based (`run_read_based.sh`) | Pipeline B: Assembly & MAG (`run_mag_assembly.sh`) |
| :--- | :--- | :--- |
| **Config File** | `config/read_based.env` | `config/mag_assembly.env` |
| **Best For** | Fast, sensitive species + pathway/KO profiling of known microbes across large cohorts | Discovering **novel / uncultivated genomes (MAGs)**, strain-level assemblies, and complete operons |
| **Core Tools** | `fastp` → `BMTagger` → `MicrobeCensus` + `MetaPhlAn 4` + `HUMAnN 4` | `fastp` → `BMTagger` → `MEGAHIT`/`metaSPAdes` → `Bowtie2` + `MetaBAT2` → `CheckM2` → `dRep` + `GTDB-Tk` + `CoverM` |
| **Final Outputs** | Species table, RPKG genome equivalents, cohort-wide named **KEGG Ortholog (KO)** & MetaCyc pathway tables | Non-redundant **95% ANI MAG catalog**, CheckM2 MIMAG QC report, GTDB-Tk taxonomy, CoverM MAG abundance matrix |

---

## Visual Architecture (Two Independent Workflows)

```mermaid
flowchart TD
    RAW["Raw Paired-End FASTQs on /scratch"] --> AUTO["Auto-generate samples.tsv"]

    subgraph A["Pipeline A: Read-Based Profiling (run_read_based.sh)"]
        direction TB
        A1["1. fastp<br/>Adapter & Q20 QC"] --> A2["2. BMTagger (Optional)<br/>Host DNA Removal"]
        A2 --> A3["3. MicrobeCensus<br/>Avg Genome Size / RPKG"]
        A2 --> A4["4. MetaPhlAn 4 + HUMAnN 4<br/>Taxonomy & Pathways"]
        A4 --> A5["5. Cohort Aggregation<br/>Join -> UniRef90 to KO -> Rename"]
    end

    subgraph B["Pipeline B: Assembly & MAG Recovery (run_mag_assembly.sh)"]
        direction TB
        B1["1. fastp<br/>Adapter & Q20 QC"] --> B2["2. BMTagger (Optional)<br/>Host DNA Removal"]
        B2 --> B6["6. MEGAHIT / metaSPAdes<br/>De Novo Contig Assembly"]
        B6 --> B7["7. Bowtie2 + MetaBAT2<br/>Coverage Depth & Binning"]
        B7 --> B8["8. CheckM2 (Cohort)<br/>MIMAG Completeness/Contam QC"]
        B8 --> B9["9. dRep + GTDB-Tk + CoverM<br/>95% ANI -> Taxonomy -> Abundance"]
    end

    AUTO --> A1
    AUTO --> B1
```

---

## Interactive Step-by-Step Reference (Click Any Step to Expand)

### Shared Preprocessing (Steps 1–2)

<details>
<summary><strong>Step 1 — Adapter Trimming &amp; Quality Filtering (<code>scripts/01_fastp.sh</code>)</strong></summary>

- **Tool:** `fastp` (`--detect_adapter_for_pe --cut_front --cut_tail --cut_window_size 4 --cut_mean_quality 20 --length_required 60`)
- **Why:** Removes Illumina adapters, trims low-quality ends (< Q20), and drops reads < 60 bp so sequencing artifacts don't create false alignments or chimeric contigs.
- **Default Resources:** `2 CPUs`, `4G RAM`, `12h` (per sample)
- **Outputs:** `01_fastp/fastq/<sample>_filt_{1,2}.fastq.gz` + HTML/JSON QC reports

</details>

<details>
<summary><strong>Step 2 — Host DNA Removal (<code>scripts/02_host_removal.sh</code>, optional)</strong></summary>

- **Tool:** `BMTagger` via `MetaWRAP read_qc --skip-trimming`
- **Why:** Depletes host (human/mouse) DNA on node-local `/scratch` and re-compresses clean microbial reads. Set `RUN_HOST_REMOVAL="false"` for soil, water, or environmental samples.
- **Default Resources:** `8 CPUs`, `16G RAM`, `48h` (per sample)
- **Outputs:** `02_host_removed/<sample>_pure_{1,2}.fastq.gz`

</details>

### Pipeline A: Read-Based Profiling (`run_read_based.sh`)

<details>
<summary><strong>Step 3 — Average Genome Size &amp; RPKG Normalization (<code>scripts/03_microbecensus.sh</code>)</strong></summary>

- **Tool:** `MicrobeCensus` (`run_microbe_census.py`)
- **Why:** Estimates Average Genome Size (AGS) and microbial genome equivalents using universal single-copy markers—enabling RPKG (Reads Per Kilobase per Genome Equivalent) normalization across communities with different genome sizes.
- **Default Resources:** `4 CPUs`, `4G RAM`, `24h` (per sample)
- **Outputs:** `03_microbecensus/<sample>_microbecensus.txt`

</details>

<details>
<summary><strong>Step 4 — Taxonomic &amp; Functional Profiling (<code>scripts/04_metaphlan_humann.sh</code>)</strong></summary>

- **Tools:** `MetaPhlAn 4` → `HUMAnN 4`
- **Why:** MetaPhlAn 4 quantifies species-level (SGB) abundances via clade-specific markers; HUMAnN 4 reuses that profile (`--taxonomic-profile`) for tiered nucleotide (`ChocoPhlAn`) + translated protein (`UniRef90`) functional profiling.
- **Default Resources:** `4 CPUs`, `48G RAM`, `48h` (per sample)
- **Outputs:** `04_metaphlan/<sample>_metaphlan.tsv` & `04_humann/<sample>/*_{genefamilies,pathabundance,pathcoverage}.tsv`

</details>

<details>
<summary><strong>Step 5 — Cohort-Level KO Aggregation (<code>scripts/05_humann_aggregate.sh</code>)</strong></summary>

- **Tools:** `humann_join_tables` → `humann_regroup_table` → `humann_split_stratified_table` → `humann_rename_table`
- **Why:** Runs once after all Step 4 samples finish—merges per-sample tables, regroups `UniRef90 → KEGG Orthologs (KO)`, separates stratified vs. unstratified tables, and appends human-readable KO names.
- **Default Resources:** `4 CPUs`, `64G RAM`, `8h` (cohort-level gather job)
- **Outputs:** `05_combined/<cohort>_KO_unstratified_named.tsv` & `<cohort>_pathabundance_unstratified.tsv`

</details>

### Pipeline B: Assembly & MAG Recovery (`run_mag_assembly.sh`)

<details>
<summary><strong>Step 6 — De Novo Metagenome Assembly (<code>scripts/06_assembly.sh</code>)</strong></summary>

- **Tools:** `MEGAHIT` (default: fast & memory-efficient) or `metaSPAdes` (set `ASSEMBLER="metaspades"` for high contiguity on high-RAM nodes), retaining contigs `>= 1,500 bp`.
- **Why:** Reconstructs long contigs to recover novel, uncultivated genomes and full gene operons absent from reference databases.
- **Default Resources:** `16 CPUs`, `16G RAM/core` (SGE) / `16G+` (Slurm), `48h` (per sample)
- **Outputs:** `06_assembly/<sample>/<sample>_contigs.fa`

</details>

<details>
<summary><strong>Step 7 — Read Mapping &amp; Genome Binning (<code>scripts/07_binning.sh</code>)</strong></summary>

- **Tools:** `Bowtie2` + `samtools` → `jgi_summarize_bam_contig_depths` → `MetaBAT2`
- **Why:** Maps reads back to contigs to compute coverage depth, then clusters contigs by tetranucleotide composition + coverage into putative Metagenome-Assembled Genomes (MAGs).
- **Default Resources:** `8 CPUs`, `8G RAM`, `24h` (per sample)
- **Outputs:** `07_bins/<sample>/<sample>_bin.*.fa`

</details>

<details>
<summary><strong>Step 8 — Cohort MAG Quality Control (<code>scripts/08_checkm2.sh</code>)</strong></summary>

- **Tool:** `CheckM2` (`checkm2 predict`)
- **Why:** Evaluates every MAG bin against **MIMAG standards**—filtering out incomplete or chimeric bins (default Medium-Quality: `>=50%` completeness, `<=10%` contamination; configurable to High-Quality: `>90%` / `<5%`).
- **Default Resources:** `16 CPUs`, `16G RAM`, `48h` (cohort-level gather job)
- **Outputs:** `08_checkm2/checkm2_out/quality_report.tsv` & `08_checkm2/passed_bins/`

</details>

<details>
<summary><strong>Step 9 — Dereplication, Taxonomy &amp; Abundance (<code>scripts/09_drep_gtdb_coverm.sh</code>)</strong></summary>

- **Tools:** `dRep` (95% ANI) → `GTDB-Tk` (`classify_wf`) → `CoverM` (`coverm genome`)
- **Why:** Collapses redundant MAGs across samples into species-level representatives (`95% ANI`), assigns standardized GTDB taxonomy, and maps all samples' clean reads (`>=95%` identity, `>=10%` covered fraction) to build a cohort-wide MAG abundance matrix ready for `CLR` + `LMM` / `SPIEC-EASI`.
- **Default Resources:** `16 CPUs`, `16G RAM`, `48h` (cohort-level gather job)
- **Outputs:** `09_mag_catalog/drep/`, `09_mag_catalog/gtdbtk/`, & `09_mag_catalog/coverm/<cohort>_mag_abundance.tsv`

</details>

---

## Quick Start

### 1. One-Time Setup on the HPC Login Node
```bash
mkdir -p ~/pipelines && cd ~/pipelines
git clone https://github.com/rahulnccs/shotgun-metagenomics-pipeline.git
cd shotgun-metagenomics-pipeline
```
Create **only** the Conda environments for the pipeline you plan to run:
```bash
# Shared preprocessing
conda env create -f envs/qc_env.yml
conda env create -f envs/host_removal_env.yml   # only if RUN_HOST_REMOVAL="true"

# Pipeline A (Read-Based)
conda env create -f envs/microbecensus_env.yml
conda env create -f envs/biobakery4_env.yml

# Pipeline B (Assembly & MAGs)
conda env create -f envs/mag_assembly_env.yml
conda env create -f envs/mag_qc_tax_env.yml
```

### 2A. Run Pipeline A (Read-Based Profiling Only)
```bash
cd /scratch/$USER/my_project
cp ~/pipelines/shotgun-metagenomics-pipeline/config/read_based.env my_read_based.env
# Edit my_read_based.env (COHORT_NAME, RAW_FASTQ_DIR, OUTPUT_DIR, DB paths)

# Dry-run preview, then submit
bash ~/pipelines/shotgun-metagenomics-pipeline/run_read_based.sh my_read_based.env --dry-run
bash ~/pipelines/shotgun-metagenomics-pipeline/run_read_based.sh my_read_based.env
```

### 2B. Run Pipeline B (Assembly & MAG Recovery Only)
```bash
cd /scratch/$USER/my_project
cp ~/pipelines/shotgun-metagenomics-pipeline/config/mag_assembly.env my_mag.env
# Edit my_mag.env (COHORT_NAME, RAW_FASTQ_DIR, OUTPUT_DIR, CHECKM2_DB, GTDBTK_DB)

# Dry-run preview, then submit
bash ~/pipelines/shotgun-metagenomics-pipeline/run_mag_assembly.sh my_mag.env --dry-run
bash ~/pipelines/shotgun-metagenomics-pipeline/run_mag_assembly.sh my_mag.env
```

### 3. Resubmit Only Failed Samples (With Higher RAM/Time)
```bash
bash ~/pipelines/shotgun-metagenomics-pipeline/scripts/resubmit_failed.sh \
  my_read_based.env --step biobakery --mem 64G --time 72:00:00
```
Supported `--step` values: `fastp`, `host`, `microbecensus`, `biobakery`, `assembly`, `binning`.
