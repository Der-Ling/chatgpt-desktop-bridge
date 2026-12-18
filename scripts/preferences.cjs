"use strict";
const fs = require("node:fs");
const path = require("node:path");
const os = require("node:os");
const crypto = require("node:crypto");
const {root, launcher, agentId, record, parse, load, validate} = require("./bridge-config.cjs");

// Clawd 1.7.0 keeps the first 32 distinct, usable custom applications in file order.
// Only inspect other records. Never sanitize, reorder or evict them when saving.
const capacity = 32;
function text(value) {
  return typeof value === "string" ? value.replaceAll("\0","").trim() : "";
}
function applicationSlot(app) {
  if (!record(app)) return null;
  const key = text(app.id).slice(0,80);
  if (!/^custom-[a-z0-9-]+-[a-f0-9]{12}$/.test(key)) return null;
  return ["name","processName","sourcePath","executablePath"].every(field => text(app[field])) ? key : null;
}
function requireSlot(apps) {
  const occupied = new Set();
  for (const app of apps) {
    const key = applicationSlot(app);
    if (!key) continue;
    if (key === agentId) return; // A visible registration already owns this slot.
    occupied.add(key);
    if (occupied.size === capacity) {
      throw Error("Clawd custom applications limit reached (32/32). Free a slot in Clawd, exit Clawd and retry. Preferences unchanged.");
    }
  }
}

function update(remove) {
  const config = load();
  // Allow removal even when the target application has already been uninstalled.
  if (!remove) validate(config);
  const appData = process.env.APPDATA || path.join(os.homedir(),"AppData","Roaming");
  if (!path.isAbsolute(appData)) throw Error("Invalid APPDATA path");
  const file = path.join(appData, "clawd-on-desk", "clawd-prefs.json");
  const before = fs.readFileSync(file);
  const prefs = parse(before.toString("utf8"), "Clawd preferences");
  if (("customApplications" in prefs && !Array.isArray(prefs.customApplications)) ||
      ("agents" in prefs && !record(prefs.agents))) throw Error("Unsupported preferences format");
  const apps = prefs.customApplications ?? [];
  const gates = prefs.agents ?? {};
  const matches = apps.filter(a => text(a?.id) === agentId);
  const existing = matches[0];
  if (matches.length > 1 || (existing && (existing.id !== agentId || typeof existing.executablePath !== "string" ||
      path.normalize(existing.executablePath).toLowerCase() !== launcher.toLowerCase())) ||
      (agentId in gates && !record(gates[agentId]))) throw Error("Agent ownership or format mismatch");
  if (remove) {
    if (!existing && agentId in gates) throw Error("Cannot verify orphan agent ownership");
    if (!existing) return console.log("Agent already absent.");
    prefs.customApplications = apps.filter(a => a !== existing);
    delete gates[agentId];
  } else {
    if (!existing && agentId in gates) throw Error("Cannot verify orphan agent ownership");
    requireSlot(apps);
    const application = {id:agentId, name:"ChatGPT Desktop Bridge", sourcePath:root,
      executablePath:launcher, processName:path.basename(launcher), category:"code"};
    if (existing) Object.assign(existing, application);
    else apps.push(application);
    gates[agentId] = {integrationInstalled:false, enabled:true, permissionsEnabled:false,
      notificationHookEnabled:true, ...gates[agentId]};
    prefs.customApplications = apps;
    prefs.agents = gates;
  }
  const dir = path.join(root,"backup");
  fs.mkdirSync(dir,{recursive:true});
  const stamp = new Date().toISOString().replace(/[:.]/g,"-") + "-" + crypto.randomUUID();
  const backup = path.join(dir,"clawd-prefs-"+stamp+".json");
  fs.writeFileSync(backup,before,{flag:"wx"});
  if (!remove) fs.writeFileSync(path.join(dir,"clawd-prefs.latest-backup.json"),before);
  const tmp = file+"."+stamp+".tmp";
  try {
    fs.writeFileSync(tmp,JSON.stringify(prefs,null,2)+"\n",{flag:"wx"});
    if (!fs.readFileSync(file).equals(before)) throw Error("Clawd preferences changed during update");
    fs.renameSync(tmp,file);
  } finally { fs.rmSync(tmp,{force:true}); }
  console.log(JSON.stringify({ok:true, agentId, backupPath:backup, removed:remove}));
}
module.exports = remove => {
  try { update(remove); }
  catch (error) { console.error(error.message); process.exitCode=1; }
};
