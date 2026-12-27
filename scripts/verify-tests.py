#!/usr/bin/env python3
"""Run the complete macOS release test list, failing on missing or skipped cases.

Run ./build.sh first, or set LENS_TEST_CORE to the session library you built.
The optional capture tests use temporary, synthetic fixtures.
"""
from collections import Counter, defaultdict
from pathlib import Path
import os
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]


def batches(names):
    """Give window-hosting tests their own process and bound retained UI state."""
    groups = defaultdict(list)
    for case in names:
        suite, separator, method = case.partition("/")
        if not separator or not method:
            raise ValueError(f"Unexpected Swift test identifier {case!r}")
        groups[suite].append(case)
    batch = []
    for suite, cases in groups.items():
        # In one process the native toolbar tests can end the runner before
        # the remaining windows are tested, even with a successful exit code.
        if suite.endswith(".NativeRangeTests"):
            for case in cases:
                yield [case], re.escape(case.split("(")[0])
        elif suite.endswith((".HUDIntegrationTests", ".FlowPageHostTests")):
            yield cases, re.escape(suite) + "/"
        else:
            batch.append(suite)
            if len(batch) == 12:
                yield grouped(groups, batch)
                batch = []
    if batch:
        yield grouped(groups, batch)


def grouped(groups, suites):
    return ([case for suite in suites for case in groups[suite]],
            "(" + "|".join(map(re.escape, suites)) + ")/")


def verify(report, selected):
    root = ET.parse(report)
    actual = Counter(f"{case.attrib['classname']}/{case.attrib['name']}" for case in root.iter("testcase"))
    expected = Counter(selected)
    if actual != expected:
        missing = list((expected - actual).elements())
        extra = list((actual - expected).elements())
        raise ValueError(f"Incomplete results. Missing {missing[:4]}, extra {extra[:4]}")
    problems = [node for node in root.iter() if node.tag in ("failure", "error", "skipped")]
    if problems:
        raise ValueError(f"{len(problems)} reported failures, errors or skipped cases")
    return actual


def main(folder):
    env = dict(os.environ)
    core = Path(env.get("LENS_TEST_CORE") or ROOT / "build/Token Lens.app/Contents/Frameworks/liblens_sessions.dylib")
    if not core.is_file():
        raise ValueError("Run ./build.sh or set LENS_TEST_CORE to the built session library.")
    env["LENS_TEST_CORE"] = str(core.resolve())
    env.setdefault("LENS_OVERVIEW_QA", str(folder / "overview"))
    Path(env["LENS_OVERVIEW_QA"]).mkdir(exist_ok=True, parents=True)
    names = subprocess.check_output(["./test.sh", "list"], cwd=ROOT, env=env, text=True).splitlines()
    if not names or len(names) != len(set(names)):
        raise ValueError("Missing or duplicated Swift test identifiers.")
    completed = Counter()
    for index, (selected, pattern) in enumerate(batches(names)):
        report = folder / f"results-{index}.xml"
        run = subprocess.run(["./test.sh", "--skip-build", "--no-parallel", "--filter", pattern,
                              "--xunit-output", str(report)], cwd=ROOT, env=env,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        try:
            run.check_returncode()
            completed.update(verify(report, selected))
        except (OSError, ValueError, KeyError, subprocess.CalledProcessError, ET.ParseError):
            print(run.stdout, file=sys.stderr)
            raise
        print(f"Verified {sum(completed.values())} / {len(names)}", flush=True)
    if completed != Counter(names):
        raise ValueError("Recorded results differ from the full discovery list.")


if __name__ == "__main__":
    try:
        with tempfile.TemporaryDirectory(prefix="tokenlens-tests-") as directory:
            main(Path(directory))
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, ET.ParseError) as error:
        sys.exit(str(error))
