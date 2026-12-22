#!/usr/bin/env python3
import csv
import os
import sqlite3
import sys
import tempfile
import urllib.request

ECDICT_URL = "https://raw.githubusercontent.com/skywind3000/ECDICT/master/ecdict.csv"

TAG_PRIORITY = [
    ("zk", "中考"),
    ("gk", "高考"),
    ("cet4", "CET-4"),
    ("cet6", "CET-6"),
    ("ky", "考研"),
    ("ielts", "IELTS"),
    ("toefl", "TOEFL"),
    ("gre", "GRE"),
]


def pick_primary_tag(raw_tag: str, collins: int) -> str:
    tokens = set(raw_tag.lower().split())
    for key, label in TAG_PRIORITY:
        if key in tokens:
            return label
    if collins >= 1:
        return f"★{collins}"
    return ""


def normalize_translation(raw_zh: str) -> str:
    if not raw_zh:
        return ""
    lines = []
    for line in raw_zh.replace("\\n", "\n").splitlines():
        s = line.strip()
        if s and not s.startswith("["):
            lines.append(s)
    return "\n".join(lines)


def build_sqlite(csv_path: str, out_path: str) -> int:
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    tmp_db = out_path + ".tmp"
    if os.path.exists(tmp_db):
        os.remove(tmp_db)

    conn = sqlite3.connect(tmp_db)
    cur = conn.cursor()
    cur.execute("PRAGMA journal_mode=OFF;")
    cur.execute("PRAGMA synchronous=OFF;")
    cur.execute(
        """
        CREATE TABLE vocab_dict (
            word TEXT PRIMARY KEY COLLATE NOCASE,
            phonetic TEXT,
            short_zh TEXT,
            full_zh TEXT,
            tags TEXT,
            collins INTEGER DEFAULT 0,
            exchange TEXT
        );
        """
    )

    batch = []
    count = 0
    seen = set()

    with open(csv_path, "r", encoding="utf-8", errors="ignore", newline="") as f:
        reader = csv.DictReader(f)
        for row in reader:
            word = (row.get("word") or "").strip()
            if not word or len(word) > 48:
                continue
            key = word.lower()
            if key in seen:
                continue

            full_zh = normalize_translation(row.get("translation") or "")
            exchange = (row.get("exchange") or "").strip()
            if not full_zh and not exchange:
                continue

            phonetic = (row.get("phonetic") or "").strip()
            if phonetic and not phonetic.startswith("/"):
                phonetic = f"/{phonetic}/"

            try:
                collins = int((row.get("collins") or "0").strip() or "0")
            except ValueError:
                collins = 0

            tag = pick_primary_tag(row.get("tag") or "", collins)
            short_zh = full_zh.splitlines()[0][:80] if full_zh else ""

            seen.add(key)
            batch.append((word, phonetic, short_zh, full_zh, tag, collins, exchange))
            count += 1

            if len(batch) >= 10000:
                cur.executemany(
                    "INSERT OR REPLACE INTO vocab_dict (word, phonetic, short_zh, full_zh, tags, collins, exchange) VALUES (?, ?, ?, ?, ?, ?, ?)",
                    batch,
                )
                batch.clear()

    if batch:
        cur.executemany(
            "INSERT OR REPLACE INTO vocab_dict (word, phonetic, short_zh, full_zh, tags, collins, exchange) VALUES (?, ?, ?, ?, ?, ?, ?)",
            batch,
        )

    conn.commit()
    cur.execute("VACUUM;")
    conn.close()
    os.replace(tmp_db, out_path)
    return count


def main() -> None:
    default_out = os.path.expanduser("~/Library/Application Support/Glossa/vocab_dict.sqlite")
    out_path = sys.argv[2] if len(sys.argv) >= 3 else default_out

    if len(sys.argv) >= 2 and os.path.exists(sys.argv[1]):
        csv_path = sys.argv[1]
        count = build_sqlite(csv_path, out_path)
    else:
        with tempfile.TemporaryDirectory() as tmpdir:
            csv_path = os.path.join(tmpdir, "ecdict.csv")
            print(f"Downloading ECDICT from {ECDICT_URL} ...")
            urllib.request.urlretrieve(ECDICT_URL, csv_path)
            count = build_sqlite(csv_path, out_path)

    size_mb = os.path.getsize(out_path) / (1024 * 1024)
    print(f"Imported {count} entries into {out_path} ({size_mb:.1f} MB)")


if __name__ == "__main__":
    main()
