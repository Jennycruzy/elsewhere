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

# the race files the site lists, in a fixed order
races = ROOT / "site" / "data" / "races"
order = ["pattern", "kyber_base", "crosscurve_eth", "balancer_eth"]
names = [n for n in order if (races / f"{n}.json").exists()]
names += sorted(p.stem for p in races.glob("*.json") if p.stem not in order and p.stem != "index")
(races / "index.json").write_text(json.dumps(names) + "\n")
print("races", names)
