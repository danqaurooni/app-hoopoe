// The test bench's stand-in for Zotero behind its Debug Bridge plugin: runs the JavaScript posted to
// /debug-bridge/execute (read from stdin, a function body that returns a string) against a `Zotero` object made
// over zotero.sqlite, with the parts of Zotero's API Hoopoe's scripts use. Tags really change the database.
//     node bench/fake_zotero.mjs ~/Zotero/zotero.sqlite < script.js
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";

const db = new DatabaseSync(process.argv[2]);
const NON_REGULAR = new Set(["attachment", "note", "annotation"]);

class Item {
  constructor(row) {
    Object.assign(this, { id: row.itemID, key: row.key, libraryID: row.libraryID, itemType: row.typeName });
    this.deleted = !!db.prepare("SELECT 1 FROM deletedItems WHERE itemID = ?").get(this.id);
    const a = db.prepare("SELECT parentItemID, linkMode, contentType FROM itemAttachments WHERE itemID = ?").get(this.id);
    this.parentItemID = a ? a.parentItemID : (db.prepare("SELECT parentItemID FROM itemNotes WHERE itemID = ?").get(this.id) || {}).parentItemID || null;
    this.attachmentLinkMode = a ? a.linkMode : undefined;
    this.attachmentContentType = a ? (a.contentType || "") : undefined;
    this._tags = db.prepare("SELECT t.name FROM itemTags it JOIN tags t USING (tagID) WHERE it.itemID = ?").all(this.id).map(r => r.name);
    this._dirty = false;
  }
  isRegularItem() { return !NON_REGULAR.has(this.itemType); }
  isAttachment() { return this.itemType === "attachment"; }
  isNote() { return this.itemType === "note"; }
  getField(name) {
    const r = db.prepare("SELECT v.value FROM itemData d JOIN fields f USING (fieldID) JOIN itemDataValues v USING (valueID) WHERE d.itemID = ? AND f.fieldName = ?").get(this.id, name);
    if (!r && !db.prepare("SELECT 1 FROM fields WHERE fieldName = ?").get(name)) throw new Error(`'${name}' is not a valid field`);
    return r ? r.value : "";
  }
  getTags() { return this._tags.map(tag => ({ tag })); }
  hasTag(t) { return this._tags.includes(t); }
  addTag(t) { if (!this._tags.includes(t)) { this._tags.push(t); this._dirty = true; } return true; }
  removeTag(t) { const n = this._tags.length; this._tags = this._tags.filter(x => x !== t); this._dirty ||= n !== this._tags.length; return n !== this._tags.length; }
  async save() {
    if (!this._dirty) return false;
    db.prepare("DELETE FROM itemTags WHERE itemID = ?").run(this.id);
    for (const t of this._tags) {
      let r = db.prepare("SELECT tagID FROM tags WHERE name = ?").get(t);
      if (!r) { db.prepare("INSERT INTO tags (name) VALUES (?)").run(t); r = db.prepare("SELECT tagID FROM tags WHERE name = ?").get(t); }
      db.prepare("INSERT INTO itemTags (itemID, tagID, type) VALUES (?, ?, 0)").run(this.id, r.tagID);
    }
    this._dirty = false; return true;
  }
  saveTx() { return this.save(); }
}

const SEL = "SELECT i.itemID, i.key, i.libraryID, t.typeName FROM items i JOIN itemTypes t USING (itemTypeID)";
const cache = new Map();
const wrap = row => { if (!row) return false; if (!cache.has(row.itemID)) cache.set(row.itemID, new Item(row)); return cache.get(row.itemID); };

class Search {
  constructor({ libraryID } = {}) { this.libraryID = libraryID; this.conds = []; }
  addCondition(field, op, value) { this.conds.push([field, op, value]); }
  async search() {
    let ids = db.prepare("SELECT itemID FROM items WHERE libraryID = ?").all(this.libraryID ?? 1).map(r => r.itemID);
    for (const [f, op, v] of this.conds) {
      if (f !== "tag" || op !== "is") throw new Error(`bench: search condition ${f} ${op} not supported`);
      const has = new Set(db.prepare("SELECT it.itemID FROM itemTags it JOIN tags t USING (tagID) WHERE t.name = ?").all(v).map(r => r.itemID));
      ids = ids.filter(i => has.has(i));
    }
    return ids;
  }
}

globalThis.Zotero = {
  Libraries: { userLibraryID: 1 },
  Attachments: { LINK_MODE_IMPORTED_FILE: 0, LINK_MODE_IMPORTED_URL: 1, LINK_MODE_LINKED_FILE: 2, LINK_MODE_LINKED_URL: 3 },
  Items: {
    async getAll(lib, onlyTopLevel = false, includeDeleted = false) {
      return db.prepare(SEL + " WHERE i.libraryID = ?").all(lib).map(wrap)
        .filter(it => (!onlyTopLevel || !it.parentItemID) && (includeDeleted || !it.deleted));
    },
    get(ids) { return Array.isArray(ids) ? ids.map(i => wrap(db.prepare(SEL + " WHERE i.itemID = ?").get(i))) : wrap(db.prepare(SEL + " WHERE i.itemID = ?").get(ids)); },
    getByLibraryAndKey(lib, key) { return wrap(db.prepare(SEL + " WHERE i.libraryID = ? AND i.key = ?").get(lib, key)); },
    async getByLibraryAndKeyAsync(lib, key) { return this.getByLibraryAndKey(lib, key); },
  },
  Search,
  DB: {
    async executeTransaction(fn) { db.exec("BEGIN"); try { const r = await fn(); db.exec("COMMIT"); return r; } catch (e) { db.exec("ROLLBACK"); throw e; } },
    async queryAsync(sql, params = []) { return db.prepare(sql).all(...[].concat(params)); },
    async valueQueryAsync(sql, params = []) { const r = db.prepare(sql).get(...[].concat(params)); return r ? Object.values(r)[0] : false; },
    async columnQueryAsync(sql, params = []) { return db.prepare(sql).all(...[].concat(params)).map(r => Object.values(r)[0]); },
  },
};

const body = readFileSync(0, "utf8");
const AsyncFunction = Object.getPrototypeOf(async function () {}).constructor;
try {
  const out = await new AsyncFunction(body)();
  process.stdout.write(typeof out === "string" ? out : JSON.stringify(out));
} catch (e) {
  process.stderr.write(`${e.name}: ${e.message}\n`); process.exit(1);
}
