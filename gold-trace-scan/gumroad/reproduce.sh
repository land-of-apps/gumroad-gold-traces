#!/usr/bin/env bash
# Reproduce the antiwork/gumroad scan at e33840b. Run from cases/gumroad.
# Needs docker, mise (ruby 3.4.3, node 22.23.2), MySQL client libs, libvips >= 8.13.
set -euo pipefail

export PATH="$HOME/.local/share/mise/installs/ruby/3.4.3/bin:$HOME/.local/share/mise/installs/node/22.23.2/bin:$HOME/.appmap/bin:$PATH"
SKILLS="${SKILLS:-$HOME/repos/skills}"
REV=e33840b5766aa2eb25857854436bb635ddc48d7a

# 1. Tooling. AppMap CLI and scanner from npm.
npm install -g @appland/appmap@3.204.0
appmap --version
npx --yes @appland/scanner@1.91.3 --version
[ -d "$SKILLS" ] || git clone https://github.com/getappmap/skills "$SKILLS"

# 2. Clone and check out the scanned revision.
[ -d repo ] || git clone https://github.com/antiwork/gumroad repo
cd repo
git fetch --unshallow origin 2>/dev/null || true
git checkout -q -B "scan/${REV:0:7}" "$REV"

# 3. Recording setup and the scan's files.
cp ../files/appmap.yml ../files/.mcp.json .
mkdir -p gold_traces spec/gold_traces
cp ../files/gold_traces/manifest.yaml ../files/gold_traces/scan-backlog.yml \
   ../files/gold_traces/scan-ignore.yml gold_traces/
cp ../files/spec/gold_traces/*.rb spec/gold_traces/
git apply ../files/Gemfile.diff   # gem "appmap" in the test group

# 4. Services and database.
docker compose -f docker/docker-compose-local.yml up -d
bundle install
RAILS_ENV=test DISABLE_SPRING=1 bin/rails db:create db:schema:load db:seed
npm ci
bin/vite build --mode=test

# 5. Weights and score.
node ../files/make_weights.mjs . > weights.json
node ../../../skills/appmap-scan/assets/score.mjs --repo . --weights weights.json --top 40 --json score.json > score.md

# 6. Record the baseline and the passing probes twice for stability, then bless.
node "$SKILLS/appmap-gold-traces/assets/manage.mjs" check --dir gold_traces --record
node "$SKILLS/appmap-gold-traces/assets/manage.mjs" update --dir gold_traces --record

# 7. Record the two expected-failure probes (RSpec pending) as evidence.
rm -rf tmp/appmap/rspec
APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false DISABLE_SPRING=1 \
  bin/rspec spec/gold_traces/content_delivery_probe_spec.rb -e "streaming manifest" -e "media urls"
for f in tmp/appmap/rspec/Probe_content_delivery*.appmap.json; do
  d="gold_traces/evidence/probe/$(basename "$f" .appmap.json)"
  mkdir -p "$d" && cp "$f" "$d/run1.appmap.json"
done
appmap sanitize gold_traces/evidence/probe/*/run1.appmap.json

# 7b. Pass 2 (budget 12). The 11 manifest probes are recorded by step 6 once the manifest
# entries exist. The no-token payout probe adds no coverage and is kept as evidence only.
rm -rf tmp/appmap/rspec
APPMAP=true APPMAP_DISPLAY_PARAMS=true APPMAP_RECORD_REQUESTS=false DISABLE_SPRING=1 \
  bin/rspec spec/gold_traces/api_user_admin_payouts_2fa_probe_spec.rb -e "without an admin token"
for f in tmp/appmap/rspec/Probe_API_v2_user*without_an_admin_token.appmap.json; do
  d="gold_traces/evidence/probe/$(basename "$f" .appmap.json)"
  mkdir -p "$d" && cp "$f" "$d/run1.appmap.json"
done
appmap sanitize gold_traces/evidence/probe/*/run1.appmap.json
# The sanitizer skips array-valued set-cookie headers and cookie jars passed as
# parameter values. Replace those by hand (see README, Recording setup).

# 8. Scanner, then MCP reads. Pass 2 report is files/scanner/report-pass2.json, outputs in files/mcp/pass2/.
mkdir -p tmp/scan-input
cp gold_traces/baseline/appmaps/rspec/*.appmap.json tmp/scan-input/
for d in gold_traces/evidence/probe/Probe_*; do cp "$d/run1.appmap.json" "tmp/scan-input/$(basename "$d").appmap.json"; done
appmap sanitize tmp/scan-input/*.appmap.json
npx --yes @appland/scanner@1.91.3 scan --appmap-dir tmp/scan-input --report-file tmp/scanner-report.json
appmap index --appmap-dir tmp/scan-input --query-db tmp/scan_query.db
node ../files/mcp_read.mjs tmp/scan-input tmp/scan_query.db list_endpoints '{"limit":50}'
node ../files/mcp_read.mjs tmp/scan-input tmp/scan_query.db find_queries '{"table":"consumption_events"}'
node ../files/mcp_read.mjs tmp/scan-input tmp/scan_query.db find_queries '{"table":"team_memberships"}'
node ../files/mcp_read.mjs tmp/scan-input tmp/scan_query.db get_call_tree "{\"appmap\":\"$PWD/tmp/scan-input/Probe_compliance_info_and_team_invitations_creates_the_membership_when_the_invitee_accepts.appmap.json\"}"
