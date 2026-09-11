#!/usr/bin/env python3
"""
Полигоны стран для скретч-карты: Natural Earth 1:50m (общественное достояние) -> site/vendor/countries.geojson.
Оставляет код ISO 3166-1 alpha-2, названия, континент и цвет политической карты (MAPCOLOR7: 1-7, соседи разного цвета); координаты округляются до 3 знаков (около 100 м).

Запуск: python3 scripts/build_countries.py [--src путь или URL]
"""
import argparse
import json
import pathlib
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
URL = "https://cdn.jsdelivr.net/gh/nvkelso/natural-earth-vector@master/geojson/ne_50m_admin_0_countries.geojson"
OUT = ROOT / "site" / "vendor" / "countries.geojson"
# В NAME_RU у Natural Earth устаревшие формы; показываем официальные названия
NAME_RU_OVERRIDES = {"BY": "Беларусь", "MD": "Молдова"}


def rounded(coords):
    if isinstance(coords[0], (int, float)):
        return [round(coords[0], 3), round(coords[1], 3)]
    return [rounded(c) for c in coords]


def country_code(props):
    # У Франции и Норвегии в ISO_A2 стоит -99 из-за заморских территорий, правильный код в ISO_A2_EH
    for key in ("ISO_A2_EH", "ISO_A2"):
        if props.get(key) not in (None, "", "-99"):
            return props[key]
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default=URL)
    args = ap.parse_args()
    if args.src.startswith("http"):
        with urllib.request.urlopen(args.src, timeout=120) as response:
            data = json.load(response)
    else:
        data = json.loads(pathlib.Path(args.src).read_text(encoding="utf-8"))

    features = []
    for feature in data["features"]:
        props = feature["properties"]
        code = country_code(props)
        if not code:
            continue
        features.append({
            "type": "Feature",
            "properties": {"code": code, "name": props["NAME"], "name_ru": NAME_RU_OVERRIDES.get(code) or props.get("NAME_RU") or props["NAME"],
                           "continent": props["CONTINENT"], "color": props.get("MAPCOLOR7") or 1},
            "geometry": {"type": feature["geometry"]["type"], "coordinates": rounded(feature["geometry"]["coordinates"])},
        })
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps({"type": "FeatureCollection", "features": features}, ensure_ascii=False,
                              separators=(",", ":")), encoding="utf-8")
    print(f"{len(features)} стран -> {OUT} ({OUT.stat().st_size / 2**20:.1f} MB)")


if __name__ == "__main__":
    main()
