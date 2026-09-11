#!/usr/bin/env python3
"""
Обзор копии Photos.sqlite: общие цифры, годы, мусорные координаты, дни с геоснимками;
в режиме full ещё источники, места, страны и города. Только чтение.

Запуск: uvx --from osxphotos python scripts/recon.py [quick|full] [--limit N] [--db PATH]
"""
import argparse
import datetime
from collections import Counter

from photos_common import asset_meta, junk_reason, log, open_db, place_of


def rule(title=""):
    print("\n" + "=" * 78)
    if title:
        print(title)
        print("=" * 78)


def table(rows, headers):
    if not rows:
        print("  (пусто)")
        return
    widths = [len(str(h)) for h in headers]
    for row in rows:
        for i, cell in enumerate(row):
            widths[i] = max(widths[i], len(str(cell)))
    fmt = "  " + "  ".join(("{:<%d}" if i == 0 else "{:>%d}") % w for i, w in enumerate(widths))
    print(fmt.format(*headers))
    print("  " + "  ".join("-" * w for w in widths))
    for row in rows:
        print(fmt.format(*[str(c) for c in row]))


def pct(a, b):
    return f"{100.0 * a / b:.1f}%" if b else "-"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", nargs="?", default="quick", choices=["quick", "full"])
    ap.add_argument("--limit", type=int)
    ap.add_argument("--db")
    args = ap.parse_args()
    full = args.mode == "full"

    started = datetime.datetime.now()
    db = open_db(args.db)
    log(f"База прочитана за {(datetime.datetime.now() - started).total_seconds():.0f}s, версия схемы {db.db_version}")
    photos = db.photos(images=True, movies=True, intrash=False)
    trashed = len(db.photos(images=True, movies=True, intrash=True))
    if args.limit:
        photos = photos[: args.limit]

    total = movies = with_coords = 0
    junk = Counter()
    all_by_year, geo_by_year = Counter(), Counter()
    geo_days = {}
    flags = Counter()
    sources, sources_geo = Counter(), Counter()
    bundles, bundles_geo = Counter(), Counter()
    cameras, cameras_geo = Counter(), Counter()
    utis = Counter()
    place_names, cities, countries = Counter(), Counter(), Counter()
    geo_without_place = 0

    loop_started = datetime.datetime.now()
    for i, p in enumerate(photos):
        if i and i % 20000 == 0:
            log(f"  {i} ({(datetime.datetime.now() - loop_started).total_seconds():.0f}s)")
        total += 1
        movies += 1 if p.ismovie else 0
        year = p.date.year if p.date else 0
        all_by_year[year] += 1
        for flag in ("screenshot", "shared", "syndicated", "shared_library"):
            if getattr(p, flag, False):
                flags[flag] += 1

        lat, lon = p.location or (None, None)
        has_coords = lat is not None and lon is not None
        reason = junk_reason(lat, lon) if has_coords else None
        with_coords += 1 if has_coords else 0
        if reason:
            junk[reason] += 1
        good_geo = has_coords and not reason
        if good_geo:
            geo_by_year[year] += 1
            if p.date:
                geo_days.setdefault(year, set()).add(p.date.date())

        if not full:
            continue
        meta = asset_meta(p)
        camera = f"{meta['make'] or '(нет make)'} / {meta['model'] or '(нет model)'}"
        bundle = meta["bundle"] or "(нет)"
        sources[meta["label"]] += 1
        bundles[bundle] += 1
        cameras[camera] += 1
        utis[p.uti or "(нет)"] += 1
        if not good_geo:
            continue
        sources_geo[meta["label"]] += 1
        bundles_geo[bundle] += 1
        cameras_geo[camera] += 1
        place = place_of(p)
        if place is None:
            geo_without_place += 1
            continue
        name, city, country, _code, _state = place
        place_names[name or "(без имени места)"] += 1
        if country:
            countries[country] += 1
        if city:
            cities[f"{city} ({country})" if country else city] += 1

    log(f"Проход за {(datetime.datetime.now() - loop_started).total_seconds():.0f}s")

    n_junk = sum(junk.values())
    good = with_coords - n_junk
    rule("1. ОБЩИЕ ЦИФРЫ")
    table([
        ["Всего ассетов (без корзины)", total, "100%"],
        ["  фото", total - movies, pct(total - movies, total)],
        ["  видео", movies, pct(movies, total)],
        ["С координатами (любыми)", with_coords, pct(with_coords, total)],
        ["  пригодных", good, pct(good, total)],
        ["  мусорных", n_junk, pct(n_junk, total)],
        ["Без координат", total - with_coords, pct(total - with_coords, total)],
        ["В корзине (не учтены)", trashed, "-"],
    ], ["Метрика", "Кол-во", "Доля"])

    rule("2. ПО ГОДАМ (пригодные координаты) и 7. ДНИ С ГЕОСНИМКАМИ")
    rows = []
    for year in sorted(all_by_year):
        days = len(geo_days.get(year, ()))
        days_in_year = 366 if year % 4 == 0 else 365
        rows.append([year or "(нет даты)", all_by_year[year], geo_by_year[year],
                     pct(geo_by_year[year], all_by_year[year]), days,
                     pct(days, days_in_year) if year else "-"])
    table(rows, ["Год", "Всего", "С гео", "% с гео", "Дней с гео", "% дней года"])

    rule("4. МУСОРНЫЕ КООРДИНАТЫ")
    table([[k, v] for k, v in junk.most_common()] or [["нет", 0]], ["Тип", "Кол-во"])

    rule("ФЛАГИ")
    table([[k, flags[k]] for k in ("screenshot", "shared", "syndicated", "shared_library")], ["Флаг", "Кол-во"])

    if full:
        rule("3. ИСТОЧНИКИ")
        table([[k, v, pct(v, total), sources_geo[k], pct(sources_geo[k], v)] for k, v in sources.most_common(30)],
              ["Категория", "Всего", "% всех", "С гео", "% с гео"])
        rule("3b. BUNDLE ID ИМПОРТЁРА (топ-25)")
        table([[k, v, bundles_geo[k], pct(bundles_geo[k], v)] for k, v in bundles.most_common(25)],
              ["imported_by", "Всего", "С гео", "% с гео"])
        rule("3c. EXIF MAKE / MODEL (топ-25)")
        table([[k, v, cameras_geo[k], pct(cameras_geo[k], v)] for k, v in cameras.most_common(25)],
              ["make / model", "Всего", "С гео", "% с гео"])
        rule("3d. UTI (топ-15)")
        table([[k, v] for k, v in utis.most_common(15)], ["UTI", "Кол-во"])
        rule("5. ТОП-30 МЕСТ (reverse-geocoding Photos)")
        table([[k, v] for k, v in place_names.most_common(30)], ["place.name", "Снимков"])
        rule("5b. ТОП-30 ГОРОДОВ")
        table([[k, v] for k, v in cities.most_common(30)], ["Город", "Снимков"])
        rule("6. УНИКАЛЬНЫЕ СТРАНЫ И ГОРОДА")
        table([["Стран", len(countries)], ["Городов", len(cities)], ["Геоснимков без place", geo_without_place]],
              ["Метрика", "Кол-во"])
        rule("6b. СТРАНЫ")
        table([[k, v] for k, v in countries.most_common(40)], ["Страна", "Снимков"])

    print(f"\nРежим {args.mode}, лимит {args.limit or 'нет'}.")


if __name__ == "__main__":
    main()
