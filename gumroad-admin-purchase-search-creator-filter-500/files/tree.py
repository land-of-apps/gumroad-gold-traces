#!/usr/bin/env python3
"""Print the admin purchase search path of a probe recording: HTTP requests with status, the
admin token check, the controller action, AdminSearchService#search_purchases, every SELECT on
purchases with its WHERE clause, and where an exception left a frame.

    python3 tree.py files/base/gold_traces/evidence/probe/*.appmap.json
"""
import json
import re
import sys

KEEP = (
    "Api::Internal::Admin::PurchasesController",
    "Api::Internal::Admin::BaseController#authorize_admin_token!",
    "AdminApiToken.authenticate",
    "AdminSearchService#search_purchases",
    "Radar::ChargeRiskLevelService",
)

for path in sys.argv[1:]:
    events = json.load(open(path))["events"]
    print("==", path.rsplit("/", 1)[-1])
    depth = 0
    http = {}
    for e in events:
        if e["event"] == "call":
            if "defined_class" in e:
                name = f'{e["defined_class"]}{"." if e.get("static") else "#"}{e["method_id"]}'
                if any(k in name for k in KEEP):
                    print("  " * depth + name)
            elif "sql_query" in e:
                sql = e["sql_query"]["sql"].replace("\n", " ")
                if sql.startswith("SELECT") and "FROM `purchases`" in sql and "WHERE" in sql:
                    where = re.sub(r"\s+", " ", sql[sql.index("WHERE"):])[:230]
                    join = " JOIN links" if "`links`" in sql else ""
                    print("  " * depth + f"SQL SELECT purchases{join} {where}")
            elif "http_server_request" in e:
                r = e["http_server_request"]
                http[e["id"]] = f"{r['request_method']} {r.get('normalized_path_info') or r['path_info']}"
                print("  " * depth + "HTTP " + http[e["id"]])
            elif "http_client_request" in e:
                r = e["http_client_request"]
                print("  " * depth + f"OUTBOUND {r['request_method']} {r['url']}")
            depth += 1
        else:
            depth -= 1
            if e.get("http_server_response"):
                print("  " * depth + f'  -> {e["http_server_response"]["status_code"]} {http.get(e["parent_id"], "")}')
            if e.get("exceptions"):
                x = e["exceptions"][0]
                print("  " * depth + "  !! " + x["class"] + ": " + x.get("message", "")[:80])
