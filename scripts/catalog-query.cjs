"use strict";

// Read-only metadata lookup against the Codex desktop thread catalog.
// Only identifiers, generated titles, timestamps, and asyncStatus are read.
// Message bodies, rollout files, auth data, cookies, and browser stores are
// never opened by this helper.

const fs = require("fs");
const { DatabaseSync } = require("node:sqlite");

const inputPath = process.argv[2];
const outputPath = process.argv[3];
if (!inputPath || !outputPath) {
  process.exit(2);
}

const query = JSON.parse(fs.readFileSync(inputPath, "utf8").replace(/^\uFEFF/, ""));
const db = new DatabaseSync(query.dbPath, { readOnly: true });
const base = "SELECT thread_id, display_title, source_created_at, source_updated_at, chatgpt_async_status, source_kind FROM local_thread_catalog WHERE source_kind = 'chatgpt'";

function mapRow(row) {
  return {
    id: row.thread_id,
    title: row.display_title || "",
    created: row.source_created_at,
    updated: row.source_updated_at,
    asyncStatus: row.chatgpt_async_status,
    sourceKind: row.source_kind,
  };
}

function normalizeTitle(value) {
  return String(value || "").replace(/\s+/g, " ").trim().toLowerCase();
}

const result = { now: Date.now() / 1000, byIds: {}, byTitle: [], localByTitle: [], recent: [] };
try {
  db.exec("PRAGMA busy_timeout = 1500");
  const ids = Array.isArray(query.ids) ? query.ids.filter((id) => typeof id === "string" && id) : [];
  if (ids.length) {
    const stmt = db.prepare(`${base} AND thread_id = ? LIMIT 1`);
    for (const id of ids) {
      const row = stmt.get(id);
      if (row) result.byIds[id] = mapRow(row);
    }
  }
  if (query.title) {
    const target = normalizeTitle(query.title);
    const rows = db.prepare(`${base} ORDER BY source_updated_at DESC LIMIT 300`).all();
    for (const row of rows) {
      if (normalizeTitle(row.display_title) === target) result.byTitle.push(mapRow(row));
      if (result.byTitle.length >= 5) break;
    }
    const localRows = db.prepare(
      "SELECT thread_id, display_title, source_created_at, source_updated_at, chatgpt_async_status, source_kind FROM local_thread_catalog WHERE source_kind <> 'chatgpt' ORDER BY source_updated_at DESC LIMIT 300"
    ).all();
    for (const row of localRows) {
      if (normalizeTitle(row.display_title) === target) result.localByTitle.push(mapRow(row));
      if (result.localByTitle.length >= 5) break;
    }
  }
  const limit = Number.isInteger(query.recentLimit) && query.recentLimit > 0
    ? Math.min(query.recentLimit, 50)
    : 0;
  if (limit) {
    result.recent = db.prepare(`${base} ORDER BY source_created_at DESC LIMIT ?`).all(limit).map(mapRow);
  }
} finally {
  db.close();
}

fs.writeFileSync(outputPath, JSON.stringify(result), "utf8");
