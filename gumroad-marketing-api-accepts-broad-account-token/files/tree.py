#!/usr/bin/env python3
"""Print the marketing-action path of a probe recording: HTTP requests with status, the OAuth
scope checks, the marketing controller, action state transitions, the X API call, the
outbound HTTP client request, every write to marketing_actions, and where an exception left a frame.

    python3 tree.py files/base/gold_traces/evidence/probe/*.appmap.json
"""
import json
import sys

KEEP = (
    "Api::V2::MarketingActionsController",
    "Api::V2::BaseController#doorkeeper_authorize!",
    "require_oauth_scope!",
    "Doorkeeper::Rails::Helpers#doorkeeper_authorize!",
    "Marketing::Channels::X",
    "Marketing::XApi",
    "Marketing::Action#",
    "Marketing::ActionExecutor",
    "Marketing::Recommendations",
)
WRITES = ("INSERT", "UPDATE", "DELETE")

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
                sql = e["sql_query"]["sql"]
                if sql.startswith(WRITES) and "marketing_actions" in sql:
                    print("  " * depth + "SQL " + sql[:90].replace("\n", " "))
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
            if e.get("http_client_response"):
                print("  " * depth + f'  <- {e["http_client_response"]["status_code"]} from X API')
            if e.get("exceptions"):
                print("  " * depth + "  !! " + e["exceptions"][0]["class"])
