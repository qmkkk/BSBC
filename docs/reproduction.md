# Reproduction guide

## Step 1: prepare the environment

The recorded environment used Ubuntu 26.04.1 LTS, Python 3.10.21, Verilator
5.032, GNU Make 4.4.1, host GCC 15.2.0, and RISC-V GCC 13.2.0. The default
simulation flow uses the checked-in HEX files and does not require the RISC-V
compiler.

```bash
git clone https://github.com/qmkkk/BSBC.git
cd BSBC
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
make verify
```

## Step 2: run correctness tests

```bash
make correctness-unit
make correctness-whole
```

The unit suite runs 15 strict positive benches and three expected-failure
oracle probes. The whole-core suite uses prebuilt firmware. Generated objects
and logs are written below `tb/run_out/` and ignored by Git.

## Step 3: run C1

```bash
make c1
```

This covers Early/Mid/Late/Random arrival groups and ISR-without-DIV / ISR-with-
DIV images across B0, B1MIN, and BSBC.

## Step 4: run P234

```bash
make p234
```

P234 is a 200-round repeated relative-timer-rearm workload. It is not a fixed-
period release/deadline experiment.

## Step 5: run the fixed-release deadline sweep

```bash
make deadline
```

This runs `T={48,64,80,96,144,176,208,256}` for S0 (ISR without DIV) and S1
(ISR with DIV), with 200 jobs per configuration/scenario/period point.

## Step 6: inspect the frozen results

The authoritative public CSVs are in `results/`. Run `make verify` to check row
counts, key manuscript values, forbidden generated files, and private absolute
paths. The experiment rerun logs are written under `build/reproduction/` and
are intentionally not versioned.

## Step 7: regenerate figures

```bash
make figures
```

The renderer executes the accepted Fig. 1–6 Python sources in place. The
checked-in PDF/SVG/PNG files are the frozen paper artwork. A system without
Nimbus Roman No9 L may use Matplotlib's fallback font; numerical geometry and
data remain unchanged, but typography can differ slightly.

## FPGA flow

The recorded flow used Vivado 2026.1, part `xc7a100tcsg324-1`, and a common
16.5-ns out-of-context routed constraint. On a host with Vivado:

```bash
export VIVADO=/path/to/vivado
make fpga
```

On Windows, `VIVADO` may point to `vivado.bat`. Generated Vivado state goes to
`build/ppa/`. The checked-in evidence is under `results/fpga/raw_reports/`.

