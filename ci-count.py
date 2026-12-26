import glob, os, sys
runs = []
for f in glob.glob(sys.argv[1] + "/**/*", recursive=True):
    if not os.path.isfile(f) or "studio" not in os.path.basename(f).lower(): continue
    now = None
    for line in open(f, errors="replace"):
        if "ZZ form shown" in line and (now is None or now["changes"]): 
            now = {"changes": 0, "cycles": 0, "columns": now and "?" or "?"}; runs.append(now)
        elif "ZZ changed" in line and now: now["changes"] += 1
        elif "ycle detected" in line or "AttributeGraph: cycle" in line:
            if now is None: runs.append(now := {"changes": 0, "cycles": 0, "columns": "?"})
            now["cycles"] += 1
        elif "ZZ columns" in line and now: now["columns"] = line.split("ZZ columns ")[1].split()[0]
print("RESULT", sys.argv[2], "launches", len(runs)); [print("RESULT  ", r) for r in runs]
