"""Exercise the shipping binary on a temporary Codex ledger, without real sessions."""
import argparse
import json
import math
from pathlib import Path
import subprocess
import tempfile


def make_fixture(root, files):
    folder = root / "sessions/2026/12/10"
    folder.mkdir(parents=True)
    for index in range(files):
        session = f"00000000-1111-7777-aaaa-{index:012d}"
        path = folder / f"rollout-2026-12-10T10-00-00-{session}.jsonl"
        with path.open("w", encoding="utf-8") as out:
            def emit(kind, payload, second=0):
                stamp = f"2026-12-10T10:{second // 60:02d}:{second % 60:02d}Z"
                record = {"type": kind, "timestamp": stamp, "payload": payload}
                out.write(json.dumps(record, separators=(",", ":")) + "\n")

            emit("session_meta", {"id": session, "model_provider": "openai", "cwd": "/synthetic/demo"})
            # A requested service tier alone must never double the calculated price.
            emit("turn_context", {"model": "gpt-6.3-astra", "effort": "ultra", "service_tier": "priority"})
            for i in range(1000):
                emit("token_usage_record", {
                    "model": "gpt-6.3-astra", "session_id": session, "response_id": f"{index}-{i}",
                    "usage": {"input_tokens": 272000 + i % 2, "output_tokens": 1000,
                              "cached_input_tokens": 5000, "cache_write_input_tokens": 7000,
                              "cache_write_tokens_details": {"ttl_30m_tokens": 3000, "ttl_12h_tokens": 4000}}
                }, i)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--files", type=int, default=100, help="1000 requests per file")
    parser.add_argument("--binary", type=Path,
                        default=Path(__file__).resolve().parents[1] / "build/Token Lens.app/Contents/MacOS/TokenLens")
    args = parser.parse_args()
    if args.files <= 0:
        parser.error("Pass a positive file count")
    count = args.files * 1000
    expected = dict(files=args.files, records=count, tokens=546001 * (count // 2), unpriced=0, failures=0)
    usd = (2.232 + 4.444016) * (count // 2)
    with tempfile.TemporaryDirectory(prefix="tokenlens-index-") as temporary:
        root = Path(temporary)
        make_fixture(root, args.files)
        digest = None
        for mode in ("cold", "recover"):
            output = subprocess.check_output([args.binary.resolve(), "--benchmark-index", root, root / "index", mode],
                                             text=True)
            print(output, end="", flush=True)
            row = dict(field.split("=", 1) for field in output.splitlines()[-1].split())
            for key, value in expected.items():
                if int(row[key]) != value:
                    raise ValueError(f"{mode} {key} expected {value}, got {row[key]}")
            if not math.isclose(float(row["USD"]), usd, rel_tol=1e-9, abs_tol=1e-5):
                raise ValueError(f"{mode} expected USD {usd}, got {row['USD']}")
            if digest is not None and digest != row["digest"]:
                raise ValueError("Recovered ledger digest differs from cold build")
            digest = row["digest"]


if __name__ == "__main__":
    main()
