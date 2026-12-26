"""Prints the reason and the last calls of each new crash report of the app."""
import glob, json, os, sys

seen = "/tmp/seen-crashes"
known = set(open(seen).read().split("\n")) if os.path.exists(seen) else set()
for path in sorted(glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/SolarLenz*.ips"))):
    if path in known:
        continue
    with open(seen, "a") as f:
        f.write(path + "\n")
    report = json.loads(open(path).read().split("\n", 1)[1])
    print("CRASH", report.get("exception"), report.get("termination", {}).get("indicator"), report.get("asi"))
    thread = next((t for t in report["threads"] if t.get("triggered")), report["threads"][0])
    for frame in thread["frames"][:22]:
        print("  >", report["usedImages"][frame["imageIndex"]].get("name"), frame.get("symbol", ""), frame.get("sourceFile", ""), frame.get("sourceLine", ""))
