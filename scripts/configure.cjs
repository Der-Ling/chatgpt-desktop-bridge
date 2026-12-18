"use strict";
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const cfg = require("./bridge-config.cjs");

function main(args) {
  if (args.length !== 1 || !args[0]) throw Error('Usage: node scripts/configure.cjs "path to Clawd on Desk.exe" | --check');
  if (args[0] === "--check") {
    cfg.validate(cfg.load());
    console.log("Bridge configuration verified.");
    return;
  }
  if (fs.existsSync(cfg.configPath)) throw Error("config.json exists. Use --check or edit it manually.");
  const data = cfg.parse(fs.readFileSync(path.join(cfg.root,"config.example.json"),"utf8"),"configuration template");
  data.agentId = cfg.agentId;
  data.clawdPath = path.resolve(args[0]);
  data.catalogDb = path.join(os.homedir(),".codex","sqlite","codex.db");
  cfg.validate(data);
  fs.writeFileSync(cfg.configPath, JSON.stringify(data,null,2)+"\n", {flag:"wx"});
  console.log("Created config.json for this directory.");
}
try { main(process.argv.slice(2)); }
catch (error) { console.error(error.message); process.exitCode = 1; }
