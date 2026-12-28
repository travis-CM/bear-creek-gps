// Web-app scenario checks, run in real Chromium (Playwright) against the app served locally.
// Usage (from the repo root):
//   python3 -m http.server 8766 >/dev/null 2>&1 &     (note its PID; kill only that PID afterwards)
//   NODE_PATH=$(npm root -g) node tests/verify.js
// External data hosts (Open-Meteo, NWS, USGS elevation, satellite tiles) are answered from the fixtures
// below, so no scenario depends on the network. Exit code 0 = all passed. Screenshots land next to this file.
const { chromium, devices } = require('playwright');
const fs = require('fs'), path = require('path');
const C = JSON.parse(fs.readFileSync(path.join(__dirname, '..', 'course.json'), 'utf8'));
const W = C.courses.West.holes;
const tee1 = W[0].line[0];
const fails = [], logs = [];
// Fixtures shaped like the real responses the app reads (see loadWx, loadNWS, elevAt and the tile layer in app.js).
// Times are built from the clock so the hourly window always covers "now".
const CT_OFF = -6 * 3600e3; // Chicago in CST, the offset the app assumes when it parses times
const hourStr = k => new Date(Math.floor((Date.now() + CT_OFF) / 3600e3 + k) * 3600e3).toISOString().slice(0, 16);
const dayStr = k => new Date(Date.now() + CT_OFF + k * 864e5).toISOString().slice(0, 10);
const OPEN_METEO = () => {
  const hrs = [...Array(48)].map((_, i) => i - 24);
  return {
    latitude: 32.86, longitude: -97.05, utc_offset_seconds: -21600, timezone: 'America/Chicago',
    current: { time: hourStr(0), temperature_2m: 61.3, relative_humidity_2m: 55, apparent_temperature: 59.8, surface_pressure: 990.4, wind_speed_10m: 9.2, wind_direction_10m: 185, wind_gusts_10m: 15.1, weather_code: 1, precipitation: 0 },
    hourly: { time: hrs.map(hourStr), temperature_2m: hrs.map(() => 61), wind_speed_10m: hrs.map(() => 9), wind_direction_10m: hrs.map(() => 185), wind_gusts_10m: hrs.map(() => 15), precipitation_probability: hrs.map(() => 5) },
    daily: { time: [dayStr(0), dayStr(1)], sunrise: [dayStr(0) + 'T07:12', dayStr(1) + 'T07:12'], sunset: [dayStr(0) + 'T17:31', dayStr(1) + 'T17:31'] }
  };
};
const NWS_OBS = () => ({ properties: { timestamp: new Date().toISOString(), temperature: { value: 16.1 }, windSpeed: { value: 14.5 }, windDirection: { value: 170 }, windGust: { value: null }, barometricPressure: { value: 101500 }, relativeHumidity: { value: 52 } } });
const PIXEL_PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==', 'base64');
const fixtureFor = host => {
  if (host === 'api.open-meteo.com') return { contentType: 'application/json', body: JSON.stringify(OPEN_METEO()) };
  if (host === 'api.weather.gov') return { contentType: 'application/geo+json', body: JSON.stringify(NWS_OBS()) };
  if (host === 'epqs.nationalmap.gov') return { contentType: 'application/json', body: JSON.stringify({ value: 612.4 }) };
  if (host === 'server.arcgisonline.com') return { contentType: 'image/png', body: PIXEL_PNG };
  return null;
};
const ok = (name, cond, info) => { (cond ? logs : fails).push(`${cond ? 'PASS' : 'FAIL'} ${name}${info !== undefined ? ' :: ' + JSON.stringify(info) : ''}`); };
(async () => {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ ...devices['iPhone 13'], geolocation: { latitude: tee1[0], longitude: tee1[1] }, permissions: ['geolocation'] });
  // every external data host is answered locally; anything else still goes to the network
  await ctx.route('**/*', route => {
    const u = new URL(route.request().url()); const f = fixtureFor(u.hostname);
    return f ? route.fulfill({ status: 200, ...f }) : route.continue();
  });
  const page = await ctx.newPage();
  const errors = [];
  // a failed load of an external host (not localhost) is the network's problem, not the app's: it is not counted
  const externalLoadFail = m => /Failed to load resource/.test(m.text()) && !/^https?:\/\/(localhost|127\.0\.0\.1)[:/]/.test(m.location().url || '') && !!m.location().url;
  page.on('console', m => { if ((m.type() === 'error' || m.type() === 'warning') && !externalLoadFail(m)) errors.push(m.type() + ': ' + m.text()); });
  page.on('pageerror', e => errors.push('pageerror: ' + e.message));
  page.on('dialog', d => d.accept());
  await page.goto('http://localhost:8766/', { waitUntil: 'networkidle' });
  await page.waitForFunction(() => typeof C !== "undefined" && C && document.querySelector('#main').textContent.includes('New round'));
  ok('boot clean', errors.length === 0, errors);
  ok('Leaflet vendored and loaded', await page.evaluate(() => typeof L !== 'undefined' && !!L.TileLayer && !!L.Map.prototype.setBearing));
  // pref migration: old prefs without start/players
  await page.evaluate(() => { localStorage.clear(); localStorage.setItem('bcgps_pref_v1', JSON.stringify({ course: 'West', tee: 'Blue', mode: 'solo' })); });
  await page.reload({ waitUntil: 'networkidle' });
  await page.waitForFunction(() => typeof C !== "undefined" && C && document.querySelector('#main').textContent.includes('New round'));
  ok('old prefs get start=1 and 4 players', await page.evaluate(() => pref.start === 1 && pref.players.length === 4), await page.evaluate(() => pref));
  // start a solo round via the real function
  await page.evaluate(() => { pref.mode = 'solo'; startRound(); });
  ok('round started on hole 1', await page.evaluate(() => S && S.cur === 1 && S.order[0] === 1));
  const run = (fn, arg) => page.evaluate(fn, arg);
  // 1: override then shots then complete -> every total agrees
  let r = await run(() => { bump(1); logShot(1, null, 'Drive'); logShot(1, null, 'Putt'); completeHole(); return { rel: rel(1), tot: totals(), sum: roundSummary(S), stats: roundStats(S).rel, cur: S.cur }; });
  ok('override then 2 shots: rel/totals/summary/stats all -2', r.rel === -2 && r.tot.r === -2 && r.sum.rr === -2 && r.stats === -2 && r.cur === 2, r);
  // 2: 5 shots then auto-advance with "Later": hole still counts
  r = await run(() => { for (let i = 0; i < 5; i++) logShot(2, null, 'Drive'); advanceFrom(2); const prompt = !!document.querySelector('#modal .sheet'); closeModal(); return { done: S.holes[2].done, tot: totals(), prompt, cur: S.cur, view: viewHole }; });
  ok('advance with 5 shots logged: done, counted in totals, prompt shown', r.done === true && r.tot.thru === 2 && r.tot.r === -1 && r.prompt && r.cur === 3, r);
  // 3: complete a browsed hole (a ± of 0 = par entered first; an empty hole asks instead, see scenario L): round does not move or end
  r = await run(() => { goHole(18, false); bump(0); completeHole(); const a = { ended: !!S.ended, cur: S.cur, view: viewHole }; goHole(5, false); bump(0); completeHole(); return { ...a, cur2: S.cur, done5: S.holes[5].done }; });
  ok('complete 18 while on 3: not ended; complete 5: cur stays 3, 5 marked done', !r.ended && r.cur === 3 && r.cur2 === 3 && r.done5, r);
  // 4: goBackTo undoes timestamps
  r = await run(() => { goHole(3, true); S.holes[3] = { shots: [], adj: null, done: false, gpsIn: 1000, startTs: 1000 }; advanceFrom(3); S.holes[3].gpsOut = 2000; const nx = S.cur; const before = { nxStart: S.holes[nx].startTs }; goBackTo(3); return { before, gpsOut: S.holes[3].gpsOut, done3: S.holes[3].done, nxStart: S.holes[nx].startTs, cur: S.cur, nx }; });
  ok('goBackTo clears gpsOut/done on 3 and startTs on the hole we jumped to', r.gpsOut === undefined && r.done3 === false && r.nxStart === undefined && r.cur === 3, r);
  // 5: putts per hole ignores holes scored by number only
  r = await run(() => { setHoleScore(7, 4); setHoleScore(8, 3); const s = roundStats(S); return { ph: s.ph, putts: s.putts, thru: s.thru }; });
  ok('number-only holes add no putt-holes', r.ph === 2 && r.putts === 1 && r.thru >= 4, r); // holes 1 and 2 have logged shots, 7 and 8 do not
  // 6: stale adj cleared when shots deleted
  r = await run(() => { goHole(9, false); bump(2); logShot(9, null, 'Drive'); delShot(9, 0); return { rel: rel(9), adj: S.holes[9].adj }; });
  ok('delete last shot leaves no stale ± score', r.rel === null && r.adj === null, r);
  // 7: storage full -> banner
  r = await run(() => { const o = Storage.prototype.setItem; Storage.prototype.setItem = () => { throw new Error('quota'); }; logShot(9, null, 'Drive'); const e = saveErr, b = document.querySelector('#banner').textContent; Storage.prototype.setItem = o; save(); return { e, b, after: saveErr }; });
  ok('quota failure sets saveErr and shows banner; clears after a good save', r.e === true && /storage is full/i.test(r.b) && r.after === false, r);
  // 8: GPS hole tracking: accuracy gate and candidate reset
  r = await run(() => {
    const p5 = C.courses.West.holes[4].line[1] || C.courses.West.holes[4].line[0];
    gpsCand = null; gps = { p: p5, acc: 60, ts: Date.now() }; trackHoleByGPS(); const a = gpsCand;
    gps.acc = 5; trackHoleByGPS(); const b = gpsCand && gpsCand.n;
    gpsCand.ts -= 31000; gpsCand.last -= 70000; trackHoleByGPS(); const c = gpsCand && (Date.now() - gpsCand.ts < 5000); // gap -> restarted dwell, not switched
    const hole = S.gpsHole; gpsCand.ts -= 31000; trackHoleByGPS(); return { a, b, c, hole, after: S.gpsHole };
  });
  ok('weak fix ignored; gap restarts dwell; 30 s dwell then switches', r.a === null && r.b === 5 && r.c === true && r.hole !== 5 && r.after === 5, r);
  // 9: manualMe clears on hole change
  r = await run(() => { manualMe = [32.86, -97.05]; goHole(6, false); return manualMe; });
  ok('manual position cleared when changing hole', r === null, r);
  // 10: dictation
  r = await run(() => { S.mode = 'scramble'; S.players = ['Travis', 'Drew', 'Chris', 'Mike']; const f = t => parseDictation(t, 1).map(x => [x.p, x.t, x.g ? x.g.kind : undefined]); const out = {
    a: f('Travis driver, two putts'), b: f('Travis four putts'), c: f('Travis to putts'), d: f('Drew drives'), e: f('Mike chips'), g: f('Chris irons it'), h: f('Travis putter'), i: f('Travis chipped on and two putts'), j: f('Drew mulligan off the tee') };
    S.players = ['Samuel', 'Samantha', '', '']; out.k = f('sam drive'); S.players = ['Sam', 'Dan', '', '']; out.l = f('Sam sand shot'); S.mode = 'solo'; S.players = ['Me']; return out; });
  ok('"Travis driver, two putts" -> drive + 2 putts all Travis', JSON.stringify(r.a) === JSON.stringify([[0, 'Drive', undefined], [0, 'Putt', undefined], [0, 'Putt', undefined]]), r.a);
  ok('"four putts" -> 4', r.b.length === 4 && r.b.every(x => x[1] === 'Putt' && x[0] === 0), r.b);
  ok('"to putts" -> 2', r.c.length === 2, r.c);
  ok('drives/chips/irons/putter typed', r.d[0][1] === 'Drive' && r.e[0][1] === 'Chip' && r.g[0][1] === 'Approach' && r.h[0][1] === 'Putt', [r.d, r.e, r.g, r.h]);
  ok('"chipped on and two putts" keeps Travis on the putts', r.i.length === 3 && r.i.every(x => x[0] === 0), r.i);
  ok('mulligan still a single gimmick', r.j.length === 1 && r.j[0][2] === 'Mulligan', r.j);
  ok('ambiguous 3-letter prefix -> nobody', r.k.length === 1 && r.k[0][0] === null, r.k);
  ok('exact name wins over prefix', r.l[0][0] === 0 && r.l[0][1] === 'Chip', r.l);
  // 10b: dictation "Again": the aborted recognizer must not write into the new sheet
  r = await run(async () => {
    window.webkitSpeechRecognition = class { start() {} abort() { setTimeout(() => { this.onerror && this.onerror({ error: 'aborted' }); this.onend && this.onend(); }, 0); } };
    startDictation(); startDictation(); await new Promise(res => setTimeout(res, 100));
    const status = document.querySelector('#dictStatus').textContent; const live = !!dictRec; closeModal(); const after = dictRec;
    const two = parseDictation('Chris going to putt', 1).length, plural = parseDictation('Chris to putts', 1).length;
    return { status, live, after, two, plural };
  });
  ok('"Again" keeps the new recognizer listening; closeModal stops it', /Listening/.test(r.status) && r.live && r.after === null, r);
  ok('"going to putt" is one putt, "to putts" is two', r.two === 1 && r.plural === 2, r);
  // 11: hazards from Blue tee: carry must be along the line, never the far corner of a lake
  r = await run(() => { const out = {}; for (const [cn, n] of [['West', 4], ['West', 2], ['West', 13], ['West', 7], ['West', 1], ['West', 6], ['West', 11], ['West', 12], ['West', 14]]) { const h = C.courses[cn].holes[n - 1]; const from = teePos(h, 'Blue'); const pin = greenC(h); const D = yds(from, pin); out[cn + n] = { D: Math.round(D), hz: hazardsFrom(from, h).map(z => [z.name, Math.round(z.reach), z.carry == null ? null : Math.round(z.carry)]) }; } return out; });
  const allSane = Object.values(r).every(o => o.hz.every(z => z[1] <= 300 && (z[2] === null || (z[2] >= z[1] && z[2] <= o.D + 30))));
  ok('hazard carry >= reach and never beyond the pin + 30 (or blank)', allSane, r);
  // --- multi-club and sweep-2 scenarios ---
  // A: a round on a course missing from today's data is hidden, never deleted
  r = await run(() => { const all = JSON.parse(localStorage.getItem('bcgps_rounds_v1')); all.rW = {id: 'rW', name: 'W', course: 'Whitworth', tee: 'Junior', mode: 'solo', players: ['Me'], order: [...Array(18)].map((_, i) => i + 1), started: 1, cur: 1, holes: {}}; localStorage.setItem('bcgps_rounds_v1', JSON.stringify(all));
    const keep = C.courses.Whitworth; delete C.courses.Whitworth; const shown = Object.keys(rounds()).includes('rW'); save(); const still = !!JSON.parse(localStorage.getItem('bcgps_rounds_v1')).rW; C.courses.Whitworth = keep; const back = Object.keys(rounds()).includes('rW'); return { shown, still, back }; });
  ok('round on a missing course is hidden but survives save()', r.shown === false && r.still === true && r.back === true, r);
  // B: creek lines stay open, bunkers are closed, Whitworth 15 hazards sane
  r = await run(() => { let openW = 0, openB = 0; for (const cn in C.courses) for (const h of C.courses[cn].holes) for (const z of h.hz) { const P = z.p, c = P[0][0] === P[P.length - 1][0] && P[0][1] === P[P.length - 1][1]; if (!c) { if (z.t === 'b') openB++; else openW++; } }
    const keepS = S; S = {course: 'Whitworth', tee: 'Blue', holes: {}, order: [...Array(18)].map((_, i) => i + 1), cur: 15}; const h = C.courses.Whitworth.holes[14]; const hz = hazardsFrom(teePos(h, 'Blue'), h).map(z => [z.name, Math.round(z.reach), z.carry == null ? null : Math.round(z.carry)]); S = keepS; return { openW, openB, hz }; });
  ok('creek lines open, bunkers closed, Whitworth 15 hazards sane', r.openW > 0 && r.openB === 0 && r.hz.every(z => z[1] <= 300 && (z[2] === null || z[2] >= z[1])), r);
  // C: Watch commands respect the hole
  r = await run(() => { const cur = S.cur, before = hs(cur).shots.length; const other = S.order.find(n => n !== cur && S.holes[n] && S.holes[n].done); const ob = hs(other).shots.length;
    bcNative.cmd('shot', other); const a = hs(other).shots.length; bcNative.cmd('shot', cur); const b = hs(cur).shots.length; bcNative.cmd('undo', cur); const c = hs(cur).shots.length;
    return { other, ob, a, before, b, c }; });
  ok('Watch shot on a finished hole ignored; on the current hole logged and undone', r.a === r.ob && r.b === r.before + 1 && r.c === r.before, r);
  // D: autoClub needs a real fix and respects the user's pick
  r = await run(() => { const keepS = S; S = null; const p = C.courses.Hogan.holes[0].line[0]; pref.course = 'West'; autoClubDone = false; gps = { p, acc: 150, ts: Date.now() }; autoClub(); const coarse = pref.course; gps.acc = 8; autoClub(); const fine = pref.course; setCourse('West'); gps = { p, acc: 8, ts: Date.now() }; autoClub(); const after = pref.course; S = keepS; return { coarse, fine, after }; });
  ok('autoClub ignores a coarse fix, switches on a good one, never overrides a user pick', r.coarse === 'West' && r.fine === 'Hogan' && r.after === 'West', r);
  // E: finished round can be reopened; pending-score banner after Later
  r = await run(() => { S.ended = Date.now(); tab = 'card'; render(); const btn = /Reopen round/.test(document.querySelector('#main').textContent); reopenRound(); const re = { ended: S.ended, tab };
    const n = S.cur, i = S.order.indexOf(n); S.holes[n] = { shots: [], adj: null, done: false }; advanceFrom(n); const prompt = !!document.querySelector('#modal .sheet'); closeModal(); render(); const banner = document.querySelector('#banner').textContent; return { btn, re, prompt, banner, pend: S.pendingScore, n }; });
  ok('reopen works; "Later" on a strokeless hole leaves a reminder banner', r.btn && r.re.ended === null && r.re.tab === 'hole' && r.prompt && /no score yet/.test(r.banner) && r.pend === r.n, r);
  r = await run(() => { const n = S.pendingScore || S.order[S.order.indexOf(S.cur) - 1]; goHole(n, false); bump(1); const gone = !/no score yet/.test(document.querySelector('#banner').textContent); goHole(S.cur, false); return { gone }; });
  ok('a ± entry clears the reminder', r.gone, r);
  // F: no layup on par 3s; green slope only near the green; top strip present; no-GPS state visible
  r = await run(() => { const h3 = C.courses.West.holes.find(h => h.par === 3); const li = layupInfo(teePos(h3, 'Blue'), h3.n); goHole(h3.n, false); gps = null; manualMe = null; const top = liveHtml('top'), body = liveHtml(); const far = /Green slope/.test(body);
    manualMe = fromXY([0, -25], greenC(h3)); const near = /Green slope/.test(liveHtml()); manualMe = null; return { layup: !!li.layup, strip: /H\d+ · Par/.test(top) && /F <b>/.test(top), nogps: /nogps/.test(top) && /from the tee/i.test(top), far, near }; });
  ok('par 3 has no layup; slope card only near the green; strip and no-GPS state shown', !r.layup && r.strip && r.nogps && !r.far && r.near, r);
  // G: aged weather is kept (no wind) instead of blanked
  r = await run(() => { const kM = wxModel, kO = wxObs, kW = wx; wxModel = { club: 'bc', fetchedAt: Date.now() - 120 * 60e3, ts: Date.now(), current: { temperature_2m: 70, relative_humidity_2m: 50, surface_pressure: 995, wind_speed_10m: 15, wind_direction_10m: 180, wind_gusts_10m: 20 } }; wxObs = null; combineWx(); const out = { have: !!wx, aged: wx && wx.aged, wind: wx && wx.current.wind_speed_10m, min: wx && wx.ageMin }; wxModel = kM; wxObs = kO; wx = kW; return out; });
  ok('2-hour-old weather is kept as aged with wind dropped', r.have && r.aged === true && r.wind === 0 && r.min >= 119, r);
  // H: a Whitworth Junior round resumes with its tee
  r = await run(() => { const keepS = S; S = { id: 'rJ', name: 'J', course: 'Whitworth', tee: 'Junior', mode: 'solo', players: ['Me'], order: [...Array(18)].map((_, i) => i + 1), started: Date.now(), cur: 15, holes: {} }; fixTee(S); viewHole = 15; tab = 'hole'; render(); const t = document.querySelector('#main').textContent; const out = { tee: S.tee, bad: /NaN|undefined/.test(t), yds: /65 yds \(Junior\)/.test(t) }; S = keepS; viewHole = S.cur; render(); return out; });
  ok('Whitworth Junior round keeps its tee and renders', r.tee === 'Junior' && !r.bad && r.yds, r);
  // I: a Lake Kiowa Green round renders its card yardage, KGLE weather and no NaN
  r = await run(() => { const keepS = S; S = { id: 'rK', name: 'K', course: 'Kiowa', tee: 'Green', mode: 'solo', players: ['Me'], order: [...Array(18)].map((_, i) => i + 1), started: Date.now(), cur: 6, holes: {} }; fixTee(S); viewHole = 6; tab = 'hole'; render(); const t = document.querySelector('#main').textContent; const out = { tee: S.tee, club: clubOf('Kiowa'), stn: wxStn()[0], bad: /NaN|undefined/.test(t), yds: /562 yds \(Green\)/.test(t) }; S = keepS; viewHole = S.cur; render(); return out; });
  ok('Lake Kiowa Green round renders with KGLE weather', r.club === 'lk' && r.stn === 'KGLE' && r.tee === 'Green' && !r.bad && r.yds, r);
  // J: the elevation grids line up with the ground: USGS point elevations (ft, EPQS 2026-12-27) at tees on every course
  const EL = [{'c': 'West', 'p': [32.861722, -97.059101], 'ft': 533.7}, {'c': 'West', 'p': [32.86002, -97.060367], 'ft': 502.7}, {'c': 'West', 'p': [32.866837, -97.060581], 'ft': 504.8}, {'c': 'East', 'p': [32.861548, -97.058098], 'ft': 532.2}, {'c': 'East', 'p': [32.854206, -97.054895], 'ft': 512.6}, {'c': 'East', 'p': [32.861196, -97.052687], 'ft': 530.5}, {'c': 'Hogan', 'p': [32.999672, -97.184673], 'ft': 624.6}, {'c': 'Hogan', 'p': [32.992768, -97.17969], 'ft': 639.3}, {'c': 'Hogan', 'p': [33.00225, -97.195279], 'ft': 593.2}, {'c': 'Whitworth', 'p': [33.005068, -97.188533], 'ft': 560.7}, {'c': 'Whitworth', 'p': [33.010893, -97.190044], 'ft': 593.0}, {'c': 'Whitworth', 'p': [33.001683, -97.173414], 'ft': 623.7}, {'c': 'Kiowa', 'p': [33.570119, -97.014057], 'ft': 713.0}, {'c': 'Kiowa', 'p': [33.589074, -97.018968], 'ft': 740.2}, {'c': 'Kiowa', 'p': [33.56457, -97.017577], 'ft': 699.9}];
  r = await run(async (EL) => { const keep = pref.course, keepS = S; S = null; const out = []; for (const e of EL) { pref.course = e.c; const k = clubOf(e.c); for (let i = 0; i < 50 && !DEMS[k]; i++) { loadDEM(); await new Promise(f => setTimeout(f, 100)); } out.push([e.c, +(elevAt(e.p) - e.ft).toFixed(1)]); } pref.course = keep; S = keepS; render(); return out; }, EL);
  ok('elevation grids match USGS points within 3 ft on every course', r.every(x => Math.abs(x[1]) < 3), r);
  // K: Lake Kiowa's water, measured along the hole (yards from the Black tee; shoreline from OSM, checked against imagery)
  r = await run(() => { const keep = [pref.course, pref.tee, S]; pref.course = 'Kiowa'; pref.tee = 'Black'; S = null; const o = {}; for (const n of [1, 4, 7, 9, 12, 13, 16]) { const h = H(n); o[n] = hazardsFrom(teePos(h, 'Black'), h).filter(z => z.t === 'w').map(z => [Math.round(z.reach), z.carry == null ? null : Math.round(z.carry)]); } pref.course = keep[0]; pref.tee = keep[1]; S = keep[2]; return o; });
  { const near = (p, q) => p && Math.abs(p[0] - q[0]) <= 6 && Math.abs(p[1] - q[1]) <= 6;
    ok('Lake Kiowa water carries are right on 4, 7, 9, 13 and 16; none invented on 1 and 12', near(r[4][0], [55, 159]) && near(r[7][0], [189, 195]) && near(r[9][0], [12, 144]) && near(r[13][0], [40, 125]) && near(r[16][0], [299, 385]) && !r[1].length && !r[12].length, r); }
  // L: the Finish tile: +/- starts an empty hole at par, a double tap cannot complete the hole, a deliberate one can
  r = await run(async () => { const keep = [pref.course, pref.tee, pref.mode, S, viewHole]; pref.course = 'Kiowa'; pref.tee = 'Green'; pref.mode = 'scramble'; startRound(); finishSheet(); const btn = () => [...document.querySelectorAll('#modal button')].find(b => /Complete hole/.test(b.textContent)); bump(1); const first = rel(1); bump(1); const second = rel(1); finishSheet(); btn().click(); const dbl = [S.cur, !!hs(1).done]; await new Promise(f => setTimeout(f, 600)); btn().click(); const out = { first, second, dbl, cur: S.cur, done: !!hs(1).done, score: rel(1) }; closeModal(); const id = S.id; S = null; const all = JSON.parse(localStorage.getItem('bcgps_rounds_v1') || '{}'); delete all[id]; localStorage.setItem('bcgps_rounds_v1', JSON.stringify(all)); [pref.course, pref.tee, pref.mode, S, viewHole] = keep; save(); render(); return out; });
  ok('Finish tile: first tap is par, double tap is ignored, Complete keeps the score and moves on', r.first === 0 && r.second === 1 && r.dbl[0] === 1 && !r.dbl[1] && r.done && r.score === 1 && r.cur === 2, r);
  // M: a Finish sheet left open while GPS moves on never scores the next hole; the tail of a double tap never logs a shot there
  r = await run(async () => { const keep = [pref.course, pref.tee, pref.mode, S, viewHole]; pref.course = 'Kiowa'; pref.tee = 'Green'; pref.mode = 'scramble'; startRound(); finishSheet(); const plus = document.querySelector('#modal [aria-label="One stroke more"]'); S.cur = 2; viewHole = 2; plus.click(); const out = { h1: rel(1), h2: rel(2), open: !!document.querySelector('#modal').innerHTML }; viewHole = 1; S.cur = 1; logShot(1, 0); completeHole(); const b = () => document.querySelectorAll('#holeDock .players button')[1]; b().click(); out.tail = counted(hs(2)); await new Promise(f => setTimeout(f, 550)); b().click(); out.real = counted(hs(2)); closeModal(); const id = S.id; S = null; const all = JSON.parse(localStorage.getItem('bcgps_rounds_v1') || '{}'); delete all[id]; localStorage.setItem('bcgps_rounds_v1', JSON.stringify(all)); [pref.course, pref.tee, pref.mode, S, viewHole] = keep; save(); render(); return out; });
  ok('a stale Finish sheet and a double tap never touch the next hole', r.h1 == null && r.h2 == null && !r.open && r.tail === 0 && r.real === 1, r);
  // 12: no NaN anywhere on hole/card/info after render
  r = await run(() => { const out = {}; for (const t of ['hole', 'card', 'pins', 'info']) { tab = t; render(); out[t] = /NaN|undefined/.test(document.querySelector('#main').textContent); } tab = 'hole'; render(); return out; });
  ok('no NaN/undefined text on any tab', Object.values(r).every(v => !v), r);
  // 13: liveUpdate does not rewrite unchanged DOM
  r = await run(() => { liveUpdate(); const el = document.querySelector('#liveTop').firstElementChild; liveUpdate(); return el === document.querySelector('#liveTop').firstElementChild; });
  ok('liveUpdate keeps the same top DOM node when nothing changed', r === true);
  // 14: photo remove path renders without photo
  r = await run(() => { tab = 'pins'; render(); const t = document.querySelector('#main').textContent; tab = 'hole'; render(); return /Take photo/.test(t); });
  ok('pins tab renders without a photo', r);
  // 15: reload resumes
  await page.reload({ waitUntil: 'networkidle' });
  await page.waitForFunction(() => typeof C !== "undefined" && C && typeof S !== "undefined" && S);
  r = await run(() => ({ cur: S.cur, thru: totals().thru }));
  ok('round resumes after reload', r.cur === 4 && r.thru >= 4, r); // scenario E advanced the round from 3 to 4
  // 16: forceUpdate offline refuses and stays put
  await ctx.setOffline(true);
  const url0 = page.url(); await run(() => forceUpdate()); await page.waitForTimeout(500);
  ok('forceUpdate offline does nothing', page.url() === url0);
  await ctx.setOffline(false);
  // 17: service worker + precache
  r = await run(async () => { const reg = await navigator.serviceWorker.getRegistration(); const keys = await caches.keys(); const vk = keys.find(k => /^bcgps-v\d+$/.test(k)); const c = await caches.open(vk || 'bcgps-v0'); const ks = (await c.keys()).map(q => new URL(q.url).pathname); return { active: !!(reg && reg.active), keys, hasVendor: ks.some(k => k.endsWith('vendor/leaflet.js')), hasApp: ks.some(k => k.endsWith('/app.js')), hasTcc: ks.some(k => k.endsWith('/dem_tcc.bin')), hasLk: ks.some(k => k.endsWith('/dem_lk.bin')), count: ks.length }; });
  ok('SW active, versioned precache holds vendor + app.js + dem_tcc.bin + dem_lk.bin', r.active && r.hasVendor && r.hasApp && r.hasTcc && r.hasLk, r);

  // ===== 2026-12 audit fixes =====
  const kiowa = (mode = 'solo') => run(m => { closeModal(); S = null; window.confirm = () => true; localStorage.removeItem('bcgps_rounds_v1'); pref.course = 'Kiowa'; pref.tee = 'Green'; pref.mode = m; pref.start = 1; pref.players = ['Travis', 'Chris', 'Drew', 'Sam']; gps = null; gpsCand = null; startRound(); }, mode);
  // K: a score entered with ± or the prompt is final on a finished hole
  await kiowa('scramble');
  r = await run(() => { const sc = n => H(n).par + rel(n), out = {};
    bump(1); bump(1); bump(1); completeHole(); goHole(1, false); out.start = sc(1);
    logShot(1, 0, null, { kind: 'String', note: '', counts: false }); out.gimmick = sc(1);
    logShot(1, 0, 'Drive'); out.shot = sc(1); delShot(1, 1); out.del = sc(1); delShot(1, 0); out.delGimmick = sc(1); gimme(); out.gimme = sc(1);
    goHole(2, false); logShot(2, 0); logShot(2, 1); logShot(2, 2); advanceFrom(2); setHoleScore(2, 5); out.prompt = sc(2); goHole(2, false); delShot(2, 0); out.promptDel = sc(2); bcNative.cmd('undo', 2); out.promptUndo = sc(2);
    return { ...out, tot: totals() }; });
  ok('± and prompt scores survive gimmick, extra shot, shot delete, gimme and undo', ['start', 'gimmick', 'shot', 'del', 'delGimmick', 'gimme'].every(k => r[k] === 6) && r.prompt === 5 && r.promptDel === 5 && r.promptUndo === 5 && r.tot.str === 11 && r.tot.thru === 2, r);
  r = await run(() => { goHole(3, true); bump(1); bump(1); logShot(3, 0, null, { kind: 'Kick', note: '', counts: false }); const keep = rel(3); logShot(3, 0); const live = rel(3); goHole(5, false); for (let i = 0; i < 9; i++) bump(-1); const floor = H(5).par + rel(5); S.holes[5] = undefined; delete S.holes[5]; return { keep, live, par: H(3).par, floor }; });
  ok('on a hole still being played: a free gimmick keeps the ±, a real stroke takes over; ± cannot go below 1', r.keep === 1 && r.live === 1 - r.par && r.floor === 1, r);
  // L: Complete / Gimme on an empty hole ask; nothing is booked; the pick closes the hole and moves on
  await kiowa();
  r = await run(() => { const sheet = () => (document.querySelector('#modal .sheet') || {}).textContent || '', out = {};
    completeHole(); out.sheet = /Hole 1: what was your score/.test(sheet()); out.par = document.querySelector('#modal .scores .pri').textContent; out.thru0 = totals().thru; out.cur0 = S.cur;
    closeModal(); out.afterCancel = [S.cur, totals().thru, S.holes[1].done];
    completeHole(); setHoleScore(1, 5, true); out.pick = [S.cur, viewHole, totals().str, sheet() === ''];
    gimme(); out.gSheet = /Hole 2: what/.test(sheet()); setHoleScore(2, 4, true); out.g = [S.cur, totals().str];
    bump(1); out.label = document.querySelector('#scoreCard').textContent; gimme(); out.gManual = [S.cur, H(3).par + rel(3), S.holes[3].shots.length]; // hole 3 set by ±: closed as it is
    logShot(4, null); logShot(4, null); gimme(); out.gStrokes = [S.cur, counted(S.holes[4])]; return out; });
  ok('Complete on an empty hole prompts with par marked; Cancel books nothing; a pick advances', r.sheet && /^4Par/.test(r.par) && r.thru0 === 0 && r.cur0 === 1 && r.afterCancel[0] === 1 && r.afterCancel[1] === 0 && !r.afterCancel[2] && r.pick[0] === 2 && r.pick[1] === 2 && r.pick[2] === 5 && r.pick[3], r);
  ok('Gimme: empty hole asks, a ± score is closed unchanged (and the button says so), strokes get +1', r.gSheet && r.g[0] === 3 && r.g[1] === 9 && /Gimme: close hole 3 with your/.test(r.label) && r.gManual[0] === 4 && r.gManual[2] === 0 && r.gStrokes[0] === 5 && r.gStrokes[1] === 3, r);
  r = await run(() => { goHole(4, false); const lab = document.querySelector('#scoreCard').textContent, q = document.querySelector('#holeDock').textContent; let asked = ''; window.confirm = m => { asked = m; return false; }; gimme(); const no = counted(S.holes[4]); window.confirm = () => true; gimme(); return { lab: /add a stroke to finished hole 4/.test(lab), q: /adds a stroke/.test(q), asked, no, yes: counted(S.holes[4]), cur: S.cur }; });
  ok('Gimme on a finished hole says so and asks first; the round stays put', r.lab && r.q && /already finished with 3/.test(r.asked) && r.no === 3 && r.yes === 4 && r.cur === 5, r);
  r = await run(() => { goHole(4, false); while (S.holes[4].shots.length) delShot(4, 0); const a = { rel: rel(4), done: S.holes[4].done, banner: document.querySelector('#banner').textContent }; window.confirm = () => false; logShot(4, null); delShot(4, 0); const kept = S.holes[4].shots.length; window.confirm = () => true; delShot(4, 0); return { ...a, kept }; });
  ok('a finished hole whose last shot is deleted has no score (not a par); deleting asks first', r.rel === null && r.done === false && /Hole 4 has no score yet/.test(r.banner) && r.kept === 1, r);
  // M: moving on with "make current": forward closes and asks, backward does neither; a 9 can be picked and is highlighted
  r = await run(() => { const sheet = () => !!document.querySelector('#modal .sheet'), out = {}; goHole(5, true); logShot(5, null); logShot(5, null); goHole(4, true); out.back = [S.holes[5].done, sheet()]; goHole(5, true); out.empty = sheet();
    for (let i = 0; i < 7; i++) logShot(5, null); goHole(7, true); out.fwd = [S.holes[5].done, sheet(), document.querySelector('#modal .scores .pri').textContent, /Still on 5/.test(document.querySelector('#modal').textContent)]; closeModal(); out.thru = totals().thru;
    tab = 'card'; logShot(7, null); render(); const row = [...document.querySelectorAll('table.rnd tr')].find(t => t.cells[0].textContent === '7'); out.row = row.cells[4].textContent + '|' + row.cells[5].textContent; const nv = navigator.share; let txt = ''; Object.defineProperty(navigator, 'share', { value: o => { txt = o.text; return Promise.resolve(); }, configurable: true }); shareCard(); out.share7 = /#7 /.test(txt); out.share5 = /#5 par \d: 9 /.test(txt); tab = 'hole'; render(); return out; });
  ok('leaving a hole with strokes: forward counts it and asks, backward leaves it open; an empty hole is not asked about', r.back[0] === false && !r.back[1] && !r.empty && r.fwd[0] === true && r.fwd[1] && /^9/.test(r.fwd[2]) && r.fwd[3], r);
  ok('a hole still being played shows its strokes, no ± and is not shared', r.row === '1…|' && !r.share7 && r.share5, r);
  // N: armed map taps do not survive a hole or tab change
  r = await run(() => { const out = {}; tapMode = 'pin'; stepHole(1); out.step = tapMode; onMapTap([33.57, -97.017]); out.pin = !!hs(viewHole).pin; tapMode = 'me'; document.querySelector('#tabs [data-t=card]').click(); document.querySelector('#tabs [data-t=hole]').click(); out.tab = tapMode;
    const c = S.cur; viewHole = c; tapMode = 'pin'; advanceFrom(c); closeModal(); out.adv = tapMode; tab = 'pins'; render(); document.querySelector('.pinrow button[aria-label^="Place the pin"]').click(); out.fromPins = [tab, tapMode, viewHole]; tapMode = 'target'; target = null; return out; });
  ok('Set pin / Me disarmed by a hole change, tab change and auto-advance; the Pins button still arms it', r.step === 'target' && !r.pin && r.tab === 'target' && r.adv === 'target' && r.fromPins.join() === 'hole,pin,1', r);
  // O: tees, format and names can be corrected mid-round with every score kept
  await kiowa('scramble');
  r = await run(() => { setHoleScore(1, 5); goHole(2, true); logShot(2, 1); logShot(2, 2); tab = 'card'; setOpen = true; render(); const before = totals().str, y0 = H(1).yds[tee()];
    [...document.querySelectorAll('#roundSet .tees button')].find(b => /Silver/.test(b.textContent)).click(); const out = { y0, y1: H(1).yds[tee()], open: document.querySelector('#roundSet').open };
    const inp = document.querySelectorAll('#roundSet input')[1]; inp.value = 'Mike '; inp.dispatchEvent(new Event('input')); inp.dispatchEvent(new Event('change')); setMode('solo'); out.solo = counted(S.holes[2]); setMode('scramble');
    const st = JSON.parse(localStorage.getItem('bcgps_rounds_v1'))[S.id]; out.saved = [st.tee, st.players[1], st.holes[1].adj, st.holes[2].shots.length]; tab = 'hole'; render(); out.dock = document.querySelector('#holeDock').textContent; out.after = totals().str; out.before = before; S.players = ['', '', '', '']; render(); out.blank = document.querySelectorAll('#holeDock .players button').length; return out; });
  ok('tee, name and format edited mid-round: scores and shots kept, saved, shown', r.y0 !== r.y1 && r.open && r.saved.join() === 'Silver,Mike,1,2' && r.solo === 2 && r.after === r.before && /Mike/.test(r.dock) && r.blank === 5, r);
  // P: finishing names what is missing, offers the hole, and lands on the final card
  await kiowa();
  r = await run(() => { const T = () => document.querySelector('#modal').textContent, out = {}; for (let n = 1; n <= 17; n++) { if (n === 3 || n === 7) continue; setHoleScore(n, H(n).par); } goHole(7, false); logShot(7, null); logShot(7, null); logShot(7, null); goHole(18, true); bump(0); completeHole();
    out.ask = T(); out.ended0 = S.ended; [...document.querySelectorAll('#modal button')].find(b => /Go to hole 3/.test(b.textContent)).click(); out.p3 = [viewHole, /Hole 3: what/.test(T())]; setHoleScore(3, 4, true); out.back = T(); [...document.querySelectorAll('#modal button')].find(b => b.textContent === 'Finish round').click();
    out.end = [!!S.ended, tab, totals().thru, T() === '']; out.card = document.querySelector('#main').textContent; const s0 = totals().str; goHole(18, false); tab = 'hole'; render(); out.dock = document.querySelector('#holeDock').textContent; bcNative.cmd('shot', 18); completeHole(); out.same = totals().str === s0; leaveRound(); out.setup = document.querySelector('#main').textContent.includes('New round') && /Open card/.test(document.querySelector('#banner').textContent); return out; });
  ok('finish sheet names missing and part-played holes, takes you there and comes back', /No score on hole 3\./.test(r.ask) && /Hole 7 will count as 3/.test(r.ask) && !r.ended0 && r.p3[0] === 3 && r.p3[1] && !/No score/.test(r.back), r.ask);
  ok('after finishing: final card with Share, New round and Reopen; no stray strokes; setup points back to the card', r.end[0] && r.end[1] === 'card' && r.end[2] === 18 && r.end[3] && /Share card/.test(r.card) && /New round/.test(r.card) && /Reopen/.test(r.card) && /Final card/.test(r.dock) && r.same && r.setup, r.end);
  r = await run(() => { startRound(); for (let n = 1; n <= 9; n++) setHoleScore(n, 5); endRound(); const t = document.querySelector('#modal').textContent; [...document.querySelectorAll('#modal button')].find(b => b.textContent === 'Finish anyway').click(); return { t, ended: !!S.ended, thru: totals().thru }; });
  ok('a nine-hole round can finish anyway', /No score on holes 10, 11/.test(r.t) && r.ended && r.thru === 9, r);
  // Q: "Still on N" pauses auto-advance for 5 minutes, then it works again
  await kiowa();
  r = await run(() => { const at = n => { gps = { p: H(n).line[0], acc: 5, ts: Date.now() }; }, dwell = () => { trackHoleByGPS(); if (gpsCand) gpsCand.ts -= 31000; trackHoleByGPS(); }; const out = {}; at(1); dwell(); at(2); dwell(); out.adv = [S.cur, !!document.querySelector('#modal .sheet')]; goBackTo(1); out.back = S.cur; dwell(); out.held = S.cur; S.noAdv.ts -= 301000; gpsCand = null; dwell(); out.later = S.cur; setHoleScore(1, 4); out.noRepeat = pendingScore; gps = null; return out; });
  ok('Still on 1 holds the round for 5 min, then auto-advance resumes; a scored hole is not asked again', r.adv[0] === 2 && r.adv[1] && r.back === 1 && r.held === 1 && r.later === 2 && r.noRepeat === null, r);
  // R: typed pins off the green are refused; layup, weak GPS label, pins from preview
  r = await run(() => { tab = 'pins'; render(); const go = t => { document.querySelector('#pinTxt').value = t; applyPinText(); return document.querySelector('#pinMsg').textContent; }; const bad = go('3 90\n1 22 L40\n12\n1 225'), any = [1, 3, 12].some(n => hs(n).pin), good = go('1 12 L4\n2: 10\n3 15 yds R3'); window._pinTxt = ''; tab = 'hole'; render();
    S = null; previewCourse(); quickPin(1, .25); const pp = S.holes[1].pin.join(); endPreview(); startRound(); const kept = S.holes[1].pin && S.holes[1].pin.join() === pp; const g = greenC(H(1)); gps = { p: [g[0] + .001, g[1]], acc: 40, ts: Date.now() }; const weak = liveHtml('top'); gps.acc = 5; const fine = liveHtml('top'); gps.ts -= 200000; const stale = posLabel(); gps = null; return { bad, any, good, kept, weak: /Weak GPS ±44/.test(weak), fine: /Live distance/.test(fine), stale }; });
  ok('typed pins: off-green and half lines refused, good ones set; preview pins carried into the round', /Set 0 pin/.test(r.bad) && !r.any && /Set 3 pin/.test(r.good) && r.kept === true, r);
  ok('a weak fix is not called Live; an old fix is called stale', r.weak && r.fine && /GPS stale/.test(r.stale), r);
  // S: one coarse browser fix does not replace a good recent one (real geolocation events)
  const g1 = C.courses.Kiowa.holes[0].line[0];
  await ctx.setGeolocation({ latitude: g1[0], longitude: g1[1], accuracy: 5 }); await page.waitForFunction(() => gps && gps.acc === 5, null, { timeout: 10000 });
  await ctx.setGeolocation({ latitude: g1[0] + .002, longitude: g1[1], accuracy: 95 }); await page.waitForTimeout(1200);
  r = await run(() => { const held = gps.acc; gps.ts -= 21000; return { held }; });
  await ctx.setGeolocation({ latitude: g1[0] + .0021, longitude: g1[1], accuracy: 96 }); await page.waitForTimeout(1200);
  r.after = await run(() => gps.acc);
  ok('95 m fix ignored for 20 s after a 5 m fix, accepted afterwards', r.held === 5 && r.after === 96, r);
  // T: dictated strokes logged from the green: GIR from strokes minus putts, only the last stroke gets a position
  r = await run(() => { S.mode = 'scramble'; S.players = ['Travis', 'Drew', 'Chris', 'Sam']; const g = greenC(H(2)); gps = { p: g, acc: 4, ts: Date.now() }; goHole(2, true); openDictateSheet('Drew drive, Chris approach, Drew two putts'); applyDictation(); completeHole(); const s = holeStats(S, 2); return { n: counted(S.holes[2]), pos: S.holes[2].shots.map(x => !!x.pos), gir: s.gir, fir: s.fir }; });
  ok('dictating a whole hole on the green gives a true GIR and no false fairway miss', r.n === 4 && r.pos.join() === 'false,false,false,true' && r.gir === true && r.fir === null, r);
  // U: ▶ during a flyover shows the next hole
  r = await run(async () => { flyover(); await new Promise(f => setTimeout(f, 700)); stepHole(1); return { map: mapHole, view: viewHole, flying: !!flying }; });
  ok('changing hole stops the flyover and fits the new hole', r.map === r.view && !r.flying, r);
  // V: the same round in two tabs: the sleeping tab never writes over the newer scores
  await kiowa();
  const tab2 = await ctx.newPage(); tab2.on('pageerror', e => errors.push('tab2: ' + e.message)); await tab2.goto('http://localhost:8766/'); await tab2.waitForFunction(() => typeof S !== 'undefined' && S);
  await tab2.evaluate(() => { setHoleScore(1, 6); goHole(2, true); }); await page.waitForTimeout(300);
  const seen = await run(() => { window.dispatchEvent(new Event('pagehide')); return { cur: S.cur, str: totals().str }; });
  r = await tab2.evaluate(() => { window.dispatchEvent(new Event('pagehide')); const st = JSON.parse(localStorage.getItem('bcgps_rounds_v1'))[S.id]; return { adj: st.holes[1].adj, cur: st.cur }; }); await tab2.close();
  ok('second tab: scores taken over, not overwritten', seen.cur === 2 && seen.str === 6 && r.adj === 2 && r.cur === 2, { seen, r });
  // W: weather survives a reload with no weather service
  await ctx.route(u => /open-meteo|weather\.gov/.test(u.host), x => x.abort());
  await page.reload({ waitUntil: 'load' }); await page.waitForFunction(() => typeof S !== 'undefined' && S && C);
  r = await run(() => ({ t: wx && wx.current.temperature_2m, noWind: wx && wx.noWind }));
  ok('last weather is still used after a reload without signal', r.t > 50 && r.noWind === false, r);

  // --- the iPhone app's bridge, faked: what the Watch and lock screen are told ---
  const nctx = await browser.newContext({ ...devices['iPhone 13'], serviceWorkers: 'block' });
  await nctx.route('**/*', route => { const f = fixtureFor(new URL(route.request().url()).hostname); return f ? route.fulfill({ status: 200, headers: { 'access-control-allow-origin': '*' }, ...f }) : route.continue(); });
  await nctx.addInitScript(() => { window.__m = []; window.webkit = { messageHandlers: { bcgps: { postMessage: o => window.__m.push(JSON.parse(JSON.stringify(o))) } } }; });
  const np = await nctx.newPage(); np.on('pageerror', e => errors.push('native: ' + e.message)); np.on('dialog', d => d.accept());
  await np.goto('http://localhost:8766/'); await np.waitForFunction(() => typeof C !== 'undefined' && C && document.querySelector('.dock'));
  r = await np.evaluate(() => { const last = t => __m.filter(x => x.type === t).pop(), out = { boot: __m.map(x => x.type) }; pickClub('lk'); out.setup = last('state'); __m.length = 0; previewCourse(); goHole(4, false); lastLiveT = 0; liveUpdate(); out.preview = __m.filter(x => x.type === 'live').length; endPreview(); __m.length = 0;
    pref.mode = 'solo'; startRound(); out.start = [last('state'), last('live')]; const g = greenC(H(1)); bcNative.loc(g[0] + .001, g[1], 5, 'phone'); __m.length = 0; bcNative.cmd('shot', 0); out.shot = [last('state').shots, last('live').shots, last('live').hole];
    tab = 'pins'; render(); __m.length = 0; quickPin(1, .25); out.pin = last('state').pinSet; goHole(5, false); lastLiveT = 0; liveUpdate(); out.browse = [last('state').hole, last('live') && last('live').hole]; S.gpsHole = 5; lastLiveT = 0; tab = 'hole'; render(); out.standing = [last('state').hole, last('live').hole]; bcNative.cmd('shot', 0); out.shot5 = [counted(S.holes[1]), counted(hs(5))]; S.gpsHole = 1; goHole(1, false);
    bcNative.err('Location is off'); out.err = posLabel(); bcNative.loc(g[0] + .001, g[1], 5, 'phone'); __m.length = 0; endRound(); finishRound(); out.fin = [__m.map(x => x.type), last('state')]; __m.length = 0; lastLiveT = 0; liveUpdate(); bcNative.cmd('shot', 1); out.after = __m.filter(x => x.type === 'live').length; return out; });
  ok('bridge: boot with no round clears the lock screen; the course picked in setup is sent', r.boot.includes('endlive') && !r.boot.includes('live') && r.setup.course === 'Kiowa' && r.setup.cur === 0 && r.setup.shots === -1, [r.boot, r.setup]);
  ok('bridge: preview starts no Live Activity; a started round does', r.preview === 0 && r.start[0].cur === 1 && r.start[1].hole === 1, r.preview);
  ok('bridge: a lock-screen shot and a pin are sent at once; browsing keeps the hole being played, standing on the browsed hole follows it', r.shot.join() === '1,1,1' && r.pin === true && r.browse[0] === 1 && r.browse[1] !== 5 && r.standing.join() === '5,5' && r.shot5.join() === '1,1', r);
  ok('bridge: finishing sends endlive and a no-round state, then nothing live', r.fin[0].includes('endlive') && !r.fin[0].includes('live') && r.fin[1].cur === 0 && r.fin[1].shots === -1 && r.after === 0 && /Location is off/.test(r.err), r.fin);
  await np.reload(); await np.waitForFunction(() => typeof C !== 'undefined' && C); r = await np.evaluate(() => gps && gps.acc);
  ok('bridge: a recent fix survives a page reload', r === 5, r);
  await nctx.close();

  // --- offline copy: own little server that can drop connections, answer 503 or publish a broken new version ---
  const http = require('http'), root = path.join(__dirname, '..'); let mode = 'ok';
  const types = { '.html': 'text/html', '.js': 'text/javascript', '.json': 'application/json', '.css': 'text/css', '.svg': 'image/svg+xml', '.png': 'image/png' };
  const srv = http.createServer((q, a) => { const u = q.url.split('?')[0], f = path.join(root, u === '/' ? 'index.html' : u);
    if (mode === 'drop') { q.socket.destroy(); return; } if (mode === '503' || (mode === 'badver' && u === '/app.js') || !fs.existsSync(f)) { a.writeHead(mode === 'ok' ? 404 : 503); a.end('error page'); return; }
    let body = fs.readFileSync(f); if (mode === 'badver' && u === '/sw.js') body = String(body).replace(/bcgps-v\d+/, 'bcgps-v999'); a.writeHead(200, { 'content-type': types[path.extname(f)] || 'application/octet-stream' }); a.end(body); });
  await new Promise(f => srv.listen(0, f)); const base = `http://localhost:${srv.address().port}/`;
  const octx = await browser.newContext({ ...devices['iPhone 13'] }); await octx.route(u => u.hostname !== 'localhost', x => x.abort());
  const op = await octx.newPage(), said = []; op.on('dialog', d => { said.push(d.message()); d.accept(); });
  const up = () => op.waitForFunction(() => typeof C !== 'undefined' && C && typeof L !== 'undefined' && document.querySelector('.dock'), null, { timeout: 20000 }).then(() => true, () => false);
  await op.goto(base); await up(); await op.waitForFunction(async () => { const k = (await caches.keys()).find(x => /^bcgps-v/.test(x)); return navigator.serviceWorker.controller && k && (await (await caches.open(k)).keys()).length >= 15; }, null, { timeout: 20000 });
  await op.evaluate(() => { pref.mode = 'solo'; startRound(); setHoleScore(1, 5); goHole(2, true); });
  mode = 'drop'; await op.evaluate(() => { forceUpdate(); }); for (let i = 0; i < 50 && !said.some(m => /Could not reach/.test(m)); i++) await op.waitForTimeout(100); await op.reload().catch(() => {});
  ok('Update with a dead connection says so and the app still opens offline with the round', said.some(m => /Could not reach/.test(m)) && await up() && await op.evaluate(() => S && S.cur === 2 && totals().str === 5), said);
  mode = '503'; await op.reload(); ok('a server answering 503 for everything: the saved copy opens', await up() && await op.evaluate(() => !!S));
  mode = 'badver'; r = await op.evaluate(async () => { const g = await navigator.serviceWorker.ready; await g.update().catch(() => {}); const w = g.installing; if (w) await new Promise(f => { w.onstatechange = () => /redundant|activated/.test(w.state) && f(); setTimeout(f, 8000); }); const old = (await caches.keys()).find(k => /^bcgps-v/.test(k) && k !== 'bcgps-v999'); return { state: w && w.state, old, n: old ? (await (await caches.open(old)).keys()).length : 0 }; });
  mode = 'drop'; await op.reload().catch(() => {}); ok('a new version that cannot be saved completely does not replace the old one', r.state === 'redundant' && r.n >= 15 && await up(), r);
  mode = 'ok'; await Promise.all([op.waitForURL(/\?u=/, { timeout: 30000 }), op.evaluate(() => { forceUpdate(); })]); ok('Update with a good connection reloads and keeps the round', await up() && await op.evaluate(() => S && S.cur === 2));
  await octx.close(); srv.closeAllConnections && srv.closeAllConnections(); srv.close();

  await page.screenshot({ path: __dirname + '/hole.png' });
  ok('no console errors during the run', errors.length === 0, errors);
  console.log(logs.join('\n')); console.log(fails.join('\n'));
  console.log(`\n${logs.length} passed, ${fails.length} failed`);
  await browser.close();
  process.exit(fails.length ? 1 : 0);
})().catch(e => { console.error('HARNESS ERROR', e); process.exit(2); });
