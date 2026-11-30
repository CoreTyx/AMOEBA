#!/usr/bin/env python3
"""Counts-only SRAM timing diagnostics; no cell names, pins or timing values.

Run on the VM, e.g. --sdf original.sdf --sdf prepared.sdf --model memory.v.
Model counts describe raw source, including inactive preprocessor branches;
use VCS -diag=sdf:verbose to establish which checks actually annotated.
"""
import argparse
from collections import Counter
import gzip
from pathlib import Path
import re
import sys


def cells(path):
    opener = gzip.open if path.suffix == ".gz" else open
    block, depth = [], 0
    with opener(path, "rt", errors="replace") as stream:
        for line in stream:
            if not block and not re.match(r"\s*\(CELL(?:\s|\))", line):
                continue
            block.append(line)
            # Ignore quoted text and line comments when counting parentheses.
            plain = re.sub(r'"(?:\\.|[^"\\])*"|//[^\n]*', "", line)
            depth += plain.count("(") - plain.count(")")
            if depth == 0:
                yield "".join(block)
                block = []
    if block:
        raise ValueError("unterminated SDF CELL")


def tree(text):
    text = re.sub(r'("(?:\\.|[^"\\])*")|//[^\n]*', lambda m: m.group(1) or "", text)
    stack, result = [], None
    for token in re.findall(r'"(?:\\.|[^"\\])*"|[()]|[^\s()]+', text):
        if token == "(":
            node = []
            if stack:
                stack[-1].append(node)
            stack.append(node)
        elif token == ")":
            result = stack.pop()
        elif stack:
            stack[-1].append(token)
    return result


def nodes(node):
    if isinstance(node, list):
        yield node
        for child in node:
            yield from nodes(child)


def missing(value):
    if not value:
        return (True, True, True)
    if len(value) != 1 or not isinstance(value[0], str):
        raise ValueError("unsupported timing-check value shape")
    fields = value[0].split(":")
    if len(fields) == 1:
        return (False, False, False)
    if len(fields) != 3:
        raise ValueError("invalid timing-check triplet")
    return tuple(not field.strip() for field in fields)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--sdf", type=Path, action="append", required=True)
    ap.add_argument("--model", type=Path, action="append", default=[])
    args = ap.parse_args()
    kinds = {"SETUP", "HOLD", "SETUPHOLD", "RECOVERY", "REMOVAL", "RECREM", "WIDTH", "PERIOD", "NOCHANGE", "SKEW"}
    for index, path in enumerate(args.sdf, 1):
        total, empty = Counter(), Counter()
        n_sram = no_setup = 0
        for block in cells(path):
            if not re.search(r'\(CELLTYPE\s+"sram_sp_[0-9]+_[0-9]+"\s*\)', block):
                continue
            n_sram += 1
            count = Counter()
            for node in nodes(tree(block)):
                if not node or not isinstance(node[0], str) or node[0] not in kinds:
                    continue
                kind = node[0]
                count[kind] += 1
                checks = [("setup", node[3])] if kind in {"SETUP", "SETUPHOLD"} else []
                if kind in {"HOLD", "SETUPHOLD"}:
                    checks.append(("hold", node[4] if kind == "SETUPHOLD" else node[3]))
                for check, value in checks:
                    for corner, absent in zip(("min", "typ", "max"), missing(value)):
                        empty[f"{check}_{corner}"] += absent
            no_setup += not (count["SETUP"] or count["SETUPHOLD"])
            total.update(count)
        print(f"SDF[{index}]: SRAM instances={n_sram}; instances without SETUP/SETUPHOLD={no_setup}")
        if not n_sram:
            print("  WARNING: no matching SRAM cells found; this report does not establish SRAM coverage")
        print("  check counts: " + ", ".join(f"{k}={total[k]}" for k in sorted(kinds)))
        print("  missing value slots: " + ", ".join(f"{k}={empty[k]}" for k in ("setup_min", "setup_typ", "setup_max", "hold_min", "hold_typ", "hold_max")))
    for index, path in enumerate(args.model, 1):
        text = re.sub(r"/\*.*?\*/|//[^\n]*", " ", path.read_text(errors="replace"), flags=re.S)
        bodies = re.findall(r"(?ms)^\s*module\s+sram_sp_[0-9]+_[0-9]+\b(.*?)^\s*endmodule\b", text)
        checks = Counter(re.findall(r"\$(setuphold|setup|hold|recrem|recovery|removal|width|period)\s*\(", "\n".join(bodies)))
        print(f"MODEL[{index}]: SRAM modules={len(bodies)}; raw-source checks=" + str(dict(sorted(checks.items()))))
    print("Counts only. Raw-source model checks are not annotation coverage; missing setup may affect combined setup/hold behavior.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, IndexError) as error:
        print(f"SRAM report failed ({type(error).__name__}); check inputs on the VM", file=sys.stderr)
        sys.exit(2)
