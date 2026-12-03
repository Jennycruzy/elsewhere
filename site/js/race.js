// The race: one real attack timeline, replayed against its own clock.
//
// Each lane is a chain. Black is a depositor's liquidity in the attacked protocol on that chain; it keeps running
// until ELSEWHERE takes it out. Red is the attacker: the first drain at 0 s, then the moment they reached each
// other chain. The axis is linear and true; only the playback speed changes (shown as ×N), slowing down around
// every event so the eye can see it, and fast-forwarding through the empty minutes between.

const SVG = "http://www.w3.org/2000/svg";

function el(name, attrs = {}, parent) {
  const n = document.createElementNS(SVG, name);
  for (const [k, v] of Object.entries(attrs)) n.setAttribute(k, v);
  if (parent) parent.appendChild(n);
  return n;
}

function niceStep(max, target) {
  const raw = max / target;
  if (max >= 120) return [30, 60, 120, 300, 600, 900, 1800].find((m) => m >= raw) || 3600;
  const pow = 10 ** Math.floor(Math.log10(raw));
  for (const m of [1, 2, 2.5, 5, 10]) if (raw <= m * pow) return m * pow;
  return 10 * pow;
}

function fmtClock(t, max) {
  const digits = String(Math.floor(max)).length;
  const whole = String(Math.floor(t)).padStart(digits, "0");
  return `T+${whole}.${Math.floor((t % 1) * 10)} s`;
}

function fmtSpan(s) {
  if (s < 120) return `${Math.round(s)} s`;
  const m = Math.floor(s / 60);
  const r = Math.round(s % 60);
  return r ? `${m} min ${r} s` : `${m} min`;
}

const reduced = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;

export class Race {
  /**
   * spec: { max, lanes: [{ name, origin?, attackerAt?, exitAt?, exitLabel? }] }
   * opts: { loop, autoplay, onEnd, compact }
   */
  constructor(host, spec, opts = {}) {
    this.host = host;
    this.spec = spec;
    this.opts = opts;
    this.pre = spec.max * 0.12; // the quiet stretch before the first drain: liquidity sitting in the pools
    this.t = -this.pre;
    this.playing = false;
    this.done = false;
    this.events = [0];
    for (const l of spec.lanes) {
      if (l.attackerAt != null) this.events.push(l.attackerAt);
      if (l.exitAt != null) this.events.push(l.exitAt);
    }
    this.build();
    this.ro = new ResizeObserver(() => this.build());
    this.ro.observe(host);
  }

  // ---------------------------------------------------------------- layout

  build() {
    const w = Math.max(320, Math.round(this.host.clientWidth));
    if (w === this.w && this.svg) return;
    this.w = w;
    const narrow = w < 640;
    const laneH = narrow ? 92 : this.opts.laneH || 72;
    const left = narrow ? 0 : 150;
    const top = 54;
    const right = narrow ? 8 : 24;
    const h = top + this.spec.lanes.length * laneH + 44;
    this.geo = { w, h, left, top, right, laneH, narrow };

    this.host.innerHTML = "";
    const svg = el("svg", { width: w, height: h, viewBox: `0 0 ${w} ${h}`, class: "race-svg", role: "img" });
    svg.setAttribute("aria-label", this.opts.ariaLabel || "Attack timeline");
    this.svg = svg;
    this.host.appendChild(svg);

    const x = (t) => left + ((t + this.pre) / (this.spec.max + this.pre)) * (w - left - right);
    this.x = x;

    // axis
    const axisY = top + this.spec.lanes.length * laneH + 6;
    const g = el("g", { class: "race-axis" }, svg);
    el("line", { x1: x(0), x2: w - right, y1: axisY, y2: axisY }, g);
    const step = niceStep(this.spec.max, narrow ? 4 : 7);
    for (let s = 0; s <= this.spec.max + 1e-9; s += step) {
      el("line", { x1: x(s), x2: x(s), y1: axisY, y2: axisY + 5 }, g);
      const t = el("text", { x: x(s), y: axisY + 22, "text-anchor": s === 0 ? "start" : "middle" }, g);
      t.textContent = s >= 60 && s % 60 === 0 && step >= 60 ? `${s / 60} min` : `${s} s`;
    }

    // lanes
    this.lanes = this.spec.lanes.map((lane, i) => {
      const y = top + i * laneH + laneH / 2;
      const lg = el("g", { class: "race-lane" }, svg);
      el("line", { x1: left, x2: w - right, y1: y, y2: y, class: "race-track" }, lg);
      const name = el("text", { x: 0, y: narrow ? y - 22 : y + 4, class: "race-name" }, lg);
      name.textContent = lane.name;
      if (lane.origin) {
        const tag = el(narrow ? "tspan" : "text", narrow ? { class: "race-role", dx: 10 } : { x: 0, y: y + 22, class: "race-role" }, narrow ? name : lg);
        tag.textContent = "drained first";
      }
      const bar = el("rect", { x: left, y: y - 5, height: 10, width: 0, class: "race-bar" }, lg);
      const after = el("rect", {
        x: x(lane.origin ? 0 : lane.exitAt ?? this.spec.max), y: lane.origin ? y - 5 : y - 1.5,
        height: lane.origin ? 10 : 3, width: 0, class: lane.origin ? "race-bar lost" : "race-bar held",
      }, lg);
      const cap = el("g", { class: "race-cap", opacity: 0 }, lg);
      el("line", { x1: 0, x2: 0, y1: y - 13, y2: y + 13 }, cap);
      const capText = el("text", { x: 8, y: narrow ? y + 24 : y - 16 }, cap);
      capText.textContent = lane.exitLabel || "";
      const held = el("tspan", { class: "race-held" }, capText);
      held.textContent = narrow ? ", then held" : "  then held in the vault";

      const hit = el("g", { class: "race-hit", opacity: 0 }, lg);
      if (lane.attackerAt != null) {
        const hx = x(lane.attackerAt);
        el("line", { x1: hx, x2: hx, y1: y - 18, y2: y + 18 }, hit);
        el("circle", { cx: hx, cy: y, r: 6 }, hit);
        const ht = el("text", {
          x: hx - 10, y: y + 32, "text-anchor": "end", class: "race-hit-label",
        }, hit);
        ht.textContent = lane.origin
          ? "first drain · alarm"
          : narrow ? `+${fmtSpan(lane.attackerAt)} attacker, nothing left` : `+${fmtSpan(lane.attackerAt)} attacker arrives, nothing left to take`;
        ht.setAttribute("y", narrow && !lane.origin ? y + 40 : y + 27);
        // keep the label inside the chart: flip to the right of the mark if it would run off the left edge
        const bb = ht.getBBox();
        if (bb.x < 0) ht.setAttribute("text-anchor", "start"), ht.setAttribute("x", Math.max(0, hx + 10 - (narrow ? bb.width : 0)));
        if (lane.origin) ht.setAttribute("text-anchor", "start"), ht.setAttribute("x", hx + 12);
      }
      return { lane, y, bar, after, cap, hit };
    });

    // playhead
    const ph = el("g", { class: "race-head" }, svg);
    el("line", { x1: 0, x2: 0, y1: top - 18, y2: axisY }, ph);
    this.clock = el("text", { x: 0, y: top - 26, class: "race-clock" }, ph);
    this.speed = el("text", { x: 0, y: top - 26, class: "race-speed", display: narrow ? "none" : "inline" }, svg);
    this.head = ph;

    this.draw();
  }

  // ---------------------------------------------------------------- frame

  draw() {
    const { left, w, right } = this.geo;
    const t = this.t;
    const x = this.x;
    for (const L of this.lanes) {
      const { lane } = L;
      const stop = lane.origin ? 0 : lane.exitAt ?? Infinity;
      L.bar.setAttribute("width", Math.max(0, x(Math.min(t, stop)) - left));
      L.after.setAttribute("width", t > stop ? Math.max(0, x(Math.min(t, this.spec.max)) - x(stop)) : 0);
      const out = lane.exitAt != null && t >= lane.exitAt;
      L.cap.setAttribute("opacity", out ? 1 : 0);
      if (out) L.cap.setAttribute("transform", `translate(${x(lane.exitAt)},0)`);
      const arrived = lane.attackerAt != null && t >= lane.attackerAt;
      L.hit.setAttribute("opacity", arrived ? 1 : 0);
      L.hit.classList.toggle("landed", arrived);
    }
    const hx = Math.min(x(t), w - right);
    this.head.setAttribute("transform", `translate(${hx},0)`);
    const clockW = 92;
    const anchorRight = hx + clockW > w - right - 70;
    this.clock.setAttribute("text-anchor", anchorRight ? "end" : "start");
    this.clock.setAttribute("x", anchorRight ? -8 : 8);
    this.clock.textContent = t < 0 ? "before the attack" : fmtClock(Math.min(t, this.spec.max), this.spec.max);
    this.head.style.opacity = t >= this.spec.max && this.done ? 0.35 : 1;
  }

  speedAt(t) {
    // sim seconds per real second: slow near any event, fast in the empty stretches
    const max = this.spec.max;
    if (t < 0) return this.pre / 1.1;
    const fast = max / (this.opts.fastSeconds || 3.2);
    const slow = Math.max(1.2, max / 160);
    const win = Math.max(4, max * 0.05);
    let d = Infinity;
    for (const e of this.events) if (e >= t - 0.5) d = Math.min(d, Math.abs(e - t));
    if (t < 4) d = 0;
    if (d >= win) return fast;
    const k = (d / win) ** 2;
    return slow + (fast - slow) * k;
  }

  play() {
    if (reduced()) return this.finish();
    if (this.playing) return;
    this.playing = true;
    this.done = false;
    let last = performance.now();
    const step = (now) => {
      if (!this.playing) return;
      const dt = Math.min(0.05, (now - last) / 1000);
      last = now;
      const v = this.speedAt(this.t);
      this.t += dt * v;
      this.speed.textContent = this.t < 0 ? "" : `playback ×${v < 10 ? v.toFixed(1) : Math.round(v)}`;
      if (this.t >= this.spec.max) {
        this.t = this.spec.max;
        this.playing = false;
        this.done = true;
        this.speed.textContent = "";
        this.draw();
        this.opts.onEnd?.();
        if (this.opts.loop) this.timer = setTimeout(() => this.restart(), 3200);
        return;
      }
      this.draw();
      requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
  }

  restart() {
    clearTimeout(this.timer);
    this.playing = false;
    this.t = -this.pre;
    this.draw();
    requestAnimationFrame(() => this.play());
  }

  finish() {
    this.playing = false;
    this.done = true;
    this.t = this.spec.max;
    this.speed.textContent = "";
    this.draw();
  }

  stop() {
    this.playing = false;
    clearTimeout(this.timer);
  }
}

// Plays a race once when it scrolls into view.
export function playWhenSeen(race, threshold = 0.45) {
  if (reduced()) return race.finish();
  const io = new IntersectionObserver(
    (entries) => {
      for (const e of entries) {
        if (e.isIntersecting) {
          race.restart();
          io.disconnect();
        }
      }
    },
    { threshold },
  );
  io.observe(race.host);
}

export { fmtSpan };
