#!/bin/bash
# Post-PnR DFT verification from hvl/pin/vm_paths.sh: the PnR netlist (NETLIST),
# its SDF (SDF) and the cell/SRAM/pad models.  No scandef or phase file needed.
#
#   synth/scripts/full_tb/postpnr_dft.sh [--vm-paths FILE] [--corners min,max]
#                                        [--ignore-neg-delay] [--quick] [--from N]
#                                        [--out NAME]
#                                        [--ignore-scandef]
# vm_paths: --vm-paths, else $VM_PATHS, else vm_paths.sh beside the checkout
# (<repo>/../vm_paths.sh), else hvl/pin/vm_paths.sh.
#
# Stages (each one line in results/<stamp>/SUMMARY; later stages still run
# after a failure unless they depend on it):
#   1 preflight   paths, vcs, forte_top in the netlist, TIMINGCHECK in the SDF
#   2 discover    chain order, scan-path inversions and logical phase, found by
#                 simulating the netlist (zero-delay; run.sh --discover-only)
#   3 zero-delay  full_tb on the PnR netlist, every phase (A M B C D E P H F R I
#                 S), then BREAK_SE and BREAK_MAP, which must FAIL.  Separates a
#                 wrong discovery or logic problem from a timing problem.
#   4 timing      per corner: full_tb --timing, phase S first (hold, scan out,
#                 scan in, resume, compare: 40 cases), then regress.sh --timing
#                 (11 jobs).  Functional clock 100 MHz, scan 1 MHz (full_tb's
#                 timing defaults; FUNC_PERIOD_PS / SCAN_PERIOD_PS to change).
#   5 holds       per corner: the pin bench's DFT hold regression on the netlist
#                 with the SDF (hvl/pin/hold_regress.sh, SIM=vcs DUT=gate).
#   TOTAL         and results/<stamp>.tgz (summaries and logs).
# --quick: 3 runs phases A-C only and no controls, 4 runs phase S with one
#          workload, 5 runs basic_arith only.  To check the setup first.
# --from N: skip stages before N (2 always runs: it is cached).
# --ignore-neg-delay: SDFCOM_NIOD (negative IOPATH delay) counted, not failed.
#          Every line it affects says "not sign-off".
#
# SUMMARY and the console print counts, verdicts and RTL register names only:
# no cell names, model text or SDF values.  Paste SUMMARY back.
set -uo pipefail
usage() {
  cat <<'EOF'
Usage: postpnr_dft.sh [OPTIONS]

Run DFT verification on the post-PnR netlist and its SDF.
Default: the full campaign, with timing runs at both min and max.

Options:
  --vm-paths FILE       Bash file defining NETLIST, SDF and model paths.
                       Lookup: this option, $VM_PATHS, ../vm_paths.sh beside
                       the checkout, then hvl/pin/vm_paths.sh.
  --corners LIST       Comma-separated SDF entries: min,typ,max.
                       Default: min,max. Example: --corners min,typ,max
                       These select SDF triplet entries, not PVT libraries.
  --ignore-neg-delay   Count negative IOPATH delay messages (SDFCOM_NIOD)
                       without failing on them. Default: fail on them.
                       Timing-check violations still fail. Not sign-off.
  --ignore-scandef     Ignore supplied/auto-detected scandef and phase files
                       throughout full_tb tests. Use discovery metadata;
                       cached discovery is reused. No reference comparison.
  --func-period-ns N   Functional period on both benches (default: 10 ns,
                       100 MHz). Scan/hold stays at 1000 ns (1 MHz).
  --scan-si-pct P      SI launch as percent of scan period (default: 25).
  --scan-so-pct P      SO sample as percent of scan period (default: 90).
                       Require 0 < SI < SO < 100. These affect full_tb only;
                       the pin hold bench does not shift or sample scan data.
  --quick             Reduced setup check: A/M/B/C without negative controls;
                       one phase-S workload per corner; basic_arith hold
                       tests only. Skips the 11-job regression and IRQ test.
  --from N            Start at stage N (1-5). Default: 1.
                       Discovery is always checked and normally cached.
  --out NAME          Results subdirectory name (default: timestamp).
                       Writes results/NAME/ and results/NAME.tgz.
                       Existing results are never overwritten.
  -h, --help          Show this help and exit without running tests.

Stages:
  1  Preflight: check paths, models, VCS, netlist and SDF.
  2  Discover scan chains and logical phase, or reuse cached discovery.
  3  Zero-delay full_tb suite, then BREAK_SE/BREAK_MAP negative controls.
  4  Per corner: timing phase S, then the 11-job full_tb regression.
  5  Per corner: pin-bench program and interrupt hold/resume regression.

Examples (from the repository root):
  synth/scripts/full_tb/postpnr_dft.sh --vm-paths /path/to/vm_paths.sh
  synth/scripts/full_tb/postpnr_dft.sh --quick --corners min
  synth/scripts/full_tb/postpnr_dft.sh --from 4 --corners min,max
  synth/scripts/full_tb/postpnr_dft.sh --quick --out full_scope_quick
  synth/scripts/full_tb/postpnr_dft.sh --quick --func-period-ns 20 --scan-si-pct 60 --out f50_si60

Results: synth/scripts/full_tb/results/<timestamp>/ and <timestamp>.tgz.
Configure netlist, SDF and library files in vm_paths.sh. This driver does not
accept run.sh options or +SCAN_* plusargs; use run.sh for individual tests.
EOF
}
D="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
R="$(cd "$D/../../.." && pwd)"
# vm_paths.sh: $VM_PATHS, else beside the checkout (../vm_paths.sh), else hvl/pin/.
VMP="${VM_PATHS:-}"
if [ -z "$VMP" ]; then
  VMP="$(cd "$R/.." && pwd)/vm_paths.sh"; [ -f "$VMP" ] || VMP="$R/hvl/pin/vm_paths.sh"
fi
CORNERS="min,max" NIOD=0 QUICK=0 FROM=1 OUT_NAME="" IGNORE_SCANDEF=0
FUNC_NS=10 SI_PCT=25 SO_PCT=90
while [ $# -gt 0 ]; do
  case "$1" in
    --vm-paths) VMP="$2"; shift ;;
    --corners) CORNERS="$2"; shift ;;
    --ignore-neg-delay) NIOD=1 ;;
    --ignore-scandef) IGNORE_SCANDEF=1 ;;
    --func-period-ns|--scan-si-pct|--scan-so-pct)
      [ $# -ge 2 ] || { echo "$1 needs a value" >&2; exit 2; }
      case "$1" in
        --func-period-ns) FUNC_NS="$2" ;;
        --scan-si-pct) SI_PCT="$2" ;;
        --scan-so-pct) SO_PCT="$2" ;;
      esac
      shift ;;
    --quick) QUICK=1 ;;
    --from) FROM="$2"; shift ;;
    --out)
      if [ $# -lt 2 ] || [[ ! "$2" =~ ^[[:alnum:]][[:alnum:]_.-]*$ ]]; then
        echo "postpnr_dft.sh: --out needs a subdirectory name starting with a letter or digit; use letters, digits, _, . or - (no paths)" >&2
        exit 2
      fi
      OUT_NAME="$2"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "postpnr_dft.sh: unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
FUNC_PS=$(awk -v ns="$FUNC_NS" 'BEGIN {
  if (ns !~ /^[0-9]+([.][0-9][0-9]?[0-9]?)?$/ || ns < 0.01) exit 1;
  printf "%.0f", ns * 1000;
}') || { echo "--func-period-ns must be >= 0.01 ns with at most three decimal places" >&2; exit 2; }
awk -v si="$SI_PCT" -v so="$SO_PCT" 'BEGIN {
  numeric="^[0-9]+([.][0-9]+)?$";
  exit !(si ~ numeric && so ~ numeric && si > 0 && si < so && so < 100)
}' || { echo "require numeric 0 < --scan-si-pct < --scan-so-pct < 100" >&2; exit 2; }
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT_NAME="${OUT_NAME:-$STAMP}"
OUT="$D/results/$OUT_NAME"
mkdir -p "$D/results" || exit 1
if [ -e "$OUT.tgz" ] || ! mkdir "$OUT"; then
  echo "postpnr_dft.sh: cannot create fresh results at $OUT; choose another --out name" >&2
  exit 2
fi
SUM="$OUT/SUMMARY"
exec > >(tee "$OUT/console.log") 2>&1
log() { echo "$*" | tee -a "$SUM"; }
pass=0 fail=0
row() {   # row <PASS|FAIL> <text>
  [ "$1" = PASS ] && pass=$((pass + 1)) || fail=$((fail + 1))
  log "$(printf '%-5s %s' "$1" "$2")"
}
NOTE=""; [ $NIOD = 1 ] && NOTE=" (--ignore-neg-delay: not sign-off)"
RUNOPT=(--vm-paths "$VMP"); [ $NIOD = 1 ] && RUNOPT+=(--ignore-neg-delay)
[ $IGNORE_SCANDEF = 1 ] && RUNOPT+=(--ignore-scandef)
TIMINGOPT=(+FUNC_PERIOD_PS="$FUNC_PS" +SCAN_PERIOD_PS=1000000 +SCAN_SI_PCT="$SI_PCT" +SCAN_SO_PCT="$SO_PCT")
RUNOPT+=("${TIMINGOPT[@]}")
IFS=, read -r -a CORNER_LIST <<<"$CORNERS"
log "postpnr_dft: $STAMP  vm_paths=$VMP  corners=${CORNERS}${NOTE}$([ $QUICK = 1 ] && echo '  QUICK')"
[ $IGNORE_SCANDEF = 1 ] && log "metadata: discovery only; external scandef/phase files ignored"
log "tester timing: functional=${FUNC_NS} ns scan=1000 ns SI=${SI_PCT}%T SO=${SO_PCT}%T; functional link launch=37.5%T sample=62.5%T"
[ -f "$R/.git/HEAD" ] || [ -f "$R/.git" ] && log "revision: $(git -C "$R" rev-parse --short HEAD 2>/dev/null)$(git -C "$R" diff --quiet 2>/dev/null || echo ' (modified)')"
finish() {
  log "TOTAL: $pass pass, $fail fail${NOTE}"
  ( cd "$D/results" && tar -czf "$OUT_NAME.tgz" "$OUT_NAME" ) 2>/dev/null
  echo "results: $SUM  and  $D/results/$OUT_NAME.tgz"
  [ "$fail" = 0 ]; exit $?
}
# A stage's own lines worth keeping: verdicts and counts, no paths.
keep() { grep -E "$1" "$2" 2>/dev/null | sed "s|$R/||g" | sed 's/^/      /' | tee -a "$SUM" >/dev/null; }

# ---- 1 preflight -----------------------------------------------------------------------
if [ "$FROM" -le 1 ]; then
  pf="$OUT/preflight.log"
  (
    set -e
    [ -f "$VMP" ] || { echo "no vm_paths file: $VMP (cp hvl/pin/vm_paths.example.sh ../vm_paths.sh, beside the checkout; fill in NETLIST, SDF and the models)"; exit 1; }
    NETLIST="" SDF="" PDK_FIRST=() STDCELL_MODELS=() SRAM_MODELS=() PAD_MODELS=()
    source "$VMP"
    [ -n "$NETLIST" ] && [ -s "$NETLIST" ] || { echo "NETLIST not set or empty"; exit 1; }
    [ -n "$SDF" ] && [ -s "$SDF" ] || { echo "SDF not set or empty"; exit 1; }
    for v in STDCELL_MODELS SRAM_MODELS PAD_MODELS; do
      eval "n=\${#$v[@]}"; [ "$n" -gt 0 ] || { echo "$v is empty"; exit 1; }
      eval "for f in \"\${$v[@]}\"; do [ -e \"\$f\" ] || { echo \"$v: missing \$f\"; exit 1; }; done"
    done
    command -v vcs >/dev/null || { echo "vcs not on PATH"; exit 1; }
    # grep on a process substitution: with pipefail, zcat's SIGPIPE after an
    # early grep -q match would fail a pipe.
    grep -qE '^[[:space:]]*module[[:space:]]+forte_top([^[:alnum:]_]|$)' <(zcat -f "$NETLIST") || { echo "no module forte_top in NETLIST"; exit 1; }
    grep -qiE '\([[:space:]]*TIMINGCHECK' <(zcat -f "$SDF") || { echo "SDF has no TIMINGCHECK section"; exit 1; }
    rr=$(grep -cE '\([[:space:]]*RECREM([[:space:]]|$)' <(zcat -f "$SDF") || true)
    echo "netlist and SDF found; SDF: $rr RECREM entries"
  ) > "$pf" 2>&1
  if [ $? = 0 ]; then row PASS "1 preflight: $(tail -1 "$pf")"; else row FAIL "1 preflight: $(tail -1 "$pf")"; finish; fi
fi

# ---- 2 discover ------------------------------------------------------------------------
dl="$OUT/discover.log"
bash "$D/run.sh" "${RUNOPT[@]}" --discover-only > "$dl" 2>&1
if [ $? = 0 ]; then
  row PASS "2 discover: $(grep -m1 -oE 'DISCOVER: [0-9]+ cells on [0-9]+ chains: [0-9]+ resolved' "$dl")"
else
  row FAIL "2 discover: see discover.log"; keep 'DISCOVER|ERROR|run.sh:' "$dl"; finish
fi
keep '\| \[[0-9]+\] A: c[0-9]|DISCOVER: |discover_meta: |discover_cells: |compare' "$dl"

# ---- 3 zero-delay ----------------------------------------------------------------------
if [ "$FROM" -le 3 ]; then
  zl="$OUT/zero_delay.log"
  ph=(); [ $QUICK = 1 ] && ph=(+SCAN_PHASES=C)
  bash "$D/run.sh" "${RUNOPT[@]}" --regen "${ph[@]}" > "$zl" 2>&1
  rc=$?
  v=$(grep -m1 -E '^DFT TB (PASS|FAIL)' "$D/sim/sim.log" 2>/dev/null)
  [ $rc = 0 ] && row PASS "3 zero-delay full_tb${ph:+ (${ph[*]})}: $v" || row FAIL "3 zero-delay full_tb${ph:+ (${ph[*]})}: ${v:-no verdict, see zero_delay.log}"
  keep '^PHASE: ' "$D/sim/sim.log"
  cp "$D/sim/sim.log" "$OUT/zero_delay.sim.log" 2>/dev/null
  if [ $QUICK = 0 ]; then
    for ctl in BREAK_SE BREAK_MAP; do
      bash "$D/run.sh" "${RUNOPT[@]}" +define+$ctl +SCAN_PHASES=C > "$OUT/control_$ctl.log" 2>&1
      if [ $? != 0 ]; then row PASS "3 control +define+$ctl: fails, as it must"; else row FAIL "3 control +define+$ctl: PASSED, so the bench cannot see that fault"; fi
    done
  fi
fi

# ---- 4 timing --------------------------------------------------------------------------
if [ "$FROM" -le 4 ]; then
  for c in "${CORNER_LIST[@]}"; do
    tl="$OUT/timing_${c}_S.log"
    sopt=(+SCAN_PHASES=S); [ $QUICK = 1 ] && sopt+=(+SCAN_RESUME_ITERS=1)
    bash "$D/run.sh" "${RUNOPT[@]}" --timing --corner "$c" --regen "${sopt[@]}" > "$tl" 2>&1
    rc=$?
    sd="$D/sim/timing_$c"
    v=$(grep -m1 -E '^DFT TB (PASS|FAIL)' "$sd/sim.log" 2>/dev/null)
    tv=$(grep -m1 -E '^TIMING VIOLATIONS' "$sd/timing_summary.log" 2>/dev/null)
    [ $rc = 0 ] && row PASS "4 timing $c, phase S: ${v}; ${tv}${NOTE}" || row FAIL "4 timing $c, phase S: ${v:-no verdict}; ${tv:-no timing summary, see $(basename "$tl")}${NOTE}"
    keep '^(PHASE: S|S (CHECKS|RESUME|COVERAGE))|^  by |^ANNOTATION|^PROBLEM' "$sd/sim.log"
    keep '^  by |^ANNOTATION|^PROBLEM' "$sd/timing_summary.log"
    cp "$sd/timing_summary.log" "$OUT/timing_${c}_S.timing_summary.log" 2>/dev/null
    if [ $QUICK = 0 ]; then
      rg="$OUT/timing_${c}_regress.log"
      ropt=(--timing --corner "$c" --vm-paths "$VMP"); [ $NIOD = 1 ] && ropt+=(--ignore-neg-delay)
      [ $IGNORE_SCANDEF = 1 ] && ropt+=(--ignore-scandef)
      ropt+=("${TIMINGOPT[@]}")
      bash "$D/regress.sh" "${ropt[@]}" > "$rg" 2>&1
      rc=$?
      res=$(grep -m1 -oE '^PASS=[0-9]+ FAIL=[0-9]+ PARTIAL=[0-9]+' "$rg")
      [ $rc = 0 ] && row PASS "4 timing $c, regress.sh (11 jobs): $res${NOTE}" || row FAIL "4 timing $c, regress.sh (11 jobs): ${res:-see $(basename "$rg")}${NOTE}"
      d=$(grep -m1 -oE 'Results: .*' "$rg" | cut -d' ' -f2)
      [ -n "$d" ] && [ -f "$d/summary.tsv" ] && awk -F'\t' 'NR>1 {printf "      %-7s %s: %s\n", $2, $1, $5}' "$d/summary.tsv" | tee -a "$SUM" >/dev/null
      [ -n "$d" ] && for f in "$d"/*/timing_summary.log; do
        [ -f "$f" ] && awk -v job="$(basename "$(dirname "$f")")" '/^ANNOTATION: WARNING:.*SDFCOM_NTCSIS/ {print "      " job ": " $0}' "$f" | tee -a "$SUM" >/dev/null
        [ -f "$f" ] && n=$(grep -m1 -oE 'TIMING VIOLATIONS: [0-9]+' "$f") && [ "${n##* }" != 0 ] && echo "      $(basename "$(dirname "$f")"): $n" | tee -a "$SUM" >/dev/null
      done
    fi
  done
fi

# ---- 5 holds ---------------------------------------------------------------------------
if [ "$FROM" -le 5 ]; then
  hl="$OUT/holds.log"
  env SIM=vcs DUT=gate PIN_VM_PATHS="$VMP" HOLD_CORNERS="${CORNER_LIST[*]}" HOLD_IGNORE_NIOD=$NIOD HOLD_FUNC_PERIOD_PS="$FUNC_PS" \
      $([ $QUICK = 1 ] && echo HOLD_PROGRAMS=testcode/baremetal/basic_arith.c HOLD_IRQ=0) \
      bash "$R/hvl/pin/hold_regress.sh" > "$hl" 2>&1
  rc=$?
  hd=$(grep -m1 -oE '^Results: .*' "$hl" | cut -d' ' -f2)
  np=$(grep -c '^PASS' "$hd/SUMMARY" 2>/dev/null); nf=$(grep -c '^FAIL' "$hd/SUMMARY" 2>/dev/null)
  [ $rc = 0 ] && row PASS "5 pin-bench holds on the netlist with SDF: $np pass, $nf fail${NOTE}" \
              || row FAIL "5 pin-bench holds on the netlist with SDF: ${np:-0} pass, ${nf:-?} fail (holds.log)${NOTE}"
  [ -f "$hd/SUMMARY" ] && sed 's/^/      /' "$hd/SUMMARY" | tee -a "$SUM" >/dev/null
fi
finish
