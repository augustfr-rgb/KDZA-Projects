/*==============================================================================
  KDZA | TIMEBOOKING dashboard  -  Laserfiche Forms 12 Classic Designer
  File    : 04_KDZA_TB_Dashboard.js   v1.4
  Paste   : Form > CSS and JavaScript > JavaScript  (replace everything)

  v1.4
   - Top 10 customers panel (external customers, billable vs non-billable)
   - "External customers served" card: distinct EXTERNAL customers with worked
     (non-absence) hours in the selection + billed / not billed split
   - "Time away" card + panel: Leave, Sick, Training, Trips (+ Other absence)
     tiles with hours / days / people, share bar, and per-employee breakdown
   - New optional table column AbsenceType (CSS class dbcAbsType). If it is not
     on the form yet, the type is worked out from service / customer text.
   - The two new panels are added automatically if the old HTML is still used.

  HOW IT WORKS
    1. Pick Year, Month, Division -> click "Show data"
    2. ONE value is written to hidden LookupKey (e.g. 2026-10|All) -> one lookup
    3. Rows land in hidden DashData table -> dashboard draws
    4. Employee / Customer / Billing filter instantly in the browser

  Form fields (CSS class on the Advanced tab):
    Single Line  LookupKey  -> dbLookupKey dbHidden   Default value: WAIT
    Drop-down    DivList    -> dbDivList  dbHidden    (optional)
    Table        DashData   -> dbData     dbHidden
       columns + CSS class:  dbcDate dbcEmp dbcDiv dbcCust dbcSvc dbcBill
                             dbcHours dbcIsBill dbcIsAbs dbcIsExt dbcAbsType(new)
    Custom HTML  Dashboard  -> dbHost   (02_Custom_HTML_Field_v1.1.html)
  Data: dbo.TB_vw_011_DashboardLookup  (01d_TB_Dashboard_AwayType.sql)
==============================================================================*/
$(document).ready(function () {
  'use strict';

  /* =====================================================================
     CONFIG
     ===================================================================== */
  var CFG = {
    debug          : true,
    keyField       : '.dbLookupKey input',
    waitValue      : 'WAIT',
    autoLoad       : false,
    divListField   : '.dbDivList select',
    dataTable      : '.dbData',
    allDivisions   : 'All',
    divisions      : ['ECM', 'MPS', 'Con'],
    yearsBack      : 3,
    defaultYear    : 0,
    defaultMonth   : 0,

    cols : { date:'dbcDate', emp:'dbcEmp', div:'dbcDiv', cust:'dbcCust', svc:'dbcSvc',
             bill:'dbcBill', hours:'dbcHours', isBill:'dbcIsBill', isAbs:'dbcIsAbs', isExt:'dbcIsExt',
             absType:'dbcAbsType' },
    colOrder : ['date','emp','div','cust','svc','bill','hours','isBill','isAbs','isExt','absType'],
    optionalCols : ['absType'],      // never read by position
    colLabels : { date:['work date','workdate','date'], emp:['employee','employeename','employee name'],
                  div:['division'], cust:['customer','customername','customer name'],
                  svc:['service type','servicetype','service'], bill:['billing class','billingclass'],
                  hours:['hours'], isBill:['is billable','isbillable'], isAbs:['is absence','isabsence'],
                  isExt:['is external','isexternal'], absType:['absence type','absencetype','away type'] },

    /* Time away */
    awayTypes      : ['Leave', 'Sick', 'Training', 'Trip', 'Other absence'],
    awayLabels     : { 'Leave':'Leave', 'Sick':'Sick', 'Training':'Training', 'Trip':'Trips', 'Other absence':'Other' },
    awayColors     : { 'Leave':'#0A9BCD', 'Sick':'#F0690F', 'Training':'#6F3FC8', 'Trip':'#12B07A', 'Other absence':'#8A94A0' },
    awayTopPeople  : 8,

    lookupWaitMs   : 8000,
    dailyTarget    : 8,
    prodTarget     : 0.85,
    capacityToDate : true,
    topEmployees   : 10,
    topServices    : 8,
    topCustomers   : 10,
    colors : { purple:'#6F3FC8', green:'#12B07A', blue:'#0A9BCD', orange:'#F0690F', amber:'#F2B41C' }
  };
  var PALETTE = [CFG.colors.blue, CFG.colors.purple, CFG.colors.green, CFG.colors.orange, CFG.colors.amber, '#5A6B7B', '#9C7BE0', '#57C7EE'];
  var MONTHS = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
  var MONTHS_LONG = ['January','February','March','April','May','June','July','August','September','October','November','December'];

  var root = document.getElementById('kdDash');
  if (!root) { return; }

  var el  = function (id) { return document.getElementById(id); };
  var tip = el('kdTip');
  var state = { rows: [], sig: '', sortCol: 'hours', sortDir: -1,
                year: 0, monthNo: 0, month: '', division: CFG.allDivisions,
                waitTimer: null, pollTimer: null, retried: false, loadedKey: '', pendingKey: '' };

  /* =====================================================================
     HELPERS
     ===================================================================== */
  function log() { if (CFG.debug && window.console) { var a = ['[KD]']; for (var i = 0; i < arguments.length; i++) { a.push(arguments[i]); } console.log.apply(console, a); } }
  function num(v) {
    var s = String(v == null ? '' : v).replace(/\s|\u00A0/g, '');
    if (s.indexOf(',') > -1 && s.indexOf('.') > -1) { s = s.replace(/,/g, ''); }
    else { s = s.replace(',', '.'); }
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
     0. LAYOUT UPGRADE (works with the old v1.0 HTML too)
     ===================================================================== */
  function ensureLayout() {
    // new panels row
    if (!el('chCust') || !el('chAway')) {
      var rows = root.querySelectorAll('.kd-row'), after = rows[0];
      var row = document.createElement('div'); row.className = 'kd-row kd-row2';
      row.innerHTML =
        '<div class="kd-panel"><h3>Top 10 customers (hours)</h3><div class="kd-chart" id="chCust"></div></div>' +
        '<div class="kd-panel"><h3>Time away - leave, sick, training &amp; trips</h3><div id="chAway"></div></div>';
      if (after && after.parentNode) { after.parentNode.insertBefore(row, after.nextSibling); } else { root.appendChild(row); }
    }
    // KPI labels / subtitles
    var custCard = el('kpiCust').parentNode, absCard = el('kpiAbs').parentNode;
    $(custCard).find('.kd-kpi-t').text('External customers served');
    custCard.title = 'Distinct external customers with worked (non-absence) hours in the selection';
    if (!el('kpiCustS')) { var cs = $(custCard).find('.kd-kpi-s')[0]; if (cs) { cs.id = 'kpiCustS'; } }
    $(absCard).find('.kd-kpi-t').text('Time away');
    if (!el('kpiAbsS')) { var as = $(absCard).find('.kd-kpi-s')[0]; if (as) { as.id = 'kpiAbsS'; } }

    if (!el('kdV14Css')) {
      var st = document.createElement('style'); st.id = 'kdV14Css';
      st.textContent =
        '.kd-away-tiles{display:grid;grid-template-columns:repeat(4,1fr);gap:8px;margin-bottom:10px}' +
        '.kd-away-tile{border:1px solid #DDDDDD;border-left:5px solid var(--c);border-radius:6px;padding:7px 10px;cursor:default}' +
        '.kd-away-tile .t{font-size:11px;font-weight:700;letter-spacing:.5px;color:#666;text-transform:uppercase}' +
        '.kd-away-tile .v{font-size:22px;font-weight:700;line-height:1.15}' +
        '.kd-away-tile .s{font-size:11.5px;color:#777}' +
        '.kd-away-tile.zero{opacity:.45}' +
        '.kd-away-bar{display:flex;height:12px;border-radius:6px;overflow:hidden;background:#EEE;margin:2px 0 10px}' +
        '.kd-away-bar span{display:block;height:100%}' +
        '.kd-away-tbl{width:100%;border-collapse:collapse;font-size:12.5px}' +
        '.kd-away-tbl th{background:#D6D6D6;text-align:right;padding:5px 7px;font-weight:700}' +
        '.kd-away-tbl th:first-child,.kd-away-tbl td:first-child{text-align:left}' +
        '.kd-away-tbl td{padding:4px 7px;border-bottom:1px solid #F4F4F4;text-align:right}' +
        '.kd-away-tbl tr{cursor:pointer}.kd-away-tbl tbody tr:hover td{background:#F7F4FD}' +
        '.kd-away-tbl .dot{display:inline-block;width:8px;height:8px;border-radius:50%;margin-right:5px;vertical-align:middle}' +
        '.kd-away-note{font-size:11px;color:#777;margin-top:6px}' +
        '@media (max-width:760px){.kd-away-tiles{grid-template-columns:repeat(2,1fr)}}';
      document.head.appendChild(st);
    }
  }

  /* =====================================================================
     1. READ THE HIDDEN LOOKUP TABLE
     ===================================================================== */
  var headerIndex = null;
  function buildHeaderIndex() {
    headerIndex = {};
    $(CFG.dataTable).find('thead th, thead td').each(function (i) {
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
    var c = tr.querySelector('.' + CFG.cols[key]);
    var inp = inputOf(c);
    if (!inp && headerIndex && headerIndex[key] != null) { inp = inputOf(tr.children[headerIndex[key]]); }
    if (!inp && CFG.optionalCols.indexOf(key) < 0) {
      var all = tr.querySelectorAll('input:not([type=hidden]):not([type=checkbox]):not([type=radio]), textarea, select'); inp = all[pos];
    }
    if (inp) { return inp.value; }
    return c ? $(c).text().trim() : '';
  }

  /* Leave / Sick / Training / Trip / Other absence / '' (working) */
  function awayType(raw, r) {
    var t = String(raw || '').trim().toLowerCase();
    if (t) {
      if (t.indexOf('sick') > -1) { return 'Sick'; }
      if (t.indexOf('train') > -1 || t.indexOf('study') > -1 || t.indexOf('course') > -1) { return 'Training'; }
      if (t.indexOf('trip') > -1 || t.indexOf('travel') > -1) { return 'Trip'; }
      if (t.indexOf('leave') > -1) { return 'Leave'; }
      return r.isAbs ? 'Other absence' : '';
    }
    // fallback when the AbsenceType column is not on the form yet
    var txt = (r.svc + ' ' + r.cust + ' ' + r.bill).toLowerCase();
    if (r.isAbs) {
      if (txt.indexOf('sick') > -1) { return 'Sick'; }
      if (/train|study|course/.test(txt)) { return 'Training'; }
      if (/trip|travel/.test(txt)) { return 'Trip'; }
      if (txt.indexOf('leave') > -1) { return 'Leave'; }
      return 'Other absence';
    }
    if (!r.isExt && /training|course/.test(r.svc.toLowerCase())) { return 'Training'; }
    if (/business trip|travel/.test(r.svc.toLowerCase())) { return 'Trip'; }
    return '';
  }

  function readRows() {
    if (!headerIndex) { buildHeaderIndex(); }
    var out = [];
    $(CFG.dataTable).find('tbody tr').each(function () {
      var tr = this, r = {};
      CFG.colOrder.forEach(function (k, i) { r[k] = cellVal(tr, k, i); });
      if (!String(r.date || '').trim() && !String(r.emp || '').trim()) { return; }
      var d = String(r.date).trim();
      var m1 = d.match(/^(\d{4})[-\/](\d{1,2})[-\/](\d{1,2})/), m2 = d.match(/^(\d{1,2})[-\/](\d{1,2})[-\/](\d{4})/);
      if (m1) { d = m1[1] + '-' + ('0' + m1[2]).slice(-2) + '-' + ('0' + m1[3]).slice(-2); }
      else if (m2) { d = m2[3] + '-' + ('0' + m2[2]).slice(-2) + '-' + ('0' + m2[1]).slice(-2); }
      var row = {
        date: d, emp: r.emp || 'Unknown', div: r.div || 'Unassigned',
        cust: r.cust || 'Internal', svc: r.svc || 'Other', bill: r.bill || 'Non-Billable',
        hours: num(r.hours), isBill: flag(r.isBill), isAbs: flag(r.isAbs), isExt: flag(r.isExt)
      };
      row.away = awayType(r.absType, row);
      out.push(row);
    });
    return out;
  }
  function signature(rows) { var h = 0; rows.forEach(function (r) { h += r.hours; }); return rows.length + '|' + h.toFixed(2) + '|' + (rows[0] ? rows[0].date + rows[0].emp : ''); }

  /* =====================================================================
     2. SERVER FILTERS: YEAR + MONTH + DIVISION -> "Show data" -> LOOKUP
     ===================================================================== */
  function monthKey(y, m) { return y + '-' + ('0' + m).slice(-2); }

  function ensureControls() {
    var monthBox = el('kdMonth').parentNode, grid = monthBox.parentNode;
    if (!el('kdYear')) {
      var box = document.createElement('div'); box.className = 'kd-slicer';
      box.innerHTML = '<label for="kdYear">Year</label><select id="kdYear"></select>';
      grid.insertBefore(box, monthBox);
    }
    var div = el('kdDivision').parentNode;
    grid.insertBefore(div, monthBox.nextSibling);
    $(div).find('label').text('Division');
    if (!el('kdLoad')) {
      var btn = document.createElement('button');
      btn.type = 'button'; btn.id = 'kdLoad'; btn.className = 'kd-load'; btn.textContent = 'Show data';
      grid.insertBefore(btn, div.nextSibling);
    }
    if (window.innerWidth > 1200) { grid.style.gridTemplateColumns = 'repeat(3, 1fr) auto repeat(3, 1fr) auto'; }
    if (!el('kdLoadCss')) {
      var st = document.createElement('style'); st.id = 'kdLoadCss';
      st.textContent =
        '.kd-load{align-self:center;background:#6F3FC8;color:#fff;border:0;border-radius:20px;padding:10px 20px;' +
        'font-size:13px;font-weight:700;cursor:pointer;white-space:nowrap;font-family:inherit}' +
        '.kd-load:hover{background:#5A2FB0}.kd-load:disabled{background:#B9A6E3;cursor:wait}' +
        '.kd-load.kd-pending{box-shadow:0 0 0 3px #F2B41C}' +
        '.kd-slicer.kd-server{border-color:#6F3FC8}' +
        '.kd-dash.kd-idle .kd-kpis,.kd-dash.kd-idle .kd-row{opacity:.35}';
      document.head.appendChild(st);
    }
    [el('kdYear'), el('kdMonth'), el('kdDivision')].forEach(function (s) { s.parentNode.classList.add('kd-server'); });
  }

  function buildYearSlicer() {
    var sel = el('kdYear'), now = new Date().getFullYear(); sel.innerHTML = '';
    for (var y = now; y > now - CFG.yearsBack; y--) { sel.insertAdjacentHTML('beforeend', '<option value="' + y + '">' + y + '</option>'); }
    sel.value = String(CFG.defaultYear || now);
  }
  function buildMonthSlicer() {
    var sel = el('kdMonth'); sel.innerHTML = '';
    MONTHS_LONG.forEach(function (m, i) { sel.insertAdjacentHTML('beforeend', '<option value="' + (i + 1) + '">' + m + '</option>'); });
    sel.value = String(CFG.defaultMonth || (new Date().getMonth() + 1));
  }
  function divisionList() {
    var list = [];
    $(CFG.divListField).find('option').each(function () {
      var v = $.trim($(this).val()); if (v && v !== CFG.allDivisions && list.indexOf(v) < 0) { list.push(v); }
    });
    if (!list.length) { list = CFG.divisions.slice(); }
    return list.sort();
  }
  function buildDivisionSlicer() {
    var sel = el('kdDivision'), cur = sel.value || state.division || CFG.allDivisions, list = divisionList();
    if (cur !== CFG.allDivisions && list.indexOf(cur) < 0) { list.push(cur); }
    sel.innerHTML = '<option value="' + esc(CFG.allDivisions) + '">All divisions</option>' +
                    list.map(function (d) { return '<option value="' + esc(d) + '">' + esc(d) + '</option>'; }).join('');
    sel.value = cur;
  }
  $(document).on('change', CFG.divListField, buildDivisionSlicer);

  function selectionText() {
    var d = el('kdDivision').value;
    return MONTHS_LONG[+el('kdMonth').value - 1] + ' ' + el('kdYear').value + (d !== CFG.allDivisions ? '  |  ' + d : '');
  }
  function buildKey() { return monthKey(+el('kdYear').value, +el('kdMonth').value) + '|' + (el('kdDivision').value || CFG.allDivisions); }
  function markPending() {
    var pending = buildKey() !== state.loadedKey;
    el('kdLoad').classList.toggle('kd-pending', pending);
    if (pending) { setStatus(state.loadedKey ? 'Selection changed to ' + selectionText() + ' - click "Show data" to load'
                                             : 'Choose Year, Month and Division, then click "Show data"'); }
  }
  function fireLookup(key) {
    var $f = $(CFG.keyField).first();
    if (!$f.length) { setStatus('Setup error: LookupKey field (CSS class dbLookupKey) not found'); return false; }
    var f = $f[0];
    if (f.value === key) { f.value = CFG.waitValue; $f.trigger('change'); }
    f.value = key;
    $f.trigger('change');
    log('lookup fired: LookupKey =', key);
    return true;
  }
  function loadData() {
    var key = buildKey();
    state.year = +el('kdYear').value; state.monthNo = +el('kdMonth').value;
    state.month = monthKey(state.year, state.monthNo);
    state.division = el('kdDivision').value || CFG.allDivisions;
    state.retried = false; state.sig = ''; state.pendingKey = key;
    el('kdSubMonth').textContent = selectionText();
    ['kdEmployee', 'kdCustomer', 'kdBilling'].forEach(function (id) { el(id).value = 'All'; });
    el('kdLoad').disabled = true; el('kdLoad').textContent = 'Loading...';
    loading(true, 'Loading ' + selectionText() + '...');
    if (!fireLookup(key)) { doneLoading(); return; }
    waitForRows();
  }
  function doneLoading() {
    el('kdLoad').disabled = false; el('kdLoad').textContent = 'Show data';
    root.classList.remove('kd-idle'); loading(false);
    state.loadedKey = state.pendingKey; markPending();
  }
  function rowsForSelection(rows) {
    return rows.filter(function (r) {
      var isDate = /^\d{4}-\d{2}-\d{2}$/.test(r.date);
      return (!isDate || r.date.substr(0, 7) === state.month) &&
             (state.division === CFG.allDivisions || r.div === state.division);
    });
  }
  function waitForRows() {
    clearTimeout(state.waitTimer); clearInterval(state.pollTimer);
    var started = Date.now();
    state.pollTimer = setInterval(function () {
      if (rowsForSelection(readRows()).length && refresh(false) && Date.now() - started > 1500) { clearInterval(state.pollTimer); }
    }, 500);
    state.waitTimer = setTimeout(function () {
      clearInterval(state.pollTimer);
      var trCount = $(CFG.dataTable).find('tbody tr').length, all = readRows(), rows = rowsForSelection(all);
      log('after wait: <tr> =', trCount, '| rows read =', all.length, '| rows for selection =', rows.length,
          '| first row =', all[0] ? JSON.stringify(all[0]) : '(none)');
      if (rows.length) { refresh(true); doneLoading(); return; }
      if (!state.retried) { state.retried = true; fireLookup(state.pendingKey); waitForRows(); return; }
      state.rows = []; rebuildSlicers(); render(); doneLoading();
      setStatus('No bookings for ' + selectionText() +
        (all.length ? ' - table has ' + all.length + ' rows for another month/division (check the lookup mapping)'
         : trCount > 1 ? ' - table has rows that cannot be read (check column CSS classes)'
         : ' - check the Lookup Rule (LookupKey = LookupKey) and data source permissions'));
    }, CFG.lookupWaitMs);
  }

  /* =====================================================================
     3. BROWSER FILTERS: EMPLOYEE / CUSTOMER / BILLING
     ===================================================================== */
  function fillSelect(sel, values) {
    var cur = sel.value || 'All';
    sel.innerHTML = '<option value="All">All</option>' + values.map(function (v) { return '<option value="' + esc(v) + '">' + esc(v) + '</option>'; }).join('');
    sel.value = values.indexOf(cur) > -1 ? cur : 'All';
  }
  function rebuildSlicers() {
    var keys = { kdEmployee:'emp', kdCustomer:'cust', kdBilling:'bill' };
    Object.keys(keys).forEach(function (id) {
      var k = keys[id], seen = {};
      filtered(id).forEach(function (r) { seen[r[k]] = 1; });
      fillSelect(el(id), Object.keys(seen).sort());
    });
  }
  function filtered(skipId) {
    var f = { emp: el('kdEmployee').value, cust: el('kdCustomer').value, bill: el('kdBilling').value };
    return state.rows.filter(function (r) {
      return (skipId === 'kdEmployee' || f.emp  === 'All' || r.emp  === f.emp) &&
             (skipId === 'kdCustomer' || f.cust === 'All' || r.cust === f.cust) &&
             (skipId === 'kdBilling'  || f.bill === 'All' || r.bill === f.bill);
    });
  }
  ['kdEmployee', 'kdCustomer', 'kdBilling'].forEach(function (id) {
    el(id).addEventListener('change', function () { rebuildSlicers(); render(); });
  });
  el('kdReset').addEventListener('click', function () {
    ['kdEmployee', 'kdCustomer', 'kdBilling'].forEach(function (id) { el(id).value = 'All'; });
    rebuildSlicers(); render();
  });
  function pick(id, v) {
    if (id === 'kdDivision') { setDivision(el('kdDivision').value === v ? CFG.allDivisions : v); return; }
    var s = el(id);
    if (!s.querySelector('option[value="' + String(v).replace(/"/g, '\\"') + '"]')) { s.value = 'All'; rebuildSlicers(); }
    s.value = (s.value === v ? 'All' : v); rebuildSlicers(); render();
  }
  function setDivision(v) {
    var sel = el('kdDivision');
    if (!sel.querySelector('option[value="' + String(v).replace(/"/g, '\\"') + '"]')) { sel.insertAdjacentHTML('beforeend', '<option value="' + esc(v) + '">' + esc(v) + '</option>'); }
    sel.value = v; loadData();
  }

  /* =====================================================================
     4. CAPACITY + KPIs
     ===================================================================== */
  function capacityDays() {
    if (!state.month) { return 0; }
    var p = state.month.split('-'), y = +p[0], m = +p[1], now = new Date();
    var upto = (CFG.capacityToDate && y === now.getFullYear() && m === now.getMonth() + 1) ? now.getDate() : 0;
    return workingDays(y, m, upto);
  }
  function awayTotals(rows) {
    var t = {}, people = {}, total = 0;
    CFG.awayTypes.forEach(function (k) { t[k] = 0; people[k] = {}; });
    rows.forEach(function (r) {
      if (!r.away || t[r.away] == null || r.hours <= 0) { return; }
      t[r.away] += r.hours; people[r.away][r.emp] = 1; total += r.hours;
    });
    return { hours: t, people: people, total: total };
  }
  function renderKpis(rows) {
    var worked = 0, bill = 0, emps = {}, custs = {}, billedCusts = {};
    rows.forEach(function (r) {
      if (r.isAbs) { return; }
      worked += r.hours; if (r.isBill) { bill += r.hours; }
      emps[r.emp] = 1;
      if (r.isExt && r.hours > 0) { custs[r.cust] = 1; if (r.isBill) { billedCusts[r.cust] = 1; } }
    });
    var nEmp = Object.keys(emps).length, cap = nEmp * capacityDays() * CFG.dailyTarget, prod = cap > 0 ? worked / cap : NaN;
    el('kpiWorked').textContent = fmt(worked); el('kpiWorkedS').textContent = nEmp + ' employee' + (nEmp === 1 ? '' : 's') + ' active';
    el('kpiBill').textContent = fmt(bill);     el('kpiBillS').textContent = (worked ? fmt(bill / worked * 100, 1) : '0.0') + '% billable mix';
    el('kpiNon').textContent = fmt(worked - bill); el('kpiNonS').textContent = worked ? fmt((worked - bill) / worked * 100, 1) + '% of worked' : '';
    el('kpiProd').textContent = pct(prod);
    var ps = el('kpiProdS'); ps.textContent = 'Target ' + pct(CFG.prodTarget); ps.className = 'kd-kpi-s ' + (prod >= CFG.prodTarget ? 'good' : 'bad');

    var nC = Object.keys(custs).length, nB = Object.keys(billedCusts).length;
    el('kpiCust').textContent = fmt(nC);
    if (el('kpiCustS')) { el('kpiCustS').textContent = nC ? nB + ' billed · ' + (nC - nB) + ' not billed' : 'external'; }

    var a = awayTotals(rows);
    el('kpiAbs').textContent = fmt(a.total);
    if (el('kpiAbsS')) {
      var parts = CFG.awayTypes.filter(function (k) { return a.hours[k] > 0; })
                     .map(function (k) { return CFG.awayLabels[k] + ' ' + fmt(a.hours[k]); });
      el('kpiAbsS').textContent = parts.length ? parts.join(' · ') : 'no leave, sick, training or trips';
    }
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
  function empty(id, msg) { el(id).innerHTML = '<div class="kd-empty">' + (msg || 'No bookings for this selection') + '</div>'; }
  function legend(host, items) {
    var d = document.createElement('div'); d.className = 'kd-legend';
    d.innerHTML = items.map(function (i) { return '<span><i style="background:' + i[1] + '"></i>' + esc(i[0]) + '</span>'; }).join('');
    host.appendChild(d);
  }
  function axisText(svg, x, y, txt, anchor, size) { var t = svgEl('text', { x: x, y: y, 'text-anchor': anchor || 'middle', 'font-size': size || 11, 'class': 'kd-axis' }); t.textContent = txt; svg.appendChild(t); }
  function short(s, n) { s = String(s); return s.length > n ? s.substr(0, n - 1) + '…' : s; }

  // shared: horizontal stacked bar (non-billable blue + billable green)
  function stackedBars(id, names, non, bil, onPick, labelW, labelLen, showTotals) {
    var sc = scale(Math.max.apply(null, names.map(function (n) { return non[n] + bil[n]; })), 6);
    var b = box(id, 22), svg = b.svg, L = labelW, R = showTotals ? 40 : 16, T = 8, B = 26, max = sc.max;
    var x = function (v) { return L + (b.w - L - R) * v / max; }, band = (b.h - T - B) / names.length, bh = Math.min(band * 0.72, 22);
    sc.ticks.forEach(function (t) { svg.appendChild(svgEl('line', { x1: x(t), x2: x(t), y1: T, y2: b.h - B, 'class': 'kd-gridln' })); axisText(svg, x(t), b.h - 8, fmt(t)); });
    names.forEach(function (n, i) {
      var y = T + i * band + (band - bh) / 2, tot = non[n] + bil[n];
      axisText(svg, L - 8, y + bh / 2 + 4, short(n, labelLen), 'end', 12);
      var r1 = svgEl('rect', { x: L, y: y, width: Math.max(0, x(non[n]) - L), height: bh, fill: CFG.colors.blue, 'class': 'kd-bar' });
      var r2 = svgEl('rect', { x: x(non[n]), y: y, width: Math.max(0, x(tot) - x(non[n])), height: bh, fill: CFG.colors.green, 'class': 'kd-bar' });
      var t = '<b>' + esc(n) + '</b><br>Non-billable: ' + fmt(non[n], 1) + 'h<br>Billable: ' + fmt(bil[n], 1) + 'h<br>Total: ' + fmt(tot, 1) + 'h';
      bindTip(r1, t, function () { onPick(n); }); bindTip(r2, t, function () { onPick(n); });
      svg.appendChild(r1); svg.appendChild(r2);
      if (showTotals) { axisText(svg, x(tot) + 5, y + bh / 2 + 4, fmt(tot, tot < 10 ? 1 : 0), 'start', 11); }
    });
    svg.appendChild(svgEl('line', { x1: L, x2: L, y1: T, y2: b.h - B, stroke: '#999' }));
    legend(b.host, [['Non-billable', CFG.colors.blue], ['Billable', CFG.colors.green]]);
  }

  // 5a. Hours by employee
  function chartEmployees(rows) {
    var work = rows.filter(function (r) { return !r.isAbs; });
    if (!work.length) { return empty('chEmp'); }
    var non = groupSum(work, function (r) { return r.emp; }, function (r) { return r.isBill ? 0 : r.hours; });
    var bil = groupSum(work, function (r) { return r.emp; }, function (r) { return r.isBill ? r.hours : 0; });
    var names = Object.keys(non).sort(function (a, b) { return (non[b] + bil[b]) - (non[a] + bil[a]); }).slice(0, CFG.topEmployees);
    stackedBars('chEmp', names, non, bil, function (n) { pick('kdEmployee', n); }, 150, 22, false);
  }

  // 5b. Top 10 customers (external, worked hours)
  function chartCustomers(rows) {
    var work = rows.filter(function (r) { return !r.isAbs && r.isExt && r.hours > 0; });
    if (!work.length) { return empty('chCust', 'No external customer bookings for this selection'); }
    var non = groupSum(work, function (r) { return r.cust; }, function (r) { return r.isBill ? 0 : r.hours; });
    var bil = groupSum(work, function (r) { return r.cust; }, function (r) { return r.isBill ? r.hours : 0; });
    var names = Object.keys(non).sort(function (a, b) { return (non[b] + bil[b]) - (non[a] + bil[a]); }).slice(0, CFG.topCustomers);
    stackedBars('chCust', names, non, bil, function (n) { pick('kdCustomer', n); }, 175, 26, true);
  }

  // 5c. Time away panel
  function renderAway(rows) {
    var host = el('chAway'); if (!host) { return; }
    var a = awayTotals(rows);
    var tiles = ['Leave', 'Sick', 'Training', 'Trip'];
    if (a.hours['Other absence'] > 0) { tiles.push('Other absence'); }
    var html = '<div class="kd-away-tiles" style="grid-template-columns:repeat(' + tiles.length + ',1fr)">';
    tiles.forEach(function (k) {
      var h = a.hours[k], ppl = Object.keys(a.people[k]).length;
      html += '<div class="kd-away-tile' + (h ? '' : ' zero') + '" style="--c:' + CFG.awayColors[k] + '">' +
              '<div class="t">' + esc(CFG.awayLabels[k]) + '</div>' +
              '<div class="v">' + fmt(h / CFG.dailyTarget, 1) + ' <span style="font-size:12px;font-weight:600">days</span></div>' +
              '<div class="s">' + fmt(h, 1) + 'h · ' + ppl + ' ' + (ppl === 1 ? 'person' : 'people') + '</div></div>';
    });
    html += '</div>';
    if (!a.total) {
      host.innerHTML = html + '<div class="kd-empty" style="padding:18px 0">No leave, sick, training or trips booked for this selection</div>';
      return;
    }
    // share bar
    html += '<div class="kd-away-bar">';
    CFG.awayTypes.forEach(function (k) {
      if (a.hours[k] > 0) { html += '<span data-k="' + esc(k) + '" style="width:' + (a.hours[k] / a.total * 100) + '%;background:' + CFG.awayColors[k] + '"></span>'; }
    });
    html += '</div>';
    // per-employee table
    var by = {};
    rows.forEach(function (r) {
      if (!r.away || r.hours <= 0) { return; }
      var e = by[r.emp] || (by[r.emp] = { emp: r.emp, total: 0 });
      e[r.away] = (e[r.away] || 0) + r.hours; e.total += r.hours;
    });
    var list = Object.keys(by).map(function (k) { return by[k]; }).sort(function (x, y) { return y.total - x.total; });
    var shown = list.slice(0, CFG.awayTopPeople);
    html += '<table class="kd-away-tbl"><thead><tr><th>Employee</th>' +
            tiles.map(function (k) { return '<th><span class="dot" style="background:' + CFG.awayColors[k] + '"></span>' + esc(CFG.awayLabels[k]) + '</th>'; }).join('') +
            '<th>Total</th></tr></thead><tbody>';
    shown.forEach(function (e) {
      html += '<tr data-emp="' + esc(e.emp) + '"><td>' + esc(e.emp) + '</td>' +
              tiles.map(function (k) { return '<td>' + (e[k] ? fmt(e[k], 1) : '<span style="color:#BBB">-</span>') + '</td>'; }).join('') +
              '<td><b>' + fmt(e.total, 1) + '</b></td></tr>';
    });
    html += '</tbody></table>';
    html += '<div class="kd-away-note">Hours shown per person; tiles show days at ' + CFG.dailyTarget + 'h/day.' +
            (list.length > shown.length ? ' Top ' + shown.length + ' of ' + list.length + ' people.' : '') +
            ' Training and trips count as worked time unless booked as absence.</div>';
    host.innerHTML = html;
    $(host).find('.kd-away-bar span').each(function () {
      var k = this.getAttribute('data-k');
      bindTip(this, '<b>' + esc(CFG.awayLabels[k]) + '</b><br>' + fmt(a.hours[k], 1) + 'h (' + pct(a.hours[k] / a.total, 0) + ')');
    });
    $(host).find('tbody tr').on('click', function () { pick('kdEmployee', this.getAttribute('data-emp')); });
  }

  // 5d. Daily hours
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

  // 5e. Hours by division - donut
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

  // 5f. Top service types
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

  // 5g. Employee activity matrix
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
      renderKpis(rows); chartEmployees(rows); chartDaily(rows);
      chartCustomers(rows); renderAway(rows);
      chartDivision(rows); chartServices(rows); renderMatrix(rows);
    } catch (e) { log('render error', e); setStatus('Render error: ' + e.message); return; }
    if (state.loadedKey || state.rows.length) {
      setStatus(el('kdSubMonth').textContent + ' · ' + state.rows.length + ' rows loaded · ' + rows.length +
                ' after filters · refreshed ' + new Date().toLocaleTimeString('en-GB'));
    }
  }
  function refresh(force) {
    var rows = rowsForSelection(readRows()), sig = signature(rows);
    if (!force && sig === state.sig) { return false; }
    if (!rows.length && !force) { return false; }
    state.rows = rows; state.sig = sig;
    log('refresh:', rows.length, 'rows');
    rebuildSlicers(); render();
    if (state.pendingKey && state.pendingKey !== state.loadedKey) { doneLoading(); }
    return true;
  }
  var debounceT;
  function refreshSoon() { if (!state.pendingKey) { return; } clearTimeout(debounceT); debounceT = setTimeout(function () { refresh(false); }, 300); }

  $(document).on('lookupcomplete onloadlookupfinished', function (e) { log('Forms event:', e.type); refreshSoon(); });
  var tableNode = $(CFG.dataTable)[0];
  if (!tableNode) { setStatus('Setup error: DashData table (class dbData) not found'); }
  else if (window.MutationObserver) {
    new MutationObserver(refreshSoon).observe(tableNode, { childList: true, subtree: true });
    $(tableNode).on('change input', 'input, textarea, select', refreshSoon);
  }
  var resizeT;
  window.addEventListener('resize', function () { clearTimeout(resizeT); resizeT = setTimeout(render, 200); });

  /* =====================================================================
     7. START
     ===================================================================== */
  ensureLayout();
  ensureControls();
  buildYearSlicer();
  buildMonthSlicer();
  buildDivisionSlicer();
  ['kdYear', 'kdMonth', 'kdDivision'].forEach(function (id) { el(id).addEventListener('change', markPending); });
  el('kdLoad').addEventListener('click', loadData);

  el('kdSubMonth').textContent = 'No data loaded';
  root.classList.add('kd-idle');
  state.rows = []; render();
  markPending();
  log('start - LookupKey field:', $(CFG.keyField).length, '| value =', $(CFG.keyField).val(),
      '| AbsenceType column:', $(CFG.dataTable).find('.' + CFG.cols.absType).length ? 'yes' : 'no (using text fallback)',
      '| table', $(CFG.dataTable).length);

  if (CFG.autoLoad) { setTimeout(loadData, 1200); }
});
