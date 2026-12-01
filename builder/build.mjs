// Builds one combined free-TV guide from Pluto TV and Samsung TV Plus (US).
// Output (in ../site): guide.json for the Roku app, plus channels.m3u and
// epg.xml so any other IPTV player can use the same lineup.
// No dependencies: needs Node 18+ (built-in fetch).
//
//   node build.mjs            -> fetch live data and build
//   node build.mjs --offline  -> reuse files cached in ./cache from the last run

import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const OUT = path.join(here, "..", "site");
const CACHE = path.join(here, "cache");
const offline = process.argv.includes("--offline");
const cfg = JSON.parse(fs.readFileSync(path.join(here, "config.json"), "utf8"));

// Order matters: when the same channel exists on several services, ties go to the earlier one.
// i.mjh.nz sources: channel list (.channels.json) + XMLTV guide; streams via the jmp2.uk redirector.
const MJH_SOURCES = [
  {
    key: "pluto",
    label: "Pluto TV",
    channels: "https://i.mjh.nz/PlutoTV/.channels.json",
    region: "us",
    epg: "https://i.mjh.nz/PlutoTV/us.xml.gz",
    stream: (id) => `https://jmp2.uk/plu-${id}.m3u8`,
  },
  {
    key: "samsung",
    label: "Samsung TV Plus",
    channels: "https://i.mjh.nz/SamsungTVPlus/.channels.json",
    region: "us",
    epg: "https://i.mjh.nz/SamsungTVPlus/us.xml.gz",
    stream: (id) => `https://jmp2.uk/stvp-${id}`,
  },
];

// ---------- fetching ----------
async function get(url, name, headers = {}) {
  fs.mkdirSync(CACHE, { recursive: true });
  const file = path.join(CACHE, name);
  if (!offline) {
    for (let attempt = 1; attempt <= 3; attempt++) {
      try {
        const res = await fetch(url, { headers: { "user-agent": "free-tv-guide-builder", ...headers } });
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        let buf = Buffer.from(await res.arrayBuffer());
        if (url.endsWith(".gz")) buf = zlib.gunzipSync(buf);
        fs.writeFileSync(file, buf);
        return buf.toString("utf8");
      } catch (e) {
        console.warn(`  fetch failed (${attempt}/3) ${url}: ${e.message}`);
      }
    }
    console.warn(`  using cached copy of ${name}`);
  }
  if (!fs.existsSync(file)) throw new Error(`no data for ${name}`);
  return fs.readFileSync(file, "utf8");
}

// ---------- XMLTV parsing (just the fields we need) ----------
const unesc = (s) =>
  s.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&quot;/g, '"').replace(/&apos;/g, "'").replace(/&#39;/g, "'").replace(/&amp;/g, "&");
const xtime = (s) => {
  // 20261129174700 +0000
  const m = s.match(/^(\d{4})(\d\d)(\d\d)(\d\d)(\d\d)(\d\d)\s*([+-])(\d\d)(\d\d)/);
  if (!m) return 0;
  const t = Date.UTC(+m[1], +m[2] - 1, +m[3], +m[4], +m[5], +m[6]) / 1000;
  const off = (+m[8] * 3600 + +m[9] * 60) * (m[7] === "+" ? 1 : -1);
  return t - off;
};
function parseEpg(xml, from, to) {
  const byChannel = new Map();
  const re = /<programme\b([^>]*)>([\s\S]*?)<\/programme>/g;
  let m;
  while ((m = re.exec(xml))) {
    const attrs = m[1];
    const ch = (attrs.match(/channel="([^"]+)"/) || [])[1];
    const start = xtime((attrs.match(/start="([^"]+)"/) || [])[1] || "");
    const stop = xtime((attrs.match(/stop="([^"]+)"/) || [])[1] || "");
    if (!ch || !start || !stop || stop <= from || start >= to) continue;
    const body = m[2];
    const tag = (t) => {
      const r = body.match(new RegExp(`<${t}\\b[^>]*>([\\s\\S]*?)</${t}>`));
      return r ? unesc(r[1]).trim() : "";
    };
    let year = (body.match(/<date>(\d{4})/) || [])[1] || "";
    if (year === "0001" || year === "1970") year = "";
    const cats = [...body.matchAll(/<category\b[^>]*>([^<]*)<\/category>/g)].map((c) => unesc(c[1]));
    const p = {
      s: start,
      e: stop,
      t: tag("title"),
      st: tag("sub-title"),
      ep: (body.match(/<episode-num system="onscreen">([^<]*)</) || [])[1] || "",
      d: tag("desc"),
      y: year,
      m: cats.includes("Movie") ? 1 : 0,
    };
    if (!byChannel.has(ch)) byChannel.set(ch, []);
    byChannel.get(ch).push(p);
  }
  for (const list of byChannel.values()) list.sort((a, b) => a.s - b.s);
  return byChannel;
}

// ---------- helpers ----------
const norm = (s) =>
  s.toLowerCase().replace(/^pluto tv\s+/, "").replace(/\bpluto tv\b/g, "").replace(/&/g, "and").replace(/[^a-z0-9]+/g, "");
const lower = (s) => s.toLowerCase();
const clip = (s, n) => (s.length > n ? s.slice(0, n - 1).replace(/\s+\S*$/, "") + "…" : s);

// category -> block: the service's own category first (case-insensitive), then words in the
// channel name, then cfg.fallbackBlock for channels with a vague or missing category.
const generic = new Set((cfg.genericGroups || []).map(lower));
function pickBlock(ch) {
  const name = lower(ch.origName);
  const g = lower(ch.group || "");
  if (g && !generic.has(g)) for (const b of cfg.blocks) if (b.groups.some((x) => lower(x) === g)) return b;
  for (const b of cfg.blocks) if ((b.nameHas || []).some((w) => name.includes(w))) return b;
  if (!g || generic.has(g)) return cfg.blocks.find((b) => b.name === cfg.fallbackBlock) || null;
  return null;
}

// ---------- main ----------
const now = Math.floor(Date.now() / 1000);
const from = now - cfg.windowHoursBack * 3600;
const to = now + cfg.windowHoursAhead * 3600;
const keep = new Set(cfg.keepAnyway.map(lower));
const drop = new Set(cfg.dropNames.map(lower));
const excluded = new Set(cfg.excludeGroups.map(lower));

const all = [];
const stats = {};
// "Pluto TV Comedy" -> "Comedy": the service is shown separately, and it saves room in the channel column
const shortName = (n) => n.trim().replace(/^Pluto TV\s+(?=\S)/i, "").replace(/\s+Pluto TV$/i, "");
function addChannel(srcKey, srcLabel, c) {
  stats[srcKey] = stats[srcKey] || { total: 0, kept: 0 };
  stats[srcKey].total++;
  all.push({ ...c, src: srcKey, srcLabel, origName: c.name.trim(), name: shortName(c.name) });
}
async function loadSource(label, fn) {
  console.log(`${label}:`);
  try { await fn(); } catch (e) { console.warn(`  skipped (${e.message})`); }
}
const isoSec = (s) => Math.floor(Date.parse(s) / 1000);

// --- Pluto TV, Samsung TV Plus (i.mjh.nz) ---
for (const src of MJH_SOURCES) {
  await loadSource(src.label, async () => {
    const meta = JSON.parse(await get(src.channels, `${src.key}.channels.json`));
    const chans = meta.regions[src.region].channels;
    const epg = parseEpg(await get(src.epg, `${src.key}.${src.region}.xml`), from, to);
    for (const [id, c] of Object.entries(chans)) {
      addChannel(src.key, src.label, { id, name: c.name, group: c.group || "", logo: c.logo || "", url: src.stream(id), programs: epg.get(id) || [] });
    }
    console.log(`  ${Object.keys(chans).length} channels, guide for ${epg.size}`);
  });
}

// --- Vizio WatchFree+ (public anonymous guide API; streams are plain HLS with ad macros) ---
await loadSource("Vizio WatchFree+", async () => {
  const H = { "user-agent": "okhttp/4.12.0", accept: "application/json" };
  const chans = JSON.parse(await get("https://watchfreeplus-epg-prod.smartcasttv.com/api/channels", "vizio.channels.json", H)).channels || [];
  const macros = { ADID: "00000000-0000-0000-0000-000000000000", USPRIVACY: "1---", IFATYPE: "aaid", LMT: "0", TARGETOPT: "False", APP_NAME: "VIZIO",
    APP_BUNDLE: "com.vizio.vue.launcher", APP_STORE_URL: "https://play.google.com/store/apps/details?id=com.vizio.vue.launcher", DOMAIN: "https://www.vizio.com",
    DNT: "0", COPPA: "0", DEVICE_MAKE: "Roku", WIDTH: "1920", HEIGHT: "1080", DEVICE_MODEL: "Roku", APP_VERSION: "5.0.0", DEVICE_TYPE: "ctv", SKIPPABLE: "1" };
  // known ad macros get neutral values; any other {MACRO} left in the link makes the server answer 400, so fill it with 0
  const expand = (u) => { let d = decodeURIComponent(u); for (const [k, v] of Object.entries(macros)) d = d.split(`{${k}}`).join(encodeURIComponent(v)); return d.replace(/{[A-Za-z0-9_]+}/g, "0"); };
  const start = new Date(from * 1000).toISOString(), end = new Date(to * 1000).toISOString();
  const usable = chans.filter((c) => !c.tokenUrl && !c.licenseUrl && c.channelUrls && c.channelUrls[0]);
  const byStation = new Map();
  if (usable.length) {
    const q = new URLSearchParams({ start, end, startChannel: usable[0].channelId, channelCount: String(chans.length) });
    const airings = JSON.parse(await get(`https://watchfreeplus-epg-prod.smartcasttv.com/api/airings/?${q}`, "vizio.airings.json", H)).airings || [];
    for (const a of airings) {
      const series = (a.seriesTitle || "").trim(), title = (a.title || "").trim(), sub = (a.subTitle || "").trim();
      const isEp = series && series.toLowerCase() !== title.toLowerCase();
      const p = { s: isoSec(a.timeStart), e: isoSec(a.timeEnd), t: isEp ? series : title || series || "Unknown",
        st: isEp ? title : sub && sub.toLowerCase() !== title.toLowerCase() ? sub : "",
        ep: a.seasonNumber && a.episodeNumber ? `S${String(a.seasonNumber).padStart(2, "0")}E${String(a.episodeNumber).padStart(2, "0")}` : "",
        d: (a.description || "").trim(), y: "", m: /movie/i.test(a.programType || a.showType || "") ? 1 : 0 };
      if (p.e <= from || p.s >= to) continue;
      if (!byStation.has(a.stationId)) byStation.set(a.stationId, []);
      byStation.get(a.stationId).push(p);
    }
    for (const l of byStation.values()) l.sort((x, y) => x.s - y.s);
  }
  for (const c of usable) {
    addChannel("vizio", "Vizio WatchFree+", { id: String(c.channelId), name: c.channelName, group: c.category || "", logo: c.channelIcon || c.portraitIcon || "",
      url: expand(c.channelUrls[0]), programs: byStation.get(c.airingsKey) || [] });
  }
  console.log(`  ${chans.length} channels (${usable.length} without login/DRM flags), guide for ${byStation.size}`);
});

// --- LG Channels (public web guide; streams are plain HLS with ad macros) ---
await loadSource("LG Channels", async () => {
  const H = { accept: "application/json, text/plain, */*", origin: "https://lgchannels.com", referer: "https://lgchannels.com/",
    "x-device-country": "US", "x-device-language": "en", "x-device-type": "WEB" };
  const raw = (await get("https://api.lgchannels.com/api/v1.0/schedulelist", "lg.schedulelist.txt", H)).trim();
  let data; try { data = JSON.parse(raw); } catch { data = JSON.parse(zlib.inflateSync(Buffer.from(raw, "base64")).toString("utf8")); }
  const fill = { "[COUNTRY]": "US", "[APP_NAME]": "lgchannels_web", "[DEVICE_TYPE]": encodeURIComponent("Personal Computer"), "[LMT]": "0", "[DNS]": "0",
    "[COPPA]": "0", "[IP]": "0.0.0.0", "[VIEWSIZE]": "1920x1080", "[UA]": encodeURIComponent("Mozilla/5.0") };
  const expand = (u) => u.replace(/\[[A-Z_]+\]/g, (k) => (k in fill ? fill[k] : k === "[DEVICE_ID]" ? "00000000-0000-0000-0000-000000000000" : k === "[NONCE]" ? String(now) : ""));
  const seen = new Set();
  for (const cat of data.categories || []) {
    for (const c of cat.channels || []) {
      if (!c.channelId || !c.mediaStaticUrl || seen.has(c.channelId)) continue;
      seen.add(c.channelId);
      const programs = (c.programs || []).map((p) => ({ s: isoSec(p.startDateTime), e: isoSec(p.endDateTime), t: (p.programTitle || "").trim(), st: "", ep: "",
        d: (p.description || "").trim(), y: "", m: /movie/i.test(p.engGenreName || "") ? 1 : 0 })).filter((p) => p.e > from && p.s < to).sort((a, b) => a.s - b.s);
      addChannel("lg", "LG Channels", { id: c.channelId, name: c.channelName, group: cat.categoryName || c.channelGenreName || "", logo: c.channelLogoUrl || "",
        url: expand(c.mediaStaticUrl), programs });
    }
  }
  console.log(`  ${seen.size} channels`);
});

// --- Plex (i.mjh.nz; English regions; region-locked channels drop out in the stream check) ---
await loadSource("Plex", async () => {
  const meta = JSON.parse(await get("https://i.mjh.nz/Plex/.channels.json", "plex.channels.json"));
  const epg = parseEpg(await get("https://i.mjh.nz/Plex/all.xml.gz", "plex.all.xml"), from, to);
  const english = new Set(["us", "ca", "gb", "au", "nz"]);
  let n = 0;
  for (const [id, c] of Object.entries(meta.channels || {})) {
    if (!(c.regions || []).some((r) => english.has(r))) continue;
    const programs = epg.get(id) || [];
    // Plex has no channel categories: call it a movie channel when most of its listings are films
    const movieShare = programs.length ? programs.filter((p) => p.m).length / programs.length : 0;
    addChannel("plex", "Plex", { id, name: c.name, group: movieShare > 0.6 ? "Movies" : "", logo: c.logo || "", url: `https://jmp2.uk/plex-${id}.m3u8`, programs });
    n++;
  }
  console.log(`  ${n} English-region channels, guide for ${epg.size}`);
});

// ---------- stream check ----------
// Opens each channel's playlist the way the Roku would. Drops channels that are
// copy-protected (DRM: Widevine/PlayReady "SAMPLE-AES") - those only play in the
// service's own app - and channels whose stream is dead.
const UA = "Roku/DVP-14.0 (14.0.4.5800-46)";
const DRM_RE = /METHOD=SAMPLE-AES|KEYFORMAT="(urn:uuid:edef8ba9|com\.microsoft\.playready|com\.widevine)/i;
async function probe(url) {
  const get = async (u) => {
    const ctl = new AbortController();
    const t = setTimeout(() => ctl.abort(), 12000);
    try {
      const r = await fetch(u, { headers: { "user-agent": UA }, redirect: "follow", signal: ctl.signal });
      return { ok: r.ok, url: r.url, text: r.ok ? await r.text() : "" };
    } finally { clearTimeout(t); }
  };
  try {
    const m = await get(url);
    if (!m.ok || !m.text.startsWith("#EXTM3U")) return "dead";
    if (DRM_RE.test(m.text)) return "drm";
    // HEVC/H.265-only channels need a 4K-class Roku; HD sticks can only decode H.264
    const codecs = [...m.text.matchAll(/CODECS="([^"]+)"/g)].map((x) => x[1]);
    if (!cfg.allowHevc && codecs.length && codecs.some((x) => /hvc1|hev1/i.test(x)) && !codecs.some((x) => /avc1|avc3/i.test(x))) return "hevc";
    const variant = m.text.split("\n").map((l) => l.trim()).find((l) => l && !l.startsWith("#"));
    if (!variant) return "ok"; // already a media playlist
    const v = await get(new URL(variant, m.url).href);
    if (!v.ok || !v.text.startsWith("#EXTM3U")) return "dead";
    if (DRM_RE.test(v.text)) return "drm";
    return "ok";
  } catch {
    return "dead";
  }
}
async function probeAll(list, concurrency = 12) {
  const res = new Map();
  let i = 0;
  await Promise.all(Array.from({ length: concurrency }, async () => {
    while (i < list.length) { const c = list[i++]; res.set(c, await probe(c.url)); }
  }));
  return res;
}

// filter
const candidates = [];
let dropped = 0;
for (const ch of all) {
  const n = lower(ch.origName);
  const rescued = keep.has(n);
  const badWord = (cfg.dropNameWords || []).some((w) => n.includes(lower(w)));
  if (!rescued && (drop.has(n) || badWord || excluded.has(lower(ch.group || "")))) { dropped++; continue; }
  const block = pickBlock(ch);
  if (!block) { dropped++; continue; }
  if (ch.programs.length === 0) { dropped++; continue; } // no guide data = usually a dead channel
  ch.block = block;
  candidates.push(ch);
}

// check streams (skip with --no-probe for quick layout tests)
const probeStats = { ok: 0, drm: 0, hevc: 0, dead: 0 };
const unplayable = [];
let playable = candidates;
if (!process.argv.includes("--no-probe")) {
  console.log(`\nChecking ${candidates.length} streams…`);
  const results = await probeAll(candidates);
  playable = candidates.filter((c) => {
    const r = results.get(c);
    probeStats[r]++;
    if (r !== "ok") unplayable.push({ name: c.origName, src: c.srcLabel, reason: r });
    return r === "ok";
  });
  console.log(`  playable ${probeStats.ok}, copy-protected ${probeStats.drm}, HEVC-only ${probeStats.hevc}, dead ${probeStats.dead}`);
}

// ---------- dedupe ----------
// The same channel often appears on several services under slightly different names
// ("The First 48" / "The First 48 by A&E", "Top Gear" / "BBC Top Gear"). Two channels are
// treated as one when
//   (a) their cleaned-up names match AND their schedules overlap (or one has no schedule), or
//   (b) they air the same titles at the same times AND their names share a real word.
// The schedule check keeps look-alikes apart ("Horror" vs "Horror by ALTER" play different films).
const cleanName = (s) => s.toLowerCase()
  .replace(/&/g, " and ")
  .replace(/\s+(presented\s+)?by\s+.*$/, "")                // "... by A&E", "... Presented by HISTORY"
  .replace(/^(the|pluto tv|warner bros\.? tv|tastemade|filmrise|bbc|best of)\s+/, "")
  .replace(/\b(channel|network|tv|24\/7|live|plus|us|the)\b|\+/g, " ")
  .replace(/[^a-z0-9]+/g, "");
const STOP = new Set(["the", "and", "tv", "channel", "network", "plus", "live", "by", "free", "movies", "with", "presented", "best", "of", "us", "news"]);
const words = (s) => new Set(s.toLowerCase().replace(/&/g, " ").split(/[^a-z0-9]+/).filter((w) => w.length >= 3 && !STOP.has(w)));
const soonSig = (c) => {
  const t0 = now, t1 = now + 6 * 3600;
  return new Set(c.programs.filter((p) => p.e > t0 && p.s < t1).map((p) => Math.round(p.s / 300) + "|" + p.t.toLowerCase().replace(/[^a-z0-9]/g, "")));
};
const overlap = (a, b) => { let n = 0; for (const x of a) if (b.has(x)) n++; return n; };

const parent = new Map(playable.map((c) => [c, c]));
const find = (c) => { while (parent.get(c) !== c) { parent.set(c, parent.get(parent.get(c))); c = parent.get(c); } return c; };
const union = (a, b) => parent.set(find(a), find(b));
const sigs = new Map(playable.map((c) => [c, soonSig(c)]));
const wordSets = new Map(playable.map((c) => [c, words(c.origName)]));

// identical names (ignoring case, punctuation, a leading "The") are always the same channel to the viewer
const strictKey = (s) => s.toLowerCase().replace(/&/g, "and").replace(/pluto tv/g, "").trim().replace(/^the\s+/, "").replace(/[^a-z0-9]+/g, "");
const byStrict = new Map();
for (const c of playable) { const k = strictKey(c.origName); const first = byStrict.get(k); if (first) union(c, first); else byStrict.set(k, c); }
// hand-listed groups from config.sameChannels
for (const names of cfg.sameChannels || []) {
  const keys = new Set(names.map(strictKey));
  const members = playable.filter((c) => keys.has(strictKey(c.origName)));
  for (let i = 1; i < members.length; i++) union(members[i], members[0]);
}
const byClean = new Map();
for (const c of playable) { const k = cleanName(c.origName) || c.origName; (byClean.get(k) || byClean.set(k, []).get(k)).push(c); }
for (const group of byClean.values())
  for (let i = 0; i < group.length; i++) for (let j = i + 1; j < group.length; j++) {
    const a = group[i], b = group[j], sa = sigs.get(a), sb = sigs.get(b);
    if (!sa.size || !sb.size || overlap(sa, sb) >= 1) union(a, b);
  }
const bySlot = new Map(); // (time|title) -> channels airing it, to find same-schedule pairs quickly
for (const c of playable) for (const s of sigs.get(c)) (bySlot.get(s) || bySlot.set(s, []).get(s)).push(c);
const pairHits = new Map();
for (const list of bySlot.values()) {
  if (list.length > 12) continue; // a title everyone airs at once (e.g. a big event) says nothing
  for (let i = 0; i < list.length; i++) for (let j = i + 1; j < list.length; j++) {
    const key = list[i].url < list[j].url ? list[i].url + " " + list[j].url : list[j].url + " " + list[i].url;
    const e = pairHits.get(key) || { a: list[i], b: list[j], n: 0 }; e.n++; pairHits.set(key, e);
  }
}
for (const { a, b, n } of pairHits.values()) {
  if (n < 2) continue;
  const wa = wordSets.get(a), wb = wordSets.get(b);
  if ([...wa].some((w) => wb.has(w))) union(a, b);
}

// keep the copy with the best guide data (descriptions, more listings); ties go to the earlier service
const score = (c) => c.programs.length + (c.programs.some((p) => p.d) ? 1000 : 0);
const chosen = new Map();
const dupGroups = [];
for (const c of playable) {
  const root = find(c);
  const prev = chosen.get(root);
  if (!prev || score(c) > score(prev)) chosen.set(root, c);
}
for (const root of new Set(playable.map(find))) {
  const members = playable.filter((c) => find(c) === root);
  if (members.length > 1) dupGroups.push({ kept: `${chosen.get(root).origName} [${chosen.get(root).srcLabel}]`, merged: members.filter((m) => m !== chosen.get(root)).map((m) => `${m.origName} [${m.srcLabel}]`) });
}
console.log(`  merged ${playable.length - chosen.size} duplicate listings into ${dupGroups.length} channels`);

// order within blocks and number them
const out = [];
for (const b of cfg.blocks) {
  const pr = (b.priority || []).map(lower);
  const rank = (c) => {
    const n = lower(c.origName);
    const i = pr.findIndex((p) => n.includes(p));
    return i < 0 ? 999 : i;
  };
  const list = [...chosen.values()]
    .filter((c) => c.block === b)
    .sort((a, z) => rank(a) - rank(z) || a.name.localeCompare(z.name));
  list.forEach((c, i) => (c.number = b.start + 1 + i));
  out.push({ block: b, list });
  for (const c of list) stats[c.src].kept++;
}

const guide = {
  generated: now,
  windowStart: from,
  windowEnd: to,
  blocks: out.filter((o) => o.list.length).map((o) => ({ name: o.block.name, start: o.block.start })),
  channels: out.flatMap((o) =>
    o.list.map((c) => ({
      n: c.number,
      name: c.name,
      cat: o.block.name,
      src: c.srcLabel,
      logo: c.logo,
      url: c.url,
      // [start, stop, title, subtitle/episode, description, year, isMovie]
      p: c.programs.map((p) => [
        p.s,
        p.e,
        p.t,
        [p.ep, p.st].filter(Boolean).join(" · "),
        clip(p.d, cfg.descMaxChars),
        p.y,
        p.m,
      ]),
    }))
  ),
};

// ---------- safety check ----------
// If a source is down or changed its format, don't replace a good guide with a broken one:
// exit with an error before writing anything. On GitHub that fails the run (you get an email),
// the publish step is skipped, and the last good guide stays online.
{
  const minChannels = cfg.minChannels ?? 400;
  const withNow = guide.channels.filter((c) => c.p.some((p) => p[0] <= now && p[1] > now)).length;
  const share = guide.channels.length ? withNow / guide.channels.length : 0;
  const problems = [];
  if (guide.channels.length < minChannels) problems.push(`only ${guide.channels.length} channels (expected at least ${minChannels})`);
  if (share < 0.8) problems.push(`only ${Math.round(share * 100)}% of channels have a "now playing" listing (expected 80%+)`);
  for (const b of ["Movies", "Comedy"]) if (!guide.channels.some((c) => c.cat === b)) problems.push(`no ${b} channels`);
  if (problems.length && !process.argv.includes("--force")) {
    console.error(`\nSAFETY CHECK FAILED - guide NOT written:\n  - ${problems.join("\n  - ")}\nRun with --force to write it anyway.`);
    process.exit(1);
  }
  console.log(`\nSafety check passed: ${guide.channels.length} channels, ${Math.round(share * 100)}% with a current listing.`);
}

fs.mkdirSync(OUT, { recursive: true });
fs.writeFileSync(path.join(OUT, "guide.json"), JSON.stringify(guide));
fs.writeFileSync(path.join(OUT, "duplicates.json"), JSON.stringify(dupGroups.sort((a, b) => a.kept.localeCompare(b.kept)), null, 1));
fs.writeFileSync(
  path.join(OUT, "unplayable.json"),
  JSON.stringify({ checked: now, ...probeStats, channels: unplayable.sort((a, b) => a.reason.localeCompare(b.reason) || a.name.localeCompare(b.name)) }, null, 1)
);

// M3U + XMLTV for other players (VLC, TiviMate, Jellyfin, etc.)
const xe = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;");
const tid = (c) => `ch${c.n}`;
let m3u = "#EXTM3U\n";
let xml = '<?xml version="1.0" encoding="UTF-8"?>\n<tv generator-info-name="free-tv-guide">\n';
const xt = (t) => new Date(t * 1000).toISOString().replace(/[-:T]/g, "").slice(0, 14) + " +0000";
for (const c of guide.channels) {
  m3u += `#EXTINF:-1 tvg-id="${tid(c)}" tvg-chno="${c.n}" tvg-logo="${xe(c.logo)}" group-title="${xe(c.cat)}",${c.name}\n${c.url}\n`;
  xml += `  <channel id="${tid(c)}"><display-name>${xe(c.name)}</display-name><icon src="${xe(c.logo)}"/></channel>\n`;
}
for (const c of guide.channels)
  for (const p of c.p)
    xml += `  <programme channel="${tid(c)}" start="${xt(p[0])}" stop="${xt(p[1])}"><title>${xe(p[2])}</title>${p[3] ? `<sub-title>${xe(p[3])}</sub-title>` : ""}${p[4] ? `<desc>${xe(p[4])}</desc>` : ""}</programme>\n`;
xml += "</tv>\n";
fs.writeFileSync(path.join(OUT, "channels.m3u"), m3u);
fs.writeFileSync(path.join(OUT, "epg.xml"), xml);
fs.writeFileSync(
  path.join(OUT, "index.html"),
  `<!doctype html><meta charset="utf-8"><title>Free TV Guide</title><body style="font-family:sans-serif;background:#111;color:#eee;padding:2em">
<h1>Free TV Guide data</h1><p>Built ${new Date(now * 1000).toUTCString()} · ${guide.channels.length} channels</p>
<ul><li><a style="color:#8cf" href="guide.json">guide.json</a> (Roku app)</li><li><a style="color:#8cf" href="unplayable.json">unplayable.json</a> (channels left out: copy-protected or dead)</li><li><a style="color:#8cf" href="channels.m3u">channels.m3u</a> + <a style="color:#8cf" href="epg.xml">epg.xml</a> (any IPTV player)</li></ul>
<table style="border-collapse:collapse">${guide.blocks.map((b) => `<tr><td style="padding:2px 12px">${b.start}s</td><td>${xe(b.name)}</td><td style="padding:2px 12px;color:#999">${guide.channels.filter((c) => c.cat === b.name).length}</td></tr>`).join("")}</table></body>`
);

const size = fs.statSync(path.join(OUT, "guide.json")).size;
console.log(`\nKept ${guide.channels.length} channels (dropped ${dropped}). guide.json = ${(size / 1024).toFixed(0)} KB`);
for (const b of guide.blocks) console.log(`  ${String(b.start).padStart(4)}  ${b.name}: ${guide.channels.filter((c) => c.cat === b.name).length}`);
for (const [k, v] of Object.entries(stats)) console.log(`  ${k}: ${v.kept}/${v.total} kept`);
