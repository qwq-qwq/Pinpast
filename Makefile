# Все цели работают только с копией базы в source/. Живая библиотека Photos не открывается.
PY_OSX := uvx --from osxphotos python
DB     ?= source/Photos.sqlite
PORT   ?= 8765

.PHONY: check recon recon-full extract countries sample serve

check:      # целостность копии базы, должно быть "ok"
	sqlite3 -readonly "$(DB)" "PRAGMA quick_check;"

recon:      # общие цифры, годы, мусорные координаты, дни с геоснимками
	$(PY_OSX) scripts/recon.py quick --db $(DB)

recon-full: # плюс источники, места, страны и города
	$(PY_OSX) scripts/recon.py full --db $(DB)

extract:    # копия базы -> site/data/points.json
	$(PY_OSX) scripts/extract.py --db $(DB)

countries:  # полигоны стран для скретч-карты (Natural Earth) -> site/vendor/countries.geojson
	python3 scripts/build_countries.py

sample:     # демо-данные вместо реальных, для проверки сайта
	python3 scripts/make_sample.py

serve:      # сайт на http://127.0.0.1:$(PORT), только локально
	python3 -m http.server $(PORT) --bind 127.0.0.1 --directory site
