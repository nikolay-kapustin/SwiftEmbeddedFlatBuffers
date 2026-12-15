"""Compares how flatc (JSON), TypeScript and Swift read every binary with
the expected model of its case. Usage: compare.py DIR"""
import json, os, sys

d = sys.argv[1]
P = lambda x, y: {"type": "Point", "x": x, "y": y}
L = lambda t: {"type": "Label", "text": t}
N = {"type": "NONE"}


def scene(id, shapes, single=None):
    return {"id": id, "shapes": shapes, "single": single,
            "typesLength": len(shapes), "valuesLength": len(shapes)}


mixed = [P(1, -2), L("alpha"), P(2147483647, -2147483648), L("")]
models = {
    "empty": scene(1, []),
    "absent": scene(5, []),
    "mixed": scene(2, mixed, L("one")),
    "none_middle": scene(3, [P(5, 6), N, L("beta")]),
}
# Every binary that must exist: a missing one is a failure, not a skip.
produced = {
    "flatc": ["empty", "absent", "mixed", "mismatch"],
    "ts": ["empty", "absent", "mixed", "none_middle", "none_fake"],
    "swift": ["empty", "absent", "mixed"],
}
# (case, reader) pairs that must be refused. Swift: exactly this error code,
# so that "reader only: ..." (the verifier accepted the message) is a
# failure. flatc: this text somewhere in its diagnostics.
refused = {
    ("none_middle", "flatc"): "unknown enum value",  # flatc cannot print NONE in a vector
    ("none_fake", "flatc"): "unknown enum value",
    ("none_fake", "swift"): "invalidUnion",          # NONE over a made-up reference
    ("mismatch", "swift"): "invalidUnion",           # 2 tags, 1 value
}


def from_flatc(j):
    member = {"Point": lambda v: P(v.get("x", 0), v.get("y", 0)), "Label": lambda v: L(v.get("text", ""))}
    types, values = j.get("shapes_type", []), j.get("shapes", [])
    single = j.get("single_type", "NONE")
    return {"id": j.get("id", 0), "shapes": [member[t](v) for t, v in zip(types, values)],
            "single": None if single == "NONE" else member[single](j["single"]),
            "typesLength": len(types), "valuesLength": len(values)}


def load(key, reader):
    path = f"{d}/{key}.{reader}.json"
    if not os.path.exists(path) or os.path.getsize(path) == 0:
        log = f"{d}/{key}.{reader}.log"
        return {"error": open(log).read().strip() if os.path.exists(log) else "missing"}
    j = json.load(open(path))
    return from_flatc(j) if reader == "flatc" else j


bad = checked = 0
for producer, cases in produced.items():
    for case in cases:
        for reader in ("flatc", "ts", "swift"):
            got = load(f"{producer}_{case}", reader)
            if (case, reader) in refused:
                want, error = refused[case, reader], got.get("error", "")
                ok = error == want if reader == "swift" else want in error
                note = f"refused: {want}"
            elif case in models:
                ok, note = got == models[case], "equal"
            else:
                # No reference behaviour: the official tools do not check it.
                print(f"info {producer:5} -> {reader:5} {case:12} {json.dumps(got, ensure_ascii=False)[:140]}")
                continue
            checked += 1
            bad += not ok
            shown = note if ok else json.dumps(got, ensure_ascii=False)[:300]
            print(f"{'ok  ' if ok else 'FAIL'} {producer:5} -> {reader:5} {case:12} {shown}")
print(f"union vector exchange: {checked} checks, {bad} failed")
sys.exit(1 if bad else 0)
