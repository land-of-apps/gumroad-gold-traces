#!/usr/bin/env python3
"""Print, per HTTP request in an AppMap file, the closure, soft-delete, token and profile-section
calls, the writes to the tables they touch, the exceptions raised, and the response status.
Usage: tree.py file.appmap.json..."""
import json
import re
import sys

KEEP = re.compile(
    r"(UsersController#deactivate|UserPolicy#deactivate|User#(deactivate!|soft_delete_owned_records!|"
    r"invalidate_active_sessions!)|Deletable#mark_deleted!|BankAccount#mark_deleted!|Link#(delete!|"
    r"add_to_profile_sections)|SellerProfileProductsSection#(add_new_products|shown_products=)|"
    r"Api::V2::\w+Controller#\w+|LinksController#create|OauthApplication#revoke)"
)
SQL = re.compile(
    r"^\s*(UPDATE\s+`(users|links|installments|bank_accounts|custom_domains|user_compliance_infos|"
    r"oauth_access_tokens|seller_profile_sections)`|INSERT INTO `(links|seller_profile_sections)`|"
    r"SELECT .* FROM `oauth_access_tokens`|ROLLBACK|SAVEPOINT|ROLLBACK TO SAVEPOINT)",
    re.I,
)


def main(paths):
    for path in paths:
        data = json.load(open(path))
        print("==", path.rsplit("/", 1)[-1])
        stack = []
        last_ex = None
        for ev in data["events"]:
            if ev["event"] == "call":
                if "http_server_request" in ev:
                    r = ev["http_server_request"]
                    print(f"HTTP {r['request_method']} {r.get('normalized_path_info') or r['path_info']}")
                    stack.append(("http", ev["id"], None))
                elif "sql_query" in ev:
                    sql = ev["sql_query"]["sql"]
                    if SQL.search(sql):
                        flat = re.sub(r"\s+", " ", sql)
                        flat = re.sub(r"SELECT .*? FROM", "SELECT ... FROM", flat)[:150]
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
                if "exceptions" in ev and (kind == "fn" or ev["exceptions"][0]["class"].startswith("ActiveRecord::")):
                    ex = ev["exceptions"][0]
                    key = (ex["class"], len(stack))
                    if key != last_ex:
                        print(f"{'  ' * (len(stack) + 1)}!! {ex['class']}: {ex.get('message', '')[:120]}")
                    last_ex = key
                elif kind == "fn" and "return_value" in ev and re.search(r"deactivate!|mark_deleted!|delete!", name):
                    rv = ev["return_value"]
                    print(f"{'  ' * (len(stack) + 1)}<- {name.rsplit('#', 1)[-1]} = {rv.get('value')}")
                if kind == "http" and "http_server_response" in ev:
                    print(f"  -> {ev['http_server_response'].get('status', ev['http_server_response'].get('status_code'))}")
        print()


main(sys.argv[1:])
