#!/usr/bin/env python3
"""Measure CI: queue/run per pipeline and per job, pass rate, failure causes.

GitLab via `glab api`:  ci_measure.py gitlab <project-id-or-path> [--n 30] [--ref main]
GitHub via `gh api`:    ci_measure.py github <owner/repo> [--n 30]
"""
import argparse, collections, json, statistics, subprocess, sys, urllib.parse


def api(tool, path):
    out = subprocess.run([tool, "api", path], capture_output=True, text=True)
    if out.returncode:
        sys.exit(f"{tool} api {path}: {out.stderr.strip()[:200]}")
    return json.loads(out.stdout, strict=False)


def stats(xs):
    xs = [x for x in xs if x is not None]
    if not xs:
        return "n/a"
    xs.sort()
    p90 = xs[min(len(xs) - 1, int(len(xs) * 0.9))]
    return f"p50 {statistics.median(xs)/60:.1f}m  p90 {p90/60:.1f}m  max {xs[-1]/60:.1f}m  (n={len(xs)})"


def gitlab(project, n, ref):
    pid = urllib.parse.quote(str(project), safe="")
    q = f"projects/{pid}/pipelines?per_page={n}" + (f"&ref={ref}" if ref else "")
    pipes = [p for p in api("glab", q) if p["status"] not in ("skipped", "created", "manual")]
    queue, run, status = [], [], collections.Counter()
    job_t, job_q, fails = collections.defaultdict(list), collections.defaultdict(list), collections.Counter()
    for p in pipes:
        d = api("glab", f"projects/{pid}/pipelines/{p['id']}")
        status[d["status"]] += 1
        if d["status"] in ("success", "failed"):
            queue.append(d.get("queued_duration"))
            run.append(d.get("duration"))
        for j in api("glab", f"projects/{pid}/pipelines/{p['id']}/jobs?per_page=100&include_retried=false"):
            name = j["name"]
            if j.get("duration"):
                job_t[name].append(j["duration"])
            if j.get("queued_duration"):
                job_q[name].append(j["queued_duration"])
            if j["status"] == "failed":
                fails[(name, j.get("failure_reason"))] += 1
    print(f"pipelines {dict(status)}  pass rate {status['success']}/{sum(status.values())}")
    print(f"queue  {stats(queue)}")
    print(f"run    {stats(run)}")
    print("\nslowest jobs (median run, median queue):")
    rows = sorted(job_t, key=lambda k: -statistics.median(job_t[k]))[:10]
    for k in rows:
        mq = statistics.median(job_q[k]) / 60 if job_q[k] else 0
        print(f"  {k:<40} run {statistics.median(job_t[k])/60:5.1f}m  queue {mq:5.1f}m")
    print("\nfailures (job, reason):")
    for (k, r), c in fails.most_common(10):
        print(f"  {c:3}  {k}  [{r}]")


def github(repo, n):
    runs = api("gh", f"repos/{repo}/actions/runs?per_page={n}")["workflow_runs"]
    from datetime import datetime
    ts = lambda s: datetime.fromisoformat(s.replace("Z", "+00:00"))
    status, queue, run = collections.Counter(), [], []
    for r in runs:
        status[r.get("conclusion") or r["status"]] += 1
        if r.get("run_started_at") and r.get("updated_at") and r.get("conclusion"):
            queue.append((ts(r["run_started_at"]) - ts(r["created_at"])).total_seconds())
            run.append((ts(r["updated_at"]) - ts(r["run_started_at"])).total_seconds())
    print(f"runs {dict(status)}")
    print(f"queue  {stats(queue)}")
    print(f"run    {stats(run)}")


if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("forge", choices=["gitlab", "github"])
    a.add_argument("project")
    a.add_argument("--n", type=int, default=30)
    a.add_argument("--ref")
    o = a.parse_args()
    gitlab(o.project, o.n, o.ref) if o.forge == "gitlab" else github(o.project, o.n)
