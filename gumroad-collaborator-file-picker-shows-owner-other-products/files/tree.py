#!/usr/bin/env python3
"""Print the file-picker path of a probe recording: HTTP requests with status, controller,
policy, presenter and access-check calls, the product_files SELECTs, every write statement,
and where an exception left a frame.

    python3 tree.py files/base/gold_traces/evidence/probe/*.appmap.json
"""
import json
import sys

KEEP = (
    "ExistingProductFilesController",
    "LinksController#edit",
    "LinkPolicy",
    "ProductPresenter#existing_files",
    "ProductPresenter#collaborator_editing?",
    "ProductPresenter#edit_props",
    "alive_product_files_preferred_for_product",
    "collaborator_for?",
    "product_accessible_by_current_user?",
    "e404",
)
WRITES = ("INSERT", "UPDATE", "DELETE", "SAVEPOINT", "ROLLBACK", "RELEASE", "COMMIT")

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
                if sql.startswith(WRITES):
                    print("  " * depth + "SQL " + sql[:72])
                elif "FROM `product_files`" in sql:
                    print("  " * depth + "SQL " + sql[:110].replace("\n", " "))
            elif "http_server_request" in e:
                r = e["http_server_request"]
                http[e["id"]] = f"{r['request_method']} {r.get('normalized_path_info') or r['path_info']}"
                print("  " * depth + "HTTP " + http[e["id"]])
            depth += 1
        else:
            depth -= 1
            if e.get("http_server_response"):
                print("  " * depth + f'  -> {e["http_server_response"]["status_code"]} {http.get(e["parent_id"], "")}')
            if e.get("exceptions"):
                print("  " * depth + "  !! " + e["exceptions"][0]["class"])
