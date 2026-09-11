#!/usr/bin/env python3
"""
Копия Photos.sqlite -> site/data/points.json для карты.

Формат колоночный (параллельные массивы, отсортированы по времени), чтобы
десятки тысяч точек весили мегабайты, а не десятки мегабайт GeoJSON:
  t         время снимка, Unix-секунды UTC
  o         смещение часового пояса снимка, минуты (местное время = t + o*60)
  lat, lon  координаты, 5 знаков (около метра)
  p         индекс в places: [name, city, country, code, state], code = ISO 3166-1 alpha-2, 0 = место неизвестно
  s         индекс в sources (группа источника)
  v         1 = видео
  a         автор в общей медиатеке iCloud: 1 = я, 2 = другой участник, 0 = нет записи
            (личная медиатека или общий альбом)

Запуск: uvx --from osxphotos python scripts/extract.py [--db PATH] [--out PATH]
"""
import argparse
import datetime
import json
import pathlib
import sqlite3
from collections import Counter

from photos_common import DEFAULT_DB, ROOT, SOURCE_GROUPS, asset_meta, junk_reason, log, open_db, place_of

COLUMNS = ("t", "o", "lat", "lon", "p", "s", "v", "a")


def authors_by_uuid(db_path):
    """uuid -> 1 (я) или 2 (другой участник). osxphotos автора не отдаёт, читаем копию базы напрямую."""
    try:
        conn = sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)
        rows = conn.execute("""
            SELECT a.ZUUID, MIN(CASE WHEN p.ZISCURRENTUSER = 1 THEN 1 ELSE 2 END)
            FROM ZASSET a
            JOIN ZASSETCONTRIBUTOR c ON c.Z3LIBRARYSCOPEASSETCONTRIBUTORS = a.Z_PK
            JOIN ZSHAREPARTICIPANT p ON p.Z_PK = c.ZPARTICIPANT
            GROUP BY a.ZUUID
        """).fetchall()
        conn.close()
    except sqlite3.Error as e:
        log(f"Авторов общей медиатеки прочитать не удалось ({e}), все снимки считаются своими")
        return {}
    return dict(rows)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--db")
    ap.add_argument("--out", default=str(ROOT / "site" / "data" / "points.json"))
    args = ap.parse_args()

    db = open_db(args.db)
    authors = authors_by_uuid(pathlib.Path(args.db).expanduser().resolve() if args.db else DEFAULT_DB)
    log(f"Авторы общей медиатеки: {dict(Counter(authors.values()))}")
    photos = db.photos(images=True, movies=True, intrash=False)
    log(f"Ассетов: {len(photos)}")

    places = {("", "", "", "", ""): 0}
    rows = []
    junk = Counter()
    no_coords = no_date = 0
    started = datetime.datetime.now()
    for i, p in enumerate(photos):
        if i and i % 20000 == 0:
            log(f"  {i} ({(datetime.datetime.now() - started).total_seconds():.0f}s)")
        lat, lon = p.location or (None, None)
        if lat is None or lon is None:
            no_coords += 1
            continue
        if p.date is None:
            no_date += 1
            continue
        reason = junk_reason(lat, lon)
        if reason:
            junk[reason] += 1
            continue
        offset = p.date.utcoffset()
        place = place_of(p) or ("", "", "", "", "")
        rows.append((
            int(p.date.timestamp()),
            int(round(offset.total_seconds() / 60)) if offset else 0,
            round(lat, 5),
            round(lon, 5),
            places.setdefault(place, len(places)),
            asset_meta(p)["group"],
            1 if p.ismovie else 0,
            authors.get(p.uuid, 0),
        ))
    rows.sort()

    data = {
        "version": 1,
        "sample": False,
        "generated": datetime.datetime.now().isoformat(timespec="seconds"),
        "stats": {"assets": len(photos), "points": len(rows), "noCoords": no_coords,
                  "noDate": no_date, "junk": dict(junk),
                  "authors": dict(Counter(row[7] for row in rows))},
        "sources": SOURCE_GROUPS,
        "places": [list(key) for key in places],
    }
    columns = list(zip(*rows)) if rows else [()] * len(COLUMNS)
    for key, column in zip(COLUMNS, columns):
        data[key] = list(column)

    out = pathlib.Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    tmp = out.with_suffix(".tmp")
    tmp.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    tmp.replace(out)
    log(f"{len(rows)} точек, {len(places) - 1} мест -> {out} ({out.stat().st_size / 2**20:.1f} MB)")


if __name__ == "__main__":
    main()
