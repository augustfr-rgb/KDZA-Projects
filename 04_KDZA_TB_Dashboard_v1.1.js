/*==============================================================================
  KDZA | TIMEBOOKING dashboard  -  Laserfiche Forms 12 Classic Designer
  File    : 04_KDZA_TB_Dashboard.js   v1.1  (no-data fix)
  Paste   : Form > CSS and JavaScript > JavaScript  (replace everything)

  v1.1 changes
   - Waits for Forms to finish loading before firing the month lookup
   - Fires input/change/blur/keyup so the Lookup Rule always runs
   - Re-fires the lookup once if no rows arrive (Forms sometimes ignores the first)
   - Falls back to the previous month when the selected month has no rows
   - MutationObserver + polling: redraws as soon as lookup rows land in the table
   - Reads cells by column CSS class, then by header label, then by position
   - Handles "1 234,50" style numbers and Yes/True/1 flags
   - Debug: CFG.debug = true writes [KD] lines to the browser console (F12)

  Form fields required (CSS class on the Advanced tab):
    Single Line  MonthKey     ->  dbMonthKey dbHidden      (Lookup Rule condition)
    Table        DashData     ->  dbData dbHidden          (Lookup Rule fills it)
       columns in this order, CSS class on each column:
       dbcDate dbcEmp dbcDiv dbcCust dbcSvc dbcBill dbcHours dbcIsBill dbcIsAbs dbcIsExt
    Custom HTML  Dashboard    ->  dbHost   (02_Custom_HTML_Field.html)
  Data: dbo.TB_vw_010_DashboardData  (source dbo.TB_vw_005_BookingPBI)
==============================================================================*/
$(document).ready(function () {
  'use strict';

  /* =====================================================================
     CONFIG
     ===================================================================== */
  var CFG = {
    debug          : true,          // set false once data is flowing
    monthField     : '.dbMonthKey input, .dbMonthKey textarea',
    dataTable      : '.dbData',
    cols : { date:'dbcDate', emp:'dbcEmp', div:'dbcDiv', cust:'dbcCust', svc:'dbcSvc',
             bill:'dbcBill', hours:'dbcHours', isBill:'dbcIsBill', isAbs:'dbcIsAbs', isExt:'dbcIsExt' },
    colOrder : ['date','emp','div','cust','svc','bill','hours','isBill','isAbs','isExt'],
    /* header labels used if the column CSS classes are missing */
    colLabels : { date:['work date','workdate','date'], emp:['employee','employeename','employee name'],
                  div:['division'], cust:['customer','customername','customer name'],
                  svc:['service type','servicetype','service'], bill:['billing class','billingclass'],
                  hours:['hours'], isBill:['is billable','isbillable'], isAbs:['is absence','isabsence'],
                  isExt:['is external','isexternal'] },
    defaultMonth   : '',            // e.g. '2026-10' to force a start month; '' = current month
    fallbackMonths : 2,             // step back this many months if the start month is empty
    monthsBack     : 18,            // months listed in the Month slicer
    startDelayMs   : 1200,          // wait for Forms to bind lookup handlers
    lookupWaitMs   : 6000,          // how long to wait for lookup rows before retry/fallback
    dailyTarget    : 8,             // hours per working day
    prodTarget     : 0.85,          // team productivity target
    capacityToDate : true,          // current month: capacity up to today only
    topEmployees   : 10,
    topServices    : 8,
    colors : { purple:'#6F3FC8', green:'#12B07A', blue:'#0A9BCD', orange:'#F0690F', amber:'#F2B41C' }
  };
  var PALETTE = [CFG.colors.blue, CFG.colors.purple, CFG.colors.green, CFG.colors.orange, CFG.colors.amber, '#5A6B7B', '#9C7BE0', '#57C7EE'];
  var MONTHS = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
  var MONTHS_LONG = ['January','February','March','April','May','June','July','August','September','October','November','December'];

  var root = document.getElementById('kdDash');
  if (!root) { log('Custom HTML (#kdDash) not found - check the dbHost field HTML'); return; }

  var el  = function (id) { return document.getElementById(id); };
  var tip = el('kdTip');
  var state = { rows: [], sig: '', sortCol: 'hours', sortDir: -1, month: '',
                waitTimer: null, pollTimer: null, retried: false, fallbacks: 0, userPicked: false };

  /* =====================================================================
     HELPERS
     ===================================================================== */
  function log() { if (CFG.debug && window.console) { var a = ['[KD]']; for (var i = 0; i < arguments.length; i++) { a.push(arguments[i]); } console.log.apply(console, a); } }
  function num(v) {
    var s = String(v == null ? '' : v).replace(/\s|\u00A0/g, '');
    if (s.indexOf(',') > -1 && s.indexOf('.') > -1) { s = s.replace(/,/g, ''); }   // 1,234.50
    else { s = s.replace(',', '.'); }                                              // 1234,50
    var n = parseFloat(s); return isFinite(n) ? n : 0;
  }
  function flag(v) { v = String(v == null ? '' : v).trim().toLowerCase(); return v === '1' || v === 'true' || v === 'yes' || v === 'y'; }
  function fmt(n, d) { d = d || 0; return Number(n || 0).toLocaleString('en-GB', { minimumFractionDigits: d, maximumFractionDigits: d }); }
  function pct(n, d) { return isFinite(n) ? fmt(n * 100, d || 0) + '%' : '-'; }
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;' }[c]; }); }
  function svgEl(tag, attrs) { var e = document.createElementNS('http://www.w3.org/2000/svg', tag); for (var k in attrs) { e.setAttribute(k, attrs[k]); } return e; }
  function niceStep(v) { if (v <= 0) { return 1; } var p = Math.pow(10, Math.floor(Math.log(v) / Math.LN10)), f = v / p; return (f <= 1 ? 1 : f <= 2 ? 2 : f <= 2.5 ? 2.5 : f <= 5 ? 5 : 10) * p; }
  function scale(maxV, n) { var st = niceStep((maxV || 1) / n), mx = Math.ceil((maxV || 1) / st) * st, tk = []; for (var t = 0; t <= mx + 1e-9; t += st) { tk.push(t); } return { max: mx, ticks: tk }; }
  function groupSum(rows, key, valFn) { var m = {}; rows.forEach(function (r) { var k = key(r); m[k] = (m[k] || 0) + valFn(r); }); return m; }
  function workingDays(y, m, uptoDay) { var c = 0, last = new Date(y, m, 0).getDate(); for (var d = 1; d <= Math.min(last, uptoDay || last); d++) { var w = new Date(y, m - 1, d).getDay(); if (w !== 0 && w !== 6) { c++; } } return c; }
  function monthLabel(key) { var p = key.split('-'); return MONTHS_LONG[+p[1] - 1] + ' ' + p[0]; }
  function showTip(e, html) { tip.innerHTML = html; tip.style.display = 'block'; tip.style.left = (e.clientX + 12) + 'px'; tip.style.top = (e.clientY + 12) + 'px'; }
  function hideTip() { tip.style.display = 'none'; }
  function bindTip(node, html, onClick) {
    node.addEventListener('mousemove', function (e) { showTip(e, html); });
    node.addEventListener('mouseleave', hideTip);
    if (onClick) { node.addEventListener('click', onClick); }
  }
  function setStatus(t) { el('kdStatus').textContent = t; }
  function loading(on, msg) { root.classList[on ? 'add' : 'remove']('kd-loading'); if (msg) { setStatus(msg); } }

  /* =====================================================================
     1. READ THE HIDDEN LOOKUP TABLE
     ===================================================================== */
  var headerIndex = null;   // column index by header label (fallback)
  function buildHeaderIndex() {
    headerIndex = {};
    var ths = $(CFG.dataTable).find('thead th, thead td');
    ths.each(function (i) {
      var t = $(this).text().replace(/\*/g, '').trim().toLowerCase();
      Object.keys(CFG.colLabels).forEach(function (k) { if (CFG.colLabels[k].indexOf(t) > -1 && headerIndex[k] == null) { headerIndex[k] = i; } });
    });
    log('header index', JSON.stringify(headerIndex));
  }
  function inputOf(node) {
    if (!node) { return null; }
    if (/^(INPUT|TEXTAREA|SELECT)$/.test(node.tagName)) { return node; }
    return node.querySelector('input:not([type=hidden]):not([type=checkbox]):not([type=radio]), textarea, select') || node.querySelector('input');
  }
  function cellVal(tr, key, pos) {
    var cls = CFG.cols[key];
    // 1) by CSS class (on the td or on the input itself)
    var c = tr.querySelector('.' + cls);
    var inp = inputOf(c);
    // 2) by header label
    if (!inp && headerIndex && headerIndex[key] != null) { inp = inputOf(tr.children[headerIndex[key]]); }
    // 3) by position among the row's inputs
    if (!inp) { var all = tr.querySelectorAll('input:not([type=hidden]):not([type=checkbox]):not([type=radio]), textarea, select'); inp = all[pos]; }
    if (inp) { return inp.value; }
    return c ? $(c).text().trim() : '';     // read-only cells rendered as text
  }
  function readRows() {
    if (!headerIndex) { buildHeaderIndex(); }
    var out = [];
    $(CFG.dataTable).find('tbody tr').each(function () {
      var tr = this, r = {};
      CFG.colOrder.forEach(function (k, i) { r[k] = cellVal(tr, k, i); });
      if (!String(r.date || '').trim() && !String(r.emp || '').trim()) { return; }   // default blank row
      var d = String(r.date).trim();
      // accept 2026-10-14, 2026/10/14 or 14/10/2026
      var m1 = d.match(/^(\d{4})[-\/](\d{1,2})[-\/](\d{1,2})/), m2 = d.match(/^(\d{1,2})[-\/](\d{1,2})[-\/](\d{4})/);
      if (m1) { d = m1[1] + '-' + ('0' + m1[2]).slice(-2) + '-' + ('0' + m1[3]).slice(-2); }
      else if (m2) { d = m2[3] + '-' + ('0' + m2[2]).slice(-2) + '-' + ('0' + m2[1]).slice(-2); }
      out.push({
        date: d, emp: r.emp || 'Unknown', div: r.div || 'Unassigned',
        cust: r.cust || 'Internal', svc: r.svc || 'Other', bill: r.bill || 'Non-Billable',
        hours: num(r.hours), isBill: flag(r.isBill), isAbs: flag(r.isAbs), isExt: flag(r.isExt)
      });
    });
    return out;
  }
  function signature(rows) { var h = 0; rows.forEach(function (r) { h += r.hours; }); return rows.length + '|' + h.toFixed(2) + '|' + (rows[0] ? rows[0].date + rows[0].emp : ''); }

  /* =====================================================================
     2. MONTH SLICER + LOOKUP TRIGGER
     ===================================================================== */
  function monthKeyOffset(i) { var n = new Date(), d = new Date(n.getFullYear(), n.getMonth() - i, 1); return d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2); }
  function buildMonthSlicer() {
    var sel = el('kdMonth'); sel.innerHTML = '';
    for (var i = 0; i < CFG.monthsBack; i++) {
      var key = monthKeyOffset(i), p = key.split('-');
      var o = document.createElement('option'); o.value = key; o.textContent = MONTHS[+p[1] - 1] + ' ' + p[0];
      sel.appendChild(o);
    }
    var start = CFG.defaultMonth || $(CFG.monthField).first().val();
    if (start && /^\d{4}-\d{2}$/.test(start)) {
      if (!sel.querySelector('option[value="' + start + '"]')) {
        var o2 = document.createElement('option'); o2.value = start; o2.textContent = MONTHS[+start.substr(5, 2) - 1] + ' ' + start.substr(0, 4); sel.insertBefore(o2, sel.firstChild);
      }
      sel.value = start;
    }
    sel.addEventListener('change', function () { state.userPicked = true; state.fallbacks = 0; setMonth(sel.value); });
  }

  function fireLookup(key) {
    var $f = $(CFG.monthField).first();
    if (!$f.length) { log('MonthKey field NOT found - CSS class dbMonthKey missing?'); setStatus('Setup error: MonthKey field (class dbMonthKey) not found'); return false; }
    var f = $f[0];
    // clear first so Forms sees a real change even when the value is the same
    f.value = ''; $f.trigger('change');
    f.value = key;
    ['input', 'keyup', 'change', 'blur'].forEach(function (ev) { $f.trigger(ev); });
    try { f.dispatchEvent(new Event('change', { bubbles: true })); } catch (e) { /* old browsers */ }
    log('MonthKey set to', key, '- lookup fired');
    return true;
  }

  function setMonth(key) {
    state.month = key; state.retried = false;
    el('kdSubMonth').textContent = monthLabel(key);
    el('kdMonth').value = key;
    state.sig = '';                                   // force redraw when rows arrive
    loading(true, 'Loading ' + monthLabel(key) + '...');
    if (!fireLookup(key)) { loading(false); return; }
    waitForRows();
  }

  function waitForRows() {
    clearTimeout(state.waitTimer); clearInterval(state.pollTimer);
    var started = Date.now();
    state.pollTimer = setInterval(function () {
      var rows = readRows(), inMonth = rows.filter(function (r) { return r.date.substr(0, 7) === state.month; });
      if (inMonth.length && refresh(false)) {
        // keep polling a little longer - lookups add rows in batches
        if (Date.now() - started > 1500) { clearInterval(state.pollTimer); }
      }
    }, 500);
    state.waitTimer = setTimeout(function () {
      clearInterval(state.pollTimer);
      var trCount = $(CFG.dataTable).find('tbody tr').length, rows = readRows();
      log('after wait: <tr> in table =', trCount, '| rows read =', rows.length, '| first row =', rows[0] ? JSON.stringify(rows[0]) : '(none)');
      if (rows.length) { refresh(true); return; }
      if (!state.retried) {                       // Forms sometimes ignores the first trigger
        state.retried = true; log('no rows - re-firing lookup once');
        fireLookup(state.month); waitForRows(); return;
      }
      if (!state.userPicked && state.fallbacks < CFG.fallbackMonths) {
        state.fallbacks++;
        var sel = el('kdMonth'), idx = sel.selectedIndex;
        if (idx < sel.options.length - 1) {
          log(state.month, 'has no rows - trying previous month');
          setMonth(sel.options[idx + 1].value); return;
        }
      }
      state.rows = []; rebuildSlicers(); render(); loading(false);
      setStatus('No bookings returned for ' + monthLabel(state.month) +
                (trCount ? ' (table has ' + trCount + ' rows but none could be read - check column CSS classes)' : ' - check the Lookup Rule (MonthKey = MonthKey) and data source permissions'));
    }, CFG.lookupWaitMs);
  }

  /* =====================================================================
     3. OTHER SLICERS (client-side filters)
     ===================================================================== */
  function fillSelect(sel, values) {
    var cur = sel.value || 'All';
    sel.innerHTML = '<option value="All">All</option>' + values.map(function (v) { return '<option value="' + esc(v) + '">' + esc(v) + '</option>'; }).join('');
    sel.value = values.indexOf(cur) > -1 ? cur : 'All';
  }
  function rebuildSlicers() {
    var keys = { kdDivision:'div', kdEmployee:'emp', kdCustomer:'cust', kdBilling:'bill' };
    Object.keys(keys).forEach(function (id) {
      var k = keys[id], seen = {};
      state.rows.forEach(function (r) { seen[r[k]] = 1; });
      fillSelect(el(id), Object.keys(seen).sort());
    });
  }
  function filtered() {
    var f = { div: el('kdDivision').value, emp: el('kdEmployee').value, cust: el('kdCustomer').value, bill: el('kdBilling').value };
    return state.rows.filter(function (r) {
      return (f.div === 'All' || r.div === f.div) && (f.emp === 'All' || r.emp === f.emp) &&
             (f.cust === 'All' || r.cust === f.cust) && (f.bill === 'All' || r.bill === f.bill);
    });
  }
  ['kdDivision','kdEmployee','kdCustomer','kdBilling'].forEach(function (id) { el(id).addEventListener('change', render); });
  el('kdReset').addEventListener('click', function () { ['kdDivision','kdEmployee','kdCustomer','kdBilling'].forEach(function (id) { el(id).value = 'All'; }); render(); });
  function pick(id, v) { var s = el(id); s.value = (s.value === v ? 'All' : v); render(); }

  /* =====================================================================
     4. CAPACITY + KPIs
     ===================================================================== */
  function capacityDays() {
    if (!state.month) { return 0; }
    var p = state.month.split('-'), y = +p[0], m = +p[1], now = new Date();
    var upto = (CFG.capacityToDate && y === now.getFullYear() && m === now.getMonth() + 1) ? now.getDate() : 0;
    return workingDays(y, m, upto);
  }
  function renderKpis(rows) {
    var worked = 0, bill = 0, abs = 0, emps = {}, custs = {};
    rows.forEach(function (r) {
      if (r.isAbs) { abs += r.hours; return; }
      worked += r.hours; if (r.isBill) { bill += r.hours; }
      emps[r.emp] = 1; if (r.isExt) { custs[r.cust] = 1; }
    });
    var nEmp = Object.keys(emps).length, cap = nEmp * capacityDays() * CFG.dailyTarget, prod = cap > 0 ? worked / cap : NaN;
    el('kpiWorked').textContent = fmt(worked); el('kpiWorkedS').textContent = nEmp + ' employee' + (nEmp === 1 ? '' : 's') + ' active';
    el('kpiBill').textContent = fmt(bill);     el('kpiBillS').textContent = (worked ? fmt(bill / worked * 100, 1) : '0.0') + '% billable mix';
    el('kpiNon').textContent = fmt(worked - bill); el('kpiNonS').textContent = worked ? fmt((worked - bill) / worked * 100, 1) + '% of worked' : '';
    el('kpiProd').textContent = pct(prod);
    var ps = el('kpiProdS'); ps.textContent = 'Target ' + pct(CFG.prodTarget); ps.className = 'kd-kpi-s ' + (prod >= CFG.prodTarget ? 'good' : 'bad');
    el('kpiCust').textContent = fmt(Object.keys(custs).length);
    el('kpiAbs').textContent = fmt(abs);
  }

  /* =====================================================================
     5. CHARTS (pure SVG)
     ===================================================================== */
  function box(id, reserve) {
    var host = el(id); host.innerHTML = '';
    host.style.display = 'flex'; host.style.flexDirection = 'column';
    var w = Math.max(host.clientWidth, 260), h = Math.max(host.clientHeight - (reserve || 0), 200);
    var svg = svgEl('svg', { viewBox: '0 0 ' + w + ' ' + h, preserveAspectRatio: 'none', height: h });
    host.appendChild(svg); return { host: host, svg: svg, w: w, h: h };
  }
  function empty(id) { el(id).innerHTML = '<div class="kd-empty">No bookings for this selection</div>'; }
  function legend(host, items) {
    var d = document.createElement('div'); d.className = 'kd-legend';
    d.innerHTML = items.map(function (i) { return '<span><i style="background:' + i[1] + '"></i>' + esc(i[0]) + '</span>'; }).join('');
    host.appendChild(d);
  }
  function axisText(svg, x, y, txt, anchor, size) { var t = svgEl('text', { x: x, y: y, 'text-anchor': anchor || 'middle', 'font-size': size || 11, 'class': 'kd-axis' }); t.textContent = txt; svg.appendChild(t); }
  function short(s, n) { return s.length > n ? s.substr(0, n - 1) + '…' : s; }

  // 5a. Hours by employee - stacked horizontal bar
  function chartEmployees(rows) {
    var work = rows.filter(function (r) { return !r.isAbs; });
    if (!work.length) { return empty('chEmp'); }
    var non = groupSum(work, function (r) { return r.emp; }, function (r) { return r.isBill ? 0 : r.hours; });
    var bil = groupSum(work, function (r) { return r.emp; }, function (r) { return r.isBill ? r.hours : 0; });
    var names = Object.keys(non).sort(function (a, b) { return (non[b] + bil[b]) - (non[a] + bil[a]); }).slice(0, CFG.topEmployees);
    var sc = scale(Math.max.apply(null, names.map(function (n) { return non[n] + bil[n]; })), 8);
    var b = box('chEmp', 22), svg = b.svg, L = 150, R = 16, T = 8, B = 26, max = sc.max;
    var x = function (v) { return L + (b.w - L - R) * v / max; }, band = (b.h - T - B) / names.length, bh = Math.min(band * 0.72, 24);
    sc.ticks.forEach(function (t) { svg.appendChild(svgEl('line', { x1: x(t), x2: x(t), y1: T, y2: b.h - B, 'class': 'kd-gridln' })); axisText(svg, x(t), b.h - 8, fmt(t)); });
    names.forEach(function (n, i) {
      var y = T + i * band + (band - bh) / 2;
      axisText(svg, L - 8, y + bh / 2 + 4, short(n, 22), 'end', 12);
      var r1 = svgEl('rect', { x: L, y: y, width: Math.max(0, x(non[n]) - L), height: bh, fill: CFG.colors.blue, 'class': 'kd-bar' });
      var r2 = svgEl('rect', { x: x(non[n]), y: y, width: Math.max(0, x(non[n] + bil[n]) - x(non[n])), height: bh, fill: CFG.colors.green, 'class': 'kd-bar' });
      var t = '<b>' + esc(n) + '</b><br>Non-billable: ' + fmt(non[n], 1) + 'h<br>Billable: ' + fmt(bil[n], 1) + 'h';
      bindTip(r1, t, function () { pick('kdEmployee', n); }); bindTip(r2, t, function () { pick('kdEmployee', n); });
      svg.appendChild(r1); svg.appendChild(r2);
    });
    svg.appendChild(svgEl('line', { x1: L, x2: L, y1: T, y2: b.h - B, stroke: '#999' }));
    legend(b.host, [['Non-billable', CFG.colors.blue], ['Billable', CFG.colors.green]]);
  }

  // 5b. Daily hours - stacked columns
  function chartDaily(rows) {
    var work = rows.filter(function (r) { return !r.isAbs && r.date.substr(0, 7) === state.month; });
    if (!work.length) { return empty('chDaily'); }
    var p = state.month.split('-'), days = new Date(+p[0], +p[1], 0).getDate();
    var non = groupSum(work, function (r) { return +r.date.substr(8, 2); }, function (r) { return r.isBill ? 0 : r.hours; });
    var bil = groupSum(work, function (r) { return +r.date.substr(8, 2); }, function (r) { return r.isBill ? r.hours : 0; });
    var maxV = 0; for (var d0 = 1; d0 <= days; d0++) { maxV = Math.max(maxV, (non[d0] || 0) + (bil[d0] || 0)); }
    var sc = scale(maxV, 5), b = box('chDaily'), svg = b.svg, L = 40, R = 10, T = 8, B = 26, max = sc.max;
    var y = function (v) { return b.h - B - (b.h - T - B) * v / max; }, slot = (b.w - L - R) / days, bw = slot * 0.72;
    sc.ticks.forEach(function (t) { svg.appendChild(svgEl('line', { x1: L, x2: b.w - R, y1: y(t), y2: y(t), 'class': 'kd-gridln' })); axisText(svg, L - 6, y(t) + 4, fmt(t), 'end'); });
    for (var d = 1; d <= days; d++) {
      var x0 = L + (d - 1) * slot + (slot - bw) / 2, n = non[d] || 0, bl = bil[d] || 0;
      if (d % 4 === 1) { axisText(svg, x0 + bw / 2, b.h - 8, ('0' + d).slice(-2)); }
      if (!n && !bl) { continue; }
      var t = '<b>' + ('0' + d).slice(-2) + ' ' + MONTHS[+p[1] - 1] + '</b><br>Non-billable: ' + fmt(n, 1) + 'h<br>Billable: ' + fmt(bl, 1) + 'h';
      var r1 = svgEl('rect', { x: x0, y: y(n), width: bw, height: Math.max(0, y(0) - y(n)), fill: CFG.colors.blue, 'class': 'kd-bar' });
      var r2 = svgEl('rect', { x: x0, y: y(n + bl), width: bw, height: Math.max(0, y(n) - y(n + bl)), fill: CFG.colors.green, 'class': 'kd-bar' });
      bindTip(r1, t); bindTip(r2, t); svg.appendChild(r1); svg.appendChild(r2);
    }
    svg.appendChild(svgEl('line', { x1: L, x2: b.w - R, y1: y(0), y2: y(0), stroke: '#999' }));
  }

  // 5c. Hours by division - donut
  function chartDivision(rows) {
    var work = rows.filter(function (r) { return !r.isAbs; });
    if (!work.length) { return empty('chDiv'); }
    var m = groupSum(work, function (r) { return r.div; }, function (r) { return r.hours; });
    var keys = Object.keys(m).filter(function (k) { return m[k] > 0; }).sort(function (a, b) { return m[b] - m[a]; }), total = 0;
    keys.forEach(function (k) { total += m[k]; });
    if (!total) { return empty('chDiv'); }
    var b = box('chDiv'), svg = b.svg, cx = b.w / 2, cy = b.h / 2, R = Math.max(Math.min(b.w, b.h) / 2 - 34, 40), r = R * 0.68, a0 = -Math.PI / 2;
    keys.forEach(function (k, i) {
      var frac = m[k] / total, a1 = a0 + frac * Math.PI * 2, large = frac > 0.5 ? 1 : 0, col = PALETTE[i % PALETTE.length], path;
      if (frac >= 0.9999) {
        path = 'M' + (cx + R) + ' ' + cy + 'A' + R + ' ' + R + ' 0 1 1 ' + (cx - R) + ' ' + cy + 'A' + R + ' ' + R + ' 0 1 1 ' + (cx + R) + ' ' + cy +
               'M' + (cx + r) + ' ' + cy + 'A' + r + ' ' + r + ' 0 1 0 ' + (cx - r) + ' ' + cy + 'A' + r + ' ' + r + ' 0 1 0 ' + (cx + r) + ' ' + cy + 'Z';
      } else {
        path = 'M' + (cx + R * Math.cos(a0)) + ' ' + (cy + R * Math.sin(a0)) + 'A' + R + ' ' + R + ' 0 ' + large + ' 1 ' + (cx + R * Math.cos(a1)) + ' ' + (cy + R * Math.sin(a1)) +
               'L' + (cx + r * Math.cos(a1)) + ' ' + (cy + r * Math.sin(a1)) + 'A' + r + ' ' + r + ' 0 ' + large + ' 0 ' + (cx + r * Math.cos(a0)) + ' ' + (cy + r * Math.sin(a0)) + 'Z';
      }
      var seg = svgEl('path', { d: path, fill: col, stroke: '#fff', 'stroke-width': 2, 'class': 'kd-bar', 'fill-rule': 'evenodd' });
      bindTip(seg, '<b>' + esc(k) + '</b><br>' + fmt(m[k], 1) + 'h (' + pct(frac, 1) + ')', function () { pick('kdDivision', k); });
      svg.appendChild(seg);
      var am = (a0 + a1) / 2;
      if (frac >= 0.04) { var pt = svgEl('text', { x: cx + (r + R) / 2 * Math.cos(am), y: cy + (r + R) / 2 * Math.sin(am) + 4, 'text-anchor': 'middle', 'font-size': 11, fill: '#111' }); pt.textContent = pct(frac); svg.appendChild(pt); }
      var lb = svgEl('text', { x: cx + (R + 14) * Math.cos(am), y: cy + (R + 14) * Math.sin(am) + 4, 'text-anchor': Math.cos(am) >= 0 ? 'start' : 'end', 'font-size': 12 }); lb.textContent = k; svg.appendChild(lb);
      a0 = a1;
    });
  }

  // 5d. Top service types - horizontal bars
  function chartServices(rows) {
    var work = rows.filter(function (r) { return !r.isAbs; });
    if (!work.length) { return empty('chSvc'); }
    var m = groupSum(work, function (r) { return r.svc; }, function (r) { return r.hours; });
    var keys = Object.keys(m).sort(function (a, b) { return m[b] - m[a]; }).slice(0, CFG.topServices);
    var sc = scale(m[keys[0]], 6), b = box('chSvc'), svg = b.svg, L = 135, R = 14, T = 8, B = 26, max = sc.max;
    var x = function (v) { return L + (b.w - L - R) * v / max; }, band = (b.h - T - B) / keys.length, bh = Math.min(band * 0.72, 22);
    sc.ticks.forEach(function (t) { svg.appendChild(svgEl('line', { x1: x(t), x2: x(t), y1: T, y2: b.h - B, 'class': 'kd-gridln' })); axisText(svg, x(t), b.h - 8, fmt(t)); });
    keys.forEach(function (k, i) {
      var y = T + i * band + (band - bh) / 2;
      axisText(svg, L - 8, y + bh / 2 + 4, short(k, 20), 'end', 12);
      var rc = svgEl('rect', { x: L, y: y, width: Math.max(0, x(m[k]) - L), height: bh, fill: CFG.colors.purple, 'class': 'kd-bar' });
      bindTip(rc, '<b>' + esc(k) + '</b><br>' + fmt(m[k], 1) + 'h'); svg.appendChild(rc);
    });
    svg.appendChild(svgEl('line', { x1: L, x2: L, y1: T, y2: b.h - B, stroke: '#999' }));
  }

  // 5e. Employee activity matrix
  function renderMatrix(rows) {
    var host = el('tbMatrix'), by = {}, capH = capacityDays() * CFG.dailyTarget;
    rows.forEach(function (r) {
      if (r.isAbs) { return; }
      var e = by[r.emp] || (by[r.emp] = { emp: r.emp, days: {}, hours: 0, bill: 0 });
      e.days[r.date] = 1; e.hours += r.hours; if (r.isBill) { e.bill += r.hours; }
    });
    var list = Object.keys(by).map(function (k) { var e = by[k]; e.dayCount = Object.keys(e.days).length; e.prod = capH ? e.hours / capH : NaN; return e; })
                 .filter(function (e) { return e.hours > 0; });
    if (!list.length) { host.innerHTML = '<div class="kd-empty">No bookings for this selection</div>'; return; }
    var sc = state.sortCol, sd = state.sortDir;
    list.sort(function (a, b) { var va = a[sc], vb = b[sc]; return (typeof va === 'string' ? va.localeCompare(vb) : ((va || 0) - (vb || 0))) * sd; });
    var cols = [['emp','Employee',''], ['dayCount','Days','num'], ['hours','Hours','num'], ['bill','Billable','num'], ['prod','Prod %','num']];
    var html = '<table class="kd-matrix"><thead><tr>' + cols.map(function (c) {
      return '<th class="' + c[2] + '" data-k="' + c[0] + '" tabindex="0">' + c[1] + (sc === c[0] ? (sd > 0 ? ' ▲' : ' ▼') : '') + '</th>'; }).join('') + '</tr></thead><tbody>';
    list.forEach(function (e) {
      var cls = e.prod >= CFG.prodTarget * 0.95 ? 'kd-p-good' : e.prod >= 0.70 ? 'kd-p-mid' : 'kd-p-low';
      html += '<tr data-emp="' + esc(e.emp) + '"><td>' + esc(e.emp) + '</td><td class="num">' + fmt(e.dayCount, 1) + '</td><td class="num">' + fmt(e.hours) +
              '</td><td class="num">' + fmt(e.bill) + '</td><td class="num ' + cls + '">' + pct(e.prod) + '</td></tr>';
    });
    host.innerHTML = html + '</tbody></table>';
    $(host).find('th').on('click keydown', function (ev) {
      if (ev.type === 'keydown' && ev.key !== 'Enter') { return; }
      var k = this.getAttribute('data-k'); if (state.sortCol === k) { state.sortDir *= -1; } else { state.sortCol = k; state.sortDir = k === 'emp' ? 1 : -1; }
      renderMatrix(filtered());
    });
    $(host).find('tbody tr').on('click', function () { pick('kdEmployee', this.getAttribute('data-emp')); });
  }

  /* =====================================================================
     6. RENDER PIPELINE
     ===================================================================== */
  function render() {
    var rows = filtered();
    try {
      renderKpis(rows); chartEmployees(rows); chartDaily(rows); chartDivision(rows); chartServices(rows); renderMatrix(rows);
    } catch (e) { log('render error', e); setStatus('Render error: ' + e.message); return; }
    setStatus(monthLabel(state.month || monthKeyOffset(0)) + ' · ' + state.rows.length + ' lookup rows · ' + rows.length + ' after filters · refreshed ' + new Date().toLocaleTimeString('en-GB'));
  }
  function refresh(force) {
    var rows = readRows(), sig = signature(rows);
    if (!force && sig === state.sig) { return false; }
    if (!rows.length && !force) { return false; }
    state.rows = rows; state.sig = sig;
    log('refresh:', rows.length, 'rows');
    rebuildSlicers(); render(); loading(false);
    return true;
  }
  var debounceT;
  function refreshSoon() { clearTimeout(debounceT); debounceT = setTimeout(function () { refresh(false); }, 300); }

  // Forms lookup events
  $(document).on('lookupcomplete onloadlookupfinished', function (e) { log('Forms event:', e.type); refreshSoon(); });

  // Watch the hidden table for rows being added by the lookup
  var tableNode = $(CFG.dataTable)[0];
  if (!tableNode) { log('DashData table NOT found - CSS class dbData missing?'); setStatus('Setup error: DashData table (class dbData) not found'); }
  else if (window.MutationObserver) {
    new MutationObserver(refreshSoon).observe(tableNode, { childList: true, subtree: true });
    $(tableNode).on('change input', 'input, textarea, select', refreshSoon);   // lookup writes values
  }

  var resizeT;
  window.addEventListener('resize', function () { clearTimeout(resizeT); resizeT = setTimeout(render, 200); });

  /* =====================================================================
     7. START
     ===================================================================== */
  buildMonthSlicer();
  el('kdSubMonth').textContent = monthLabel(el('kdMonth').value);
  loading(true, 'Waiting for form to load...');
  log('start - MonthKey field found:', $(CFG.monthField).length, '| table found:', $(CFG.dataTable).length,
      '| table header:', $(CFG.dataTable).find('thead').text().replace(/\s+/g, ' ').trim());

  setTimeout(function () {
    // rows may already be there (e.g. MonthKey had a default value)
    var existing = readRows();
    if (existing.length && existing[0].date.substr(0, 7) === el('kdMonth').value) {
      state.month = el('kdMonth').value; log('rows already present:', existing.length); refresh(true); return;
    }
    setMonth(el('kdMonth').value);
  }, CFG.startDelayMs);
});
