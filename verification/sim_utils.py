"""
Shared cocotb + Verilator test harness helper for AETHER verification & benchmarks.
Automatically locates ~/tools/oss-cad-suite/bin for Verilator 5.x & cocotb 2.x.
"""
import json
import os
import pathlib
import sys
from cocotb_tools.runner import get_runner

ROOT = pathlib.Path(__file__).resolve().parents[1]
RESULTS_SIM = ROOT / "results" / "sim"
OSS_BIN = pathlib.Path.home() / "tools" / "oss-cad-suite" / "bin"
OSS_PY3BIN = pathlib.Path.home() / "tools" / "oss-cad-suite" / "py3bin"
OSS_LIB = pathlib.Path.home() / "tools" / "oss-cad-suite" / "lib"


def ensure_env():
    path = os.environ.get("PATH", "")
    prefix = f"{OSS_PY3BIN}:{OSS_BIN}"
    if str(OSS_PY3BIN) not in path:
        os.environ["PATH"] = f"{prefix}:{path}"
    pypath = os.environ.get("PYTHONPATH", "")
    if str(ROOT) not in pypath.split(":"):
        os.environ["PYTHONPATH"] = f"{ROOT}:{pypath}" if pypath else str(ROOT)
    dyld = os.environ.get("DYLD_FALLBACK_LIBRARY_PATH", "")
    if str(OSS_LIB) not in dyld.split(":"):
        os.environ["DYLD_FALLBACK_LIBRARY_PATH"] = f"{OSS_LIB}:{dyld}" if dyld else str(OSS_LIB)


def run_verilator_test(
    top: str,
    sources: list[str],
    test_module: str,
    build_name: str,
    parameters: dict | None = None,
    extra_args: list[str] | None = None,
    test_filter: str | None = None,
):
    ensure_env()
    runner = get_runner("verilator")
    build_dir = ROOT / "build" / "sim" / build_name
    build_dir.mkdir(parents=True, exist_ok=True)

    abs_sources = [str(ROOT / s) for s in sources]
    v_args = [
        "--timing",
        "-Wno-WIDTHEXPAND",
        "-Wno-WIDTHTRUNC",
        "-Wno-UNUSEDSIGNAL",
        "-Wno-UNUSEDPARAM",
        "-Wno-BLKSEQ",
        "-Wno-UNSIGNED",
        "-I" + str(ROOT / "rtl" / "common"),
    ]
    if extra_args:
        v_args.extend(extra_args)

    runner.build(
        sources=abs_sources,
        hdl_toplevel=top,
        build_dir=str(build_dir),
        parameters=parameters or {},
        build_args=v_args,
        always=False,
    )
    runner.test(
        hdl_toplevel=top,
        test_module=test_module,
        build_dir=str(build_dir),
        test_dir=str(build_dir),
        test_filter=test_filter,
        extra_env={
            "PYTHONPATH": os.environ["PYTHONPATH"],
            "DYLD_FALLBACK_LIBRARY_PATH": os.environ["DYLD_FALLBACK_LIBRARY_PATH"],
        },
    )


def save_sim_result(name: str, payload: dict):
    RESULTS_SIM.mkdir(parents=True, exist_ok=True)
    out = RESULTS_SIM / f"{name}.json"
    payload.setdefault("evidence_level", 3)
    out.write_text(json.dumps(payload, indent=2))
