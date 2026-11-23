#!/usr/bin/env node
// Drive the appmap MCP server (stdio) and call one tool. Usage:
//   node mcp_read.mjs <appmap-dir> <query-db> <tool> '<json args>'
//   node mcp_read.mjs <appmap-dir> <query-db> list-tools
import { spawn } from "node:child_process";

const [dir, db, tool, argJson] = process.argv.slice(2);
const proc = spawn("appmap", ["query", "mcp", "--appmap-dir", dir, "--query-db", db], {
  stdio: ["pipe", "pipe", "inherit"],
});

let buf = "";
const pending = new Map();
proc.stdout.on("data", (d) => {
  buf += d.toString();
  let idx;
  while ((idx = buf.indexOf("\n")) >= 0) {
    const line = buf.slice(0, idx).trim();
    buf = buf.slice(idx + 1);
    if (!line) continue;
    let msg;
    try { msg = JSON.parse(line); } catch { continue; }
    if (msg.id !== undefined && pending.has(msg.id)) {
      pending.get(msg.id)(msg);
      pending.delete(msg.id);
    }
  }
});

let nextId = 1;
function send(method, params) {
  const id = nextId++;
  return new Promise((resolve) => {
    pending.set(id, resolve);
    proc.stdin.write(JSON.stringify({ jsonrpc: "2.0", id, method, params }) + "\n");
  });
}

await send("initialize", {
  protocolVersion: "2024-11-05",
  capabilities: {},
  clientInfo: { name: "goldtrace-scan", version: "0" },
});
proc.stdin.write(JSON.stringify({ jsonrpc: "2.0", method: "notifications/initialized" }) + "\n");

let out;
if (tool === "list-tools") {
  out = await send("tools/list", {});
  for (const t of out.result.tools) console.log(`${t.name}: ${t.description?.split("\n")[0]}`);
  console.log(JSON.stringify(out.result.tools.map((t) => ({ name: t.name, schema: t.inputSchema })), null, 1));
} else {
  out = await send("tools/call", { name: tool, arguments: argJson ? JSON.parse(argJson) : {} });
  const content = out.result?.content ?? (out.error ? [{ text: JSON.stringify(out.error) }] : undefined);
  for (const c of content ?? []) console.log(c.text ?? JSON.stringify(c));
  if (!content) console.log(JSON.stringify(out, null, 1));
}
proc.kill();
