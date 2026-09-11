// Шкала времени: дни со снимками по неделям (на узком экране по месяцам),
// стэк по расстоянию от дома, выбор периода протягиванием, подсказка, табличный вид.
import { BANDS, fmt, formatRange, monthKeyOf, monthName, monthShort, plural } from "./data.js";

const NS = "http://www.w3.org/2000/svg";
const PAD = { top: 10, right: 6, bottom: 22, left: 26 };
const GAP = 2;      // зазор цвета поверхности между столбцами и сегментами
const MAX_BAR = 24;
const RADIUS = 4;
const DIM = 0.28;   // непрозрачность столбцов вне выбранного периода

function svgEl(name, attrs, parent) {
  const node = document.createElementNS(NS, name);
  for (const [k, v] of Object.entries(attrs)) node.setAttribute(k, v);
  parent.appendChild(node);
  return node;
}

function roundedTop(x, y, w, h) {
  const r = Math.min(RADIUS, w / 2, h);
  return `M${x},${y + h}V${y + r}A${r},${r} 0 0 1 ${x + r},${y}H${x + w - r}A${r},${r} 0 0 1 ${x + w},${y + r}V${y + h}Z`;
}

export function createTimeline({ svg, tip, table, viewButton, onSelect }) {
  let bins = [], monthBins = [], unit = "week";
  let sel = null;   // { d0, d1 } в днях
  let hover = -1, drag = null, geo = null, groups = [], overlay = null;

  function render(nextBins, nextUnit, nextMonthBins) {
    bins = nextBins; unit = nextUnit; monthBins = nextMonthBins;
    svg.replaceChildren();
    groups = []; geo = null; overlay = null;
    svg.setAttribute("aria-label", `Дни со снимками по ${unit === "week" ? "неделям" : "месяцам"}, по расстоянию от дома`);
    const width = svg.clientWidth, height = svg.clientHeight;
    if (!bins.length || width < 60) { renderTable(); return; }

    const plotW = width - PAD.left - PAD.right;
    const plotH = height - PAD.top - PAD.bottom;
    const slot = plotW / bins.length;
    const barW = Math.max(1, Math.min(MAX_BAR, slot - GAP));
    const yMax = unit === "week" ? 7 : 31;
    const base = PAD.top + plotH;
    geo = { width, slot };

    const washLayer = svgEl("g", {}, svg);
    svgEl("line", { x1: PAD.left, x2: width - PAD.right, y1: PAD.top, y2: PAD.top }, svg).style.stroke = "var(--grid)";
    for (const [value, y] of [[0, base], [yMax, PAD.top]]) {
      const label = svgEl("text", { x: PAD.left - 6, y, "text-anchor": "end", "dominant-baseline": "middle" }, svg);
      label.textContent = value;
    }

    bins.forEach((bin, i) => {
      const group = svgEl("g", {}, svg);
      groups.push(group);
      const x = PAD.left + i * slot + (slot - barW) / 2;
      const segments = [];
      bin.days.forEach((v, b) => { if (v) segments.push([v, b]); });
      let bottom = base;
      segments.forEach(([v, b], k) => {
        const segBottom = bottom - (k ? GAP : 0);
        const top = Math.min(segBottom - 1, bottom - (v / yMax) * plotH);
        const shape = k === segments.length - 1
          ? svgEl("path", { d: roundedTop(x, top, barW, segBottom - top) }, group)
          : svgEl("rect", { x, y: top, width: barW, height: segBottom - top }, group);
        shape.style.fill = `var(--band-${b})`;
        bottom = top;
      });
    });
    svgEl("line", { x1: PAD.left, x2: width - PAD.right, y1: base, y2: base }, svg).style.stroke = "var(--baseline)";

    // Подписи: год на его первом столбце; на коротком отрезке ещё кварталы
    const span = bins[bins.length - 1].endDay - bins[0].startDay;
    let lastX = -Infinity;
    bins.forEach((bin, i) => {
      const key = monthKeyOf(bin.endDay);
      const prevKey = i ? monthKeyOf(bins[i - 1].endDay) : null;
      let text = null;
      if (prevKey === null || Math.floor(key / 12) !== Math.floor(prevKey / 12)) text = String(Math.floor(key / 12));
      else if (span < 800 && key !== prevKey && key % 3 === 0) text = monthShort(key);
      const x = PAD.left + i * slot;
      if (text && x - lastX >= 40 && x <= width - PAD.right - 30) { // подпись не должна вылезать за правый край
        svgEl("text", { x, y: height - 6 }, svg).textContent = text;
        lastX = x;
      }
    });

    overlay = {
      wash: svgEl("rect", { y: PAD.top, height: plotH }, washLayer),
      cross: svgEl("line", { y1: PAD.top, y2: base }, svg),
    };
    overlay.wash.style.fill = "var(--wash)";
    overlay.cross.style.stroke = "var(--ink-2)";
    drawOverlay();
    renderTable();
  }

  function selectedIndexes() {
    if (!sel) return null;
    let a = -1, b = -1;
    bins.forEach((bin, i) => {
      if (bin.endDay >= sel.d0 && bin.startDay <= sel.d1) { if (a < 0) a = i; b = i; }
    });
    return a < 0 ? null : [a, b];
  }

  function drawOverlay() {
    if (!overlay) return;
    const range = selectedIndexes();
    groups.forEach((group, i) => group.setAttribute("opacity", !range || (i >= range[0] && i <= range[1]) ? 1 : DIM));
    if (range) {
      overlay.wash.setAttribute("x", PAD.left + range[0] * geo.slot);
      overlay.wash.setAttribute("width", (range[1] - range[0] + 1) * geo.slot);
      overlay.wash.removeAttribute("display");
    } else {
      overlay.wash.setAttribute("display", "none");
    }
    if (hover >= 0) {
      const cx = PAD.left + (hover + 0.5) * geo.slot;
      overlay.cross.setAttribute("x1", cx);
      overlay.cross.setAttribute("x2", cx);
      overlay.cross.removeAttribute("display");
    } else {
      overlay.cross.setAttribute("display", "none");
    }
  }

  function node(tag, className, text) {
    const n = document.createElement(tag);
    n.className = className;
    if (text !== undefined) n.textContent = text;
    return n;
  }

  function showTip(i) {
    const bin = bins[i];
    if (!bin || !geo) { tip.hidden = true; return; }
    const children = [node("p", "tip-title", formatRange(bin.startDay, bin.endDay))];
    BANDS.forEach((band, b) => {
      const row = node("div", "tip-row");
      const key = node("span", "tip-key");
      key.style.background = `var(--band-${b})`;
      row.append(key, node("span", "tip-val", String(bin.days[b])), node("span", "tip-label", `${band.label}, ${band.range}`));
      children.push(row);
    });
    const days = bin.days.reduce((a, v) => a + v, 0);
    const total = node("p", "tip-title",
      `${days} ${plural(days, "день", "дня", "дней")} со снимками, ${fmt.format(bin.photos)} ${plural(bin.photos, "снимок", "снимка", "снимков")}`);
    total.style.margin = "4px 0 0";
    children.push(total);
    tip.replaceChildren(...children);
    tip.hidden = false;
    const cx = PAD.left + (i + 0.5) * geo.slot;
    const w = tip.offsetWidth;
    tip.style.left = `${cx + 12 + w > geo.width ? Math.max(0, cx - 12 - w) : cx + 12}px`;
  }

  function renderTable() {
    if (table.hidden) return;
    const t = document.createElement("table");
    t.setAttribute("aria-label", "Дни со снимками по месяцам");
    const head = t.createTHead().insertRow();
    for (const h of ["Месяц", ...BANDS.map((b) => b.label), "Снимков"]) head.appendChild(node("th", "", h));
    const body = t.createTBody();
    for (const m of monthBins) {
      if (sel && (m.endDay < sel.d0 || m.startDay > sel.d1)) continue;
      const row = body.insertRow();
      for (const v of [monthName(m.key), ...m.days, fmt.format(m.photos)]) row.insertCell().textContent = v;
    }
    table.replaceChildren(t);
  }

  function binRange(a, b) { return { d0: bins[a].startDay, d1: bins[b].endDay }; }
  function commit() { renderTable(); onSelect(sel); }
  function indexAt(event) {
    const rect = svg.getBoundingClientRect();
    return Math.max(0, Math.min(bins.length - 1, Math.floor((event.clientX - rect.left - PAD.left) / geo.slot)));
  }

  svg.addEventListener("pointerdown", (e) => {
    if (!geo || e.button !== 0) return;
    const i = indexAt(e);
    drag = { anchor: i };
    try {
      svg.setPointerCapture(e.pointerId);
    } catch {
      // указатель уже неактивен: выбор работает и без захвата
    }
    sel = binRange(i, i);
    drawOverlay();
  });
  svg.addEventListener("pointermove", (e) => {
    if (!geo) return;
    hover = indexAt(e);
    if (drag) sel = binRange(Math.min(drag.anchor, hover), Math.max(drag.anchor, hover));
    drawOverlay();
    showTip(hover);
  });
  svg.addEventListener("pointerup", () => { if (drag) { drag = null; commit(); } });
  svg.addEventListener("pointercancel", () => { drag = null; });
  svg.addEventListener("pointerleave", () => {
    if (drag) return;
    hover = -1; tip.hidden = true; drawOverlay();
  });
  svg.addEventListener("dblclick", () => { sel = null; drawOverlay(); commit(); });
  svg.addEventListener("keydown", (e) => {
    if (!geo) return;
    if (e.key === "ArrowLeft" || e.key === "ArrowRight") {
      e.preventDefault();
      const from = hover >= 0 ? hover : bins.length - 1;
      hover = Math.max(0, Math.min(bins.length - 1, from + (e.key === "ArrowLeft" ? -1 : 1)));
      if (e.shiftKey) {
        const bin = bins[hover];
        sel = sel ? { d0: Math.min(sel.d0, bin.startDay), d1: Math.max(sel.d1, bin.endDay) } : binRange(hover, hover);
        commit();
      }
      drawOverlay();
      showTip(hover);
    } else if (e.key === "Enter" && hover >= 0) {
      sel = binRange(hover, hover); drawOverlay(); commit();
    } else if (e.key === "Escape") {
      sel = null; drawOverlay(); commit();
    }
  });
  svg.addEventListener("blur", () => { hover = -1; tip.hidden = true; drawOverlay(); });

  viewButton.addEventListener("click", () => {
    const on = viewButton.getAttribute("aria-pressed") !== "true";
    viewButton.setAttribute("aria-pressed", String(on));
    viewButton.textContent = on ? "Графиком" : "Таблицей";
    table.hidden = !on;
    svg.style.visibility = on ? "hidden" : "";
    tip.hidden = true;
    renderTable();
  });

  function setSelection(range) { sel = range; drawOverlay(); renderTable(); }

  return { render, setSelection };
}
