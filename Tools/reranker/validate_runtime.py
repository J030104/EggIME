#!/usr/bin/env python3
"""Real local-model smoke test, HTTP limits, relocation, and parent-exit validation."""
import argparse
from datetime import datetime, timezone
import hashlib
import http.client
import json
import math
import os
from pathlib import Path
import platform
import secrets
import select
import shutil
import signal
import subprocess
import tempfile
import time


def command(resources, parent_pid):
    return [
        str(resources / "Python/bin/python3"), "-I", "-B",
        str(resources / "reranker.py"), "--model", str(resources / "model"),
        "--watch-parent", "--parent-pid", str(parent_pid),
    ]


def request(port, token, payload, authorized=True, declared_length=None):
    data = json.dumps(payload).encode()
    headers = {"Content-Type": "application/json", "Content-Length": str(len(data))}
    if authorized:
        headers["Authorization"] = "Bearer " + token
    if declared_length is not None:
        headers["Content-Length"] = str(declared_length)
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=20)
    start = time.perf_counter()
    connection.request("POST", "/score", body=data, headers=headers)
    response = connection.getresponse()
    result = json.loads(response.read())
    elapsed = time.perf_counter() - start
    connection.close()
    return response.status, result, elapsed


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--resources", type=Path,
                        default=Path(__file__).resolve().parents[2] / "ResourcesAI")
    parser.add_argument("--parent-probe", action="store_true")
    args = parser.parse_args()
    resources = args.resources.resolve()
    environment = dict(os.environ, EGGIME_RERANK_TOKEN=secrets.token_hex(32),
                       HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1",
                       PYTHONDONTWRITEBYTECODE="1")
    if args.parent_probe:
        child = subprocess.Popen(command(resources, os.getpid()), env=environment,
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        print(child.pid, flush=True)
        time.sleep(2)
        return

    checks = {}
    results = {
        "validated_at": datetime.now(timezone.utc).isoformat(),
        "host": {"system": platform.system(), "machine": platform.machine(),
                 "macos_version": platform.mac_ver()[0]},
        "helper_sha256": hashlib.sha256((resources / "reranker.py").read_bytes()).hexdigest(),
        "model_source": json.loads((resources / "manifest.json").read_text())["model"],
    }
    log_path = Path(__file__).with_name("validation-stderr.log")
    with log_path.open("w") as log:
        started = time.perf_counter()
        process = subprocess.Popen(command(resources, os.getpid()), env=environment,
                                   stdout=subprocess.PIPE, stderr=log, text=True, bufsize=1)
        try:
            ready = None
            while time.perf_counter() - started < 180:
                if process.poll() is not None:
                    raise RuntimeError("helper_exited_before_ready")
                readable, _, _ = select.select([process.stdout], [], [], 1)
                if readable:
                    line = process.stdout.readline()
                    try:
                        message = json.loads(line)
                    except ValueError:
                        continue
                    if message.get("event") == "ready":
                        ready = message
                        break
            if ready is None:
                raise RuntimeError("helper_startup_timeout")
            results["startup_seconds"] = time.perf_counter() - started
            results["ready"] = ready
            port = ready["port"]
            token = environment["EGGIME_RERANK_TOKEN"]
            cases = [
                ["今天心情很好", "今天新情很好"],
                ["鑰匙在桌上", "鑰匙再桌上"],
            ]
            scored = []
            for candidates in cases:
                status, body, elapsed = request(port, token, {"sentences": candidates, "context": ""})
                values = body.get("scores", [])
                passed = status == 200 and len(values) == 2 and all(map(math.isfinite, values))
                scored.append({"candidates": candidates, "status": status, "scores": values,
                               "seconds": elapsed, "expected_first_higher":
                               passed and values[0] > values[1]})
            results["real_model_cases"] = scored
            checks["real_model_returns_finite_scores"] = all(
                item["status"] == 200 and len(item["scores"]) == 2 for item in scored
            )
            checks["directional_examples"] = all(item["expected_first_higher"] for item in scored)
            checks["unauthenticated_request_rejected"] = request(
                port, token, {"sentences": cases[0]}, authorized=False
            )[0] == 401
            checks["oversized_body_rejected"] = request(
                port, token, {}, declared_length=131_073
            )[0] == 413
            checks["candidate_count_bounded"] = request(
                port, token, {"sentences": ["你好"] * 65}
            )[0] == 422
            checks["token_count_bounded"] = request(
                port, token, {"sentences": ["甲" * 256], "context": "乙" * 512}
            )[0] == 422
        finally:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()

    probe = subprocess.run(
        [str(resources / "Python/bin/python3"), "-I", "-B", str(Path(__file__).resolve()),
         "--resources", str(resources), "--parent-probe"],
        env=environment, capture_output=True, text=True, timeout=15, check=True,
    )
    orphan = int(probe.stdout.strip())
    gone = False
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        try:
            os.kill(orphan, 0)
        except ProcessLookupError:
            gone = True
            break
        time.sleep(0.2)
    checks["parent_exit_stops_helper_during_startup"] = gone
    if not gone:
        os.kill(orphan, signal.SIGTERM)

    with tempfile.TemporaryDirectory(prefix="eggime-ai-relocation-") as directory:
        relocated = Path(directory) / "Python"
        shutil.copytree(resources / "Python", relocated, symlinks=True, copy_function=os.link)
        result = subprocess.run(
            [str(relocated / "bin/python3"), "-I", "-B", "-c",
             "import sys,mlx.core,mlx_lm;print(sys.prefix)"],
            capture_output=True, text=True, timeout=60, env=environment,
        )
        checks["relocated_python_and_mlx_import"] = (
            result.returncode == 0 and str(relocated) in result.stdout
        )
        results["relocation_return_code"] = result.returncode
        if result.returncode:
            results["relocation_error"] = result.stderr[-2_000:]

    results["checks"] = checks
    results["all_passed"] = all(checks.values())
    output = Path(__file__).with_name("validation.json")
    output.write_text(json.dumps(results, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(results, ensure_ascii=False, indent=2))
    if not results["all_passed"]:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
