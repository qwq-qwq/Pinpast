// Карта: MapLibre с подложкой CARTO. Три вида: точки по расстоянию от дома, тепловая карта дней,
// скретч-карта стран. Поверх любого вида маршрут между стоянками.
import { AUTHOR_OTHER, haversine } from "./data.js";

const STYLES = {
  light: "https://basemaps.cartocdn.com/gl/positron-gl-style/style.json",
  dark: "https://basemaps.cartocdn.com/gl/dark-matter-gl-style/style.json",
};
const ARC_KM = 300;   // перелёты длиннее рисуются дугой большого круга
const HIT_PX = 12;    // точку можно попасть, промахнувшись на столько пикселей
// Прозрачность оранжевого (--heat) на ступенях плотности. Проверено validate_palette.js --ordinal поверх
// обеих подложек: светлота монотонна, шаги >= 0.06. Нижняя ступень намеренно почти сливается с подложкой:
// шкала последовательная, «около нуля» должно уходить в фон.
const HEAT_STOPS = [[0.05, 0.2], [0.3, 0.44], [0.6, 0.68], [1, 0.92]];
const COUNTRY_LAYERS = ["countries-foil", "countries-visited", "countries-outline"];
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
const darkScheme = matchMedia("(prefers-color-scheme: dark)");

const cssVar = (name) => getComputedStyle(document.documentElement).getPropertyValue(name).trim();
const collection = (features = []) => ({ type: "FeatureCollection", features });

function rgba(hex, alpha) {
  const [r, g, b] = [1, 3, 5].map((k) => parseInt(hex.slice(k, k + 2), 16));
  return `rgba(${r}, ${g}, ${b}, ${alpha})`;
}

function currentTheme() {
  const forced = document.documentElement.dataset.theme;
  if (forced === "light" || forced === "dark") return forced;
  return darkScheme.matches ? "dark" : "light";
}

function unwrap(lon, prev) {
  while (lon - prev > 180) lon -= 360;
  while (lon - prev < -180) lon += 360;
  return lon;
}

function greatCircle(a, b, steps = 48) {
  const r = Math.PI / 180;
  const p1 = a.lat * r, l1 = a.lon * r, p2 = b.lat * r, l2 = b.lon * r;
  const d = 2 * Math.asin(Math.sqrt(Math.sin((p2 - p1) / 2) ** 2 + Math.cos(p1) * Math.cos(p2) * Math.sin((l2 - l1) / 2) ** 2));
  const out = [];
  let prev = a.lon;
  for (let k = 0; k <= steps; k++) {
    const f = k / steps;
    const A = Math.sin((1 - f) * d) / Math.sin(d), B = Math.sin(f * d) / Math.sin(d);
    const x = A * Math.cos(p1) * Math.cos(l1) + B * Math.cos(p2) * Math.cos(l2);
    const y = A * Math.cos(p1) * Math.sin(l1) + B * Math.cos(p2) * Math.sin(l2);
    const z = A * Math.sin(p1) + B * Math.sin(p2);
    prev = unwrap(Math.atan2(y, x) / r, prev);
    out.push([prev, Math.atan2(z, Math.hypot(x, y)) / r]);
  }
  return out;
}

function segment(a, b) {
  if (haversine(a.lat, a.lon, b.lat, b.lon) > ARC_KM) return greatCircle(a, b);
  return [[a.lon, a.lat], [unwrap(b.lon, a.lon), b.lat]];
}

export function createMap(container, { onPointClick, onCountryClick, onManualClick }) {
  let theme = currentTheme();
  let points = collection(), route = collection(), stays = collection(), countries = collection(), manual = collection();
  let filter = null, popup = null, mode = "points", visited = [];

  const map = new maplibregl.Map({
    container, style: STYLES[theme], center: [15, 45], zoom: 2.5,
    attributionControl: { compact: true }, dragRotate: false, pitchWithRotate: false,
  });
  map.addControl(new maplibregl.NavigationControl({ showCompass: false }), "top-right");
  map.touchZoomRotate.disableRotation();
  const ready = new Promise((resolve) => map.once("load", resolve));

  const show = (id, on) => map.setLayoutProperty(id, "visibility", on ? "visible" : "none");
  function applyMode() {
    if (!map.getLayer("points")) return;
    show("heat", mode === "heat");
    show("points", mode !== "countries");
    map.setLayerZoomRange("points", mode === "heat" ? 12 : 0, 24); // в тепловой точки проявляются при приближении
    for (const id of COUNTRY_LAYERS) show(id, mode === "countries");
    show("manual", mode !== "heat"); // тепловая строится по дням со снимками, места без снимков в неё не входят
  }
  function applyFilters() {
    if (!map.getLayer("points")) return;
    if (filter) {
      map.setFilter("points", filter);
      map.setFilter("heat", filter);
    }
    const isVisited = ["in", ["get", "code"], ["literal", visited]];
    map.setFilter("countries-visited", isVisited);
    map.setFilter("countries-outline", isVisited);
    map.setFilter("countries-foil", ["!", isVisited]);
  }

  // Слои пересоздаются на каждой смене стиля (светлая / тёмная подложка)
  map.on("style.load", () => {
    const band = (b) => cssVar(`--band-${b}`);
    const ring = cssVar("--map-bg"), ink = cssVar("--route"), heat = cssVar("--heat");
    const labels = map.getStyle().layers.find((l) => l.type === "symbol")?.id; // страны под подписями подложки
    map.addSource("points", { type: "geojson", data: points });
    map.addSource("route", { type: "geojson", data: route });
    map.addSource("stays", { type: "geojson", data: stays });
    map.addSource("countries", { type: "geojson", data: countries, attribution: "Natural Earth" });
    map.addSource("manual", { type: "geojson", data: manual });
    map.addLayer({ id: "countries-foil", type: "fill", source: "countries", paint: { "fill-color": cssVar("--foil") } }, labels);
    // Посещённые страны в цветах политической карты: индекс MAPCOLOR7 из Natural Earth, у соседей он всегда разный
    const political = ["match", ["get", "color"], ...[1, 2, 3, 4, 5, 6].flatMap((k) => [k, cssVar(`--pol-${k}`)]), cssVar("--pol-7")];
    map.addLayer({ id: "countries-visited", type: "fill", source: "countries", paint: { "fill-color": political, "fill-opacity": 0.9 } }, labels);
    map.addLayer({ id: "countries-outline", type: "line", source: "countries", paint: { "line-color": cssVar("--pol-line"), "line-width": 0.8 } }, labels);
    map.addLayer({
      id: "heat", type: "heatmap", source: "points",
      paint: {
        "heatmap-weight": ["get", "w"],
        "heatmap-intensity": ["interpolate", ["linear"], ["zoom"], 2, 1.5, 9, 3, 14, 5],
        "heatmap-radius": ["interpolate", ["linear"], ["zoom"], 2, 8, 9, 20, 14, 32],
        "heatmap-color": ["interpolate", ["linear"], ["heatmap-density"], 0, rgba(heat, 0), ...HEAT_STOPS.flatMap(([d, a]) => [d, rgba(heat, a)])],
        "heatmap-opacity": ["interpolate", ["linear"], ["zoom"], 11, 1, 13, 0.3],
      },
    });
    map.addLayer({
      id: "points", type: "circle", source: "points",
      layout: { "circle-sort-key": ["get", "b"] },
      paint: {
        "circle-color": ["match", ["get", "b"], 0, band(0), 1, band(1), 2, band(2), band(3)],
        "circle-radius": ["interpolate", ["linear"], ["zoom"], 2, 2.5, 8, 3.5, 14, 5],
        "circle-opacity": 0.85,
        "circle-stroke-color": ring,
        "circle-stroke-width": ["interpolate", ["linear"], ["zoom"], 9, 0, 12, 2],
      },
    });
    map.addLayer({
      id: "route", type: "line", source: "route",
      layout: { "line-join": "round", "line-cap": "round" },
      paint: { "line-color": ink, "line-width": 2 },
    });
    map.addLayer({
      id: "stays", type: "circle", source: "stays",
      paint: { "circle-radius": 4, "circle-color": ink, "circle-stroke-color": ring, "circle-stroke-width": 2 },
    });
    map.addLayer({ // места без снимков: полое кольцо, чтобы не путать с точками снимков
      id: "manual", type: "circle", source: "manual",
      paint: { "circle-radius": 5, "circle-color": ring, "circle-stroke-color": ink, "circle-stroke-width": 2 },
    });
    applyFilters();
    applyMode();
  });

  darkScheme.addEventListener("change", () => {
    const next = currentTheme();
    if (next === theme) return;
    theme = next;
    map.setStyle(STYLES[theme], { diff: false });
  });

  const nearestPoint = ({ x, y }) => {
    const hits = map.queryRenderedFeatures([[x - HIT_PX, y - HIT_PX], [x + HIT_PX, y + HIT_PX]], { layers: ["points"] });
    let best = null, bestD = Infinity;
    for (const f of hits) {
      const p = map.project(f.geometry.coordinates);
      const d = (p.x - x) ** 2 + (p.y - y) ** 2;
      if (d < bestD) { bestD = d; best = f; }
    }
    return best;
  };
  const countryAt = (point) => map.queryRenderedFeatures(point, { layers: ["countries-visited"] })[0];
  const manualAt = ({ x, y }) => map.queryRenderedFeatures([[x - HIT_PX, y - HIT_PX], [x + HIT_PX, y + HIT_PX]], { layers: ["manual"] })[0];
  map.on("click", (e) => {
    if (!map.getLayer("points")) return;
    const place = manualAt(e.point);
    if (place) { onManualClick(place.properties.k, place.geometry.coordinates); return; }
    if (mode === "countries") {
      const hit = countryAt(e.point);
      if (hit) onCountryClick(hit.properties.code, e.lngLat);
      return;
    }
    const hit = nearestPoint(e.point);
    if (hit) onPointClick(hit.properties.i, hit.geometry.coordinates);
  });
  map.on("mousemove", (e) => {
    if (!map.getLayer("points")) return;
    const hit = manualAt(e.point) || (mode === "countries" ? countryAt(e.point) : nearestPoint(e.point));
    map.getCanvas().style.cursor = hit ? "pointer" : "";
  });

  return {
    ready,
    setPoints(ds, weights) {
      const features = new Array(ds.n);
      for (let i = 0; i < ds.n; i++) {
        features[i] = {
          type: "Feature",
          geometry: { type: "Point", coordinates: [ds.lon[i], ds.lat[i]] },
          properties: { i, d: ds.day[i], b: ds.band[i], s: ds.src[i], a: ds.author[i], w: weights[i] },
        };
      }
      points = collection(features);
      map.getSource("points")?.setData(points);
    },
    setFilter({ d0, d1, mineOnly, cameraIdx, exclude = [] }) {
      filter = ["all", [">=", ["get", "d"], d0], ["<=", ["get", "d"], d1]];
      if (mineOnly) filter.push(["==", ["get", "s"], cameraIdx], ["!=", ["get", "a"], AUTHOR_OTHER]);
      if (exclude.length) filter.push(["!", ["in", ["get", "i"], ["literal", exclude]]]);
      applyFilters();
    },
    setRoute(list) {
      const lines = [];
      for (let k = 1; k < list.length; k++) lines.push(segment(list[k - 1], list[k]));
      route = collection(lines.length ? [{ type: "Feature", properties: {}, geometry: { type: "MultiLineString", coordinates: lines } }] : []);
      stays = collection(list.filter((s) => s.n >= 3).map((s) => ({
        type: "Feature", properties: {}, geometry: { type: "Point", coordinates: [s.lon, s.lat] },
      })));
      map.getSource("route")?.setData(route);
      map.getSource("stays")?.setData(stays);
    },
    setMode(next) {
      mode = next;
      popup?.remove();
      applyMode();
    },
    setManual(places) {
      manual = collection(places.map((place, k) => ({
        type: "Feature", properties: { k }, geometry: { type: "Point", coordinates: [place.lon, place.lat] },
      })));
      map.getSource("manual")?.setData(manual);
    },
    setCountries(geojson) {
      countries = geojson;
      map.getSource("countries")?.setData(countries);
    },
    setVisited(codes) {
      visited = codes;
      applyFilters();
    },
    fitBounds(bbox) {
      if (!bbox) return;
      const [w, s, e, n] = bbox;
      const padding = Math.max(20, Math.min(80, container.clientWidth / 6, container.clientHeight / 6));
      map.fitBounds([[w, s], [e, n]], { padding, maxZoom: 12, duration: reducedMotion.matches ? 0 : 700 });
    },
    flyTo(lat, lon, zoom) {
      map.flyTo({ center: [lon, lat], zoom, duration: reducedMotion.matches ? 0 : 900 });
    },
    showPopup(lngLat, content) {
      popup?.remove();
      popup = new maplibregl.Popup({ maxWidth: "280px", offset: 8 }).setLngLat(lngLat).setDOMContent(content).addTo(map);
    },
  };
}
