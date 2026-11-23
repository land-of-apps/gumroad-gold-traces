#!/usr/bin/env python3
"""Print, per HTTP request in an AppMap file, the closure and staff-gate calls and the users-table
writes, with the response status. Usage: closure_tree.py file.appmap.json..."""
import json
import re
import sys

KEEP = re.compile(
    r"(deactivate|clear_team_member|invalidate_active_sessions|require_admin|can_impersonate|"
    r"impersonate_user|AdminApiToken\.authenticate|AdminApiToken#(active|revoke)|"
    r"Admin::BaseController#(require_admin!|impersonate)|Api::Internal::Admin::BaseController#\w+)"
)
SQL = re.compile(r"^\s*(UPDATE\s+`users`|INSERT INTO `admin_api_tokens`|UPDATE `admin_api_tokens`)", re.I)


def main(paths):
    for path in paths:
        data = json.load(open(path))
        print("==", path.rsplit("/", 1)[-1])
        stack = []
        for ev in data["events"]:
            if ev["event"] == "call":
                if "http_server_request" in ev:
                    r = ev["http_server_request"]
                    print(f"HTTP {r['request_method']} {r.get('normalized_path_info') or r['path_info']}")
                    stack.append(("http", ev["id"], None))
                elif "sql_query" in ev:
                    sql = ev["sql_query"]["sql"]
                    if SQL.search(sql):
                        flat = re.sub(r"\s+", " ", sql)[:160]
                        print(f"{'  ' * len(stack)}SQL {flat}")
                    stack.append(("sql", ev["id"], None))
                else:
                    name = f"{ev.get('defined_class')}{'.' if ev.get('static') else '#'}{ev.get('method_id')}"
                    if KEEP.search(name):
                        print(f"{'  ' * len(stack)}{name}")
                        stack.append(("fn", ev["id"], name))
                    else:
                        stack.append(("skip", ev["id"], None))
            else:
                if not stack:
                    continue
                kind, _, name = stack.pop()
                if kind == "http":
                    print(f"  -> {ev.get('http_server_response', {}).get('status_code')}")
                elif kind == "fn" and name and re.search(r"(authenticate|active\?|require_admin!|can_impersonate\?)$", name):
                    rv = ev.get("return_value", {})
                    print(f"{'  ' * (len(stack) + 1)}<- {name.split('#')[-1].split('.')[-1]} = {rv.get('class')} {rv.get('value', '')}"[:160])


if __name__ == "__main__":
    main(sys.argv[1:])
