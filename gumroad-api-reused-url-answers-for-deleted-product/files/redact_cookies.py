#!/usr/bin/env python3
"""appmap sanitize tokenizes string header values but leaves array values (multiple Set-Cookie) as
recorded. Replace every cookie or authorization header, and every array or hash valued header (rack.request.cookie_hash), with a placeholder, in place."""
import json
import sys

for path in sys.argv[1:]:
    data = json.load(open(path))
    n = 0
    for ev in data["events"]:
        for key in ("http_server_request", "http_server_response", "http_client_request", "http_client_response"):
            headers = ev.get(key, {}).get("headers") or {}
            for h in list(headers):
                if h.lower() in ("set-cookie", "cookie", "http_cookie", "authorization", "http_authorization") \
                        or "cookie" in h.lower() or isinstance(headers[h], (dict, list)):
                    headers[h] = "<redacted>"
                    n += 1
    json.dump(data, open(path, "w"), separators=(",", ":"))
    print(f"{path}: {n} header value(s) redacted")
