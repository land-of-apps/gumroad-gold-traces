#!/usr/bin/env python3
"""Print the refund path of a probe recording: application calls under the refund, every
write statement and savepoint, and where an exception left each frame.

    python3 tree.py files/base/gold_traces/evidence/probe/*.appmap.json
"""
import json
import sys

KEEP = ("Refund", "BalanceTransaction", "ChargeProcessor", "Credit", "Purchase#")
WRITES = ("INSERT", "UPDATE", "DELETE", "SAVEPOINT", "ROLLBACK", "RELEASE", "COMMIT")

for path in sys.argv[1:]:
    events = json.load(open(path))["events"]
    print("==", path.rsplit("/", 1)[-1])
    depth = 0
    for e in events:
        if e["event"] == "call":
            if "defined_class" in e:
                name = f'{e["defined_class"]}{"." if e.get("static") else "#"}{e["method_id"]}'
                if any(k in name for k in KEEP):
                    print("  " * depth + name)
            elif "sql_query" in e:
                sql = e["sql_query"]["sql"]
                if sql.startswith(WRITES):
                    print("  " * depth + "SQL " + sql[:72])
            depth += 1
        else:
            depth -= 1
            if e.get("exceptions"):
                print("  " * depth + "  !! " + e["exceptions"][0]["class"])
