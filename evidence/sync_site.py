#!/usr/bin/env python3
"""Copy the deployed addresses into the site so the pages read the same files the scripts write.

  python3 evidence/sync_site.py
"""
import json
import pathlib
import shutil

ROOT = pathlib.Path(__file__).resolve().parent.parent
out = ROOT / "site" / "data" / "deployments"
out.mkdir(parents=True, exist_ok=True)
for f in sorted((ROOT / "deployments").glob("*.json")):
    shutil.copyfile(f, out / f.name)
    print("copied", f.name)

# the block the watcher was deployed in, so the status page knows where its event history starts
run = ROOT / "broadcast" / "DeployWatcher.s.sol" / "5318007" / "run-latest.json"
if run.exists():
    block = min(int(r["blockNumber"], 16) for r in json.loads(run.read_text())["receipts"])
    lasna = out / "5318007.json"
    d = json.loads(lasna.read_text())
    d["fromBlock"] = block
    lasna.write_text(json.dumps(d, indent=2) + "\n")
    print("watcher deployed in Lasna block", block)

# the race files the site lists, in a fixed order
races = ROOT / "site" / "data" / "races"
order = ["pattern", "kyber_base", "crosscurve_eth", "balancer_eth"]
names = [n for n in order if (races / f"{n}.json").exists()]
names += sorted(p.stem for p in races.glob("*.json") if p.stem not in order and p.stem != "index")
(races / "index.json").write_text(json.dumps(names) + "\n")
print("races", names)
# the code-watching sets (copies, curve): each one's deployment and race files, kept apart from the main runs
for set_ in ("copies", "curve"):
    cout = out / set_
    cout.mkdir(parents=True, exist_ok=True)
    for f in sorted((ROOT / "deployments" / set_).glob("*.json")):
        shutil.copyfile(f, cout / f.name)
    craces = ROOT / "site" / "data" / set_ / "races"
    craces.mkdir(parents=True, exist_ok=True)
    cnames = sorted(p.stem for p in craces.glob("*.json") if p.stem != "index")
    (craces / "index.json").write_text(json.dumps(cnames) + "\n")
    print(set_, "races", cnames)
