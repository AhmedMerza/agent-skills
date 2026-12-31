#!/usr/bin/env python3
"""Compare an old and a new version fairly: interleaved runs, measured noise, same output.

  ab.py --a 'php bench_old.php' --b 'php bench_new.php'
  ab.py --url-a http://127.0.0.1:8001/x --url-b http://127.0.0.1:8002/x --header-file h.txt
  ab.py --a 'node job.js'              baseline only
  ab.py --self-test

A command that prints a line "ab_ms: 12.3" is timed by that number instead of the
whole process, so app startup in both versions does not hide the gain.

The old version runs twice per round (A and A2). The A/A2 gap is the noise: a gain
inside it is not a gain. Exit: 0 faster (or baseline done), 1 not proven, 2 slower,
3 output differs or a run failed.
"""
import argparse, gzip, hashlib, http.client, json, random, re, statistics, subprocess, sys, time, zlib
from urllib.parse import urlsplit

SELF_TIMED = re.compile(rb"^ab_ms: *([0-9.]+)[ \t]*\r?\n?", re.M)
LOCAL = {"localhost", "127.0.0.1", "::1"}


class RunFailed(Exception):
    pass


def digest(body, ignore):
    text = body.decode("utf-8", "replace")
    for pattern in ignore:
        text = re.sub(pattern, "", text)
    return hashlib.sha256(text.encode()).hexdigest()[:12]


def run_command(command, opts):
    start = time.perf_counter()
    try:
        done = subprocess.run(command, shell=True, stdin=subprocess.DEVNULL, capture_output=True, timeout=opts.timeout)
    except subprocess.TimeoutExpired:
        raise RunFailed(f"no result after {opts.timeout}s: {command}")
    took = (time.perf_counter() - start) * 1000
    if done.returncode:
        raise RunFailed(f"exit {done.returncode}: {command}\n{done.stderr.decode('utf-8', 'replace')[-800:]}")
    own = SELF_TIMED.search(done.stdout)
    body = SELF_TIMED.sub(b"", done.stdout)
    return {"ms": float(own[1]) if own else took, "self_timed": bool(own), "bytes": len(body), "hash": digest(body, opts.ignore)}


def run_url(url, opts):
    u = urlsplit(url)
    cls = http.client.HTTPSConnection if u.scheme == "https" else http.client.HTTPConnection
    conn = cls(u.hostname, u.port, timeout=opts.timeout)
    start = time.perf_counter()
    try:
        conn.request("GET", (u.path or "/") + (f"?{u.query}" if u.query else ""),
                     headers={"Accept-Encoding": "gzip", **opts.headers})
        reply = conn.getresponse()
        first = (time.perf_counter() - start) * 1000
        raw = reply.read()
    except (OSError, http.client.HTTPException) as e:
        raise RunFailed(f"{url}: {e or type(e).__name__}")
    finally:
        conn.close()
    took = (time.perf_counter() - start) * 1000
    if reply.status != opts.status:
        # A redirect to the login page is fast, and would look like a great result.
        raise RunFailed(f"{url}: status {reply.status}, expected {opts.status} {reply.getheader('Location') or ''}")
    kind = (reply.getheader("Content-Encoding") or "").lower()
    body = gzip.decompress(raw) if kind == "gzip" else zlib.decompress(raw) if kind == "deflate" else raw
    return {"ms": took, "first": first, "bytes": len(raw), "hash": digest(body, opts.ignore)}


def p95(values):
    return sorted(values)[max(0, -(-95 * len(values) // 100) - 1)]


def ratio_range(old, new, rng, rounds=4000):
    """95% range of median(new)/median(old), resampling whole rounds so shared load cancels out."""
    n, out = len(old), []
    for _ in range(rounds):
        pick = [rng.randrange(n) for _ in range(n)]
        out.append(statistics.median(new[i] for i in pick) / statistics.median(old[i] for i in pick))
    out.sort()
    return out[int(rounds * 0.025)], out[int(rounds * 0.975)]


def verdict(a, a2, b, rng):
    old = [(x + y) / 2 for x, y in zip(a, a2)]
    noise = abs(statistics.median(a2) / statistics.median(a) - 1)
    low, high = ratio_range(old, b, rng)
    ratio = statistics.median(b) / statistics.median(old)
    if high < 1 and 1 - ratio > noise:
        word = "FASTER"
    elif low > 1 and ratio - 1 > noise:
        word = "SLOWER"
    else:
        word = "NOT PROVEN"
    return {"verdict": word, "change_pct": round((ratio - 1) * 100, 1),
            "range_pct": [round((low - 1) * 100, 1), round((high - 1) * 100, 1)], "noise_pct": round(noise * 100, 1)}


def measure(run, targets, opts, rng):
    arms = {"A": targets[0], "A2": targets[0]}
    if targets[1]:
        arms["B"] = targets[1]
    for _ in range(opts.warmup):
        for target in dict.fromkeys(arms.values()):
            run(target, opts)
    rows = {name: [] for name in arms}
    for _ in range(opts.runs):
        order = list(arms)
        rng.shuffle(order)
        for name in order:
            rows[name].append(run(arms[name], opts))
    return rows


def report(rows, opts, rng):
    ms = {k: [r["ms"] for r in v] for k, v in rows.items()}
    if len({r.get("self_timed") for v in rows.values() for r in v}) > 1:
        raise RunFailed("only some runs printed ab_ms, so the times cannot be compared")
    result = {"runs": opts.runs, "arms": {}}
    for name, times in ms.items():
        arm = {"median_ms": round(statistics.median(times), 2), "p95_ms": round(p95(times), 2),
               "min_ms": round(min(times), 2), "bytes": rows[name][0]["bytes"]}
        if "first" in rows[name][0]:
            arm["first_byte_ms"] = round(statistics.median(r["first"] for r in rows[name]), 2)
        result["arms"][name] = arm
    old = {r["hash"] for k in ("A", "A2") for r in rows[k]}
    result["output"] = "stable" if len(old) == 1 else "UNSTABLE: old version differs from itself; use --ignore REGEX"
    code = 0
    if "B" in rows:
        result.update(verdict(ms["A"], ms["A2"], ms["B"], rng))
        code = {"FASTER": 0, "NOT PROVEN": 1, "SLOWER": 2}[result["verdict"]]
        if len(old) == 1:
            same = {r["hash"] for r in rows["B"]} == old
            result["output"] = "same" if same else "DIFFERENT"
        if result["output"] != "same" and not opts.allow_diff:
            code = 3
    else:
        result["noise_pct"] = round(abs(statistics.median(ms["A2"]) / statistics.median(ms["A"]) - 1) * 100, 1)
    return result, code


def show(result):
    for name, arm in result["arms"].items():
        label = {"A": "old", "A2": "old again", "B": "new"}[name]
        first = f"  first byte {arm['first_byte_ms']:.1f}" if "first_byte_ms" in arm else ""
        print(f"{label:<10} median {arm['median_ms']:>9.1f} ms  p95 {arm['p95_ms']:>9.1f}  min {arm['min_ms']:>9.1f}{first}  {arm['bytes']} bytes")
    print(f"noise      {result['noise_pct']}%   output: {result['output']}   n={result['runs']}")
    if "verdict" in result:
        low, high = result["range_pct"]
        print(f"{result['verdict']}: {result['change_pct']:+}% time (95% range {low:+}% to {high:+}%)")


def self_test():
    rng = random.Random(1)
    base = [100 + rng.gauss(0, 3) for _ in range(30)]
    again = [100 + rng.gauss(0, 3) for _ in range(30)]
    assert verdict(base, again, [80 + rng.gauss(0, 3) for _ in range(30)], rng)["verdict"] == "FASTER"
    assert verdict(base, again, [125 + rng.gauss(0, 3) for _ in range(30)], rng)["verdict"] == "SLOWER"
    assert verdict(base, again, list(again), rng)["verdict"] == "NOT PROVEN"
    assert p95(list(range(1, 101))) == 95
    assert digest(b"a token=1 b", [r"token=\d"]) == digest(b"a token=2 b", [r"token=\d"])
    opts = argparse.Namespace(runs=3, warmup=0, timeout=10, ignore=[], allow_diff=False)
    assert report(measure(run_command, ("echo x", "echo y"), opts, rng), opts, rng)[1] == 3
    timed = run_command("echo 'ab_ms: 7.5'; echo x", opts)
    assert timed["ms"] == 7.5 and timed["hash"] == run_command("echo x", opts)["hash"]
    try:
        report(measure(run_command, ("echo 'ab_ms: 7.5'", "echo x"), opts, rng), opts, rng)
    except RunFailed:
        pass
    else:
        raise AssertionError("mixed timing sources were compared")
    try:
        run_command("exit 4", opts)
    except RunFailed:
        pass
    else:
        raise AssertionError("a failing command was accepted")
    print("self-test ok")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--a", help="old command"); p.add_argument("--b", help="new command")
    p.add_argument("--url-a"); p.add_argument("--url-b")
    p.add_argument("--header-file", help="'Name: value' lines, e.g. the session cookie; keeps it out of the process list")
    p.add_argument("--status", type=int, default=200)
    p.add_argument("--runs", type=int, default=15, help="rounds (default 15, minimum 5)")
    p.add_argument("--warmup", type=int, default=2)
    p.add_argument("--timeout", type=float, default=120)
    p.add_argument("--ignore", action="append", default=[], metavar="REGEX", help="remove changing text (tokens, times) before comparing output")
    p.add_argument("--allow-diff", action="store_true", help="the output is meant to change")
    p.add_argument("--allow-remote", action="store_true", help="permit a host other than this machine")
    p.add_argument("--json", action="store_true")
    p.add_argument("--self-test", action="store_true")
    opts = p.parse_args()
    if opts.self_test:
        return self_test()
    if bool(opts.a) == bool(opts.url_a) or (opts.b and not opts.a) or (opts.url_b and not opts.url_a):
        p.error("give --a [--b] or --url-a [--url-b]")
    if opts.runs < 5 or opts.warmup < 0:
        p.error("--runs must be at least 5 and --warmup at least 0")
    for url in filter(None, (opts.url_a, opts.url_b)):
        u = urlsplit(url)
        if u.scheme not in ("http", "https") or not u.hostname:
            p.error(f"not an http(s) address: {url}")
        if u.hostname not in LOCAL and not u.hostname.endswith((".test", ".localhost")) and not opts.allow_remote:
            p.error(f"{u.hostname} is not this machine; benchmark a local copy (or --allow-remote with the owner's yes)")
    opts.headers = {}
    if opts.header_file:
        with open(opts.header_file, encoding="utf-8") as f:
            for line in filter(str.strip, f):
                name, sep, value = line.partition(":")
                if not sep:
                    p.error("--header-file needs 'Name: value' lines")
                opts.headers[name.strip()] = value.strip()
    rng = random.Random()
    run, targets = (run_command, (opts.a, opts.b)) if opts.a else (run_url, (opts.url_a, opts.url_b))
    try:
        result, code = report(measure(run, targets, opts, rng), opts, rng)
    except RunFailed as e:
        print(f"FAILED: {e}", file=sys.stderr)
        return 3
    print(json.dumps(result, indent=2)) if opts.json else show(result)
    return code


if __name__ == "__main__":
    sys.exit(main())
