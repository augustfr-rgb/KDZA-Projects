/* =====================================================================
   KDZA - Process Request Hours Dashboard  |  DASH_Dashboard.js
   Laserfiche Forms 12 Classic Designer > CSS and JavaScript > JavaScript
   ---------------------------------------------------------------------
   1. User picks a Year (lookup R1) and clicks "Load dashboard". Only then
      is the year copied into hidden DASH_LookupKey (class dash-key), so the
      lookups WAIT for the selection.
   2. Lookups R2 / R3 fill hidden tables DASH_Requests (dash-data-req) and
      DASH_HoursLog (dash-data-log). The script waits until rows stop changing.
   3. Rows are read by COLUMN LABEL, filtered in the browser (Request type,
      Month, Department, Developer, Priority, Stage, Hours target) and drawn
      as Power BI style tiles and charts. No external libraries.
   ===================================================================== */
(function (window, document) {
  'use strict';
  var DEFAULT_GOAL = 85;
  var MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  var ACT_COL = ['#6E3CBE', '#0A9BCD', '#00B176', '#F5B400', '#F06400', '#7E7E7E', '#282828', '#D4D4D4'];
  var STAGE_ORDER = ['Request', 'Manager Approval', 'Consulting - BRD', 'ECM Review & Quote', 'EXCO Approval', 'GM Approval', 'ECM Build', 'UAT', 'Sign-off'];
  var REQ_MAP = { requestref: 'ref', requesttype: 'type', processname: 'proc', requestor: 'reqr', department: 'dept', developer: 'dev', priority: 'pri', stage: 'stage',
    status: 'status', createddate: 'created', monthno: 'mon', targetdate: 'tdate', completeddate: 'cdate', consultinghours: 'ch', hoursquoted: 'q', hoursused: 'u',
    hourstarget: 'ht', datetarget: 'dt' };
  var LOG_MAP = { requestref: 'ref', workdate: 'wd', hours: 'h', activity: 'a', developer: 'dev', department: 'dept' };
  var state = { req: [], log: [], sort: { k: 'q', asc: false }, loadedKey: null, goal: DEFAULT_GOAL };

  function $(id) { return document.getElementById(id); }
  function $$(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function num(v) { var n = parseFloat(String(v == null ? '' : v).replace(/\s/g, '').replace(',', '.')); return isNaN(n) ? 0 : n; }
  function r1(n) { return Math.round(n * 10) / 10; }
  function fmtH(n) { return r1(n) + ' h'; }
  function field(cls) { var li = document.querySelector('.' + cls); if (!li) return null; var all = $$('input,select,textarea', li); return all.filter(function (i) { return i.type !== 'hidden'; })[0] || all[0] || null; }
  function fval(cls) { var f = field(cls); return f ? (f.value || '').trim() : ''; }
  function trigger(el) { if (window.jQuery) { window.jQuery(el).trigger('change'); return; } ['input', 'change'].forEach(function (t) { el.dispatchEvent(new Event(t, { bubbles: true })); }); }
  function parseDate(s) {
    if (!s) return null; var m = String(s).match(/^(\d{4})-(\d{1,2})-(\d{1,2})/); if (m) return new Date(+m[1], m[2] - 1, +m[3]);
    m = String(s).match(/^(\d{1,2})[\/.](\d{1,2})[\/.](\d{4})/); if (m) { var a = +m[1], b = +m[2]; return b > 12 ? new Date(+m[3], a - 1, b) : new Date(+m[3], b - 1, a); }
    var d = new Date(s); return isNaN(d) ? null : d;
  }
  function norm(t) { return String(t || '').toLowerCase().replace(/[^a-z]/g, ''); }
  /* v1.2: Laserfiche adds hidden screen-reader text to table headers
     ("Request Ref:field type single line"), so read the label only. */
  function thLabel(th) {
    var c = th.cloneNode(true);
    $$('.screen-reader-legend,.screenreader,.sr-only,.cf-sr-only,[aria-hidden="true"]', c).forEach(function (x) { x.parentNode.removeChild(x); });
    var lab = c.querySelector('label');
    var t = (lab ? lab.textContent : c.textContent) || '';
    return t.replace(/\s*field type[\s\S]*$/i, '').replace(/\s*\(required\)\s*$/i, '');
  }
  function cellVal(td) { if (!td) return ''; var i = $$('input,select,textarea', td).filter(function (x) { return x.type !== 'hidden' && x.type !== 'button'; })[0]; return i ? (i.value || '').trim() : (td.textContent || '').trim(); }
  function readTable(cls, map) {
    var li = document.querySelector('.' + cls), t = li && li.querySelector('table'); if (!t) return [];
    var cols = $$('thead th', t).map(function (th) { return map[norm(thLabel(th))] || null; });
    return $$('tbody tr', t).map(function (tr) { var o = {}, tds = $$('td', tr); cols.forEach(function (k, i) { if (k) o[k] = cellVal(tds[i]); }); return o; }).filter(function (o) { return o.ref; });
  }

  /* ---------- load (lookups wait for the button) ---------- */
  function msg(t, cls) { var m = $('dashMsg'); if (m) { m.textContent = t; m.className = 'dash-msg ' + (cls || ''); } }
  function load() {
    var year = fval('dash-year'); if (!year) { msg('Select a year first.', 'err'); return; }
    var key = field('dash-key'); if (!key) { msg('Hidden field DASH_LookupKey (class dash-key) is missing.', 'err'); return; }
    msg('Loading ' + (year === 'ALL' ? 'all years' : year) + ' ...', 'load');
    var setting = field('dash-setting-key'); if (setting && !setting.value) { setting.value = 'TargetPct'; trigger(setting); }
    if (key.value === year) { key.value = ''; trigger(key); }
    setTimeout(function () { key.value = year; trigger(key); waitForRows(year); }, 60);
  }
  function rowSig() { var f = $$('.dash-data-req tbody tr input')[0]; return readTable('dash-data-req', REQ_MAP).length + '|' + readTable('dash-data-log', LOG_MAP).length + '|' + (f ? f.value : ''); }
  function waitForRows(key) {
    var last = null, stable = 0, tries = 0;
    (function poll() {
      tries++; var sig = rowSig(); if (sig === last) stable++; else { stable = 0; last = sig; }
      if ((stable >= 2 && tries > 3) || tries > 50) { state.loadedKey = key; ingest(); return; }
      setTimeout(poll, 300);
    })();
  }
  function ingest() {
    state.req = readTable('dash-data-req', REQ_MAP).map(function (r) {
      r.q = num(r.q); r.u = num(r.u); r.ch = num(r.ch); var cd = parseDate(r.created); r.mon = num(r.mon) || (cd ? cd.getMonth() + 1 : 0);
      r.type = /^new/i.test(r.type) ? 'New process' : 'Change'; return r;
    });
    state.log = readTable('dash-data-log', LOG_MAP).map(function (r) { r.h = num(r.h); var d = parseDate(r.wd); r.mon = d ? d.getMonth() + 1 : 0; return r; });
    var g = num(fval('dash-target-pct')); state.goal = g > 0 && g <= 100 ? g : DEFAULT_GOAL;
    fillFilters();
    msg(state.req.length ? 'Loaded ' + state.req.length + ' request(s) and ' + state.log.length + ' hours row(s).' : 'No requests found for this selection.', state.req.length ? '' : 'err');
    var up = $('dashUpdated'); if (up) up.textContent = 'Refreshed ' + new Date().toLocaleString('en-ZA');
    render();
  }

  /* ---------- filters ---------- */
  var F = { dfType: 'type', dfMonth: 'mon', dfDept: 'dept', dfDev: 'dev', dfPri: 'pri', dfStage: 'stage', dfTarget: 'ht' };
  function uniq(a) { return a.filter(function (x, i) { return x && a.indexOf(x) === i; }).sort(); }
  function fillFilters() {
    Object.keys(F).forEach(function (id) {
      var s = $(id); if (!s) return; var cur = s.value, k = F[id], opts;
      if (k === 'mon') { opts = uniq(state.req.map(function (r) { return r.mon ? String(r.mon) : ''; }).concat(state.log.map(function (r) { return r.mon ? String(r.mon) : ''; }))).sort(function (a, b) { return a - b; });
        s.innerHTML = '<option value="">All months</option>' + opts.map(function (m) { return '<option value="' + m + '">' + MONTHS[m - 1] + '</option>'; }).join(''); }
      else { opts = uniq(state.req.map(function (r) { return r[k]; })); if (k === 'stage') opts.sort(function (a, b) { return so(a) - so(b); });
        s.innerHTML = '<option value="">All</option>' + opts.map(function (o) { return '<option>' + esc(o) + '</option>'; }).join(''); }
      if (cur && $$('option', s).some(function (o) { return o.value === cur; })) s.value = cur;
    });
  }
  function so(st) { var i = STAGE_ORDER.indexOf(st); return i < 0 ? 99 : i; }
  function fv(id) { var s = $(id); return s ? s.value : ''; }
  function filtered(ignoreMonth) {
    return state.req.filter(function (r) { return Object.keys(F).every(function (id) { var v = fv(id); if (!v) return true; if (F[id] === 'mon') return ignoreMonth || String(r.mon) === v; return r[F[id]] === v; }); });
  }
  function isMet(r) { return r.ht === 'Within target' || r.ht === 'Within tolerance'; }
  function isClosed(r) { return /complet|closed/i.test(r.status) || /closed/i.test(r.stage); }
  function isOpen(r) { return !isClosed(r) && !/reject/i.test(r.status + r.stage); }
  function sum(a, k) { return a.reduce(function (s, r) { return s + (r[k] || 0); }, 0); }

  /* ---------- render ---------- */
  function tile(k, v, sub, tone) { return '<div class="kdza-tile ' + (tone || '') + '"><b>' + esc(k) + '</b><span>' + esc(v) + '<small>' + esc(sub || '') + '</small></span></div>'; }
  function render() {
    var R = filtered(false), Rall = filtered(true), refs = {}, refsAll = {}; R.forEach(function (r) { refs[r.ref] = 1; }); Rall.forEach(function (r) { refsAll[r.ref] = 1; });
    var mon = fv('dfMonth'), L = state.log.filter(function (l) { return mon ? refsAll[l.ref] && String(l.mon) === mon : refs[l.ref]; }), Lall = state.log.filter(function (l) { return refsAll[l.ref]; });
    var hdr = $('dashHdrScope'); if (hdr) hdr.textContent = state.loadedKey ? (state.loadedKey === 'ALL' ? 'All years' : state.loadedKey) + (mon ? ' · ' + MONTHS[mon - 1] : '') + ' · ' + R.length + ' requests' : 'No data loaded';
    if (!state.loadedKey) { $('dashKpis').innerHTML = tile('Status', 'No data loaded', 'Select a year and click Load dashboard', 'info'); return; }
    var q = sum(R, 'q'), u = sum(R, 'u'), ch = sum(R, 'ch'), quoted = R.filter(function (r) { return r.q > 0; });
    var closed = quoted.filter(isClosed), met = closed.filter(isMet), ach = closed.length ? Math.round(met.length / closed.length * 100) : 0;
    var dated = R.filter(function (r) { return r.dt === 'On time' || r.dt === 'Late'; }), ot = dated.filter(function (r) { return r.dt === 'On time'; });
    var open = R.filter(isOpen), nNew = R.filter(function (r) { return r.type === 'New process'; }).length, made = closed.length && ach >= state.goal;
    $('dashKpis').innerHTML =
      tile('Requests', String(R.length), nNew + ' new · ' + (R.length - nNew) + ' changes · ' + open.length + ' open', 'info') +
      tile('Hours quoted', fmtH(q), quoted.length + ' quoted requests') +
      tile('Hours used', fmtH(u), q ? Math.round(u / q * 100) + '% of quote' : '', u <= q ? 'ok' : 'bad') +
      tile(q - u >= 0 ? 'Hours under quote' : 'Hours over quote', fmtH(Math.abs(q - u)), 'Quoted − used', q - u >= 0 ? 'ok' : 'bad') +
      tile('Consulting hours', fmtH(ch), 'BRD work (not in the build quote)') +
      tile('Hours target achieved', closed.length ? ach + '%' : '-', 'Goal ' + state.goal + '% of closed requests', !closed.length ? 'info' : made ? 'ok' : 'bad') +
      tile('On-time delivery', dated.length ? Math.round(ot.length / dated.length * 100) + '%' : '-', ot.length + ' of ' + dated.length + ' delivered on time', dated.length && ot.length === dated.length ? 'ok' : 'warn');
    renderTarget(closed, met, ach, made, q, u, open); renderByReq(R); renderByType(R); renderPipe(R);
    renderByDev(R); renderByMonth(Lall, Rall); renderByAct(L); renderStatus(R); renderTable(R);
  }
  function renderTarget(closed, met, ach, made, q, u, open) {
    var el = $('dashTarget'); if (!closed.length && !q) { el.innerHTML = '<div class="dash-empty">No quoted requests in this selection.</div>'; return; }
    var c = !closed.length ? 'var(--ky-blue)' : made ? 'var(--ky-green)' : ach >= state.goal - 10 ? 'var(--ky-yellow)' : 'var(--ky-orange)';
    var over = closed.filter(function (r) { return r.ht === 'Over target'; }), risk = open.filter(function (r) { return r.q && r.u > r.q * 0.9; });
    el.innerHTML = '<div class="dash-gauge"><div class="dash-donut" style="--p:' + ach + ';--c:' + c + '" role="img" aria-label="' + ach + '% of closed requests met the hours target">' +
      '<div class="goal" style="transform:rotate(' + (state.goal * 3.6) + 'deg)" title="Goal ' + state.goal + '%"></div><div class="v">' + (closed.length ? ach + '%' : '–') + '<small>met target</small></div></div>' +
      '<div class="dash-verdict"><span class="kdza-chip ' + (!closed.length ? 'info' : made ? 'ok' : 'bad') + '">' + (!closed.length ? 'No closed requests yet' : made ? 'TARGET MADE' : 'TARGET MISSED') + '</span>' +
      '<div class="big">' + met.length + ' of ' + closed.length + ' closed requests within the quoted hours</div>' +
      '<ul><li>Goal: ' + state.goal + '% within quote (+ tolerance)</li><li>' + fmtH(u) + ' used of ' + fmtH(q) + ' quoted (' + (q ? Math.round(u / q * 100) : 0) + '%)</li>' +
      '<li>' + over.length + ' closed request(s) over target</li><li>' + risk.length + ' open request(s) above 90% of quote</li></ul></div></div>';
  }
  function cls(r) { return r.ht === 'Over target' ? 'over' : r.ht === 'Within tolerance' ? 'tol' : ''; }
  var LEG = '<div class="dash-legend"><span><i style="background:var(--ky-band)"></i>Quoted</span><span><i style="background:var(--ky-purple)"></i>Used (within)</span><span><i style="background:var(--ky-yellow)"></i>Within tolerance</span><span><i style="background:var(--ky-orange)"></i>Over target</span></div>';
  function renderByReq(R) {
    var a = R.filter(function (r) { return r.q || r.u; }).sort(function (x, y) { return y.q - x.q; }).slice(0, 12);
    if (!a.length) { $('dashByReq').innerHTML = '<div class="dash-empty">No hours in this selection.</div>'; return; }
    var max = Math.max.apply(null, a.map(function (r) { return Math.max(r.q, r.u); })) || 1;
    $('dashByReq').innerHTML = LEG + '<div class="dash-hbars">' + a.map(function (r) {
      return '<div class="dash-hbar" title="' + esc(r.ref + ' · ' + r.type + ' · ' + r.ht) + '"><span class="lab"><b>' + esc(r.ref) + '</b> ' + (r.type === 'New process' ? '<span class="kdza-chip" style="font-size:9px;padding:0 6px">NEW</span> ' : '') + esc(r.proc) + '</span><div class="bars">' +
        '<div class="b q" style="width:' + (r.q / max * 100) + '%"></div><div class="b u ' + cls(r) + '" style="width:' + (r.u / max * 100) + '%"></div></div><span class="num">' + r1(r.u) + ' / ' + r1(r.q) + ' h</span></div>';
    }).join('') + '</div>';
  }
  function renderByType(R) {
    var t = [['New process', ''], ['Change', 'chg']].map(function (x) {
      var a = R.filter(function (r) { return r.type === x[0]; }), q = sum(a, 'q'), u = sum(a, 'u'), cl = a.filter(function (r) { return r.q && isClosed(r); }), m = cl.filter(isMet);
      return '<div class="dash-type ' + x[1] + '"><h4>' + x[0] + (x[0] === 'Change' ? 's' : 'es') + '</h4>' +
        [['Requests', a.length + ' (' + a.filter(isOpen).length + ' open)'], ['Hours quoted', fmtH(q)], ['Hours used', fmtH(u) + (q ? ' (' + Math.round(u / q * 100) + '%)' : '')],
         ['Consulting hours', fmtH(sum(a, 'ch'))], ['Target met', cl.length ? Math.round(m.length / cl.length * 100) + '% of ' + cl.length + ' closed' : '-']]
          .map(function (r) { return '<div class="row"><span>' + r[0] + '</span><b>' + r[1] + '</b></div>'; }).join('') + '</div>';
    });
    $('dashByType').innerHTML = '<div class="dash-types">' + t.join('') + '</div>';
  }
  function renderPipe(R) {
    var o = R.filter(isOpen), g = {}; o.forEach(function (r) { g[r.stage] = g[r.stage] || { n: 0, c: 0 }; g[r.stage][r.type === 'New process' ? 'n' : 'c']++; });
    var ks = Object.keys(g).sort(function (a, b) { return so(a) - so(b); }), max = Math.max.apply(null, ks.map(function (k) { return g[k].n + g[k].c; }).concat([1]));
    $('dashPipe').innerHTML = ks.length ? '<div class="dash-legend"><span><i style="background:var(--ky-purple)"></i>New process</span><span><i style="background:var(--ky-blue)"></i>Change</span></div><div class="dash-pipe">' +
      ks.map(function (k) { var x = g[k]; return '<div class="r"><span>' + esc(k) + '</span><div class="bar" style="width:' + ((x.n + x.c) / max * 100) + '%"><span class="n" style="flex:' + x.n + '"></span><span class="c" style="flex:' + x.c + '"></span></div><b>' + (x.n + x.c) + '</b></div>'; }).join('') + '</div>'
      : '<div class="dash-empty">No open requests.</div>';
  }
  function groupSum(R, k) { var g = {}; R.forEach(function (r) { var key = r[k] || '(none)'; g[key] = g[key] || { q: 0, u: 0, n: 0 }; g[key].q += r.q; g[key].u += r.u; g[key].n++; }); return g; }
  function renderByDev(R) {
    var g = groupSum(R.filter(function (r) { return r.q || r.u; }), 'dev'), keys = Object.keys(g).sort(function (a, b) { return g[b].q - g[a].q; });
    if (!keys.length) { $('dashByDev').innerHTML = '<div class="dash-empty">No data.</div>'; return; }
    var max = Math.max.apply(null, keys.map(function (k) { return Math.max(g[k].q, g[k].u); })) || 1, sel = fv('dfDev');
    $('dashByDev').innerHTML = '<div class="dash-legend"><span><i style="background:var(--ky-band)"></i>Quoted</span><span><i style="background:var(--ky-purple)"></i>Used</span><span><i style="background:var(--ky-orange)"></i>Used &gt; quoted</span></div><div class="dash-cols">' +
      keys.map(function (k) { var o = g[k]; return '<div class="dash-col click' + (sel === k ? ' sel' : '') + '" data-dev="' + esc(k) + '" title="' + esc(k) + ': ' + r1(o.u) + ' of ' + r1(o.q) + ' h" role="button" tabindex="0"><span class="v">' + r1(o.u) + '/' + r1(o.q) + '</span><div class="pair"><div class="c q" style="height:' + (o.q / max * 100) + '%"></div><div class="c u' + (o.u > o.q ? ' over' : '') + '" style="height:' + (o.u / max * 100) + '%"></div></div></div>'; }).join('') +
      '</div><div class="dash-xl">' + keys.map(function (k) { return '<span title="' + esc(k) + '">' + esc(k.split(' ')[0]) + '</span>'; }).join('') + '</div>';
  }
  function renderByMonth(L, Rall) {
    var m = {}, qm = {}, ym = function (d) { return d ? d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) : ''; };
    L.forEach(function (l) { var k = ym(parseDate(l.wd)); if (k) m[k] = (m[k] || 0) + l.h; }); Rall.forEach(function (r) { var k = ym(parseDate(r.created)); if (k) qm[k] = (qm[k] || 0) + r.q; });
    var ks = uniq(Object.keys(m).concat(Object.keys(qm))).sort();
    if (!ks.length) { $('dashByMonth').innerHTML = '<div class="dash-empty">No hours logged.</div>'; return; }
    var max = Math.max.apply(null, ks.map(function (k) { return Math.max(m[k] || 0, qm[k] || 0); })) || 1;
    var lab = function (k) { return MONTHS[+k.slice(5) - 1] + (state.loadedKey === 'ALL' ? ' ' + k.slice(2, 4) : ''); };
    $('dashByMonth').innerHTML = '<div class="dash-legend"><span><i style="background:var(--ky-band)"></i>Quoted (requests created in month)</span><span><i style="background:var(--ky-purple)"></i>Hours logged in month</span></div><div class="dash-cols">' +
      ks.map(function (k) { return '<div class="dash-col" title="' + lab(k) + ': ' + r1(m[k] || 0) + ' h logged, ' + r1(qm[k] || 0) + ' h quoted"><span class="v">' + r1(m[k] || 0) + '</span><div class="pair"><div class="c q" style="height:' + ((qm[k] || 0) / max * 100) + '%"></div><div class="c u" style="height:' + ((m[k] || 0) / max * 100) + '%"></div></div></div>'; }).join('') +
      '</div><div class="dash-xl">' + ks.map(function (k) { return '<span>' + lab(k) + '</span>'; }).join('') + '</div>';
  }
  function renderByAct(L) {
    var g = {}, tot = 0; L.forEach(function (l) { var a = l.a || 'Other'; g[a] = (g[a] || 0) + l.h; tot += l.h; });
    var ks = Object.keys(g).sort(function (a, b) { return g[b] - g[a]; });
    if (!tot) { $('dashByAct').innerHTML = '<div class="dash-empty">No hours logged in this selection.</div>'; return; }
    var acc = 0, stops = ks.map(function (k, i) { var s = acc; acc += g[k] / tot * 100; return ACT_COL[i % ACT_COL.length] + ' ' + s + '% ' + acc + '%'; });
    $('dashByAct').innerHTML = '<div class="dash-pie"><div class="p" style="background:conic-gradient(' + stops.join(',') + ')" role="img" aria-label="Hours by activity"></div><ul>' +
      ks.map(function (k, i) { return '<li><i style="background:' + ACT_COL[i % ACT_COL.length] + '"></i>' + esc(k) + ' &middot; <b>' + fmtH(g[k]) + '</b> (' + Math.round(g[k] / tot * 100) + '%)</li>'; }).join('') +
      '<li style="margin-top:4px;color:var(--ky-mid)">Total ' + fmtH(tot) + '</li></ul></div>';
  }
  function renderStatus(R) {
    var c = { 'Within target': 0, 'Within tolerance': 0, 'Over target': 0, 'Not quoted': 0 }; R.forEach(function (r) { c[c.hasOwnProperty(r.ht) ? r.ht : 'Not quoted']++; });
    var n = R.length || 1, map = [['Within target', 's-ok'], ['Within tolerance', 's-tol'], ['Over target', 's-over'], ['Not quoted', 's-nq']], g = groupSum(R, 'dept'), dk = Object.keys(g).sort();
    $('dashStatus').innerHTML = '<div class="dash-stack" role="img" aria-label="Hours target status">' + map.map(function (m) { var p = c[m[0]] / n * 100; return p ? '<span class="' + m[1] + '" style="width:' + p + '%">' + c[m[0]] + '</span>' : ''; }).join('') + '</div>' +
      '<div class="dash-legend">' + map.map(function (m) { return '<span><i class="' + m[1] + '"></i>' + m[0] + ' (' + c[m[0]] + ')</span>'; }).join('') + '</div>' +
      '<table><thead><tr><th>Department</th><th>Requests</th><th>Quoted</th><th>Used</th><th>Used %</th></tr></thead><tbody>' +
      dk.map(function (k) { var o = g[k]; return '<tr><td>' + esc(k) + '</td><td>' + o.n + '</td><td>' + fmtH(o.q) + '</td><td>' + fmtH(o.u) + '</td><td><span class="kdza-chip ' + (o.u <= o.q ? 'ok' : 'bad') + '">' + (o.q ? Math.round(o.u / o.q * 100) : 0) + '%</span></td></tr>'; }).join('') + '</tbody></table>';
  }
  var COLS = [['ref', 'Ref'], ['type', 'Type'], ['proc', 'Process'], ['dev', 'Developer'], ['dept', 'Department'], ['stage', 'Stage'], ['ch', 'Consult h'], ['q', 'Quoted'], ['u', 'Used'], ['var', 'Variance'], ['pct', '% of quote'], ['ht', 'Hours target'], ['dt', 'Date target']];
  function renderTable(R) {
    var rows = R.map(function (r) { var o = Object.assign({}, r); o['var'] = r1(r.q - r.u); o.pct = r.q ? Math.round(r.u / r.q * 100) : 0; return o; });
    var s = state.sort; rows.sort(function (a, b) { var x = a[s.k], y = b[s.k]; var c = (typeof x === 'number' && typeof y === 'number') ? x - y : String(x || '').localeCompare(String(y || '')); return s.asc ? c : -c; });
    var tone = function (t) { return /Within target|On time|On track/.test(t) ? 'ok' : t === 'Within tolerance' ? 'warn' : /Over|Late|Overdue/.test(t) ? 'bad' : 'info'; };
    $('dashTable').innerHTML = rows.length ? '<table class="dash-table"><thead><tr>' + COLS.map(function (c) { return '<th data-k="' + c[0] + '" class="' + (s.k === c[0] ? 'sorted' + (s.asc ? ' asc' : '') : '') + '">' + c[1] + '</th>'; }).join('') + '</tr></thead><tbody>' +
      rows.map(function (r) { return '<tr><td><b>' + esc(r.ref) + '</b></td><td>' + (r.type === 'New process' ? '<span class="kdza-chip">New</span>' : '<span class="kdza-chip info">Change</span>') + '</td><td>' + esc(r.proc) + '</td><td>' + esc(r.dev) + '</td><td>' + esc(r.dept) + '</td><td>' + esc(r.stage) + '</td>' +
        '<td class="n">' + (r.ch ? r1(r.ch) : '-') + '</td><td class="n">' + r1(r.q) + '</td><td class="n">' + r1(r.u) + '</td><td class="n" style="color:' + (r['var'] < 0 ? 'var(--ky-orange)' : 'var(--ky-dark)') + '">' + (r['var'] > 0 ? '+' : '') + r['var'] + '</td>' +
        '<td><div class="dash-mini"><span class="' + cls(r) + '" style="width:' + Math.min(100, r.pct) + '%"></span></div>' + r.pct + '%</td><td><span class="kdza-chip ' + tone(r.ht) + '">' + esc(r.ht || '-') + '</span></td><td><span class="kdza-chip ' + tone(r.dt) + '">' + esc(r.dt || '-') + '</span></td></tr>'; }).join('') +
      '</tbody><tfoot><tr><td colspan="6">Total (' + rows.length + ')</td><td class="n">' + r1(sum(R, 'ch')) + '</td><td class="n">' + r1(sum(R, 'q')) + '</td><td class="n">' + r1(sum(R, 'u')) + '</td><td class="n">' + r1(sum(R, 'q') - sum(R, 'u')) + '</td><td colspan="3"></td></tr></tfoot></table>'
      : '<div class="dash-empty">No requests match the filters.</div>';
  }
  function csv() {
    var R = filtered(false); if (!R.length) { msg('Nothing to export.', 'err'); return; }
    var head = ['Ref', 'Request type', 'Process', 'Requestor', 'Department', 'Developer', 'Priority', 'Stage', 'Status', 'Created', 'Target date', 'Completed', 'Consulting hours', 'Hours quoted', 'Hours used', 'Variance', 'Hours target', 'Date target'];
    var q = function (v) { v = String(v == null ? '' : v); return /[",;\n]/.test(v) ? '"' + v.replace(/"/g, '""') + '"' : v; };
    var lines = [head.join(',')].concat(R.map(function (r) { return [r.ref, r.type, r.proc, r.reqr, r.dept, r.dev, r.pri, r.stage, r.status, r.created, r.tdate, r.cdate, r.ch, r.q, r.u, r1(r.q - r.u), r.ht, r.dt].map(q).join(','); }));
    var a = document.createElement('a'); a.href = URL.createObjectURL(new Blob(['\ufeff' + lines.join('\r\n')], { type: 'text/csv' }));
    a.download = 'SCR_Hours_' + (state.loadedKey || 'export') + '.csv'; document.body.appendChild(a); a.click(); setTimeout(function () { URL.revokeObjectURL(a.href); a.remove(); }, 500);
  }
  var wired = false;
  function wire() {
    if (wired) return; wired = true;
    document.addEventListener('click', function (e) {
      var t = e.target;
      if (t.closest('#dashLoad')) { e.preventDefault(); load(); return; }
      if (t.closest('#dashClear')) { e.preventDefault(); Object.keys(F).forEach(function (id) { if ($(id)) $(id).value = ''; }); render(); return; }
      if (t.closest('#dashCsv')) { e.preventDefault(); csv(); return; }
      var th = t.closest('.dash-table th'); if (th) { var k = th.getAttribute('data-k'); state.sort = { k: k, asc: state.sort.k === k ? !state.sort.asc : false }; render(); return; }
      var col = t.closest('.dash-col.click'); if (col) { var d = col.getAttribute('data-dev'); $('dfDev').value = fv('dfDev') === d ? '' : d; render(); }
    });
    document.addEventListener('keydown', function (e) { var col = e.target.closest && e.target.closest('.dash-col.click'); if (col && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); col.click(); } });
    document.addEventListener('change', function (e) { if (e.target.closest('.dash-filters')) render(); if (e.target.closest('.dash-year')) msg('Year changed - click Load dashboard.', 'load'); });
  }
  function init() { wire(); render(); if (readTable('dash-data-req', REQ_MAP).length) { state.loadedKey = fval('dash-key') || fval('dash-year') || 'ALL'; ingest(); } }
  window.DASH = { init: init, load: load, render: render, state: state };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})(window, document);
