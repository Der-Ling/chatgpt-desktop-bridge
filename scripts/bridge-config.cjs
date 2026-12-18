"use strict";
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

const root = path.resolve(__dirname, "..");
const launcher = path.join(root, "ChatGPT Desktop Bridge.cmd");
const configPath = path.join(root, "config.json");
const agentId = "custom-chatgpt-desktop-bridge-" +
  crypto.createHash("sha256").update(launcher.toLowerCase()).digest("hex").slice(0, 12);
const record = v => v !== null && typeof v === "object" && !Array.isArray(v);
function parse(text, name) {
  let value;
  try { value = JSON.parse(text.replace(/^\uFEFF/, "")); }
  catch { throw Error("Invalid UTF-8 JSON in " + name); }
  if (!record(value)) throw Error("Expected a JSON object in " + name);
  return value;
}
function load() {
  const config = parse(fs.readFileSync(configPath, "utf8"), "config.json");
  if (config.agentId !== agentId) throw Error("Expected agentId for this directory: " + agentId);
  return config;
}
function file(p) {
  return typeof p === "string" && path.isAbsolute(p) && !!fs.statSync(p, {throwIfNoEntry:false})?.isFile();
}
function validate(config) {
  if (!file(launcher)) throw Error("Missing Bridge launcher");
  if (!file(config.clawdPath) || path.basename(config.clawdPath).toLowerCase() !== "clawd on desk.exe")
    throw Error("Set clawdPath to the absolute path of Clawd on Desk.exe");
  if (typeof config.catalogDb !== "string" || !path.isAbsolute(config.catalogDb))
    throw Error("Expected an absolute catalogDb path");
  if (!file(config.catalogDb)) console.warn("Catalog unavailable. Title matching and local Codex filtering may be degraded.");
  const sup = config.supervisor ?? {};
  if (!record(sup)) throw Error("Invalid supervisor settings");
  for (const [obj, keys] of [
    [config, ["pollMilliseconds","backgroundPollSeconds","idlePollMilliseconds","waitPollMilliseconds","logMaxBytes","heartbeatSeconds"]],
    [sup, ["graceSeconds","staleSeconds","backoffMinSeconds","backoffMaxSeconds","startupWaitSeconds"]]
  ]) for (const k of keys) {
    if (k in obj && (!Number.isFinite(obj[k]) || obj[k] <= 0 || obj[k] > 2147483647))
      throw Error("Invalid positive number: " + k);
  }
  if ((sup.backoffMinSeconds ?? 2) > (sup.backoffMaxSeconds ?? 300))
    throw Error("Invalid supervisor backoff range");
}
module.exports = {root, launcher, configPath, agentId, record, parse, load, validate};
