# Handoff 2: post-PnR DFT verification

Status: 2026-11-30. Branch: `dft-postpnr-sdf`.

This records changes after sv34/CoreTyx's last commit, **`e74c09f`**
(2026-11-27). It supplements [HANDOFF.md](HANDOFF.md); use
[README.md](README.md) for the current command/options reference.

The work changes testbenches, simulation runners and documentation. It does
not change processor RTL, scan selection, synthesis constraints or PnR scripts.
The synthesis clock target remains 4 ns/250 MHz; simulation now defaults to
10 ns/100 MHz functional execution and 1000 ns/1 MHz scan/hold.

## Latest VM run: continue from here

The full campaign was cancelled after these reported results:

```text
PASS 1 preflight: netlist and SDF found; 279 RECREM entries
PASS 2 discover: 1299 cells on 8 chains, all resolved
PASS 3 zero-delay full_tb: DFT TB PASS (partial coverage: 1 explicit skips)
PASS 3 BREAK_SE negative control: failed as expected by the runner
PASS 3 BREAK_MAP negative control: failed as expected by the runner
```

The same campaign was restarted with `--from 4`, appending `_from_4` to the
output name. Treat these as **two parts of one verification attempt**:

| Results directory under `synth/scripts/full_tb/results/` | Evidence |
|---|---|
| `full_f100_si25/` | Stages 1–3, including the full zero-delay suite and negative controls. |
| `full_f100_si25_from_4/` | Continuation: stage 2/cache check, then stages 4–5. Completion is not yet established. |

`--from 4` skips preflight and stage 3. Discovery is always checked, normally
from cache. It starts all of stage 4 again; it does not resume an individual
simulation or merge the earlier summary. Preserve both directories and their
underlying logs. Do not launch a duplicate continuation while one is running.

The zero-delay result is **partial coverage**, not an unconditional complete
pass. Find the explicit skip in its log. Earlier phase-S logs lacked the
internal effective-scan-enable probe; confirm the latest skip rather than
assuming it is the same one. The negative-control runner accepts any nonzero
exit, so check that each control failed on the injected fault, not compilation,
licensing or setup.

Other VM evidence:

- The 100 MHz quick stage-5 retry passed after fixing a VCS declaration-order
  error. This exercises holds without scan shifting.
- The SI60 quick campaign was reported passing. Quick mode tests one S program
  and basic-arithmetic hold cases, not the full campaign.
- Earlier 250 MHz timing runs failed: min had 138 setup/hold reports grouped
  under pipeline/ECC registers; max had 14, including eight SRAM reports.
  The summary placed the min reports before phase A; inspect raw timestamps
  before treating that phase classification as definitive.
- These results do not establish 250 MHz operation, exhaustive fault coverage,
  or complete timing signoff. The NTCSIS/NIOD annotation limitations remain.

The latest cancellation/restart and quick-pass status above are user-reported
VM results. The older 250 MHz summary and earlier timeout log were inspected
locally. Protected netlist/model validation is performed on the VM.

## Running the current version

VM checkout: `/groups/ece427-group4/dft_post_pnr/dft_pnr_testing`.
Paths file: `/groups/ece427-group4/dft_post_pnr/vm_paths.sh`, outside the checkout.
Keep that file when copying updates. It supplies NETLIST, SDF, model arrays,
VCS_FLAGS and any physical-only IGNORE_CELLS patterns.

From the VM's `synth/scripts/full_tb` directory:

```bash
module load Synopsys_x86-64

# Full campaign at the current default operating point.
./postpnr_dft.sh \
  --vm-paths /groups/ece427-group4/dft_post_pnr/vm_paths.sh \
  --ignore-scandef --ignore-neg-delay \
  --func-period-ns 10 --scan-si-pct 25 --scan-so-pct 90 \
  --out <fresh-name>
```

For the already-started continuation, the options are the same except for
`--from 4` and the `_from_4` output name. Use tmux for long runs.

- `--quick` reduces coverage; omit it for the full campaign.
- `--func-period-ns 20` selects 50 MHz; `4` selects 250 MHz. The global option
  reaches both full_tb and the stage-5 pin bench.
- Scan/hold remains 1 MHz when changing functional period.
- `--scan-si-pct 60` restores the earlier late SI launch. SO defaults to 90%.
  Scan phase controls apply to full_tb; the pin hold bench does not shift data.
- Use one campaign per checkout. Full_tb and pin build directories are shared.
- `--out NAME` creates `results/NAME/` and `results/NAME.tgz` and refuses reuse.
  `--help` lists all campaign options.

## Changes since sv34's baseline

The baseline already contained the campaign, discovery, phase-S scan/restore,
11-job regression, pin hold regression, prebuilt program images and SDF model
compatibility work. This work makes those paths usable with the VM's model
lists and Innovus outputs, aligns the builds, and adds timing experiments and
clearer reporting. It does not claim those inherited tests as newly added.

| File | Change |
|---|---|
| `src/discover_cells.py` | Counts-only failure diagnostics. Removed the assumption that every PDK_FIRST module is a macro to exclude. Explicit standard-cell definitions override overlapping SRAM/pad exclusion lists. |
| `run.sh` | Uses only SRAM/pad lists for discovery exclusions and supplies explicit standard-cell inclusions. Adds `--ignore-scandef`, pin-compatible build ordering/options, full build command/exit records, and passes runtime timing settings into fresh discovery. |
| `src/scan_map.awk` | Emits dimension checks before generated mapping assignments. |
| `src/tb_scan.sv` | Expands register-group capacity; independent functional/scan clocks; configurable SI/SO phases; safe complete-cycle rate changes; scaled functional link timing; separate settling waits; precise scan trace timestamps; 10-second watchdog in both modes. |
| `postpnr_dft.sh` | Detailed help, named results, discovery-only metadata selection across the campaign, global functional period in ns, scan phase controls, forwarding to both timing regressions and pin holds, and annotation-warning reporting. |
| `regress.sh` | Forwards discovery-only selection and timing plusargs to every job. |
| `hvl/pin/pin_tb.sv` | Functional period controls and scaled link timing; 1 MHz clock while TM/SE is asserted; complete-cycle clock transitions. DFT controls declared before the clock driver for VCS. |
| `hvl/pin/hold_regress.sh` | Isolates per-invocation/per-corner simulation directories; forwards the functional period to all program and IRQ runs; preserves annotation warnings in SUMMARY. |
| `hvl/pin/sdf_msgs.sh` | Temporary nonfatal exception for cache-SRAM missing-Setup NTCSIS warnings, with counts and context checks. Other annotation errors still fail. |
| `hvl/pin/pin.sh` | Reports incomplete SRAM setup annotation, retains the warning across cached builds, and removes stale warning records after annotation failure. |
| `src/sdf_sram_report.py` | New VM-side counts-only report for original/prepared SDF setup/hold entries, missing triplet slots and raw SRAM-model timing-check counts. |
| `README.md`, `hvl/pin/README.md` | Current setup, options, phase/operation coverage, timing, warning policy, logs, troubleshooting and limitations. |

Paths without an `hvl/` prefix in this table are relative to
`synth/scripts/full_tb/`. `scan_discover.svh`, `discover_meta.py`, the shared
link-agent source and `sdf_prep.sh` were not rewritten in this work.

Main commits after the baseline:

- `f34c7db`: discovery/exclusion fixes, isolated hold results, map capacity,
  campaign help and named results.
- `2bcba9e`: coordinated timing controls, build alignment, SRAM diagnostics,
  temporary NTCSIS policy and documentation.
- This handoff's commit also includes the VCS declaration-order fix and the
  10-second zero-delay watchdog correction.

## Issues encountered and their resolution

### Discovery found no Q/QN probes — fixed

The initial parser diagnostics found all Q/QN-connected instances but accepted
none as probes. The exclusion logic treated PDK_FIRST modules as non-flops;
that list also contained standard-cell definitions. Model lists also overlapped.
The fix separates compile-order roles from discovery exclusions and gives
explicit standard-cell definitions precedence. Subsequent discovery resolved
all 1299 scan positions.

### PC-only netlist passed basic transport — scope corrected on the VM

An earlier netlist had 63 scan cells on eight short chains. That matches the
PC-only selection, rather than the intended full selection. Transport tests
can pass on a small valid chain; they do not prove the desired scan scope.
The current netlist measures 1299 cells. Compare future totals with synthesis
reports; `+define+EXPECTED_CELLS=N` can enforce an expected total.

### Innovus scanDEF produced oversized mappings — bypassed, parser work remains

Measured chain lengths were 162/163, but the supplied scanDEF was parsed as
roughly 600–770 entries per chain. In one inspected log, the extra 4306 entries
exactly matched mapped instances without Q/QN connections. This strongly points
to combinational scan-path elements being counted as storage.

The enlarged mapping then exceeded the old 256-register-group array, producing
an out-of-bounds access at index 256. Capacity now allows one group per supported
scan cell, with generated bounds checks. This fixes the crash, not the scanDEF
interpretation. Phase M still rejects invalid classifications/mappings.

`--ignore-scandef` is the current workaround. It ignores configured and
auto-detected scanDEF/phase files, skips reference comparison, and uses discovery
throughout the campaign, including all 11-job regressions. Cached discovery is
reused. Without this option, stage 2 can use discovery while later ordinary
runs select the supplied scanDEF again.

### Stage 5 appeared hung; gapped held run failed during cleanup — isolated

Most stage-5 output is redirected. A quiet terminal can mean compilation or a
long simulation, not a hang. One held run never started because a shared run
directory could not be removed; trace comparison then failed because its trace
was absent. An earlier stopped campaign or NFS-held files were possible causes.
Per-invocation/per-corner run directories now prevent that run-name collision.
Build directories are still shared; concurrent campaigns remain unsupported.

### VCS clock-driver compile error — fixed

The new pin clock driver read TM/SE before their declarations. VCS reported
undeclared identifiers. Controls were moved above the clock driver; the user
then reported the stage-5 retry passing. The earlier failure was compilation,
not a demonstrated DUT failure.

### Zero-delay full campaign stopped at 1 second — fixed

After moving zero-delay scan to 1 MHz, its old 1-second watchdog was insufficient.
The inspected log had zero errors through A/M/B/C/D/E/P/H/F and was advancing
through randomized iteration 647/1000 at exactly 1 second. R alone extrapolated
to about 1.05 seconds, plus roughly 0.32 seconds spent in preceding phases.
The watchdog now defaults to 10 seconds in either mode; iterations/checks are
unchanged. `+SCAN_TIMEOUT_NS` remains an explicit override.

### NTCSIS missing SRAM setup annotation — temporarily tolerated, not resolved

Eight warnings per corner reported missing Setup timing on the four cache
SRAMs. The shared checker now allows only that known context and reports:

```text
cache SRAM setup annotation incomplete -- not a sign-off run
```

Counts reach full_tb timing summaries, pin hold summaries and the campaign.
Cached pin builds retain the warning. This does not add missing setup limits,
prove SRAM timing, or disable runtime setup/hold checks. Other NTCSIS contexts,
annotation errors and runtime violations remain failures.

### NIOD and suppressed CFTC — still require review

`--ignore-neg-delay` accepts/counts NIOD warnings; it does not repair the affected
negative IOPATH annotation. Both actual build commands inspected included
`+warn=noSDFCOM_CFTC`, supplied through VCS_FLAGS. A clean-looking log can
therefore hide unmatched timing checks. For diagnostics use a separate paths
file with `VCS_FLAGS+=(+warn=all -diag=sdf:verbose)` and a fresh build.

The non-DFT comparison used a different netlist/SDF with the same SRAM models.
Core timing flags match. That comparison does not establish the cause of the
new SRAM warnings; compare original/prepared SDF entries and effective models.

## Current timing and test behavior

| Setting | Current default |
|---|---|
| Functional period | 10 ns / 100 MHz, on both benches |
| Scan/hold period | 1000 ns / 1 MHz, independent of functional period |
| Scan SI launch / SO sample | 25% / 90% of the period after a rising edge; next rising edge shifts |
| Functional link launch / sample | 37.5% / 62.5% of the functional period, core-clock referenced; explicit absolute plusargs override |
| Functional settling wait | 0.5 ns |
| Scan settling wait | 20 ns with timing, 2 ns zero-delay |
| Watchdog | 10 seconds simulated time, either mode |

The SDF supplies internal delays/check limits, not clocks or tester timing.
PnR's Tcl and SDC are not automatically consumed by these benches. Scaled I/O
phases are an experiment schedule, not a sweep of all SDC limits or board timing.
Changing scan SI/SO cannot be assumed to cure internal pipeline/SRAM/reset checks.
Slowing frequency generally helps setup, not same-edge hold races.

Conventional readout holds reset while shifting captured pre-reset values out;
scan priority preserves those values until shifted. It is destructive.
Phase S instead holds non-scan state and unloads/restores without reset during
the session, then resumes. Its final result readout is separately reset-protected.

The full campaign runs all zero-delay phases and controls, then dedicated S and
11 timing jobs at each corner, then program/IRQ hold tests. Defaults include
R1000, I64 and eight S workloads/40 cases per S run. The pin stage checks holds
without shifting; it cannot replace phase S. Baseline/capture/fault semantics
were retained, rather than removed in response to failures.

Builds now preserve the pin bench's PDK/pad/SRAM ordering and model-list overlap,
then compile the link package, stubs, netlist and required bench sources, with
standard-cell libraries last under `-v`. Full_tb no longer silently moves a
PDK_FIRST file into library-only treatment when lists overlap. VCS base/timing
options match the pin gate build; scan-specific includes/defines remain.

RECREM preparation remains the inherited compatibility helper: it can convert
RECREM to SETUPHOLD in a copy when no supplied model contains `$recrem`. It is
a global text-based decision, not a per-instance proof. The prepared-SDF cache
does not track model changes; discovery likewise does not hash every model.

## Evidence available locally

Focused public-fixture checks passed for:

- Exact SI launch/SO sample phases and shift counts, including rate transitions,
  at 10, 20 and 4 ns functional periods with 1 MHz scan.
- SI/SO schedules 25/90, 60/90 and 25/95 percent.
- Pin clock transitions, scaled link timing and explicit timing overrides.
- Global ns-to-ps conversion and forwarding through quick/full campaign jobs,
  all 11 regression jobs and all 14 program/IRQ pin runs per corner.
- Model ordering/overlap, build records and rejecting failed compilation even
  when an old simulator executable exists.
- Narrow NTCSIS acceptance, rejection of unrelated warnings/errors, cached-build
  reporting and preserving runtime timing failures.
- Counts-only SRAM diagnostics, including empty triplet slots and gzip input.

These are harness checks, not mapped-netlist proof. A broader native fixture
hit an older Verilator internal error; a newer compiler got through elaboration
but did not finish within its build budget. Mapped VCS verification is the VM
work described above. Check the final VM run rather than interpreting fixture
success as processor timing qualification.

## Logs to retain and collect

Start with both campaign SUMMARY files. `--from` does not automatically combine
them. `results/<name>.tgz` archives only that campaign directory, not every
child runner's raw logs.

Before another run overwrites working logs, preserve:

- `sim/timing_min/` and `sim/timing_max/`: `sim.log`, `compile.full.log`,
  `build.cmd`, `timing_summary.log`, and `sdfAnnotateInfo` if requested.
- `regressions/<stamp>_<pid>_timing_<corner>/`: `summary.tsv` and per-job logs.
- The stage-5 directory named in `holds.log`: SUMMARY, regress.log, build logs,
  baseline/held/compare logs, and individual `runs/<corner>/` simulation logs.
- Counts-only SRAM reports from `src/sdf_sram_report.py`, comparing the old,
  new-original and new-prepared SDFs with the same model files.

Raw logs may contain protected names/values. Keep netlists, model sources,
SDFs and libraries on the VM; exchange only permitted logs or sanitized/counts-only
reports. No protected artifacts are part of this handoff or commit.

## TODOs, in priority order

1. **Finish the `_from_4` continuation and reconcile both summaries.** Inspect
   per-job results, zero runtime timing violations, unexpected skips/partials,
   and the actual reason each negative control failed. Identify the one explicit
   zero-delay skip. Do not call the whole regression complete yet.
2. **Resolve SRAM setup annotation and review hidden/altered timing.** Collect
   raw representative failures and counts-only SDF/model reports; enable CFTC
   diagnostics. Establish whether setup entries are absent, empty, or mismatched
   to the effective model/conditions. Validate RECREM conversion and NIOD behavior.
   Fix the export/model match and remove the temporary exception when justified;
   do not manufacture zero constraints or suppress runtime violations.
3. **Qualify the intended operating point with PnR/STA.** A 100 MHz pass does not
   clear the earlier 250 MHz failures. Check functional, scan-shift and hold modes,
   appropriate min/max views, I/O margins and annotation coverage. If 250 MHz is
   required, resolve/retest it explicitly. Confirm units before trusting the
   timing report's startup/phase buckets.
4. **Close observability and scanDEF gaps.** Recover/validate the effective-SE
   probe, support combinational path elements without counting them as flops,
   and make supplied-versus-discovered mismatches fail deliberately. Strengthen
   negative-control verdict checking. Review cache invalidation for model changes.
5. **Extend workload coverage after the base campaign is qualified.** Timer/IRQ
   boundaries during actual scan/restore, asynchronous events/UART, MMU/atomics,
   optional processor features, Linux scan/resume and independent instruction
   retirement checking remain separate work. Existing IRQ tests are hold-only;
   phase I/S are not independent ISA oracles or exhaustive ATPG.
