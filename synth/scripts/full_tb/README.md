# Full scan verification

## Run flow

Run synthesis and mapped-netlist simulation on the VM with the licensed tools
and models. From `synth/`, `make` defaults to full-scope DFT synthesis and scan
insertion. See [DFT_FLOW.md](../../DFT_FLOW.md) for synthesis inputs and outputs.
This testbench does not run synthesis or PnR.

For post-PnR verification, create a paths file containing the matching netlist,
SDF and simulation models. A scanDEF is optional. From the repository root:

```bash
cp hvl/pin/vm_paths.example.sh ../vm_paths.sh   # once; fill in the paths
# Load the site's VCS environment before running.
cd synth/scripts/full_tb

# Initial setup check; use discovered chains instead of external scanDEF files.
./postpnr_dft.sh --vm-paths /path/to/vm_paths.sh \
  --ignore-scandef --quick --out setup_check

# Full campaign, both min and max SDF entries.
./postpnr_dft.sh --vm-paths /path/to/vm_paths.sh \
  --ignore-scandef --out full_campaign
```

Add `--ignore-neg-delay` only to permit `SDFCOM_NIOD` annotation warnings;
results are marked not sign-off. Cache-SRAM missing-Setup `SDFCOM_NTCSIS`
warnings are temporarily nonfatal without an extra flag; see Timing below.
Use a fresh `--out` name for each run.

For one focused simulation:

```bash
./run.sh --vm-paths /path/to/vm_paths.sh --ignore-scandef +SCAN_PHASES=C
./run.sh --vm-paths /path/to/vm_paths.sh --ignore-scandef +SCAN_PHASES=S
./run.sh --vm-paths /path/to/vm_paths.sh --ignore-scandef \
  --timing --corner min +SCAN_PHASES=S
```

`--ignore-scandef` also regenerates the testbench mapping from cached discovery.
It does not rerun the discovery simulation when its cache is valid.

## Paths and models

A paths file is required. Use ordinary Bash assignments, without `export`;
Bash model arrays cannot be passed to child scripts by exporting them.
For a campaign, use one post-PnR design in `NETLIST` and its SDF in `SDF`:

```bash
NETLIST="/path/to/forte_top.pnr.v"
SDF="/path/to/forte_top.pnr.sdf"
SDF_CORNER=min                         # run.sh default; campaign selects min,max
PDK_FIRST=()                          # primitives/headers needed before models
STDCELL_MODELS=(/path/to/cells/*.v)
SRAM_MODELS=(/path/to/srams/*.v)
PAD_MODELS=(/path/to/pads.v)
VCS_FLAGS=()
IGNORE_CELLS=()                       # optional quoted physical-only cell globs

# Optional, verified metadata for this exact netlist:
# SCANDEF="/path/to/forte_top.scandef"
# LOGICAL_PHASE="/path/to/forte_top.scan_phase.txt"
```

Model lists accept files, expanded globs or directories of `.v`/`.sv` files.
Supply timing-capable models for timing runs. `IGNORE_CELLS` creates empty
modules only for identified physical-only cells, not functional cells.
`PDK_FIRST` controls compilation order; it is not a flop-exclusion list.
Keep standard-cell, SRAM and pad lists specific to their roles.

Paths-file lookup:

- `--vm-paths FILE`, then `$VM_PATHS`, then `../vm_paths.sh` beside the checkout,
  then `hvl/pin/vm_paths.sh`.
- `run.sh` additionally accepts a paths file as its first argument and falls
  back to `paths.sh` beside `run.sh`. The campaign has no `paths.sh` fallback;
  pass that file explicitly if using it.

`run.sh` can also test a synthesis netlist in zero-delay mode. With `--timing`,
`PNR_NETLIST` overrides `NETLIST` when set; `PNR_SCANDEF` and
`PNR_LOGICAL_PHASE` select its metadata, with defaults under `PNR_DIR`.
Without `PNR_NETLIST`, timing uses `NETLIST` and accepts the PNR metadata
variables as overrides of `SCANDEF`/`LOGICAL_PHASE`. For the campaign, keeping
`PNR_NETLIST` unset avoids accidentally testing different netlists in its
zero-delay and timing stages. `.gz` netlists and SDFs are supported.

## What each runner does

| Runner | Work performed |
|---|---|
| `run.sh` | Builds and runs one `tb_scan` simulation. Default: zero-delay, all phases, load and capture. Timing requires `--timing`; one corner per invocation. |
| `regress.sh` | Runs 11 directed/full-suite `run.sh` jobs and preserves their logs. Can run zero-delay or one SDF corner. |
| `postpnr_dft.sh` | Runs discovery, zero-delay checks, negative controls, timing tests at min/max, and the separate pin-bench hold regression. |
| `hvl/pin/hold_regress.sh` | Runs programs with and without holds, then compares execution results and ordered link traffic. Gate runs do not shift scan data; phase S tests unload/restore. |

Full_tb matches the pin gate build: PDK_FIRST, pad/SRAM models, link package,
physical stubs, netlist, required bench sources, then standard-cell `-v`
libraries. Model-list order and overlap are preserved, including files listed
as both ordinary sources and libraries. Both use the pin bench's VCS base
options and timing flags; full_tb adds scan-specific defines/includes.
`VCS_FLAGS` supplies optional debug/parallel/warning options in either runner.
Each full_tb build records its exact command in `build.cmd` and exit code in
`build.rc`; both output streams are saved in `compile.log`.

The campaign calls `run.sh`; direct timing runs get the same SDF preparation,
warning policy, physical-cell handling and timing-violation checks. The
campaign adds test coverage and orchestration, not a separate timing workaround.

### Campaign stages

| Stage | Full campaign | `--quick` |
|---|---|---|
| 1: preflight | Check paths/models, VCS, top module and SDF `TIMINGCHECK`. | Same. |
| 2: discovery | Discover actual chains and logical phase, or reuse cache. | Same. |
| 3: zero-delay | All phases on the PnR netlist; `BREAK_SE` and `BREAK_MAP` must fail. | A/M/B/C only; no negative controls. |
| 4: timing, each corner | Dedicated S run with eight programs/40 cases, then the 11-job regression. | S with one program/five cases; no 11-job regression. |
| 5: pin holds, each corner | Three programs × fast/gapped links × baseline/held, plus baseline/held IRQ runs: 14 simulations and 100 holds. | `basic_arith` only, both link profiles: four simulations and 32 holds; no IRQ test. |

Stage 5 programs are `basic_arith`, `sorting_algo` and `hold_state`. Each held
program run inserts 16 holds at different execution positions and durations.
The gapped profile adds 25% response gaps and seven-cycle read latency. IRQ
runs add four holds and compare UART output as well as ordered link traffic.
Program images can come from the committed prebuilt images when no compiler
is available. Stage 5 output is redirected to `holds.log`, so a quiet terminal
can mean it is building or simulating. Each program has a cycle timeout;
`--quick` does not make each program simulation instantaneous.

Campaign options (`./postpnr_dft.sh --help` lists them):

| Option | Meaning |
|---|---|
| `--vm-paths FILE` | Paths/models file. |
| `--corners min,max` | Comma-separated SDF entries; `typ` is also supported. Default: min,max. |
| `--ignore-scandef` | Use discovery throughout, ignoring external scanDEF/phase files without comparison. |
| `--func-period-ns N` | Global functional period on both benches; default 10 ns (100 MHz). Scan/hold stays 1000 ns (1 MHz). |
| `--scan-si-pct P`, `--scan-so-pct P` | Full_tb scan SI launch and SO sample as percentages of a period; default 25/90. Require 0 < SI < SO < 100. |
| `--ignore-neg-delay` | Permit NIOD annotation warnings, counted as not sign-off. |
| `--quick` | Reduced campaign shown above. |
| `--from N` | Start at stage 1–5; stage 2 is always checked, normally from cache. |
| `--out NAME` | Write `results/NAME/` and `results/NAME.tgz`; refuse existing results. Default: timestamp. |
| `-h`, `--help` | Print help without running tests. |

The campaign does not accept arbitrary `+SCAN_*` plusargs. Use the timing
options above for coordinated experiments, or `run.sh` for individual tests.
The pin hold bench does not shift scan data, so scan SI/SO phases apply only
to full_tb; both benches share functional period and 1 MHz scan/hold timing.

```bash
# 100 MHz, default 25% SI / 90% SO
./postpnr_dft.sh --ignore-scandef --quick --func-period-ns 10 --out f100
# 50 MHz; same relative scan timing and 1 MHz scan/hold clock
./postpnr_dft.sh --ignore-scandef --quick --func-period-ns 20 --out f50
# Restore the earlier 60% SI launch without changing functional/scan clocks
./postpnr_dft.sh --ignore-scandef --quick --scan-si-pct 60 --scan-so-pct 90 --out si60
```

Use the same paths file and annotation options for comparisons. Later stages normally continue
after test failures; preflight/discovery failures stop the campaign.

### The 11 regression jobs

Repeated baseline (five repetitions), PC load-only, D baseline capture,
E PC capture, P registers, H fault injection, F reset recovery, full suite,
R1000 randomized cases, I64 instruction sequences, and S with eight programs.
The full suite includes R/I/S too, so some coverage intentionally repeats.
The PC load-only diagnostic disables sentinels; other applicable jobs retain
them. `regress.sh --unload-reset` instead runs nine protected/unprotected
readout diagnostics; the campaign does not select that mode.

## Discovery and scan metadata

Metadata describes the chains; it is not processor state. `sim/meta/<key>/`
holds cached discovery builds, observations, generated scanDEF and logical
phase. The key identifies the netlist by path, size and modification time;
runner, testbench and discovery-generator changes also invalidate the cache.
It is not a full content hash of every library or testbench input.

1. `src/discover_cells.py` generates probes for connected leaf Q/QN outputs,
   excluding SRAM/pad models; explicit standard-cell model definitions take
   precedence over overlapping exclusions.
2. The discovery simulation measures lengths/inversions, records reset state,
   shifts walking ones, prunes candidates with random loads, and distinguishes
   input-sampling flops and off-chain twins. Every position must resolve.
3. `src/discover_meta.py` writes the scanDEF and logical-phase file and can
   compare them against supplied metadata. Instance names stay in generated
   files; console summaries use counts.

The scanDEF describes order and scan-path inversion. Logical phase describes
physical-Q-to-RTL polarity: `0` means direct, `1` means inverted storage. QN
usage alone does not establish RTL polarity. Discovery calibrates polarity
against known reset values; unknown/unreset cells are counted as unobserved
and receive no correction. This is not independent proof of their reset values.

| `run.sh` option | Metadata behavior |
|---|---|
| `--regen` | Rebuild mapping/hookups from supplied metadata; discover first if no scanDEF exists. |
| `--discover` | Discover/reuse cached chains, compare against supplied metadata, then use discovery. Comparison mismatch currently warns rather than fails. |
| `--discover-only` | Discover/compare and stop before the normal test simulation. |
| `--ignore-scandef` | Skip external metadata entirely; use discovery and regenerate mapping/hookups. |

Without `--ignore-scandef`, `forte_top.scandef` beside the netlist is also
auto-detected. Phase lookup includes local `scan_phase.txt` and
`forte_top.scan_phase.txt` beside the scanDEF. Missing phase entries default
to no correction, not verified equivalence. Rebuild mappings after changing
the netlist, scanDEF, phase file or generators.

The campaign always discovers in stage 2, but without `--ignore-scandef` its
later ordinary runs can still select a supplied scanDEF. Use
`--ignore-scandef` for discovery throughout. Some Innovus exports contain
combinational scan-path elements that the current scanDEF parser counts as
storage; discovery avoids that interpretation problem. A future parser fix
must preserve intervening inversions, not simply drop arbitrary entries.

Check the measured cell count against synthesis/DFT reports. PC-only chains
can pass transport tests while omitting pipeline/CSR coverage. The runner does
not automatically prove the intended synthesis scope; `+define+EXPECTED_CELLS=N`
can enforce a known expected total.

## Tests and controls

A/M/B are prerequisites on normal runs; mapping failures can skip B and later
semantic checks. Default remaining phases: `CDEPHFRIS`.

| Phase | What it tests |
|---|---|
| A | Eight chain lengths, inversion parity and repeating-pattern transport. |
| M | Mapping lengths/parity, unique register-bit assignments and recognized classifications. |
| B | Reset/startup baseline; compare resettable scanned bits after 200 functional clocks without external responses. |
| C | Random scan round trips with length/inversion correction. |
| D | Load baseline, apply one controlled capture edge, compare mapped scanned state. |
| E | PC zero/ones, checkerboards, walking bits and random patterns. |
| P | Selected register patterns, valid ECC codewords and coherent privilege copies. |
| H | Inject single/double ECC faults, inconsistent privilege copies and reserved MPP; check repair/retention and fault flags. |
| F | Reset recovery after loading ones, inverted baseline and random state. |
| R | Mixed edge/random patterns and ECC/TMR faults; default 1,000 iterations. |
| I | Short RV64 sequences through the link; check selected PC/pipeline/CSR results, WFI endpoint and unexpected writes; default 64 sequences. |
| S | Interrupt running programs with hold/unload/restore/resume; compare against uninterrupted execution. |

Useful `run.sh` controls:

| Plusarg | Meaning |
|---|---|
| `+SCAN_PHASES=S` | Select phases after prerequisites. |
| `+SCAN_OP=both` | Default: independent load/readback, then reset/reload/capture/readback checks. Failed loads block capture. |
| `+SCAN_OP=load` / `capture` | Select only that operation. F substitutes reset for capture; I has no scan-loaded stimulus and skips in load-only mode. |
| `+SCAN_CASE=text`, `+SCAN_REPEAT=N` | Filter applicable cases and repeat them; an empty executable selection fails. Quote arguments containing spaces. |
| `+SCAN_RANDOM_ITERS=1000` | R iteration count. |
| `+SCAN_EXEC_ITERS=64` | I sequence count. |
| `+SCAN_RESUME_ITERS=8` | S program count, not shifts per session. Default eight programs × five cases = 40 cases. |
| `+SCAN_RESUME_N=n1,n2,...` | Override S interruption positions, in functional cycles. |
| `+SCAN_RESUME_BUDGET=N` | S execution budget. |
| `+SCAN_NO_SENTINEL` | Disable baseline sentinels for focused debugging. |
| `+SCAN_UNLOAD_NO_RESET` | Select unprotected conventional readout; protection is the default. |
| `+SCAN_SWEEP` | Additional longer retention experiments; not selected by the campaign. |
| `+SCAN_TRACE_CYCLES`, `+SCAN_TRACE_SHIFT` | Extra scan-cycle/shift progress diagnostics. |
| `+SCAN_TIMEOUT_NS=N` | Watchdog: default 10 s simulated time in both modes (1 MHz scan). |

D/E/P/H/R reset independently before loading. Their single-capture expectation
relies on the first-edge fetch interlock and inert controls. Holding external
`ready/rvalid` low alone does not guarantee that the pipeline stalls.

### Conventional readout versus resumable scan

Conventional readout holds reset while shifting captured **pre-reset** values
out. Selected scan cells prioritize shifting over functional reset; incoming
bits destructively replace stored state. This is not a resumable session.
Reset protection can also condition off some library timing checks.

S runs eight generated arithmetic, memory and CSR programs by default. For
each program it compares an uninterrupted reference against:

- Three full sessions: drain/pause link, arm hold, unload with zeros, restore,
  unload/compare restored state, restore again, release hold and resume.
- One hold-only control with the same duration but no shifting.
- One link-pause-only control without test-mode/scan-enable activity.

Hold entry arms SE=1/TM=0 for three clocks, then selects SE=0/TM=1 and waits
three clocks. Shifting uses SE=1 while held. Exit sets SE=TM=0 and waits three
clocks; the last may resume execution. **No reset is asserted inside a
resumable session.** Final result readout is separately reset-protected.

Checks include completion, signature/data memory, ordered external writes,
final scan state and available RF/CSR/DFT-control retention probes. Missing
required probes produce partial coverage. Paused req/wr at definite `1` fails;
X/Z warns and does not establish isolation. All 13 output bits have Z episode
diagnostics. UART and input synchronizers continue during hold; MTIME/PLIC
state is held. The pin bench's separate hold regression exercises execution
and IRQ service without scan shifting/restoration.

## Timing and annotation

SDF adds cell/wire delays and timing-check limits to matching netlist/library
models. It does not load the PnR SDC into the testbench, set tester timing,
or change clock frequency. Timing checks stay enabled through reset, hold
entry/exit, capture and shifting, subject to the models' own conditions.

| Setting | Zero-delay | `--timing` |
|---|---|---|
| Functional clock | 10 ns / 100 MHz | 10 ns / 100 MHz |
| Scan/arming clock | 1,000 ns / 1 MHz | 1,000 ns / 1 MHz |
| Scan post-rising-edge settle | 2 ns | 20 ns |
| Functional post-rising-edge settle | 0.5 ns | 0.5 ns |

The clock uses the scan period when TM or SE is high, changing between complete
pulses. The 100 MHz default is an experiment setting; the synthesis target
is still 4 ns/250 MHz. Neither SDC nor PnR Tcl is read automatically. Legacy capture in test mode still uses
the scan period; this is not at-speed scan capture. Override periods with
`+FUNC_PERIOD_PS`/`+SCAN_PERIOD_PS`, and post-edge waits with
`+FUNC_SETTLE_PS`/`+SCAN_SETTLE_PS`. Each wait must end before the next
cycle's selected SI launch. `+CLK_PS` is also accepted as a functional-period
alias on both benches. Explicit `FUNC_PERIOD_PS` takes precedence.

In steady shifting, `cycle()` drives SI at **0.25T after the previous
rising edge**, samples SO at **0.9T**, then shifts at **1.0T** by default.
At 1 MHz these are 250 ns, 900 ns and 1,000 ns. Override the percentages with
`+SCAN_SI_PCT` and `+SCAN_SO_PCT` in `run.sh`, or the campaign options above.
The relative schedule scales with scan period, independently of functional
frequency. The clock retains both half-periods until the next rising edge,
including mode transitions. Post-edge settle does not set the SO sample time.

Both benches default functional link launch to 37.5% of the functional period
and sampling to 62.5%, referenced to core_clk. At 10 ns these are 3.75 ns and
6.25 ns; at 4 ns they are 1.5 ns and 2.5 ns. Explicit `+FPGA_TCO_PS`,
`+FPGA_SAMPLE_PS` and `+FPGA_SAMPLE_REF=core|clk_out` override these defaults.
This preserves the experimental phase relationship as frequency changes; it
is not automatic enforcement of the synthesis SDC's absolute I/O limits.
The shared agent module is unchanged; each bench configures its own instance.

The campaign forwards the selected functional period to stage 5 through
`HOLD_FUNC_PERIOD_PS`. Direct hold-regression runs also default to 100 MHz.
The pin bench switches to 1 MHz while test_mode or scan_en is high, including
hold-only sessions; these sessions still do not unload/restore scan state.
Full_tb's 0.5 ns functional settling wait is an observation margin, not a value
derived from clock insertion. Qualify snapshots against the annotated
waveforms if timing-dependent mismatches appear.

Both benches use `hvl/pin/sdf_prep.sh`: decompress, require a `TIMINGCHECK`
section, and optionally rewrite RECREM to SETUPHOLD in a copy when no supplied
model file contains `$recrem`. Original values/edges/line numbers are retained;
the original SDF is untouched. This is a model-compatibility workaround, not a
missing-constraint repair. `SDF_RECREM=keep` disables it; `rewrite` forces it.
Its cache tracks SDF path/size/mtime and that option, not model changes.

Timing builds retain specify checks/notifiers, enable negative timing support,
and drop `ARM_UD_*` unit-delay defines. `sdf_msgs.sh` applies these shared rules:

| Annotation warning | Policy |
|---|---|
| UHICD | Accept only verified wires into top-level output ports. Their delay is not annotated; full_tb does not automatically compensate the scan sampler. |
| IWSBA | Accept verified INTERCONNECT-through-assign entries; VCS still annotates them. |
| NIOD | Reject unless `--ignore-neg-delay`; count and mark not sign-off. |
| NTCSIS | Temporarily tolerate only missing Setup on cache SRAM models. Count in summaries, preserve warnings on cached builds, and mark SRAM setup annotation incomplete/not sign-off. |
| Other cases/errors | Fail; aborted or unacceptable annotation summaries also fail. |

`timing_summary.log` reports annotation status and runtime violations. Actual
setup/hold/recovery/removal/pulse-width/period violations fail even if the bench
prints PASS. Zero violations with no simulation verdict is not a timing pass.
A TIMINGCHECK section alone does not establish complete annotation; VCS
`-diag=sdf:verbose` can help identify unannotated model checks.

Min/max select SDF triplet entries, not new process/voltage/temperature libraries.
Verify the export views. Slower clocks ease setup pressure but generally do not
fix same-edge hold races. A 100 MHz pass does not qualify the 250 MHz synthesis target. Changing
external scan launch/sample timing does not fix internal SRAM or pipeline
hold/reset checks; inspect the affected pins, events and limits first. Physical timing qualification still needs scan-mode
STA and suitable corners; simulation covers only exercised transitions.

## Results and troubleshooting

Paths below are relative to the repository root. `--out` names only the campaign
results; child regressions retain their own timestamped directories.

| Location | Purpose and main files |
|---|---|
| `synth/scripts/full_tb/results/<name>/` | Campaign `SUMMARY` and `console.log`; stage logs `preflight.log`, `discover.log`, `zero_delay.log`, `zero_delay.sim.log`, `control_BREAK_*.log`, `timing_<corner>_S.log`, saved S timing summaries, `timing_<corner>_regress.log`, `holds.log`. Only executed stages have logs. |
| `synth/scripts/full_tb/sim/` | Reused zero-delay build/logs: `build.cmd`, `build.rc`, `run.log`, `compile.log`, `sim.log`, `pin_trace.log`, generated mappings/hookups. |
| `synth/scripts/full_tb/sim/timing_<corner>/` | Reused timing build/logs, plus `compile.full.log` for incremental annotation review and `timing_summary.log`. Later jobs overwrite working logs. |
| `synth/scripts/full_tb/sim/meta/<key>/` | Discovery `build.out`, `compile.log`, `discover.log`, `discover_meta.out`, observations/probes and discovered metadata. Also shared decompression/physical-stub caches under `sim/meta/`. |
| `synth/scripts/full_tb/regressions/<stamp>_<pid>_timing_<corner>/` | `summary.tsv`; per-job `command.sh`, `console.log`, copied working logs and `phases.txt`; `preexisting/` saves preceding working logs. Zero-delay regressions omit the timing suffix. |
| `sim/pin/hold_regress/<stamp>_<pid>_vcs_gate/` | Hold `SUMMARY`, `regress.log`, `build_<corner>.log`, per-program/profile/corner baseline/held/compare logs, raw sim/trace copies and IRQ/UART comparisons. |
| Same hold directory, `runs/<corner>/<run>/` | Individual `sim.log`, transaction `pin_trace.log`, `uart.log`, compressed per-cycle trace, `RESULT`, `TCHK_COUNT`, violation details when present, program image/script. Older scripts used shared `sim/pin/runs/` directories. |
| `sim/pin/build/vcs_gate_sdf<corner>/` | Shared pin-bench compiler logs/executables and cached annotation records. `sim/pin/sdf/` holds prepared SDF copies. |

`run.log`/stage console logs explain runner activity; `compile.log` explains
build/annotation problems; `sim.log` contains raw simulation errors;
`pin_trace.log` contains transactions, not compiler diagnostics.

**`results/<name>.tgz` archives only that campaign directory.** It does not
collect all discovery, child-regression, pin-run or shared-build logs. Preserve
those directories too when investigating a failure. Raw logs can contain
protected paths, instance names and timing values; keep them on approved systems.

Start with `SUMMARY`, follow its failed stage to the stage log, then inspect
that runner's detailed directory. During stage 5, follow `holds.log` to its
`Results:` directory and check `regress.log` and the active build/run log.
Do not run concurrent campaigns in one checkout: full_tb and pin builds remain
shared even though hold-run directories are isolated.

A standalone `run.sh` can return success for `PASS (partial coverage: ...)`;
the campaign's standalone stages also accept it. The 11-job regression instead
returns 2 for partial-only coverage, 1 for failures and 0 for complete passes.
Inspect skips and warnings, not just the top-level PASS count. Negative-control
jobs currently accept any nonzero exit, so check that they failed for the
intended injected fault rather than a build/license error.

## Coverage limits and remaining work

- Resolve SRAM missing-Setup annotation and remove the temporary NTCSIS
  exception after confirming the matching SDF/model checks.
- Qualify scan SI/SO schedules and functional frequencies on the routed
  netlist; add real tester/board margins and I/O timing windows.
- Support combinational elements in Innovus scanDEF exports correctly and
  strengthen supplied-versus-discovered metadata mismatch handling.
- Qualify timer/IRQ boundaries during actual scan/restore, asynchronous pulses,
  UART traffic, MMU/atomic behavior and enabled optional processor features.
  Hold-only IRQ tests do not cover all of these.
- Linux scan/restore and independent instruction-retirement checking are not
  implemented here. Phase I is a directed instruction check; S compares final
  state and external behavior against another execution of the same netlist.
  Neither is an independent ISA oracle or exhaustive ATPG coverage.

## SRAM timing investigation

A functional PASS does not override timing failures. Compare raw violation
messages: setup versus hold half, affected data/control/reset pin, event times,
limits and first occurrence. Reports during reset/startup need investigation
separately from functional execution and scan shifting. Phase buckets in the
summary are leads; confirm timestamp units in raw logs before relying on them.

Run counts-only diagnostics on the VM, using original and prepared SDF paths:

```bash
python3 src/sdf_sram_report.py \
  --sdf /path/to/original.sdf --sdf /path/to/prepared.recrem.sdf \
  --model /path/to/sram_model.v > results/sram_sdf_report.txt
```

Repeat `--model` for each actual SRAM model file (expanded files, not folders).
The report shows setup/hold check counts, missing min/typ/max slots and raw
model check counts. It prints no cell/pin names or timing values. Model counts
include inactive preprocessor branches; they do not establish what VCS compiled.
Compare against the warning-free old SDF with the same model files. Missing
setup in the export, an empty setup half of SETUPHOLD, and a model-condition
mismatch require different fixes; do not invent zero limits to silence warnings.

For annotation diagnostics, append `+warn=all` and `-diag=sdf:verbose` to
`VCS_FLAGS` in a separate diagnostic paths file and use a fresh build. This
re-enables suppressed CFTC messages and produces `sdfAnnotateInfo`. Keep
licensed SDF/model/library/netlist contents on the VM. Useful investigation
files are each corner's `sim.log`, `compile.full.log`, `build.cmd`,
`timing_summary.log`, `sdfAnnotateInfo` when available, and the stage-5 hold
regression's build/base/held/compare logs. The campaign tarball alone omits
some of these. Share only logs/reports allowed by the project's NDA.
