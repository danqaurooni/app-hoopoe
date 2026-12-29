"""Adds N records with no files to the bench's library (its Corpus doesn't need them), to try the library's search and
the @ list at a real library's size.      python bench/big_library.py [N]      (HOME: the bench's home)"""
import random, sqlite3, string, sys
from pathlib import Path

N = int(sys.argv[1]) if len(sys.argv) > 1 else 6000
rng = random.Random(5)
con = sqlite3.connect(Path.home() / "Zotero" / "zotero.sqlite", timeout=30)
one = lambda q, *a: con.execute(q, a).fetchone()[0]   # noqa: E731
fid = {n: one("SELECT fieldID FROM fields WHERE fieldName=?", n) for n in ("title", "date")}
kinds = [one("SELECT itemTypeID FROM itemTypes WHERE typeName=?", t) for t in ("book", "journalArticle")]
item, val, who, tag = (one(f"SELECT max({c}) FROM {t}") or 0 for c, t in
                       (("itemID", "items"), ("valueID", "itemDataValues"), ("creatorID", "creators"), ("tagID", "tags")))
W = ("human machine history culture theory practice thought the of and in on design hunger humanities huge method notes face honor "
     "work social science laboratory practice images orthography churches though rhuthmos behaviour archive").split()
L = "Hu Hughes Hutchins Hume Hui Huang Chu Shum Latour Star Bowker Suchman Haraway Ingold Goffman Qi Cheng Foucault".split()
PERSIAN = "تاریخ علم در ایران و جهان معاصر"
vals, people = {}, {}


def value(v):
    global val
    if v not in vals:
        got = con.execute("SELECT valueID FROM itemDataValues WHERE value=?", (v,)).fetchone()
        if got:
            vals[v] = got[0]
        else:
            val += 1; vals[v] = val
            con.execute("INSERT INTO itemDataValues (valueID, value) VALUES (?, ?)", (val, v))
    return vals[v]


con.execute("INSERT OR IGNORE INTO tags (tagID, name) VALUES (?, 'large_tag')", (tag + 1,))   # one with many works
for n in range(N):
    item += 1
    key = "".join(rng.choice(string.ascii_uppercase.replace("O", "") + "23456789") for _ in range(8))
    con.execute("INSERT INTO items (itemID, itemTypeID, dateAdded, dateModified, clientDateModified, libraryID, key, version, synced) "
                "VALUES (?, ?, '2024-01-01', '2024-01-01', '2024-01-01', 1, ?, 1, 1)", (item, rng.choice(kinds), key))
    title = PERSIAN + f" {n}" if n % 97 == 0 else " ".join(rng.choice(W) for _ in range(rng.choice((3, 6, 12, 40)))).capitalize()
    for f, v in (("title", title), ("date", str(rng.randint(1900, 2026)))):
        con.execute("INSERT INTO itemData (itemID, fieldID, valueID) VALUES (?, ?, ?)", (item, fid[f], value(v)))
    if n % 34 == 0:
        con.execute("INSERT INTO itemTags (itemID, tagID, type) VALUES (?, ?, 0)", (item, tag + 1))
    for i, last in enumerate(rng.sample(L, rng.choice((1, 1, 2, 5)))):
        if last not in people:
            who += 1; people[last] = who
            con.execute("INSERT INTO creators (creatorID, firstName, lastName, fieldMode) VALUES (?, 'Ana', ?, 0)", (who, last))
        con.execute("INSERT INTO itemCreators (itemID, creatorID, creatorTypeID, orderIndex) VALUES (?, ?, 1, ?)", (item, people[last], i))
con.commit()
print(f"{N} records added")
