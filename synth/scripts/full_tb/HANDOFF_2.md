# Handoff 2: post-PnR DFT verification

2026-11-30 · `dft-postpnr-sdf` · Changes since sv34/CoreTyx's
`e74c09f` (2026-11-27). See [README.md](README.md) for the full run reference
and [HANDOFF.md](HANDOFF.md) for the earlier handoff.

These changes affect testbenches and runners. Processor RTL, scan selection,
synthesis constraints and place-and-route (PnR) scripts are unchanged.
The existing tests were retained; the changes below configure and repair their
simulation paths.

## 1. Functional frequency, scan frequency and SI/SO

The new **SI launch percentage** sets when the bench changes scan-in;
the **SO sample percentage** sets when it reads scan-out. Both are measured
from the rising edge at the start of the scan period.

Current defaults:

- Functional clock: **10 ns / 100 MHz on both benches**.
- Scan/hold clock: **1000 ns / 1 MHz**, including zero-delay runs.
- Clock-rate transitions: finish the current cycle before switching periods.

New campaign flags:

- **`--func-period-ns N` (default `10`):** Sets functional period globally in full_tb and
  stage-5 pin tests. `20` means 50 MHz; `4` means 250 MHz. Does not change scan period, SDF or
  STA constraints.

- **`--scan-si-pct P` (default `25`):** Moves SI launch for tester-timing experiments. At 1
  MHz, SI changes 250 ns after the rising edge; the next rising edge shifts it. `60` restores
  the earlier 600 ns launch.

- **`--scan-so-pct P` (default `90`):** Moves SO sampling. At 1 MHz, sampling is 900 ns after
  the rising edge, 100 ns before the next shift. Require `0 < SI < SO < 100`.

SI/SO controls affect **full_tb only**. Pin hold tests slow the clock but do not
shift or sample scan data. Moving SI/SO cannot be assumed to fix internal SRAM,
pipeline or reset timing. Slowing the clock usually helps setup; same-edge hold
races can remain.

Direct `run.sh`/`regress.sh` controls and changed defaults:

- **`+FUNC_PERIOD_PS=N`:** Existing full_tb control, now supported by the pin bench and
  forwarded throughout the campaign. Campaign ns values are converted to ps. `+CLK_PS` is a
  compatibility alias; `FUNC_PERIOD_PS` takes precedence.

- **`+SCAN_PERIOD_PS=N`:** Existing full_tb control, now supported by the pin bench. Default
  `1000000` ps. Direct runs can override it; the campaign keeps scan/hold at 1 MHz.

- **`+SCAN_SI_PCT=P`, `+SCAN_SO_PCT=P`:** New underlying controls for the campaign phase
  flags. Percentages track the scan period rather than functional frequency.

- **`+FUNC_SETTLE_PS=N`:** New separate functional observation wait, default `500` ps.
  Replaces use of the much longer scan settling wait during functional checks. This is a
  sampling assumption, not a measured routed-clock delay.

- **`+SCAN_SETTLE_PS=N`:** Existing control, now used only for scan settling: default 20000 ps
  with SDF, 2000 ps without. Both settling waits must precede their next configured SI launch;
  invalid settings fail early.

- **Link controls:** `+FPGA_TCO_PS=N`, `+FPGA_SAMPLE_PS=N`,
  `+FPGA_SAMPLE_REF=core|clk_out`. Existing link
  controls with new bench defaults: launch at 37.5% and sample at 62.5% of the functional
  period, referenced to `core`. Explicit ps overrides remain absolute when the clock changes.
  These model the external link partner, not FPGA emulation.

- **`+SCAN_TIMEOUT_NS=N`:** Existing override. Default increased to 10 seconds of **simulation
  time** in both modes because the 1 MHz zero-delay suite exceeded its old 1-second limit. No
  iterations or checks were removed.

`HOLD_FUNC_PERIOD_PS` is the new internal stage-5 environment setting. The
campaign forwards it to every program/IRQ run. The shared `pin_link_agent.sv`
was unchanged; each bench configures its instance. The timing ratios do not
model tester jitter, board delays or all SDC input/output limits.

## 2. ScanDEF, discovery and mapping

**New `--ignore-scandef`**, supported by `postpnr_dft.sh`, `run.sh` and
`regress.sh`, bypasses configured and auto-detected scanDEF/logical-phase files
throughout the campaign. It uses discovered metadata, reuses valid discovery
cache entries and regenerates the mapping/hookups. It does not force a fresh
behavioral discovery every time.

- **Why:** measured chains had 1299 cells, while the supplied Innovus scanDEF
  produced 5605 parsed entries. The 4306 extra entries matched instances without
  Q/QN connections, pointing to combinational path elements counted as storage.
- **Caveat:** bypassing scanDEF removes the independent supplied-versus-discovered
  comparison. Discovery and its register/reset classification must be validated.
  Existing `--discover` instead compares supplied metadata, but a mismatch only
  warns. It is not equivalent to `--ignore-scandef`.
- **Crash fixed:** inflated metadata exposed `Error-[IOBA] Illegal or out of
  bound access`, index `256`. Register-group capacity now scales with supported
  scan capacity, and generated bounds checks precede assignments. This fixes
  the crash, not the scanDEF interpretation.

Discovery initially failed with `no instance with a connected Q or QN` because
compile-order model lists were also treated as exclusions. Exclusions now use
SRAM/pad lists. New internal `discover_cells.py --include-model FILE` gives
explicit standard-cell definitions precedence over overlapping exclusions.
Keep those model lists accurate; discovery does not hash every model file.

An earlier 63-cell netlist was PC scope; the current VM run found 1299 cells.
A transport pass alone does not prove full scope. Compare counts with synthesis
reports or enforce the expected total using `+define+EXPECTED_CELLS=N`.

## 3. VCS build alignment and SDF warnings

Full_tb now follows the pin gate build's model order: PDK-first, pads, SRAM,
package/stubs/netlist/bench, then standard-cell libraries under `-v`. Overlapping
model lists retain that ordering. `build.cmd`, exit status and complete compiler
output are saved. Matching build flags does not prove both netlists annotate
the same timing checks.

- **`-licqueue`:** Waits for a VCS license; a quiet process may be waiting rather than hung.

- **`-lca -suppress=LCA_FEATURES_ENABLED`:** Matches pin-build feature enablement and
  suppresses its feature notice. Does not suppress timing violations.

- **`-assert svaext`:** Matches assertion-language support.

- **`+lint=TFIPC-L`:** Matches pin-build port/interface lint settings.

- **`+define+PIN_TB_GATE`:** Selects gate-build conditional code consistently.

The existing timing flags remain `+neg_tchk -negdelay +sdfverbose
+define+NTC +define+RECREM`; full_tb also uses `+define+SCAN_TIMING`.
They enable negative timing checks/delays, annotation reporting and model timing
variants. They do not guarantee that every SDF check matches the compiled model.

### Accepted or suppressed messages

Message titles below identify the warnings; instance-specific details are
omitted. **Runtime timing violations still fail.**

- **`SDFCOM_NTCSIS` — `No TimingCheck specified in SDF file`; detail: `No Setup specified in
  SDF file. Please check if this is intended.`:** **New temporary exception**, only for
  `sram_sp_<N>_<N>` cache instances matching `CacheArray…sramIP`. Counted and reported,
  including cached pin builds. Other contexts still fail. Missing setup annotation remains
  unresolved; effective model defaults/combined checks need investigation. A pass does not
  establish SRAM setup coverage.

- **`SDFCOM_NIOD` — `Negative IOPATH Delay encountered`:** Existing `--ignore-neg-delay`
  counts these instead of failing annotation. Forwarded to pin builds as
  `PIN_SDF_IGNORE_NIOD=1`. Does not repair or prove faithful treatment of the affected
  negative arcs; explicitly not signoff.

- **`SDFCOM_UHICD` — `Up-hierarchy Interconnect Delay ignored`:** Existing exception only for
  verified wires into `forte_top` outputs. VCS ignores those delays. Full_tb SO sampling does
  not compensate for the omitted output-wire delay.

- **`SDFCOM_IWSBA` — `INTERCONNECT will still be annotated`:** Existing exception for verified
  INTERCONNECT entries through assigns. Unlike UHICD, the message says the delay is still
  annotated.

- **`SDFCOM_CFTC` — `Cannot find timing check`:** Suppressed by the supplied `VCS_FLAGS`
  option `+warn=noSDFCOM_CFTC` in both inspected builds, **not a new checker exception**. It
  can hide unmatched checks. The checker rejects it if visible.

For investigation, use a separate paths file with
`VCS_FLAGS+=(+warn=all -diag=sdf:verbose)` and a fresh build. Compare the original
SDF, prepared SDF and effective compiled models before attributing NTCSIS to
compiler flags. The non-DFT comparison used a different netlist/SDF with the
same SRAM models.

Inherited `sdf_prep.sh` can replace RECREM with SETUPHOLD in a copy when no
supplied model contains `$recrem`. `SDF_RECREM=auto|keep|rewrite` controls that
behavior. It is a global text-based compatibility decision, not a per-cell
proof, and cannot fill missing setup limits. Its cache does not track model
changes.

New diagnostic `src/sdf_sram_report.py --sdf FILE [--sdf FILE ...]
[--model FILE ...]` reports counts of SRAM checks and missing triplet entries;
gzip is supported. Raw model counts include inactive preprocessor branches.
It reports evidence without repairing SDF or proving compiled check coverage.

## 4. Run names used below

These names identify configurations of the existing tests, not new test algorithms:

- **`f100_si25`:** 100 MHz functional clock, 1 MHz scan, SI launch at 25% and SO sample at
  90%. Runs the existing scan/capture/resume checks at this timing schedule.

- **`SI60` / `si60`:** SI launch moved to 60% with SO still at 90%. Tests the same scan
  behavior with less time between SI launch and the next shift edge.

- **`full_f100_si25`:** Full campaign at `f100_si25`: all existing zero-delay checks and
  negative controls, timing S plus the 11-job regression per corner, then program/IRQ hold
  tests.

- **`full_f100_si25_from_4`:** Same configuration restarted with `--from 4`; checks discovery,
  then reruns stages 4–5. It does not repeat stages 1/3.

- **Stage-5 quick retry:** Reruns the reduced program hold/resume tests after the pin-bench
  compile fix. Checks program completion and ordered link traffic, without scan shifting.

The SI60 result below used `--quick`: A/M/B/C, one S workload per corner and
basic-arithmetic holds. It did not run the full 11-job regression or IRQ tests.

## 5. Runner fixes and output organization

- **New `--out NAME`:** names `results/NAME/` and `results/NAME.tgz`, refusing
  existing names. Child regression directories retain their own names. The
  archive contains the campaign directory, not every underlying raw log.
- **Expanded `--help`:** documents stages, defaults and examples without running
  tests. Existing `--quick` coverage is summarized above.
- **Stage-5 isolation:** each invocation/corner gets separate simulation run
  directories. This fixes collisions that produced `rm: ... Directory not
  empty`, followed by `FileNotFoundError: .../pin_trace.log`. That held run
  never simulated. Shared build directories still prohibit concurrent campaigns.
- **Pin compile fix:** test-mode (`test_mode`) and scan-enable (`scan_en`)
  declarations now precede the clock driver, fixing
  `Error-[IND] Identifier not declared` for `test_mode` and `scan_en`.
- **Watchdog fix:** the inspected old zero-delay log reached R647/1000 with zero
  preceding errors at exactly one second. Raising the budget addressed test
  runtime, not a demonstrated DUT deadlock.

Major files, relative to `synth/scripts/full_tb/` unless prefixed with `hvl/`:

- Runners: `run.sh`, `postpnr_dft.sh`, `regress.sh`.
- Scan bench and mapping: `src/tb_scan.sv`, `src/discover_cells.py`, `src/scan_map.awk`.
- New SRAM diagnostic: `src/sdf_sram_report.py`.
- Pin bench: `hvl/pin/pin_tb.sv`, `hvl/pin/hold_regress.sh`.
- Annotation handling: `hvl/pin/pin.sh`, `hvl/pin/sdf_msgs.sh`.
- Documentation: this directory's README and `hvl/pin/README.md`.

Focused public-fixture checks passed for:

- Clock transitions and timing/argument forwarding.
- Model ordering and warning classification.
- SRAM diagnostic reports.

These are harness checks; mapped-netlist evidence comes from the VM runs below.

## 6. Results and how to continue

The full campaign was accidentally cancelled after:

```text
PASS 1 preflight: netlist and SDF found; 279 RECREM entries
PASS 2 discover: 1299 cells on 8 chains, all resolved
PASS 3 zero-delay full_tb: DFT TB PASS (partial coverage: 1 explicit skips)
PASS 3 BREAK_SE control: failed as expected by the runner
PASS 3 BREAK_MAP control: failed as expected by the runner
```

Sid restarted with `--from 4` and the output suffix `_from_4`:

- **`full_f100_si25/`:** Stages 1–3 reported passing, with one explicit skip.

- **`full_f100_si25_from_4/`:** Continuation for timing and pin holds; completion not yet
  established.

Preserve both summaries. `--from 4` still checks discovery, skips stages 1/3,
and restarts stage 4 from its beginning. It does not merge results or resume a
partly completed simulation. Do not start a duplicate continuation.

The 100 MHz stage-5 quick retry and SI60 quick campaign were also reported
passing. Earlier 250 MHz runs had pipeline/ECC and SRAM timing violations.
A 100 MHz pass does not qualify the 250 MHz synthesis/PnR target.

From the VM's `synth/scripts/full_tb`, a **new full campaign** is:

```bash
module load Synopsys_x86-64
./postpnr_dft.sh \
  --vm-paths /groups/ece427-group4/dft_post_pnr/vm_paths.sh \
  --ignore-scandef --ignore-neg-delay \
  --func-period-ns 10 --scan-si-pct 25 --scan-so-pct 90 \
  --out new_full_f100_si25
```

Keep `vm_paths.sh` beside the VM checkout. It supplies netlist/SDF paths,
model arrays and `VCS_FLAGS`. Use one campaign per checkout: build directories
are still shared. The warning exceptions in section 3 mean this command is **not
complete timing signoff**, even if every test passes.

## TODOs

1. **Finish and reconcile the full run.** Collect both SUMMARY files and all
   stage-4/5 results. Identify the explicit skip; earlier runs lacked an effective
   internal scan-enable probe. Check that BREAK_SE/BREAK_MAP failed on the
   injected faults: their runner currently accepts any nonzero exit.
2. **Resolve annotation gaps.** Expose CFTC, compare original/prepared SRAM
   checks with effective models, and review NIOD handling. Fix export/model
   mismatches before removing exceptions or claiming timing signoff.
3. **Qualify the operating point.** Review functional/scan/hold STA and tester
   margins. Resolve and rerun 250 MHz failures if that target is required.
   Min/max selects SDF triplet entries, not separate PVT libraries.
4. **Repair metadata checks.** Support combinational scan-path elements and
   inversion correctly, make reference mismatches fail, recover the SE probe,
   strengthen negative-control verdicts and invalidate caches on model changes.
5. **Extend coverage after qualification.** Actual scan/restore across timer/IRQ
   boundaries, asynchronous events, MMU/atomics and Linux with independent
   instruction-retirement checking remain open. Existing IRQ tests are hold-only;
   I/S do not independently verify every instruction result or provide exhaustive
   manufacturing-fault coverage.

Preserve these logs:

- Timing: `sim.log`, `compile.full.log`, `build.cmd`, `timing_summary.log`.
- Regression: `summary.tsv` and per-job logs.
- Pin holds: the stage-5 directory named in `holds.log`.

Keep protected SDFs, netlists and model sources on the VM.
