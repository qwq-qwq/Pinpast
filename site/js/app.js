// Сборка страницы: фильтры, панель периода, карта и шкала работают от одного состояния.
import {
  AUTHOR_OTHER, BANDS, SOURCE_LABELS, buildStays, buildTrips, dayAggregates, dayDate, dayWeights, fmt, formatDay,
  formatKm, formatRange, loadData, loadManual, makeMask, manualTrips, plural, summarize, timelineBins,
} from "./data.js";
import { createMap } from "./map.js";
import { createTimeline } from "./timeline.js";

const ROUTE_MAX_DAYS = 400;  // на более длинном периоде маршрут превращается в клубок
const TRIPS_SHOWN = 40;
const MIN_WEEK_SLOT = 5;     // уже этого по ширине недели шкала переходит на месяцы
const MAX_YEAR_BUTTONS = 8;  // больше лет: год выбирается списком, чтобы строка фильтров не переносилась
// 44 государства Европы по геосхеме ООН (M49): с Россией и Ватиканом, без Турции, Кипра и Закавказья.
// Списком, а не по континенту Natural Earth: там к Европе отнесены и зависимые территории
const EUROPE = new Set([
  "BY", "BG", "CZ", "HU", "MD", "PL", "RO", "RU", "SK", "UA",
  "DK", "EE", "FI", "IS", "IE", "LV", "LT", "NO", "SE", "GB",
  "AL", "AD", "BA", "HR", "GR", "VA", "IT", "MT", "ME", "MK", "PT", "SM", "RS", "SI", "ES",
  "AT", "BE", "FR", "DE", "LI", "LU", "MC", "NL", "CH",
]);
const MODES = ["points", "heat", "countries"];
const TABS = ["trips", "countries", "cities", "places"];
const $ = (id) => document.getElementById(id);
const yearStart = (y) => Math.floor(Date.UTC(y, 0, 1) / 864e5);
const yearOf = (d) => dayDate(d).getUTCFullYear();
const tripLength = (trip) => trip.endDay - trip.startDay + 1; // календарные дни, а не дни со снимками
const daysText = (n) => `${fmt.format(n)} ${plural(n, "день", "дня", "дней")}`;
const years = (item) => (yearOf(item.firstDay) === yearOf(item.lastDay) ? String(yearOf(item.firstDay)) : `${yearOf(item.firstDay)}-${yearOf(item.lastDay)}`);
const citiesText = (n) => (n ? `, ${fmt.format(n)} ${plural(n, "город", "города", "городов")}` : ""); // у Ватикана города нет
// «около 23 дней»: после «около» родительный падеж; один день без «около»
const aboutDays = (n) => (n === 1 ? "1 день" : `около ${fmt.format(n)} ${n % 10 === 1 && n % 100 !== 11 ? "дня" : "дней"}`);
const sameTrip = (a, b) => Boolean(a) && (a === b || (a.manual && b.manual && a.startDay === b.startDay && a.country === b.country));
const flag = (code) => (/^[A-Z]{2}$/.test(code) ? String.fromCodePoint(...[...code].map((c) => 0x1f1e6 + c.charCodeAt(0) - 65)) : "");

function recall(key, allowed, fallback) {
  try {
    const value = localStorage.getItem(`photomap.${key}`);
    return allowed.includes(value) ? value : fallback;
  } catch {
    return fallback;
  }
}
function remember(key, value) {
  try {
    localStorage.setItem(`photomap.${key}`, value);
  } catch {
    // хранилище недоступно (приватное окно): вид просто не запоминается
  }
}

const state = {
  ds: null, mineOnly: true, excluded: [], range: null, trip: null, mask: null, days: null, stays: [], trips: [],
  summary: null, countryMeta: new Map(), manual: { visits: [], notThere: [] }, visits: [], manualPlaces: [], mode: recall("mode", MODES, "points"), tab: recall("tab", TABS, "trips"),
};

const map = createMap($("map"), { onPointClick: showPoint, onCountryClick: showCountry, onManualClick: showManual });
const timeline = createTimeline({
  svg: $("tl-svg"), tip: $("tl-tip"), table: $("tl-table"), viewButton: $("tl-view"),
  onSelect: (range) => setRange(range, { fromTimeline: true }),
});

renderLegend();
setupTabs();
setupModes();
init();

async function init() {
  const countriesRequest = fetch("vendor/countries.geojson").then((r) => (r.ok ? r.json() : null)).catch(() => null);
  const manualRequest = loadManual("data/manual.json");
  try {
    state.ds = await loadData("data/points.json");
  } catch (err) {
    showEmpty(err);
    return;
  }
  if (!state.ds.n) { showEmpty(); return; }
  $("sample-note").hidden = !state.ds.raw.sample;
  state.mineOnly = $("mine-only").checked;
  $("mine-only").addEventListener("change", (e) => { state.mineOnly = e.target.checked; recompute(); });
  const countries = await countriesRequest;
  if (countries) {
    for (const feature of countries.features) state.countryMeta.set(feature.properties.code, feature.properties);
    map.setCountries(countries);
  } else {
    console.warn("PhotoMap: vendor/countries.geojson не загрузился, скретч-карта без полигонов (make countries)");
  }
  state.manual = await manualRequest;
  renderPresets();
  recompute();
  new ResizeObserver(renderTimeline).observe($("tl-svg"));
  map.ready.then(() => map.fitBounds(state.summary.bbox));
}

function recompute() {
  const ds = state.ds;
  const { mask, excluded, glitches } = makeMask(ds, { mineOnly: state.mineOnly, notThere: state.manual.notThere });
  state.mask = mask;
  state.excluded = excluded;
  if (glitches.length) console.info(`PhotoMap: скрыто ${excluded.length} точек в ${glitches.length} местах: сбои геометки и правила manual.json`, glitches);
  state.days = dayAggregates(ds, mask);
  map.setPoints(ds, dayWeights(ds, mask, state.days));
  state.stays = buildStays(ds, mask);
  state.trips = buildTrips(ds, mask, state.stays);
  state.trip = null;
  renderTimeline();
  update();
}

function renderTimeline() {
  const ds = state.ds;
  if (!ds) return;
  const weeks = (ds.lastDay - ds.firstDay) / 7 + 1;
  const unit = $("tl-svg").clientWidth / weeks >= MIN_WEEK_SLOT ? "week" : "month";
  timeline.render(timelineBins(ds, state.days, unit), unit, timelineBins(ds, state.days, "month"));
  timeline.setSelection(state.range);
}

function setRange(range, { fromTimeline = false, trip = null } = {}) {
  state.range = range;
  state.trip = trip;
  if (!fromTimeline) timeline.setSelection(range);
  update();
  map.fitBounds(trip ? trip.bbox : state.summary.bbox);
}

function update() {
  const ds = state.ds;
  const d0 = state.range ? state.range.d0 : ds.firstDay;
  const d1 = state.range ? state.range.d1 : ds.lastDay;
  state.visits = state.manual.visits.filter((v) => !state.range || (v.d1 >= d0 && v.d0 <= d1));
  state.summary = summarize(ds, state.mask, d0, d1, state.visits);
  state.manualPlaces = state.visits.flatMap((visit) => visit.places.map((place) => ({ ...place, visit })));
  map.setManual(state.manualPlaces);
  map.setFilter({ d0, d1, mineOnly: state.mineOnly, cameraIdx: ds.cameraIdx, exclude: state.excluded });
  map.setVisited(state.summary.countries.map((c) => c.code).filter(Boolean));
  map.setRoute(d1 - d0 <= ROUTE_MAX_DAYS ? routeStays(d0, d1) : []);
  renderPanel(state.summary, d0, d1);
  renderMapLegend();
  syncPresets();
}

// Стоянки периода. Если период начинается или заканчивается переездом, добавляется соседняя стоянка:
// видно, откуда приехал и куда уехал. Период посреди стоянки чужих поездок не подтягивает.
function routeStays(d0, d1) {
  const { stays } = state;
  const first = stays.findIndex((s) => s.endDay >= d0);
  if (first < 0 || stays[first].startDay > d1) return [];
  let last = first;
  while (last + 1 < stays.length && stays[last + 1].startDay <= d1) last++;
  const from = first > 0 && stays[first].startDay >= d0 ? first - 1 : first;
  const to = last + 1 < stays.length && stays[last].endDay <= d1 ? last + 1 : last;
  return stays.slice(from, to + 1);
}

function renderPanel(summary, d0, d1) {
  const counts = `${daysText(summary.days)} со снимками, ${fmt.format(summary.points)} ${plural(summary.points, "снимок", "снимка", "снимков")}`;
  const trip = state.trip;
  $("range-title").textContent = trip ? tripLabel(trip) : periodTitle(d0, d1);
  $("range-sub").textContent = trip?.manual ? manualMeta(trip)
    : !summary.points
      ? (state.visits.length ? "Снимков с координатами нет, есть поездки без снимков." : "В этом периоде нет снимков с координатами. Выберите другой период на шкале внизу.")
      : trip ? `${formatRange(trip.startDay, trip.endDay)}, ${counts}` : counts;
  const trips = [...state.trips.filter((t) => t.endDay >= d0 && t.startDay <= d1), ...manualTrips(state.ds, state.visits)]
    .sort((a, b) => a.startDay - b.startDay);
  renderStats([["Страны", summary.countries.length], ["Города", summary.cities.length], ["Поездки", trips.length]]);
  renderTrips(trips);
  renderCountries(summary.countries);
  renderCities(summary.cities);
  renderPlaces(summary.places);
}

function periodTitle(d0, d1) {
  const ds = state.ds;
  const y0 = yearOf(d0), y1 = yearOf(d1);
  if (!state.range) {
    const start = Math.min(y0, ...state.manual.visits.map((v) => v.year)); // поездки без снимков расширяют «все годы»
    return start === y1 ? String(y1) : `${start}-${y1}`;
  }
  const wholeYear = y0 === y1 && d0 <= Math.max(ds.firstDay, yearStart(y0)) && d1 >= Math.min(ds.lastDay, yearStart(y0 + 1) - 1);
  return wholeYear ? String(y0) : formatRange(d0, d1);
}

function tripLabel(trip) {
  if (trip.manual) return countryName({ code: trip.country });
  if (trip.countries.length >= 3) return trip.countries.join(", ");
  const rest = trip.countries.filter((c) => c !== trip.country);
  return [trip.city, trip.country, ...rest].filter(Boolean).join(", ") || "Место не определено";
}

const manualMeta = (trip) => [yearOf(trip.startDay), trip.places.join(", "), trip.days ? aboutDays(trip.days) : "", "без снимков"].filter(Boolean).join(", ");
const countryName = (item) => state.countryMeta.get(item.code)?.name_ru || item.name || item.country || item.code;

function make(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function swatch(band) {
  const s = make("span", "swatch");
  s.style.background = `var(--band-${band})`;
  return s;
}

function textItem(text) {
  const li = make("li");
  li.append(make("p", "empty-line", text));
  return li;
}

function listRow({ mark, name, value, meta, onClick }) {
  const button = make("button", "row");
  button.type = "button";
  const flagNode = make("span", "row-flag", mark);
  flagNode.setAttribute("aria-hidden", "true");
  button.append(flagNode, make("span", "row-name", name), make("span", "row-value", value), make("span", "row-meta", meta));
  button.addEventListener("click", onClick);
  const li = make("li");
  li.append(button);
  return li;
}

function renderStats(items) {
  $("stats").replaceChildren(...items.map(([label, value]) => {
    const div = make("div");
    div.append(make("dt", "", label), make("dd", "", fmt.format(value)));
    return div;
  }));
}

function renderTrips(trips) {
  const list = $("trips");
  list.parentElement.querySelector(".block-note")?.remove();
  if (!trips.length) {
    list.replaceChildren(textItem(`Поездок нет: все снимки периода в пределах ${BANDS[0].max} км от дома.`));
    return;
  }
  list.replaceChildren(...trips.slice(-TRIPS_SHOWN).reverse().map((trip) => {
    const button = make("button");
    button.type = "button";
    if (sameTrip(state.trip, trip)) button.setAttribute("aria-current", "true");
    button.append(
      swatch(trip.band),
      make("span", "trip-name", tripLabel(trip)),
      make("span", "trip-meta", trip.manual ? manualMeta(trip) : `${formatRange(trip.startDay, trip.endDay)}, ${daysText(tripLength(trip))}, до ${formatKm(trip.maxDist)}`),
    );
    button.addEventListener("click", () => setRange({ d0: trip.startDay, d1: trip.endDay }, { trip }));
    const li = make("li");
    li.append(button);
    return li;
  }));
  if (trips.length > TRIPS_SHOWN) {
    list.after(make("p", "block-note", `Показаны последние ${TRIPS_SHOWN} из ${fmt.format(trips.length)}. Сузьте период на шкале, чтобы увидеть остальные.`));
  }
}

// Скретч-карта: сколько из стран Европы «процарапано», остальные страны отдельной строкой, затем список по дням
function renderCountries(countries) {
  const known = countries.filter((c) => c.code);
  const inEurope = known.filter((c) => EUROPE.has(c.code)).length;
  const outside = known.length - inEurope;
  const summary = `${inEurope} из ${EUROPE.size} стран Европы`;
  const meter = make("div", "meter");
  meter.setAttribute("role", "img");
  meter.setAttribute("aria-label", summary);
  const fill = make("span", "meter-fill");
  fill.style.width = `${(inEurope / EUROPE.size) * 100}%`;
  meter.append(fill);
  const children = [make("p", "scratch-count", summary), meter];
  if (outside) children.push(make("p", "scratch-note", `и ещё ${outside} ${plural(outside, "страна", "страны", "стран")} за пределами Европы`));
  $("scratch").replaceChildren(...children);
  if (!countries.length) { $("countries").replaceChildren(textItem("Стран в этом периоде нет.")); return; }
  $("countries").replaceChildren(...countries.map((c) => listRow({
    mark: flag(c.code), name: countryName(c), value: c.days ? daysText(c.days) : "",
    meta: `${years(c)}${citiesText(c.cities)}${c.photos ? "" : ", без снимков"}`,
    onClick: () => map.fitBounds(c.bbox),
  })));
}

function renderCities(cities) {
  if (!cities.length) { $("cities").replaceChildren(textItem("Городов в этом периоде нет.")); return; }
  $("cities").replaceChildren(...cities.map((c) => listRow({
    mark: flag(c.code), name: c.name, value: c.days ? daysText(c.days) : "",
    meta: [countryName(c), years(c), c.note, c.photos ? "" : "без снимков"].filter(Boolean).join(", "),
    onClick: () => map.flyTo(c.lat, c.lon, 11),
  })));
}

function renderPlaces(places) {
  if (!places.length) { $("places").replaceChildren(textItem("Мест в этом периоде нет.")); return; }
  $("places").replaceChildren(...places.map((place) => {
    const button = make("button");
    button.type = "button";
    button.append(make("span", "place-name", place.name), make("span", "place-count", fmt.format(place.count)));
    button.addEventListener("click", () => map.flyTo(place.lat, place.lon, 13));
    const li = make("li");
    li.append(button);
    return li;
  }));
}

function setupTabs() {
  const tabs = [...document.querySelectorAll('[role="tab"]')];
  for (const tab of tabs) {
    tab.addEventListener("click", () => setTab(tab.dataset.tab));
    tab.addEventListener("keydown", (e) => {
      if (e.key !== "ArrowLeft" && e.key !== "ArrowRight") return;
      const next = tabs[(tabs.indexOf(tab) + (e.key === "ArrowRight" ? 1 : tabs.length - 1)) % tabs.length];
      setTab(next.dataset.tab);
      next.focus();
    });
  }
  setTab(state.tab);
}

function setTab(name) {
  state.tab = name;
  remember("tab", name);
  for (const tab of document.querySelectorAll('[role="tab"]')) {
    const selected = tab.dataset.tab === name;
    tab.setAttribute("aria-selected", String(selected));
    tab.tabIndex = selected ? 0 : -1;
    $(tab.getAttribute("aria-controls")).hidden = !selected;
  }
}

function setupModes() {
  for (const button of $("map-modes").querySelectorAll("button")) {
    button.addEventListener("click", () => setMode(button.dataset.mode, { fromUser: true }));
  }
  setMode(state.mode);
}

function setMode(mode, { fromUser = false } = {}) {
  state.mode = mode;
  remember("mode", mode);
  for (const button of $("map-modes").querySelectorAll("button")) button.setAttribute("aria-pressed", String(button.dataset.mode === mode));
  map.setMode(mode);
  if (fromUser && mode === "countries") setTab("countries");
  if (state.summary) renderMapLegend();
}

function renderMapLegend() {
  const legend = $("map-legend");
  legend.hidden = state.mode === "points"; // у точек легенда общая со шкалой времени
  if (state.mode === "heat") {
    legend.replaceChildren(make("span", "", "Мало дней"), make("span", "heat-bar"), make("span", "", "много"));
  } else if (state.mode === "countries") {
    const n = state.summary.countries.filter((c) => c.code).length;
    legend.replaceChildren(make("span", "swatch visited"), make("span", "", `${n} ${plural(n, "посещённая страна", "посещённые страны", "посещённых стран")}`));
  }
}

function renderPresets() {
  const ds = state.ds;
  const key = ({ d0, d1 }) => `${d0}:${d1}`;
  const first = yearOf(ds.firstDay), last = yearOf(ds.lastDay);
  const allYears = new Set(state.manual.visits.map((v) => v.year)); // годы поездок без снимков тоже выбираются
  for (let y = first; y <= last; y++) allYears.add(y);
  const yearItems = [...allYears].sort((a, b) => b - a).map((y) => ({
    label: String(y),
    range: {
      d0: y >= first ? Math.max(ds.firstDay, yearStart(y)) : yearStart(y),
      d1: y <= last ? Math.min(ds.lastDay, yearStart(y + 1) - 1) : yearStart(y + 1) - 1,
    },
  }));
  const button = (label, range) => {
    const b = make("button", "", label);
    b.type = "button";
    b.dataset.range = range ? key(range) : "";
    b.addEventListener("click", () => setRange(range));
    return b;
  };
  if (yearItems.length <= MAX_YEAR_BUTTONS) {
    $("presets").replaceChildren(button("Все годы", null), ...yearItems.reverse().map((y) => button(y.label, y.range)));
    return;
  }
  const select = make("select");
  select.setAttribute("aria-label", "Год");
  select.append(new Option("Год", ""), ...yearItems.map((y) => new Option(y.label, key(y.range))));
  select.addEventListener("change", () => {
    const [d0, d1] = select.value.split(":").map(Number);
    setRange(select.value ? { d0, d1 } : null);
  });
  $("presets").replaceChildren(button("Все годы", null), select);
}

function syncPresets() {
  const current = state.trip ? "-" : state.range ? `${state.range.d0}:${state.range.d1}` : "";
  for (const el of $("presets").children) {
    if (el.tagName === "SELECT") el.value = [...el.options].some((o) => o.value === current) ? current : "";
    else el.setAttribute("aria-pressed", String(el.dataset.range === current));
  }
}

function renderLegend() {
  $("legend").replaceChildren(...BANDS.map((band, b) => {
    const li = make("li");
    li.append(swatch(b), make("span", "", band.label), make("span", "range-km", band.range));
    return li;
  }));
}

function showPoint(i, lngLat) {
  const ds = state.ds;
  const local = new Date((ds.t[i] + ds.raw.o[i] * 60) * 1000);
  const time = `${String(local.getUTCHours()).padStart(2, "0")}:${String(local.getUTCMinutes()).padStart(2, "0")}`;
  const [name, city, country] = ds.places[ds.place[i]];
  const source = SOURCE_LABELS[ds.sources[ds.src[i]]] || SOURCE_LABELS.other;
  const content = make("div");
  content.append(
    make("div", "pop-when", `${formatDay(ds.day[i])}, ${time}`),
    make("div", "", name || [city, country].filter(Boolean).join(", ") || "Место не определено"),
    make("div", "pop-line", `${source}${ds.video[i] ? ", видео" : ""}${ds.author[i] === AUTHOR_OTHER ? ", добавил другой участник медиатеки" : ""}, ${formatKm(ds.dist[i])} от дома`),
  );
  map.showPopup(lngLat, content);
}

function showCountry(code, lngLat) {
  const c = state.summary.countries.find((item) => item.code === code);
  if (!c) return;
  const content = make("div");
  content.append(
    make("div", "pop-when", `${flag(code)} ${countryName(c)}`),
    make("div", "", c.photos ? `${daysText(c.days)} со снимками${citiesText(c.cities)}` : `без снимков${c.days ? `, ${aboutDays(c.days)}` : ""}${citiesText(c.cities)}`),
    make("div", "pop-line", c.firstDay === c.lastDay ? formatDay(c.firstDay) : `${formatDay(c.firstDay)} - ${formatDay(c.lastDay)}`),
  );
  map.showPopup(lngLat, content);
}

function showManual(k, lngLat) {
  const place = state.manualPlaces[k];
  if (!place) return;
  const content = make("div");
  content.append(
    make("div", "pop-when", place.name),
    make("div", "", `${flag(place.visit.code)} ${countryName({ code: place.visit.code })}, ${place.visit.year}`),
    make("div", "pop-line", [place.days ? aboutDays(place.days) : "", place.note, "без снимков"].filter(Boolean).join(", ")),
  );
  map.showPopup(lngLat, content);
}

function showEmpty(err) {
  $("empty").hidden = false;
  $("range-title").textContent = "Нет данных";
  $("range-sub").textContent = err && err.code !== "missing"
    ? `Не удалось прочитать data/points.json: ${err.message}`
    : "Файл data/points.json не найден.";
  if (err && err.code !== "missing") console.error(err);
}
