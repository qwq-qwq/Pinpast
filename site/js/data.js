// Данные карты: загрузка points.json и всё, что из него выводится
// (дом по годам, расстояние от дома, дни, стоянки, поездки, столбцы шкалы).

export const BANDS = [
  { label: "дома", range: "до 30 км", max: 30 },
  { label: "регион", range: "30-300 км", max: 300 },
  { label: "рядом", range: "300-1500 км", max: 1500 },
  { label: "далеко", range: "от 1500 км", max: Infinity },
];
export const AWAY_KM = BANDS[0].max;
export const SOURCE_LABELS = {
  camera: "Своя камера", messenger: "Мессенджер", airdrop: "AirDrop",
  shared: "Общий альбом", screenshot: "Скриншот", other: "Прочее",
};
export const AUTHOR_OTHER = 2; // снимок добавил другой участник общей медиатеки iCloud
export const fmt = new Intl.NumberFormat("ru-RU");

const DAY = 86400;
const STAY_KM = 25;       // точки ближе этого к центру стоянки считаются одной стоянкой
const HOME_CELL = 20;     // сетка поиска дома: 1/20 градуса, около 5 км
const MIN_HOME_DAYS = 15; // год, где в лучшей клетке меньше дней, берёт общий дом
const MIN_TRIP_POINTS = 3;
const OUTING_KM = 100;    // выезд без ночёвки ближе этого не поездка, а прогулка
const MAX_KMH = 900;      // быстрее между снимками не перемещаются: это сбой геометки или чужое фото
const GLITCH_KM = 300;    // короткие переезды не проверяются: там скорость легко исказить часами камеры
const GLITCH_MAX_POINTS = 150; // сбоем считается только короткая стоянка: длинную серию снимков GPS не выдумывает
const TZ_MISMATCH_H = 4.5; // пояс снимка и долгота расходятся сильнее: геометка не с этого устройства
const MONTHS_GEN = ["янв", "фев", "мар", "апр", "мая", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"];
const MONTHS_NOM = ["янв", "фев", "мар", "апр", "май", "июн", "июл", "авг", "сен", "окт", "ноя", "дек"];
const dayOf = (iso) => Math.floor(Date.parse(`${iso}T00:00:00Z`) / (DAY * 1000));

export async function loadData(url) {
  const res = await fetch(url, { cache: "no-store" });
  if (!res.ok) {
    const err = new Error(`${url}: HTTP ${res.status}`);
    err.code = res.status === 404 ? "missing" : "http";
    throw err;
  }
  return prepare(await res.json());
}

// Поездки без снимков и места, где вас не было: site/data/manual.json, правится руками
export async function loadManual(url) {
  const empty = { visits: [], notThere: [] };
  let raw;
  try {
    const res = await fetch(url, { cache: "no-store" });
    if (!res.ok) return empty;
    raw = await res.json();
  } catch (err) {
    console.warn(`PhotoMap: ${url} не прочитан`, err);
    return empty;
  }
  const visits = (raw.visits || []).map((v) => {
    const d0 = dayOf(v.from || `${v.year}-01-01`);
    const d1 = dayOf(v.to || `${v.year}-12-31`);
    const places = (v.places || []).map((place) => ({ name: place.name, lat: place.lat, lon: place.lon, days: place.days || 0, note: place.note || "" }));
    const placeDays = places.reduce((sum, place) => sum + place.days, 0);
    // дни поездки целиком важнее суммы по местам: однодневные выезды входят в общий срок
    return { code: v.country, year: dayDate(d0).getUTCFullYear(), d0, d1, places, days: v.days || placeDays };
  });
  const notThere = (raw.notThere || []).map((rule) => ({
    code: rule.country, region: (rule.region || "").toLowerCase(), note: rule.note || "",
    fromDay: rule.from ? dayOf(rule.from) : -Infinity, toDay: rule.to ? dayOf(rule.to) : Infinity,
  }));
  return { visits, notThere };
}

function prepare(raw) {
  const n = raw.t.length;
  const t = Float64Array.from(raw.t);
  const lat = Float64Array.from(raw.lat);
  const lon = Float64Array.from(raw.lon);
  const day = new Int32Array(n);
  const year = new Int16Array(n);
  let firstDay = Infinity, lastDay = -Infinity, cachedDay = NaN, cachedYear = 0;
  for (let i = 0; i < n; i++) {
    day[i] = Math.floor((raw.t[i] + raw.o[i] * 60) / DAY);
    if (day[i] !== cachedDay) { cachedDay = day[i]; cachedYear = dayDate(day[i]).getUTCFullYear(); }
    year[i] = cachedYear;
    if (day[i] < firstDay) firstDay = day[i];
    if (day[i] > lastDay) lastDay = day[i];
  }
  const { homes, overall: homeOverall } = findHomes(n, lat, lon, day, year);
  const dist = new Float32Array(n);
  const band = new Uint8Array(n);
  for (let i = 0; i < n; i++) {
    const home = homes.get(year[i]);
    dist[i] = haversine(home.lat, home.lon, lat[i], lon[i]);
    band[i] = bandOf(dist[i]);
  }
  return {
    raw, n, t, day, year, lat, lon, dist, band, homes, homeOverall, homeCountry: homeCountryOf(raw, band),
    place: Int32Array.from(raw.p), src: Uint8Array.from(raw.s), video: Uint8Array.from(raw.v),
    author: raw.a ? Uint8Array.from(raw.a) : new Uint8Array(n), offset: Int16Array.from(raw.o),
    places: raw.places, placeLabels: raw.places.map(placeLabel),
    sources: raw.sources, cameraIdx: raw.sources.indexOf("camera"),
    firstDay: n ? firstDay : 0, lastDay: n ? lastDay : 0,
  };
}

// Страна дома: чаще всего встречается у снимков в полосе «дома»
function homeCountryOf(raw, band) {
  const counts = new Map();
  for (let i = 0; i < band.length; i++) {
    const country = band[i] === 0 && raw.places[raw.p[i]][2];
    if (country) counts.set(country, (counts.get(country) || 0) + 1);
  }
  let best = "", bestCount = 0;
  for (const [country, c] of counts) if (c > bestCount) { best = country; bestCount = c; }
  return best;
}

// Короткое имя места: первая часть полного имени от Photos плюс город (или страна, если это сам город)
export function placeLabel([name, city, country]) {
  const first = (name || "").split(", ")[0];
  if (!first) return [city, country].filter(Boolean).join(", ");
  return first === city || !city ? [first, country].filter(Boolean).join(", ") : `${first}, ${city}`;
}

// Дом года: клетка сетки с наибольшим числом разных дней со снимками
function findHomes(n, lat, lon, day, year) {
  const perYear = new Map();
  const all = new Map();
  const bump = (cells, key, i) => {
    let c = cells.get(key);
    if (!c) { c = { days: 0, lastDay: NaN, sumLat: 0, sumLon: 0, count: 0 }; cells.set(key, c); }
    if (c.lastDay !== day[i]) { c.days++; c.lastDay = day[i]; }
    c.sumLat += lat[i]; c.sumLon += lon[i]; c.count++;
  };
  for (let i = 0; i < n; i++) {
    const key = Math.round(lat[i] * HOME_CELL) * 10000 + Math.round(lon[i] * HOME_CELL);
    if (!perYear.has(year[i])) perYear.set(year[i], new Map());
    bump(perYear.get(year[i]), key, i);
    bump(all, key, i);
  }
  const best = (cells) => {
    let top = null;
    for (const c of cells.values()) if (!top || c.days > top.days) top = c;
    return top && { lat: top.sumLat / top.count, lon: top.sumLon / top.count, days: top.days };
  };
  const overall = best(all);
  const homes = new Map();
  for (const [y, cells] of perYear) {
    const home = best(cells);
    homes.set(y, home.days >= MIN_HOME_DAYS ? home : { ...overall, fallback: true });
  }
  return { homes, overall };
}

export function haversine(lat1, lon1, lat2, lon2) {
  const r = Math.PI / 180;
  const a = Math.sin(((lat2 - lat1) * r) / 2) ** 2
    + Math.cos(lat1 * r) * Math.cos(lat2 * r) * Math.sin(((lon2 - lon1) * r) / 2) ** 2;
  return 12742 * Math.asin(Math.min(1, Math.sqrt(a)));
}

export function bandOf(km) {
  for (let b = 0; b < BANDS.length; b++) if (km < BANDS[b].max) return b;
  return BANDS.length - 1;
}

// Маска точек: свои снимки (своя камера, не чужой автор) минус сбои геометки двух видов:
// пояс снимка противоречит долготе, или короткая стоянка, куда нельзя было успеть. Из двух концов
// невозможного переезда убирается более далёкая от дома; повторяем, пока находятся (GPS скачет туда-обратно).
export function makeMask(ds, { mineOnly, notThere = [] }) {
  const mask = new Uint8Array(ds.n);
  for (let i = 0; i < ds.n; i++) {
    mask[i] = !mineOnly || (ds.src[i] === ds.cameraIdx && ds.author[i] !== AUTHOR_OTHER) ? 1 : 0;
  }
  const excluded = [], glitches = [];
  const noteGlitch = (i, points, km, reason = "") => {
    const [, city, country] = ds.places[ds.place[i]];
    glitches.push({ date: formatDay(ds.day[i]), points, place: [city, country].filter(Boolean).join(", "), km: Math.round(km), reason });
  };
  // Где вас точно не было (manual.json): геометка там считается сбоем
  for (const rule of notThere) {
    let ruleDay = null;
    for (let i = 0; i < ds.n; i++) {
      if (!mask[i] || ds.day[i] < rule.fromDay || ds.day[i] > rule.toDay) continue;
      const [, , , code = "", state = ""] = ds.places[ds.place[i]];
      if (code !== rule.code || !state.toLowerCase().includes(rule.region)) continue;
      mask[i] = 0;
      excluded.push(i);
      if (ds.day[i] === ruleDay) { glitches[glitches.length - 1].points++; continue; }
      noteGlitch(i, 1, ds.dist[i], rule.note);
      ruleDay = ds.day[i];
    }
  }
  // iPhone ставит пояс по месту съёмки: пояс, далёкий от долготы, выдаёт чужую геометку.
  // Нулевой пояс не проверяется: так пишут камеры, которые пояса не знают.
  let lastDay = null; // один день = одна запись: Photos называет те же точки то городом, то районом
  for (let i = 0; i < ds.n; i++) {
    if (!mask[i] || !ds.offset[i] || Math.abs(ds.offset[i] / 60 - ds.lon[i] / 15) <= TZ_MISMATCH_H) continue;
    mask[i] = 0;
    excluded.push(i);
    if (ds.day[i] === lastDay) { glitches[glitches.length - 1].points++; continue; }
    noteGlitch(i, 1, ds.dist[i]);
    lastDay = ds.day[i];
  }
  for (let pass = 0; pass < 10; pass++) {
    const stays = buildStays(ds, mask);
    let removed = 0;
    for (let k = 1; k < stays.length; k++) {
      const a = stays[k - 1], b = stays[k];
      if (a.removed || b.removed) continue;
      const km = haversine(a.lat, a.lon, b.lat, b.lon);
      if (km <= GLITCH_KM || km / Math.max((b.startT - a.endT) / 3600, 1 / 60) <= MAX_KMH) continue;
      const short = [a, b].filter((s) => s.n <= GLITCH_MAX_POINTS && s.endT - s.startT < DAY);
      if (!short.length) continue;
      const bad = short.reduce((x, y) => (y.dist > x.dist ? y : x));
      bad.removed = true;
      removed++;
      for (let i = bad.i0; i <= bad.i1; i++) if (mask[i]) { mask[i] = 0; excluded.push(i); }
      noteGlitch(bad.i0, bad.n, bad.dist);
    }
    if (!removed) break;
  }
  return { mask, excluded, glitches };
}

// День -> { band: самая дальняя полоса за день, photos }
export function dayAggregates(ds, mask) {
  const days = new Map();
  for (let i = 0; i < ds.n; i++) {
    if (!mask[i]) continue;
    const d = days.get(ds.day[i]);
    if (d) { d.photos++; if (ds.band[i] > d.band) d.band = ds.band[i]; }
    else days.set(ds.day[i], { band: ds.band[i], photos: 1 });
  }
  return days;
}

// Вес точки для тепловой карты: каждый день со снимками весит 1, сколько бы кадров в нём ни было
export function dayWeights(ds, mask, days) {
  const weights = new Float32Array(ds.n);
  for (let i = 0; i < ds.n; i++) if (mask[i]) weights[i] = 1 / days.get(ds.day[i]).photos;
  return weights;
}

export function timelineBins(ds, days, unit) {
  const bins = [];
  let bin = null;
  for (let d = ds.firstDay; d <= ds.lastDay; d++) {
    const key = unit === "week" ? Math.floor((d + 3) / 7) : monthKeyOf(d);
    if (!bin || bin.key !== key) {
      bin = { key, startDay: d, endDay: d, days: [0, 0, 0, 0], photos: 0 };
      bins.push(bin);
    }
    bin.endDay = d;
    const agg = days.get(d);
    if (agg) { bin.days[agg.band]++; bin.photos += agg.photos; }
  }
  return bins;
}

export function summarize(ds, mask, d0, d1, visits = []) {
  let points = 0;
  const daySet = new Set(), byPlace = new Map(), byCountry = new Map(), byCity = new Map();
  const lats = [], lons = [];
  const bump = (map, key, i, create) => {
    let c = map.get(key);
    if (!c) {
      c = { days: new Set(), photos: 0, firstDay: ds.day[i], lastDay: ds.day[i], sumLat: 0, sumLon: 0, ...create() };
      map.set(key, c);
    }
    c.days.add(ds.day[i]);
    c.photos++;
    c.firstDay = Math.min(c.firstDay, ds.day[i]);
    c.lastDay = Math.max(c.lastDay, ds.day[i]);
    c.sumLat += ds.lat[i];
    c.sumLon += ds.lon[i];
    return c;
  };
  for (let i = 0; i < ds.n; i++) {
    const d = ds.day[i];
    if (!mask[i] || d < d0 || d > d1) continue;
    points++;
    daySet.add(d);
    const [, city, country, code = ""] = ds.places[ds.place[i]];
    const countryKey = code || country;
    if (countryKey) {
      const c = bump(byCountry, countryKey, i, () => ({ code, name: country, cityNames: new Set(), lats: [], lons: [] }));
      c.lats.push(ds.lat[i]);
      c.lons.push(ds.lon[i]);
      if (city) {
        c.cityNames.add(city);
        bump(byCity, `${city}|${countryKey}`, i, () => ({ name: city, code, country }));
      }
    }
    const label = ds.place[i] ? ds.placeLabels[ds.place[i]] : "";
    if (label) bump(byPlace, label, i, () => ({ name: label }));
    lats.push(ds.lat[i]);
    lons.push(ds.lon[i]);
  }
  // Поездки без снимков (уже отобранные по периоду): дни из manual.json, снимков нет
  const entry = (map, key, v, create) => {
    if (!map.has(key)) map.set(key, { days: new Set(), photos: 0, firstDay: v.d0, lastDay: v.d1, sumLat: 0, sumLon: 0, ...create() });
    const c = map.get(key);
    c.manual = true;
    c.firstDay = Math.min(c.firstDay, v.d0);
    c.lastDay = Math.max(c.lastDay, v.d1);
    return c;
  };
  for (const v of visits) {
    const country = entry(byCountry, v.code, v, () => ({ code: v.code, name: v.code, cityNames: new Set(), lats: [], lons: [] }));
    country.manualDays = (country.manualDays || 0) + v.days;
    for (const place of v.places) {
      country.cityNames.add(place.name);
      country.lats.push(place.lat);
      country.lons.push(place.lon);
      const city = entry(byCity, `${place.name}|${v.code}`, v, () => ({ name: place.name, code: v.code, country: v.code, note: place.note }));
      city.manualDays = (city.manualDays || 0) + place.days;
      city.manualLat = place.lat;
      city.manualLon = place.lon;
    }
  }
  // Страны и города по дням со снимками: так видно, где провёл время, а не где много снимал
  const finish = (map, by) => [...map.values()]
    .map(({ days, sumLat, sumLon, manualDays = 0, manualLat, manualLon, ...c }) => ({
      ...c, days: days.size + manualDays, manual: Boolean(c.manual),
      lat: c.photos ? sumLat / c.photos : manualLat, lon: c.photos ? sumLon / c.photos : manualLon,
    }))
    .sort((a, b) => b[by] - a[by] || b.photos - a.photos);
  return {
    points, days: daySet.size,
    countries: finish(byCountry, "days").map(({ cityNames, lats: la, lons: lo, ...c }) => ({ ...c, cities: cityNames.size, bbox: robustBox(la, lo) })),
    cities: finish(byCity, "days"),
    places: finish(byPlace, "photos").slice(0, 10).map((c) => ({ name: c.name, count: c.photos, lat: c.lat, lon: c.lon })),
    bbox: points ? robustBox(lats, lons) : null,
  };
}

// Рамка для подгонки карты без крайних 0.5% точек: одинокий дальний снимок не сжимает всё остальное
function robustBox(lats, lons) {
  const trim = lats.length > 200 ? Math.floor(lats.length * 0.005) : 0;
  const range = (values) => { const v = Float64Array.from(values).sort(); return [v[trim], v[v.length - 1 - trim]]; };
  const [south, north] = range(lats), [west, east] = range(lons);
  return [west, south, east, north];
}

// Стоянки: подряд идущие снимки в пределах STAY_KM от бегущего центра
export function buildStays(ds, mask) {
  const stays = [];
  let s = null;
  for (let i = 0; i < ds.n; i++) {
    if (!mask[i]) continue;
    if (s && haversine(s.lat, s.lon, ds.lat[i], ds.lon[i]) <= STAY_KM) {
      s.n++;
      s.lat += (ds.lat[i] - s.lat) / s.n;
      s.lon += (ds.lon[i] - s.lon) / s.n;
      s.i1 = i; s.endT = ds.t[i]; s.endDay = Math.max(s.endDay, ds.day[i]);
      continue;
    }
    if (s) stays.push(finishStay(ds, s));
    s = { i0: i, i1: i, n: 1, lat: ds.lat[i], lon: ds.lon[i], startT: ds.t[i], endT: ds.t[i], startDay: ds.day[i], endDay: ds.day[i] };
  }
  if (s) stays.push(finishStay(ds, s));
  return stays;
}

function finishStay(ds, s) {
  const home = ds.homes.get(ds.year[s.i0]);
  s.dist = haversine(home.lat, home.lon, s.lat, s.lon);
  s.band = bandOf(s.dist);
  return s;
}

// Поездка: непрерывная цепочка стоянок дальше AWAY_KM от дома своего года
export function buildTrips(ds, mask, stays) {
  const trips = [];
  let run = [];
  const flush = () => {
    if (run.length) {
      const trip = summarizeTrip(ds, mask, run);
      const overnight = trip.endDay > trip.startDay;
      if (trip.points >= MIN_TRIP_POINTS && (overnight || trip.maxDist >= OUTING_KM)) trips.push(trip);
    }
    run = [];
  };
  for (const s of stays) {
    if (s.dist >= AWAY_KM) run.push(s);
    else flush();
  }
  flush();
  return trips;
}

// Поездки без снимков в форме поездок для списка: границы года (или from/to), дни из manual.json
export function manualTrips(ds, visits) {
  return visits.map((v) => {
    const home = ds.homes.get(v.year) || ds.homeOverall;
    const maxDist = Math.max(0, ...v.places.map((place) => haversine(home.lat, home.lon, place.lat, place.lon)));
    return {
      manual: true, startDay: v.d0, endDay: v.d1, days: v.days, places: v.places.map((place) => place.name),
      city: "", country: v.code, countries: [v.code], maxDist, band: bandOf(maxDist),
      bbox: robustBox(v.places.map((place) => place.lat), v.places.map((place) => place.lon)),
    };
  });
}

function summarizeTrip(ds, mask, run) {
  const first = run[0], last = run[run.length - 1];
  const cityCount = new Map(), countryCount = new Map(), daySet = new Set();
  let points = 0, maxDist = 0, minLat = 90, maxLat = -90, minLon = 180, maxLon = -180;
  for (let i = first.i0; i <= last.i1; i++) {
    if (!mask[i]) continue;
    points++;
    daySet.add(ds.day[i]);
    const [, city, country] = ds.places[ds.place[i]];
    if (city) cityCount.set(`${city}|${country}`, (cityCount.get(`${city}|${country}`) || 0) + 1);
    if (country) countryCount.set(country, (countryCount.get(country) || 0) + 1);
    maxDist = Math.max(maxDist, ds.dist[i]);
    minLat = Math.min(minLat, ds.lat[i]); maxLat = Math.max(maxLat, ds.lat[i]);
    minLon = Math.min(minLon, ds.lon[i]); maxLon = Math.max(maxLon, ds.lon[i]);
  }
  const ranked = (m) => [...m].sort((a, b) => b[1] - a[1]).map(([k]) => k);
  const all = ranked(countryCount);
  const abroad = all.filter((c) => c !== ds.homeCountry);
  const countries = abroad.length ? abroad : all; // заграничная поездка не перечисляет страну дома
  const [city = "", country = countries[0] || ""] =
    (ranked(cityCount).find((k) => countries.includes(k.split("|")[1])) || "").split("|");
  return {
    startDay: Math.min(...run.map((s) => s.startDay)), endDay: Math.max(...run.map((s) => s.endDay)),
    points, days: daySet.size, maxDist, band: bandOf(maxDist),
    city, country, countries,
    bbox: [minLon, minLat, maxLon, maxLat],
  };
}

export function dayDate(d) { return new Date(d * DAY * 1000); }
export function monthKeyOf(d) { const dt = dayDate(d); return dt.getUTCFullYear() * 12 + dt.getUTCMonth(); }
export function monthShort(key) { return MONTHS_NOM[key % 12]; }
export function monthName(key) { return `${MONTHS_NOM[key % 12]} ${Math.floor(key / 12)}`; }

export function formatDay(d, withYear = true) {
  const dt = dayDate(d);
  const s = `${dt.getUTCDate()} ${MONTHS_GEN[dt.getUTCMonth()]}`;
  return withYear ? `${s} ${dt.getUTCFullYear()}` : s;
}

export function formatRange(d0, d1) {
  if (d0 === d1) return formatDay(d0);
  const a = dayDate(d0), b = dayDate(d1);
  if (a.getUTCFullYear() !== b.getUTCFullYear()) return `${formatDay(d0)} - ${formatDay(d1)}`;
  if (a.getUTCMonth() !== b.getUTCMonth()) return `${formatDay(d0, false)} - ${formatDay(d1)}`;
  return `${a.getUTCDate()}-${formatDay(d1)}`;
}

export function formatKm(km) {
  return `${km < 10 ? km.toFixed(1).replace(".", ",") : fmt.format(Math.round(km))} км`;
}

export function plural(n, one, few, many) {
  const m10 = n % 10, m100 = n % 100;
  if (m10 === 1 && m100 !== 11) return one;
  if (m10 >= 2 && m10 <= 4 && (m100 < 12 || m100 > 14)) return few;
  return many;
}
