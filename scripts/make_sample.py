#!/usr/bin/env python3
"""Демо-данные в формате extract.py, чтобы проверять сайт без реальной базы. Помечены sample=true."""
import datetime
import json
import pathlib
import random

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "site" / "data" / "points.json"
SOURCES = ["camera", "messenger", "airdrop", "shared", "screenshot", "other"]

# город, страна, ISO-код, lat, lon, смещение пояса в минутах
HOME = ("Берлин", "Германия", "DE", 52.5200, 13.4050, 120)
TRIPS = [
    ("2023-05-12", 4, "Гамбург", "Германия", "DE", 53.5511, 9.9937, 120),
    ("2023-08-03", 9, "Барселона", "Испания", "ES", 41.3874, 2.1686, 120),
    ("2024-02-17", 5, "Краков", "Польша", "PL", 50.0647, 19.9450, 60),
    ("2024-07-20", 12, "Тбилиси", "Грузия", "GE", 41.7151, 44.8271, 240),
    ("2024-10-05", 3, "Вена", "Австрия", "AT", 48.2082, 16.3738, 120),
    ("2025-04-11", 7, "Лиссабон", "Португалия", "PT", 38.7223, -9.1393, 60),
    ("2025-09-01", 10, "Стамбул", "Турция", "TR", 41.0082, 28.9784, 180),
    ("2026-06-14", 6, "Прага", "Чехия", "CZ", 50.0755, 14.4378, 120),
]
DISTRICTS = ["Центр", "Старый город", "Набережная", "Парк", "Вокзал"]


def main():
    rng = random.Random(42)
    trip_days = {}
    for first, length, *where in TRIPS:
        day0 = datetime.date.fromisoformat(first)
        for k in range(length):
            trip_days[day0 + datetime.timedelta(days=k)] = tuple(where)

    places = {("", "", "", ""): 0}
    rows = []
    day, end = datetime.date(2023, 1, 1), datetime.date(2026, 9, 10)
    while day <= end:
        city, country, code, clat, clon, tz = trip_days.get(day, HOME)
        if day in trip_days:
            count = rng.randint(8, 45)
        else:
            count = rng.randint(1, 12) if rng.random() < 0.35 else 0
        lat, lon = clat + rng.gauss(0, 0.02), clon + rng.gauss(0, 0.03)
        minute = rng.randint(8 * 60, 11 * 60)
        for _ in range(count):
            lat += rng.gauss(0, 0.004)
            lon += rng.gauss(0, 0.006)
            minute = min(minute + rng.randint(2, 50), 23 * 60 + 59)
            local = datetime.datetime.combine(day, datetime.time(minute // 60, minute % 60))
            utc = (local - datetime.timedelta(minutes=tz)).replace(tzinfo=datetime.timezone.utc)
            place = (f"{rng.choice(DISTRICTS)}, {city}", city, country, code)
            rows.append((
                int(utc.timestamp()), tz, round(lat, 5), round(lon, 5),
                places.setdefault(place, len(places)),
                rng.choices(range(len(SOURCES)), weights=[85, 5, 2, 5, 1, 2])[0],
                1 if rng.random() < 0.06 else 0,
                1,
            ))
        day += datetime.timedelta(days=1)
    rows.sort()

    data = {
        "version": 1,
        "sample": True,
        "generated": datetime.datetime.now().isoformat(timespec="seconds"),
        "stats": {"assets": int(len(rows) * 1.6), "points": len(rows), "noCoords": int(len(rows) * 0.6),
                  "noDate": 0, "junk": {"ровно (0, 0)": 3}},
        "sources": SOURCES,
        "places": [list(key) for key in places],
    }
    for key, column in zip(("t", "o", "lat", "lon", "p", "s", "v", "a"), zip(*rows)):
        data[key] = list(column)
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(data, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(f"Демо: {len(rows)} точек, {len(places) - 1} мест -> {OUT}")


if __name__ == "__main__":
    main()
