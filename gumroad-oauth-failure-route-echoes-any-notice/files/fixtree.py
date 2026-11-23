#!/usr/bin/env python3
"""Print, per HTTP request in a sanitized AppMap file, the calls whose id matches KEEP and the SQL
matching SQLPAT, indented by depth, with the response status. Usage: fixtree.py KEEP SQLPAT file..."""
import json, re, sys
keep = re.compile(sys.argv[1]); sqlpat = re.compile(sys.argv[2], re.I)
for path in sys.argv[3:]:
    d = json.load(open(path)); print("==", path.rsplit("/",1)[-1])
    kinds = {}; depth = 0
    for ev in d["events"]:
        if ev["event"] == "call":
            if "http_server_request" in ev:
                r = ev["http_server_request"]; print(f"HTTP {r['request_method']} {r['path_info']}"); kinds[ev["id"]] = "http"; depth = 1; continue
            if "sql_query" in ev:
                sql = ev["sql_query"]["sql"]
                if sqlpat.search(sql): print("  "*depth + "SQL " + sql[:140])
                kinds[ev["id"]] = None; continue
            name = f"{ev.get('defined_class','')}{'.' if ev.get('static') else '#'}{ev.get('method_id','')}"
            shown = bool(keep.search(name))
            if shown: print("  "*depth + name); depth += 1
            kinds[ev["id"]] = "call" if shown else None
        else:
            kind = kinds.get(ev.get("parent_id"))
            if kind == "http":
                r = ev.get("http_server_response") or {}; print("  -> " + str(r.get("status_code")) + (" " + r["headers"]["location"] if "location" in (r.get("headers") or {}) else "")); depth = 0
            elif kind == "call":
                depth -= 1
                if "return_value" in ev: print("  "*depth + f"  <- {ev['return_value'].get('class')} {str(ev['return_value'].get('value'))[:60]}")
                if "exceptions" in ev: print("  "*depth + "  !! " + ev["exceptions"][0]["class"])
