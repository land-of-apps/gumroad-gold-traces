#!/usr/bin/env node
// make_weights.mjs: the model's one input to score.mjs for antiwork/gumroad.
// Every Ruby file under app/ and lib/ gets a component from the tier table in
// cases/gumroad/README.md and a weight: 3 for tier 1 (who-may-do-what, money,
// credentials), 2 for tier 2 (data integrity), 1 for tier 3. Everything else in
// the tree (frontend TypeScript, config, db, scripts) gets 0 and is dropped.
//
//   node make_weights.mjs <repo> > weights.json

import { readdirSync, statSync } from "node:fs";
import { join, relative, extname } from "node:path";

const repo = process.argv[2] ?? ".";

// [component, weight, regex on the repo-relative path]. First match wins.
const RULES = [
  ["checkout", 3, /(orders?_controller|purchases_controller|checkout\/|braintree|paypal|stripe.*setup_intent|services\/order\/|purchase\/create|charge\/|app\/business\/payments\/charging)/],
  ["refunds", 3, /(refund|purchase\/handle_failed_refund|presentment_refund)/],
  ["payouts", 3, /(payout|balance|forfeit|app\/business\/payments\/payouts|merchant_account)/],
  ["processor-webhooks", 3, /(foreign_webhooks|stripe_event|paypal_event|braintree_event|business\/payments\/events)/],
  ["disputes", 3, /(dispute|early_fraud|chargeback)/],
  ["subscriptions", 3, /(subscription|magic_link|recurring)/],
  ["preorders-commissions", 3, /(preorder|commission|calls?_controller|models\/call\b)/],
  ["auth", 3, /(logins?_controller|signup|two_factor|passkey|password|sessions_controller|devise|omniauth|authentication|user_sign_in)/],
  ["oauth", 3, /(oauth|doorkeeper|authorized_application|mobile_pre_authorization)/],
  ["api-v2", 3, /(controllers\/api\/v2\/|api\/v2)/],
  ["mobile-api", 3, /(controllers\/api\/mobile\/|api\/mobile)/],
  ["content-delivery", 3, /(url_redirect|streaming|stream_|media_location|consumption|purchase_custom_field|secure_url|download|s3_url)/],
  ["licenses", 3, /(licen[cs]e)/],
  ["customer-management", 3, /(customers?_controller|revoke_access|resend_receipt|mark_as_shipped|can_contact|reassign_by_email)/],
  ["account-closure", 3, /(deactivate|gdpr|erasure|account_deletion|users_controller)/],
  ["team", 3, /(team_|invitation|switch_account|sellers_controller|team\/)/],
  ["admin", 3, /(controllers\/admin\/|admin_|impersonat|suspend|block_buyer|mark_compliant|add_credit|controllers\/api\/internal\/admin)/],
  ["affiliates", 3, /(affiliate|collaborator)/],
  ["offer-codes", 3, /(offer_code|discount|purchasing_power|ppp)/],
  ["tax", 3, /(tax|compliance|beneficial_owner|vat|gst)/],
  ["integrations", 3, /(integrations?\/|discord|zoom|circle|google_calendar)/],
  ["products", 2, /(links_controller|products\/|variant|sku|files_controller|covers|thumbnail|duplicat|save_files|models\/link\b|product_)/],
  ["bundles-upsells", 2, /(bundle|upsell)/],
  ["posts-workflows", 2, /(posts?_controller|installment|workflow|email|sendgrid|resend)/],
  ["email-webhooks", 2, /(sns|suppression|email_event)/],
  ["communities", 2, /(communit|chat_message)/],
  ["reviews", 2, /(review)/],
  ["custom-domains", 2, /(custom_domain|acme|ssl)/],
  ["settings-profile", 2, /(settings|profile|social_connection|notification_setting)/],
  ["ai", 2, /(agent|gumhead|gumclaw|muse|\/ai\/|ai_)/],
  ["audience", 2, /(follower|follow_|imported_customer|audience)/],
];

const out = {};
for (const file of walk(repo)) {
  const rel = relative(repo, file);
  if (extname(rel) !== ".rb") continue;
  if (!/^(app|lib)\//.test(rel)) continue;
  const rule = RULES.find(([, , re]) => re.test(rel));
  if (rule) out[rel] = { weight: rule[1], component: rule[0] };
  else out[rel] = { weight: 1, component: "other" };
}
// Drop everything that is not a Ruby application file.
for (const file of walk(repo)) {
  const rel = relative(repo, file);
  if (out[rel]) continue;
  if ([".ts", ".tsx", ".js", ".mjs", ".rb"].includes(extname(rel))) out[rel] = { weight: 0, component: "dropped" };
}
process.stdout.write(JSON.stringify(out, null, 1));

function walk(dir) {
  const res = [];
  for (const name of readdirSync(dir)) {
    if (/^(\.git|node_modules|tmp|vendor|public|log|gold_traces)$/.test(name)) continue;
    const p = join(dir, name);
    const st = statSync(p, { throwIfNoEntry: false });
    if (!st) continue;
    if (st.isDirectory()) res.push(...walk(p)); else res.push(p);
  }
  return res;
}
