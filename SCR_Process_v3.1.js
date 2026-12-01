/* =====================================================================
   KDZA - Process Request v3  |  SCR_Process.js
   Laserfiche Forms 12 Classic Designer > CSS and JavaScript > JavaScript
   ---------------------------------------------------------------------
   Request type chosen with the buttons at the top of the form:
   NEW PROCESS : User > Manager > Consulting (BRD) > ECM > EXCO > ECM Build > UAT > Sign-off
   CHANGE      : User > [Consulting (BRD) if a new BRD is required] > ECM > GM > ECM Build
   ONE form for every task. Hidden SCR_Stage (class scr-stage) = active step.
   On submit the script validates the step and writes the NEXT stage into
   SCR_Stage; the Process Modeler router gateway routes on that value.
   Fields are found by CSS class. Vanilla JS. Re-runnable: SCR.init().
   v3.1: Process drop-down (class scr-process-pick, variable SCR_Process_Select)
         filled by SQL lookup from ProcessDB.dbo.SCR_vw_014_ProcessNames.
         Change request : pick the existing process from the list.
         New process    : type the new name in Process / System (scr-process).
         "Other - not listed" shows the text box. The chosen name is always
         copied into scr-process, so workflow and SQL capture are unchanged.
   ===================================================================== */
(function (window, document) {
  'use strict';

  /* ---------- 1. Configuration ---------- */
  var META = {
    SUBMIT:  { name: 'Request',            who: 'Requestor',       sec: 'scr-s-req' },
    MGR:     { name: 'Manager Approval',   who: 'Line Manager',    sec: 'scr-s-mgr' },
    CONSULT: { name: 'Consulting - BRD',   who: 'Consulting',      sec: 'scr-s-con' },
    SUP:     { name: 'ECM Review & Quote', who: 'ECM Supervisor',  sec: 'scr-s-sup' },
    EXCO:    { name: 'EXCO Approval',      who: 'EXCO',            sec: 'scr-s-apr' },
    GM:      { name: 'GM Approval',        who: 'General Manager', sec: 'scr-s-apr' },
    BUILD:   { name: 'ECM Build',          who: 'ECM Developer',   sec: 'scr-s-bld' },
    UAT:     { name: 'UAT',                who: 'Requestor',       sec: 'scr-s-uat' },
    SIGNOFF: { name: 'Sign-off',           who: 'Line Manager',    sec: 'scr-s-sgn' },
    CLOSED:  { name: 'Closed',             who: 'Complete',        sec: null },
    REJECTED:{ name: 'Rejected',           who: '-',               sec: null }
  };
  var PATHS = {
    NEW:        ['SUBMIT', 'MGR', 'CONSULT', 'SUP', 'EXCO', 'BUILD', 'UAT', 'SIGNOFF', 'CLOSED'],
    CHANGE_BRD: ['SUBMIT', 'CONSULT', 'SUP', 'GM', 'BUILD', 'CLOSED'],
    CHANGE:     ['SUBMIT', 'SUP', 'GM', 'BUILD', 'CLOSED']
  };
  var T_NEW = 'New process', T_CHG = 'Change to existing process';
  var TYPE_SUB = {};
  TYPE_SUB[T_NEW] = 'A process that does not exist yet. Adds Manager approval, Consulting (BRD), EXCO approval, UAT and Sign-off.';
  TYPE_SUB[T_CHG] = 'Change an existing process. ECM review, GM approval and build. Consulting is added if a new BRD is needed.';
  var HINTS = {
    SUBMIT:  'Choose New process or Change at the top, then describe the request. Fields marked with an orange * are required.',
    MGR:     'Approve this new process request for your team, ask for more information or reject it.',
    CONSULT: 'Write the Business Requirements Document (BRD), upload it and send the request to ECM.',
    SUP:     'Assess scope, feasibility and risk, quote the build hours, set the target date and assign a developer.',
    EXCO:    'Review the BRD and the ECM quote. Approve, reject or ask ECM for more information.',
    GM:      'Review the ECM quote. Approve, reject or ask ECM for more information.',
    BUILD:   'Log your hours. "Log hours - keep open" saves progress; "Build complete" needs the documentation uploaded.',
    UAT:     'Test the new process. Record what you tested, then pass it or return it to ECM build.',
    SIGNOFF: 'Confirm the process is accepted by the business and sign off, or return it to build.',
    CLOSED:  'This request is closed. All details are read-only.',
    REJECTED:'This request was rejected. All details are read-only.'
  };
  var DEFAULT_TOLERANCE = 10;
  var RANGES = { 'scr-hours-quoted': [0.5, 200, 0.5], 'scr-con-hours': [0.5, 80, 0.5] };
  var DECISION_OF = { MGR: 'scr-mgr-decision', CONSULT: 'scr-con-decision', SUP: 'scr-sup-decision', EXCO: 'scr-apr-decision', GM: 'scr-apr-decision',
    BUILD: 'scr-build-action', UAT: 'scr-uat-result', SIGNOFF: 'scr-sgn-decision' };
  var RFI = 'Requires Further Information';
  var TONE = { Low: 'good', Medium: 'info', High: 'wait', Critical: 'bad', None: 'good', Yes: 'good', No: 'bad', 'Not sure': 'wait',
    Approve: 'good', Approved: 'good', 'Recommend for approval': 'good', 'BRD complete - send to ECM': 'good', 'Build complete': 'good',
    'Log hours - keep open': 'info', Passed: 'good', 'Failed - return to build': 'bad', 'Sign off and close': 'good', 'Return to build': 'bad',
    Reject: 'bad', Rejected: 'bad', 'Successful': 'good', 'Partially Completed': 'wait', 'Rolled Back': 'bad',
    '1': 'bad', '2': 'wait', '3': 'info', '4': 'good', '5': 'good' };
  TONE[RFI] = 'wait';
  var RISK_TONE = { None: 'good', Low: 'good', Medium: 'wait', High: 'bad' };
  var NEUTRAL_YESNO = { 'scr-brd-req': { Yes: 'info', No: 'info', 'Not sure': 'wait' } };

  function isChange() { return val('scr-type') === T_CHG; }
  function isNew() { return val('scr-type') === T_NEW; }
  function routeCode() { if (isNew()) return 'NEW'; if (isChange()) return /^(Yes|Not sure)$/.test(val('scr-brd-req')) ? 'CHANGE_BRD' : 'CHANGE'; return ''; }
  function path() { return PATHS[routeCode() || 'CHANGE']; }
  function nextIn(s) { var p = path(), i = p.indexOf(s); return i >= 0 && i < p.length - 1 ? p[i + 1] : 'CLOSED'; }
  function comment() { return !!val('scr-newcomment'); }
  function dec(cls, v) { return function () { return val(cls) === v; }; }
  function decNot(cls, v) { return function () { return !!val(cls) && val(cls) !== v; }; }

  var REQ = {
    SUBMIT: [
      ['scr-type', 'Choose New process or Change to existing process.'],
      ['scr-brd-req', 'Will a new BRD be required?', isChange],
      ['scr-req-name', 'Requestor name is required.'],
      ['scr-process-pick', 'Select the process from the list.', function () { return !isNew(); }],
      ['scr-process', 'Enter the process / system name.', function () { return isNew() || pickOther(); }],
      ['scr-change-type', 'Select the type of change.', isChange],
      ['scr-change-other', 'Please specify the type of change.', function () { return isChange() && /^Other/.test(val('scr-change-type')); }],
      ['scr-expected', 'Expected date is required.'],
      ['scr-justify', 'Business purpose / justification is required.'],
      ['scr-desc', 'Describe the request.']
    ],
    MGR: [['scr-mgr-decision', 'Select your decision.'], ['scr-newcomment', 'Add a comment explaining your decision.', decNot('scr-mgr-decision', 'Approve')]],
    CONSULT: [
      ['scr-con-decision', 'Choose the consulting action.'],
      ['scr-brd-ref', 'Enter the BRD reference.', dec('scr-con-decision', 'BRD complete - send to ECM')],
      ['scr-brd-summary', 'Summarise the requirements.', dec('scr-con-decision', 'BRD complete - send to ECM')],
      ['scr-newcomment', 'Add a comment explaining what information is needed.', dec('scr-con-decision', RFI)]
    ],
    SUP: [
      ['scr-inscope', 'Is this in scope?'], ['scr-feasible', 'Is this feasible?'], ['scr-risk', 'Select a risk level.'],
      ['scr-sup-decision', 'Choose a recommendation.'],
      ['scr-hours-quoted', 'Quote the hours.', dec('scr-sup-decision', 'Recommend for approval')],
      ['scr-target-date', 'Set the target completion date.', dec('scr-sup-decision', 'Recommend for approval')],
      ['scr-dev-name', 'Assign a developer.', dec('scr-sup-decision', 'Recommend for approval')],
      ['scr-newcomment', 'Add a comment explaining your decision.', decNot('scr-sup-decision', 'Recommend for approval')]
    ],
    EXCO: [['scr-apr-decision', 'Select your decision.'], ['scr-apr-reason', 'Give a reason for this decision.', decNot('scr-apr-decision', 'Approved')]],
    BUILD: [
      ['scr-build-action', 'Choose: log hours and keep open, or build complete.'],
      ['scr-work-start', 'Work start date is required.'],
      ['scr-work-end', 'Work completion date is required.', completing],
      ['scr-work-done', 'Summarise the work done.', completing], ['scr-testing-done', 'Select the testing performed.', completing],
      ['scr-result', 'Select the result.', completing], ['scr-doc-types', 'Select the documentation type(s) uploaded.', completing],
      ['scr-variance-reason', 'Explain why the hours are over the quote.', function () { return hours().status === 'Over target'; }]
    ],
    UAT: [['scr-uat-notes', 'Describe what you tested.'], ['scr-uat-result', 'Select the UAT result.'],
      ['scr-newcomment', 'Explain what failed.', dec('scr-uat-result', 'Failed - return to build')]],
    SIGNOFF: [['scr-satisfaction', 'Rate your satisfaction.'], ['scr-sgn-decision', 'Select your sign-off decision.'],
      ['scr-newcomment', 'Explain why it is returned.', dec('scr-sgn-decision', 'Return to build')]]
  };
  REQ.GM = REQ.EXCO;
  /* ---------- v3.1: Process drop-down from SQL lookup ---------- */
  var P_OTHER = 'Other - not listed';
  function pickSelect() { var e = li('scr-process-pick'); return e ? e.querySelector('select') : null; }
  function pickOther() { return val('scr-process-pick') === P_OTHER; }
  function optVals() { var sel = pickSelect(); return sel ? Array.prototype.map.call(sel.options, function (o) { return o.value; }) : []; }
  function ensureOther() {
    var sel = pickSelect(); if (!sel || optVals().indexOf(P_OTHER) >= 0) return;
    var o = document.createElement('option'); o.value = P_OTHER; o.textContent = P_OTHER; sel.appendChild(o);
  }
  function restorePick() {   // re-select the saved process after the lookup refills the list
    var sel = pickSelect(), cur = val('scr-process'); if (!sel || sel.value || !cur || isNew()) return;
    var hit = optVals().filter(function (v) { return v.trim().toLowerCase() === cur.trim().toLowerCase(); })[0];
    sel.value = hit || P_OTHER;
  }
  function syncProcess() {
    if (isNew()) return;
    var p = val('scr-process-pick');
    if (p && p !== P_OTHER) setVal('scr-process', p);
    else if (p === P_OTHER && optVals().indexOf(val('scr-process')) >= 0) setVal('scr-process', '');
  }
  function watchPick() {
    var sel = pickSelect(); if (!sel || sel.getAttribute('data-scr-watch')) return; sel.setAttribute('data-scr-watch', '1');
    ensureOther(); restorePick();
    if (window.MutationObserver) new MutationObserver(function () { ensureOther(); restorePick(); applyRoute(); }).observe(sel, { childList: true });
  }
  function completing() { return val('scr-build-action') === 'Build complete'; }

  /* ---------- 2. DOM helpers (Classic puts the CSS class on li.form-q) ---------- */
  function $$(sel, root) { return Array.prototype.slice.call((root || document).querySelectorAll(sel)); }
  function li(cls) { return cls ? document.querySelector('.' + cls) : null; }
  function inputs(cls) { var e = li(cls); return e ? $$('input,select,textarea', e).filter(function (i) { return !i.hasAttribute('data-scr-ui') && !i.closest('table'); }) : []; }
  function val(cls) {
    var ins = inputs(cls); if (!ins.length) return '';
    var r = ins.filter(function (i) { return i.type === 'radio'; });
    if (r.length) { var c = r.filter(function (i) { return i.checked; })[0]; return c ? c.value : ''; }
    var cb = ins.filter(function (i) { return i.type === 'checkbox'; });
    if (cb.length) return cb.filter(function (i) { return i.checked; }).map(function (i) { return i.value; }).join('; ');
    return ins.filter(function (i) { return i.type !== 'hidden' && i.type !== 'file'; }).map(function (i) { return (i.value || '').trim(); }).filter(Boolean).join(' ');
  }
  function fire(el) { ['input', 'change'].forEach(function (t) { el.dispatchEvent(new Event(t, { bubbles: true })); }); }
  function setVal(cls, v) {
    var ins = inputs(cls); if (!ins.length) return; v = v == null ? '' : String(v);
    var r = ins.filter(function (i) { return i.type === 'radio'; });
    if (r.length) { var hit = null; r.forEach(function (i) { i.checked = (i.value === v); if (i.checked) hit = i; }); fire(hit || r[0]); return; }
    var t = ins.filter(function (i) { return i.type !== 'checkbox' && i.type !== 'file' && i.type !== 'hidden'; })[0];
    if (t && t.value !== v) { t.value = v; fire(t); }
  }
  function num(v) { var n = parseFloat(String(v || '').replace(',', '.')); return isNaN(n) ? 0 : n; }
  function r2(n) { return Math.round(n * 100) / 100; }
  function json(cls, fb) { try { var x = JSON.parse(val(cls) || 'null'); return x || fb; } catch (e) { return fb; } }
  function esc(s) { return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) { return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]; }); }
  function stageName(c) { return (META[c] || { name: c }).name; }
  function pad(n) { return (n < 10 ? '0' : '') + n; }
  function nowIso() { var d = new Date(); return d.getFullYear() + '-' + pad(d.getMonth() + 1) + '-' + pad(d.getDate()) + 'T' + pad(d.getHours()) + ':' + pad(d.getMinutes()) + ':' + pad(d.getSeconds()); }
  function parseDate(s) {
    if (!s) return null; s = String(s).trim(); var m, d = null;
    if ((m = s.match(/^(\d{4})-(\d{1,2})-(\d{1,2})(?:[T ](\d{1,2}):(\d{2})(?::(\d{2}))?)?/))) d = new Date(+m[1], m[2] - 1, +m[3], +(m[4] || 0), +(m[5] || 0), +(m[6] || 0));
    else if ((m = s.match(/^(\d{1,2})[\/.](\d{1,2})[\/.](\d{4})/))) { var a = +m[1], b = +m[2]; d = (b > 12) ? new Date(+m[3], a - 1, b) : new Date(+m[3], b - 1, a); }
    return (d && !isNaN(d)) ? d : null;
  }
  function fmt(iso) { var d = parseDate(iso); if (!d) return iso || '-'; return d.toLocaleDateString('en-ZA', { day: '2-digit', month: 'short', year: 'numeric' }) + (/T\d/.test(iso) ? ' ' + pad(d.getHours()) + ':' + pad(d.getMinutes()) : ''); }
  function days(a, b) { var x = parseDate(a), y = b ? parseDate(b) : new Date(); return (x && y) ? Math.max(0, Math.round((y - x) / 864e5)) : 0; }
  function initials(n) { return (n || '?').split(/\s+/).filter(Boolean).slice(0, 2).map(function (w) { return w[0].toUpperCase(); }).join(''); }
  var AV = ['#6E3CBE', '#0A9BCD', '#F06400', '#282828', '#7E7E7E'];
  function colour(n) { var h = 0; for (var i = 0; i < (n || '').length; i++) h = (h * 31 + n.charCodeAt(i)) >>> 0; return AV[h % AV.length]; }
  function stage() { var s = (val('scr-stage') || 'SUBMIT').toUpperCase(); return META[s] ? s : 'SUBMIT'; }
  function isFinal(s) { return s === 'CLOSED' || s === 'REJECTED'; }
  function today() { return nowIso().slice(0, 10); }
  function dateFor(cls) {
    var i = inputs(cls)[0]; if (!i || i.type === 'date') return today();
    if (/^dd/i.test(i.getAttribute('placeholder') || '')) { var t = today().split('-'); return t[2] + '/' + t[1] + '/' + t[0]; }
    return today();
  }
  function toggle(cls, on) { var e = li(cls); if (e) e.classList.toggle('scr-hidden', !on); }

  /* ---------- 3. Widgets ---------- */
  function buildWidgets() {
    $$('.scr-chips').forEach(function (e) { var h = e.querySelector('.cf-field fieldset') || e.querySelector('.cf-field'); if (h) h.classList.add('scr-chipwrap'); });
    $$('.scr-typecards').forEach(function (e) {
      if (e.getAttribute('data-scr-built')) return; e.setAttribute('data-scr-built', '1');
      $$('input[type=radio]', e).forEach(function (r) {
        var lab = e.querySelector('label[for="' + r.id + '"]') || r.nextElementSibling;
        if (lab && TYPE_SUB[r.value] && !lab.querySelector('small')) lab.insertAdjacentHTML('beforeend', '<small>' + esc(TYPE_SUB[r.value]) + '</small>');
      });
    });
    $$('.scr-slider').forEach(function (e) {
      if (e.getAttribute('data-scr-built')) return; e.setAttribute('data-scr-built', '1');
      var radios = $$('input[type=radio]', e); if (!radios.length) return;
      var n = radios.length, wrap = document.createElement('div'); wrap.className = 'kdza-slider';
      wrap.innerHTML = '<div class="kdza-sl-track" role="radiogroup" aria-label="' + esc(((e.querySelector('.cf-label') || {}).textContent || '').replace('*', '')) + '"><div class="kdza-sl-thumb"></div>' +
        radios.map(function (r, i) { return '<div class="kdza-sl-opt" role="radio" tabindex="0" data-i="' + i + '">' + esc(r.value) + '</div>'; }).join('') + '</div>';
      e.querySelector('.cf-field').appendChild(wrap);
      var track = wrap.querySelector('.kdza-sl-track'), thumb = wrap.querySelector('.kdza-sl-thumb'), opts = $$('.kdza-sl-opt', wrap);
      var key = Object.keys(NEUTRAL_YESNO).filter(function (k) { return e.classList.contains(k); })[0];
      function paint() {
        var ci = -1; radios.forEach(function (r, i) { if (r.checked) ci = i; });
        track.classList.toggle('has-val', ci >= 0);
        opts.forEach(function (o, i) { o.classList.toggle('on', i === ci); o.setAttribute('aria-checked', i === ci ? 'true' : 'false'); });
        if (ci >= 0) {
          thumb.style.left = 'calc(' + (ci * 100 / n) + '% + 3px)'; thumb.style.width = 'calc(' + (100 / n) + '% - 6px)';
          var v = radios[ci].value; track.setAttribute('data-tone', (key ? NEUTRAL_YESNO[key][v] : e.classList.contains('scr-risk') ? RISK_TONE[v] : TONE[v]) || '');
        }
      }
      function pick(i) { if (e.closest('.scr-locked')) return; radios.forEach(function (r, k) { r.checked = k === i; }); fire(radios[i]); paint(); }
      opts.forEach(function (o, i) {
        o.addEventListener('click', function () { pick(i); });
        o.addEventListener('keydown', function (ev) {
          if (ev.key === 'Enter' || ev.key === ' ') { ev.preventDefault(); pick(i); }
          if (ev.key === 'ArrowRight' && i < n - 1) { pick(i + 1); opts[i + 1].focus(); }
          if (ev.key === 'ArrowLeft' && i > 0) { pick(i - 1); opts[i - 1].focus(); }
        });
      });
      radios.forEach(function (r) { r.addEventListener('change', paint); });
      e._paint = paint; paint();
    });
    $$('.scr-range').forEach(function (e) {
      if (e.getAttribute('data-scr-built')) return; e.setAttribute('data-scr-built', '1');
      var box = e.querySelector('input[type=number],input[type=text]'); if (!box) return;
      var key = Object.keys(RANGES).filter(function (k) { return e.classList.contains(k); })[0], c = RANGES[key] || [0, 100, 1];
      var w = document.createElement('div'); w.className = 'scr-rangewrap';
      w.innerHTML = '<span>' + c[0] + '</span><input data-scr-ui="1" type="range" min="' + c[0] + '" max="' + c[1] + '" step="' + c[2] + '" aria-label="' + esc(((e.querySelector('.cf-label') || {}).textContent || '').replace('*', '')) + '"><span>' + c[1] + ' h</span>';
      e.querySelector('.cf-field').appendChild(w);
      var rng = w.querySelector('input');
      function clamp(v) { v = parseFloat(v); return isNaN(v) ? '' : Math.min(c[1], Math.max(c[0], v)); }
      rng.value = clamp(box.value) || c[0];
      rng.addEventListener('input', function () { box.value = rng.value; fire(box); });
      box.addEventListener('change', function () { var v = clamp(box.value); if (v !== '') { box.value = v; rng.value = v; } });
      e._sync = function () { var v = clamp(box.value); rng.value = v === '' ? c[0] : v; };
    });
  }
  function repaintWidgets() { $$('.scr-slider').forEach(function (e) { if (e._paint) e._paint(); }); $$('.scr-range').forEach(function (e) { if (e._sync) e._sync(); }); }

  /* ---------- 4. Hours log ---------- */
  function hoursTable() { var e = li('scr-hours-log'); return e ? e.querySelector('table') : null; }
  function cellVal(td) { if (!td) return ''; var i = $$('input,select,textarea', td).filter(function (x) { return x.type !== 'hidden' && x.type !== 'button'; })[0]; return i ? (i.value || '').trim() : (td.textContent || '').trim(); }
  function hoursRows() {
    var t = hoursTable(); if (!t) return [];
    var heads = $$('thead th', t).map(function (th) { return (th.textContent || '').toLowerCase(); });
    function col(re) { for (var i = 0; i < heads.length; i++) if (re.test(heads[i])) return i; return -1; }
    var cd = col(/date/), ch = col(/hour/), ca = col(/activ/), cx = col(/desc/);
    return $$('tbody tr', t).map(function (tr) { var tds = $$('td', tr); return { d: cellVal(tds[cd]), h: r2(num(cellVal(tds[ch]))), a: cellVal(tds[ca]), c: cellVal(tds[cx]) }; })
      .filter(function (r) { return r.h > 0 || r.c || r.d; });
  }
  function hours() {
    var q = num(val('scr-hours-quoted')), rows = hoursRows(), used = 0;
    rows.forEach(function (r) { used += r.h; }); used = r2(used);
    if (!rows.length && val('scr-hours-used')) used = num(val('scr-hours-used'));
    var tol = val('scr-tolerance') !== '' ? num(val('scr-tolerance')) : DEFAULT_TOLERANCE, limit = r2(q * (1 + tol / 100)), status;
    if (!q) status = 'Not quoted'; else if (used <= q) status = 'Within target'; else if (used <= limit) status = 'Within tolerance'; else status = 'Over target';
    var tone = status === 'Within target' ? 'ok' : status === 'Within tolerance' ? 'warn' : status === 'Over target' ? 'bad' : 'info';
    return { q: q, used: used, rem: r2(q - used), tol: tol, limit: limit, status: status, tone: tone, rows: rows, pct: q ? Math.round(used / q * 100) : 0 };
  }
  function recalc() {
    var h = hours();
    if (hoursTable()) { setVal('scr-hours-used', h.used ? String(h.used) : ''); setVal('scr-hours-remaining', h.q ? String(h.rem) : ''); setVal('scr-target-met', h.q ? h.status : ''); }
    toggle('scr-variance-reason', h.status === 'Over target' || !!val('scr-variance-reason'));
    var g = document.getElementById('scrGauge'); if (g) g.innerHTML = gaugeHtml(h);
    return h;
  }
  function gaugeHtml(h) {
    if (!h.q) return '<div class="kdza-note">No hours quoted yet.</div>';
    var max = Math.max(h.used, h.limit, h.q) * 1.05, w = function (x) { return Math.min(100, x / max * 100); };
    var cls = h.tone === 'bad' ? 'bad' : h.tone === 'warn' ? 'warn' : '';
    return '<div class="scr-gauge"><div class="row"><span><b>' + h.used + ' h</b> used of <b>' + h.q + ' h</b> quoted (' + h.pct + '%)</span>' +
      '<span class="kdza-chip ' + h.tone + '">' + esc(h.status) + '</span><span>' + (h.rem >= 0 ? h.rem + ' h remaining' : Math.abs(h.rem) + ' h over quote') + '</span></div>' +
      '<div class="scr-gbar" role="img" aria-label="' + h.used + ' of ' + h.q + ' hours used"><div class="tol" style="left:' + w(h.q) + '%;width:' + (w(h.limit) - w(h.q)) + '%"></div>' +
      '<div class="used ' + cls + '" style="width:' + w(h.used) + '%"></div><div class="mark" style="left:' + w(h.q) + '%" title="Quoted"></div></div>' +
      '<div class="scr-gscale"><span>0 h</span><span>Quoted ' + h.q + ' h | tolerance +' + h.tol + '% = ' + h.limit + ' h</span></div></div>';
  }
  function hasFiles(cls) {
    var e = li(cls); if (!e) return true;
    return $$('input[type=file]', e).some(function (i) { return i.files && i.files.length; }) ||
      $$('.files tr, .file-name, .cf-file-item, .cf-files li, a[href*="ttachment"], .uploaded-file', e).length > 0;
  }

  /* ---------- 5. Route, visibility, locking, stamping ---------- */
  var STAMP = {
    MGR: [['scr-mgr-name', 'user'], ['scr-mgr-date', 'date']], CONSULT: [['scr-con-name', 'user'], ['scr-con-date', 'date']],
    SUP: [['scr-sup-name', 'user'], ['scr-sup-date', 'date']], EXCO: [['scr-apr-name', 'user'], ['scr-apr-date', 'date']],
    GM: [['scr-apr-name', 'user'], ['scr-apr-date', 'date']], BUILD: [['scr-work-start', 'date', true]],
    UAT: [['scr-uat-by', 'user'], ['scr-uat-date', 'date']], SIGNOFF: [['scr-sgn-by', 'user'], ['scr-sgn-date', 'date']]
  };
  function stamp() {
    var s = stage();
    (STAMP[s] || []).forEach(function (x) { if (x[2] && val(x[0])) return; var v = x[1] === 'user' ? val('scr-current-user') : dateFor(x[0]); if (v) setVal(x[0], v); });
    if (s === 'EXCO' || s === 'GM') setVal('scr-apr-body', s);
  }
  function applyRoute() {
    var rc = routeCode(), p = path();
    if (rc) setVal('scr-route', rc);
    toggle('scr-brd-req', isChange());
    toggle('scr-change-type', !isNew());
    toggle('scr-process-pick', !isNew());
    toggle('scr-process', isNew() || pickOther());
    toggle('scr-change-other', !isNew() && (/^Other/.test(val('scr-change-type')) || !!val('scr-change-other')));
    var head = document.querySelector('.scr-s-apr .cf-section-header');
    if (head && head.firstChild && head.firstChild.nodeType === 3) head.firstChild.nodeValue = '5. ' + (p.indexOf('EXCO') >= 0 ? 'EXCO Approval' : 'GM Approval');
    var box = document.getElementById('scrRoute');
    if (box) {
      if (!rc) box.innerHTML = 'Choose <b>New process</b> or <b>Change to existing process</b> above to see the steps this request will follow.';
      else if (isChange() && !val('scr-brd-req')) box.innerHTML = 'Answer <b>Will a new BRD be required?</b> to see the route.';
      else box.innerHTML = '<b>' + (rc === 'NEW' ? 'New process' : rc === 'CHANGE_BRD' ? 'Change with new BRD' : 'Change - no new BRD') + '</b> &middot; this request will follow ' + (p.length - 1) + ' steps:<ol>' +
        p.filter(function (x) { return x !== 'CLOSED'; }).map(function (x) { return '<li class="' + (x === 'CONSULT' ? 'extra' : '') + '">' + esc(stageName(x)) + '</li>'; }).join('') + '</ol>';
    }
  }
  function applyStage() {
    var s = stage(), p = path(), ci = p.indexOf(s), hist = json('scr-history-json', []), touched = {};
    hist.forEach(function (h) { touched[h.s] = true; });
    var secs = {}; Object.keys(META).forEach(function (code) { var m = META[code]; if (!m.sec) return; secs[m.sec] = secs[m.sec] || []; secs[m.sec].push(code); });
    Object.keys(secs).forEach(function (sec) {
      var codes = secs[sec].filter(function (c) { return p.indexOf(c) >= 0; }), code = codes[0];
      $$('.' + sec).forEach(function (el) {
        var inPath = codes.length > 0, done = codes.some(function (c) { return touched[c]; });
        var show = inPath && (isFinal(s) ? (done || code === 'SUBMIT') : (done || p.indexOf(code) <= ci || code === 'SUBMIT'));
        var edit = codes.indexOf(s) >= 0;
        el.classList.toggle('scr-stage-hide', !show);
        el.classList.toggle('scr-locked', !edit); el.classList.toggle('scr-sec-active', edit);
        if (!el.hasAttribute('data-scr-userfold')) el.classList.toggle('scr-collapsed', !edit && !isFinal(s));
        lock(el, edit);
        badge(el, edit, done);
      });
    });
    // Request type section: editable only before the first submit
    $$('.scr-s-typ').forEach(function (el) {
      var edit = s === 'SUBMIT' && !hist.length;
      el.classList.toggle('scr-locked', !edit); el.classList.toggle('scr-sec-active', edit);
      if (!el.hasAttribute('data-scr-userfold')) el.classList.toggle('scr-collapsed', !edit && !isFinal(s) && s !== 'SUBMIT');
      lock(el, edit); badge(el, edit, hist.length > 0);
    });
    $$('.scr-newcomment').forEach(function (e) { e.classList.toggle('scr-stage-hide', isFinal(s)); });
    $$('.scr-ro').forEach(function (e) { $$('input,textarea', e).forEach(function (i) { i.readOnly = true; }); });
  }
  function lock(el, edit) {
    $$('input,textarea,select', el).forEach(function (inp) {
      if (inp.type === 'radio' || inp.type === 'checkbox') return;
      if (inp.type === 'file' || inp.hasAttribute('data-scr-ui')) { inp.disabled = !edit; return; }
      if (inp.tagName === 'SELECT') { inp.tabIndex = edit ? 0 : -1; inp.setAttribute('aria-disabled', edit ? 'false' : 'true'); return; }
      inp.readOnly = !edit || !!inp.closest('.scr-ro');
    });
  }
  function badge(el, edit, done) {
    var head = el.querySelector('.cf-section-header'); if (!head) return;
    var b = head.querySelector('.scr-badge'); if (b) b.remove();
    if (edit) head.insertAdjacentHTML('beforeend', '<span class="scr-badge now">Your step</span>');
    else if (done) head.insertAdjacentHTML('beforeend', '<span class="scr-badge done">&#10003; Completed</span>');
  }

  /* ---------- 6. Header, rail, tabs ---------- */
  function setText(id, t) { var e = document.getElementById(id); if (e) e.textContent = t; }
  function renderHeader() {
    var s = stage(), p = path(), ci = p.indexOf(s), hist = json('scr-history-json', []), rail = document.getElementById('scrRail'); if (!rail) return;
    var rejAt = s === 'REJECTED' && hist.length ? p.indexOf(hist[hist.length - 1].s) : -1;
    var maxDone = -1; hist.forEach(function (h) { maxDone = Math.max(maxDone, p.indexOf(h.s)); });
    rail.innerHTML = p.map(function (x, i) {
      var cls = 'kdza-rail-step', mark = i + 1;
      if (s === 'REJECTED') { if (i < rejAt) { cls += ' done'; mark = '&#10003;'; } else if (i === rejAt) { cls += ' now stop'; mark = '&#10005;'; } }
      else if (s === 'CLOSED' || i < ci) { cls += ' done'; mark = '&#10003;'; }
      else if (i === ci) { cls += ' now' + (i < maxDone ? ' back' : ''); }
      return '<div class="' + cls + '"' + (i === ci ? ' aria-current="step"' : '') + '><span class="kdza-rail-dot">' + mark + '</span><div>' + esc(stageName(x)) + '<small>' + esc(META[x].who) + '</small></div></div>';
    }).join('');
    if (!routeCode()) rail.innerHTML = '<div class="kdza-rail-step now"><span class="kdza-rail-dot">1</span><div>Request<small>Requestor</small></div></div>' +
      '<div class="kdza-rail-step"><span class="kdza-rail-dot">?</span><div>Next steps depend on the request type<small>New process or Change</small></div></div>';
    var ref = val('scr-ref'); setText('scrHdrRef', ref ? 'Ref: ' + ref : 'New request');
    var te = document.getElementById('scrHdrType'); if (te) { var rc = routeCode(); te.textContent = !rc ? 'Type: not selected' : rc === 'NEW' ? 'New process' : rc === 'CHANGE_BRD' ? 'Change + BRD' : 'Change'; te.className = 'kdza-pill ' + (rc === 'NEW' ? 't-new' : rc ? 't-chg' : ''); }
    var st = document.getElementById('scrHdrStage'); if (st) { st.textContent = stageName(s); st.className = 'kdza-pill' + (s === 'CLOSED' ? ' done' : s === 'REJECTED' ? ' stop' : ''); }
    var pr = val('scr-priority'), pe = document.getElementById('scrHdrPriority'); if (pe) { pe.textContent = 'Priority: ' + (pr || '-'); pe.className = 'kdza-pill' + (pr ? ' p-' + pr : ''); }
    var me = val('scr-current-user'); setText('scrHdrWho', (me ? 'Signed in: ' + me : '') + (isFinal(s) ? '' : '  |  Your step: ' + stageName(s)));
    var hint = HINTS[s] || ''; if (s === 'SUBMIT' && val('scr-return-to')) hint = 'More information was requested by ' + stageName(val('scr-return-to')) + '. Update the request and add a comment; it will go straight back to them.';
    setText('scrStageHint', hint); setText('scrCmtCount', String(json('scr-comments-json', []).length));
  }
  function setView(v) {
    ['form', 'dash', 'comments'].forEach(function (x) { document.body.classList.toggle('scr-view-' + x, x === v); });
    $$('.scr-tab').forEach(function (b) { var on = b.getAttribute('data-view') === v; b.classList.toggle('active', on); b.setAttribute('aria-selected', on ? 'true' : 'false'); });
    if (v === 'dash') renderDashboard();
  }

  /* ---------- 7. Process dashboard ---------- */
  function tile(k, v, sub, tone) { return '<div class="kdza-tile ' + (tone || '') + '"><b>' + esc(k) + '</b><span>' + esc(v) + '<small>' + esc(sub || '') + '</small></span></div>'; }
  function dateTarget() {
    var t = parseDate(val('scr-target-date')); if (!t) return { status: 'No target date', tone: 'info' };
    var s = stage(), end = parseDate(val('scr-work-end')) || (isFinal(s) ? new Date() : null);
    if (end && (s === 'CLOSED' || ['UAT', 'SIGNOFF'].indexOf(s) >= 0)) return end <= t ? { status: 'On time', tone: 'ok' } : { status: 'Late', tone: 'bad' };
    var left = Math.round((t - new Date()) / 864e5);
    return left < 0 ? { status: Math.abs(left) + ' days overdue', tone: 'bad' } : { status: left + ' days left', tone: left <= 3 ? 'warn' : 'ok' };
  }
  function renderDashboard() {
    var k = document.getElementById('scrKpis'); if (!k) return;
    var s = stage(), p = path(), hist = json('scr-history-json', []), h = recalc(), dt = dateTarget(), rc = routeCode();
    var created = val('scr-created') || (hist[0] && hist[0].t) || '';
    var pct = isFinal(s) ? 100 : Math.round(Math.max(0, p.indexOf(s)) / (p.length - 1) * 100);
    k.innerHTML = tile('Request type', !rc ? '-' : rc === 'NEW' ? 'New process' : rc === 'CHANGE_BRD' ? 'Change + BRD' : 'Change', (p.length - 1) + ' steps', 'info') +
      tile('Current stage', stageName(s), isFinal(s) ? 'Finished' : 'With: ' + META[s].who + ' · ' + pct + '%', isFinal(s) ? 'ok' : 'info') +
      tile('Hours quoted', h.q ? h.q + ' h' : '-', 'ECM build quote') +
      tile('Hours used', h.used + ' h', h.q ? h.pct + '% of quote' : '', h.tone) +
      tile('Hours target', h.status, h.status === 'Over target' ? 'Target missed' : (h.q ? 'Target met so far' : ''), h.tone) +
      (p.indexOf('CONSULT') >= 0 ? tile('Consulting hours', val('scr-con-hours') ? val('scr-con-hours') + ' h' : '-', 'BRD ' + (val('scr-brd-ref') || 'pending')) : '') +
      tile('Date target', dt.status, 'Target: ' + fmt(val('scr-target-date')), dt.tone) +
      tile('Days open', String(created ? days(created, isFinal(s) && hist.length ? hist[hist.length - 1].t : null) : 0), 'Since ' + fmt(created));
    document.getElementById('scrDashGauge').innerHTML = gaugeHtml(h);
    var tl = hist.map(function (x) {
      var c = /Reject/i.test(x.a) ? 'bad' : /Requires|Fail|Return/i.test(x.a) ? 'wait' : '';
      return '<li class="' + c + '"><div class="t">' + esc(stageName(x.s)) + ' &middot; ' + esc(x.a) + '</div><div class="m">' + esc(x.u) + ' &middot; ' + esc(fmt(x.t)) + (x.d != null ? ' &middot; ' + x.d + ' day(s) in step' : '') + '</div></li>';
    });
    if (!isFinal(s)) tl.push('<li class="now"><div class="t">' + esc(stageName(s)) + ' &middot; In progress</div><div class="m">Waiting on ' + esc(META[s].who) + '</div></li>');
    document.getElementById('scrTimeline').innerHTML = tl.join('');
    var rows = [['Reference', val('scr-ref') || 'Pending'], ['Type', val('scr-type')], ['New BRD', isChange() ? val('scr-brd-req') : (isNew() ? 'Yes (new process)' : '')],
      ['Requestor', val('scr-req-name')], ['Department', val('scr-req-dept')], ['Line manager', val('scr-req-manager')], ['Process', val('scr-process')],
      ['BRD', val('scr-brd-ref') ? val('scr-brd-ref') + ' v' + (val('scr-brd-version') || '1.0') : ''], ['Risk', val('scr-risk')], ['Developer', val('scr-dev-name')],
      ['Target date', fmt(val('scr-target-date'))], [p.indexOf('EXCO') >= 0 ? 'EXCO decision' : 'GM decision', val('scr-apr-decision')],
      ['UAT', val('scr-uat-result')], ['Sign-off', val('scr-sgn-decision')]].filter(function (r) { return !(r[0] === 'UAT' || r[0] === 'Sign-off') || rc === 'NEW'; });
    document.getElementById('scrSnapshot').innerHTML = rows.map(function (r) { return '<div>' + esc(r[0]) + '</div><div><b>' + esc(r[1] || '-') + '</b></div>'; }).join('');
    var acts = {}, tot = 0, src = h.rows.length ? h.rows : json('scr-hourslog-json', []);
    src.forEach(function (r) { var a = r.a || 'Other'; acts[a] = (acts[a] || 0) + num(r.h); tot += num(r.h); });
    var ak = Object.keys(acts).sort(function (a, b) { return acts[b] - acts[a]; });
    document.getElementById('scrActs').innerHTML = ak.length ? ak.map(function (a) { return '<div class="a"><span>' + esc(a) + '</span><div class="b"><span style="width:' + (acts[a] / tot * 100) + '%"></span></div><span>' + r2(acts[a]) + ' h</span></div>'; }).join('') : '<div class="scr-empty">No hours logged yet.</div>';
    renderComments('scrDashComments', 4);
  }
  function renderQuote() {
    var q = document.getElementById('scrQuote'); if (!q) return;
    q.innerHTML = tile('Request type', val('scr-type') || '-', '', 'info') + tile('Hours quoted', val('scr-hours-quoted') ? val('scr-hours-quoted') + ' h' : '-', 'ECM quote', 'info') +
      tile('Target date', fmt(val('scr-target-date')), '') + tile('Developer', val('scr-dev-name') || '-', '') +
      tile('Risk', val('scr-risk') || '-', '', RISK_TONE[val('scr-risk')] === 'bad' ? 'bad' : RISK_TONE[val('scr-risk')] === 'wait' ? 'warn' : 'ok') +
      (val('scr-brd-ref') ? tile('BRD', val('scr-brd-ref'), 'v' + (val('scr-brd-version') || '1.0') + ' · ' + (val('scr-con-hours') || 0) + ' h consulting') : '');
  }

  /* ---------- 8. Comments ---------- */
  function renderComments(id, limit) {
    var host = document.getElementById(id || 'scrComments'); if (!host) return;
    var c = json('scr-comments-json', []); if (limit) c = c.slice(-limit);
    host.innerHTML = c.length ? c.map(function (x) {
      return '<div class="scr-cmt"><div class="scr-avatar" style="background:' + colour(x.u) + '">' + esc(initials(x.u)) + '</div><div class="scr-bubble"><div class="h"><b>' + esc(x.u) + '</b><span class="kdza-chip info">' +
        esc(stageName(x.s)) + '</span> &middot; ' + esc(fmt(x.t)) + '</div><div class="b">' + esc(x.c) + '</div></div></div>';
    }).join('') : '<div class="scr-empty">No comments yet.</div>';
    if (!limit) host.scrollTop = host.scrollHeight;
  }

  /* ---------- 9. Validation, routing & commit ---------- */
  function clearErrors() { $$('.scr-invalid').forEach(function (e) { e.classList.remove('scr-invalid'); }); $$('.scr-err[data-scr]').forEach(function (e) { e.remove(); }); }
  function flag(cls, msg) { var e = li(cls); if (!e) return; e.classList.add('scr-invalid'); var d = document.createElement('div'); d.className = 'scr-err'; d.setAttribute('data-scr', '1'); d.textContent = msg; (e.querySelector('.cf-field') || e).appendChild(d); }
  function validate() {
    clearErrors(); var s = stage(), bad = 0;
    (REQ[s] || []).forEach(function (r) { if (r[2] && !r[2]()) return; if (!li(r[0])) return; if (!val(r[0])) { flag(r[0], r[1]); bad++; } });
    var t0 = new Date(); t0.setHours(0, 0, 0, 0);
    if (s === 'SUBMIT') { var ex = parseDate(val('scr-expected')); if (ex && ex < t0 && !json('scr-history-json', []).length) { flag('scr-expected', 'Expected date cannot be in the past.'); bad++; } }
    if (s === 'CONSULT' && val('scr-con-decision') === 'BRD complete - send to ECM' && !hasFiles('scr-brd-doc')) { flag('scr-brd-doc', 'Upload the BRD document.'); bad++; }
    if (s === 'SUP' && val('scr-sup-decision') === 'Recommend for approval' && val('scr-hours-quoted') && num(val('scr-hours-quoted')) <= 0) { flag('scr-hours-quoted', 'Hours quoted must be more than 0.'); bad++; }
    if (s === 'BUILD') {
      var a = parseDate(val('scr-work-start')), b = parseDate(val('scr-work-end')); if (a && b && b < a) { flag('scr-work-end', 'Completion cannot be before the start date.'); bad++; }
      var rows = hoursRows();
      if (!rows.some(function (r) { return r.h > 0; })) { flag('scr-hours-log', 'Log at least one row of hours.'); bad++; }
      else if (rows.some(function (r) { return r.h > 24 || r.h < 0; })) { flag('scr-hours-log', 'Each row must be between 0.25 and 24 hours.'); bad++; }
      else if (rows.some(function (r) { return r.h > 0 && !r.d; })) { flag('scr-hours-log', 'Every hours row needs a work date.'); bad++; }
      if (completing() && !hasFiles('scr-docs')) { flag('scr-docs', 'Upload the documentation before completing.'); bad++; }
    }
    var hint = document.getElementById('scrStageHint');
    if (bad) {
      setView('form');
      if (hint) { hint.className = 'kdza-note bad scr-hint'; hint.textContent = 'Please complete the ' + bad + ' highlighted item(s) before submitting.'; }
      var first = document.querySelector('.scr-invalid'); if (first && first.scrollIntoView) first.scrollIntoView({ behavior: 'smooth', block: 'center' });
      return false;
    }
    if (hint) hint.className = 'kdza-note scr-hint'; return true;
  }
  /* returns [nextStage, returnTo] */
  function route(s) {
    var d = val(DECISION_OF[s] || '');
    switch (s) {
      case 'SUBMIT': var back = val('scr-return-to'); return [back && path().indexOf(back) >= 0 ? back : nextIn('SUBMIT'), ''];
      case 'MGR': return d === 'Reject' ? ['REJECTED', ''] : d === RFI ? ['SUBMIT', 'MGR'] : [nextIn(s), ''];
      case 'CONSULT': return d === RFI ? ['SUBMIT', 'CONSULT'] : [nextIn(s), ''];
      case 'SUP': return d === 'Reject' ? ['REJECTED', ''] : d === RFI ? (path().indexOf('CONSULT') >= 0 ? ['CONSULT', ''] : ['SUBMIT', 'SUP']) : [nextIn(s), ''];
      case 'EXCO': case 'GM': return d === 'Rejected' ? ['REJECTED', ''] : d === RFI ? ['SUP', ''] : [nextIn(s), ''];
      case 'BUILD': return completing() ? [nextIn(s), ''] : ['BUILD', ''];
      case 'UAT': return d === 'Passed' ? [nextIn(s), ''] : ['BUILD', ''];
      case 'SIGNOFF': return d === 'Sign off and close' ? ['CLOSED', ''] : ['BUILD', ''];
      default: return [s, ''];
    }
  }
  function nextStage(s) { return route(s || stage())[0]; }
  function actionText(s) {
    var h = hours();
    if (s === 'SUBMIT') return val('scr-return-to') ? 'Information provided' : 'Submitted (' + (routeCode() === 'NEW' ? 'New process' : routeCode() === 'CHANGE_BRD' ? 'Change + BRD' : 'Change') + ')';
    if (s === 'SUP' && val('scr-sup-decision') === 'Recommend for approval') return 'Recommend for approval (' + h.q + ' h quoted)';
    if (s === 'CONSULT' && val('scr-con-decision') !== RFI) return 'BRD complete' + (val('scr-brd-ref') ? ' - ' + val('scr-brd-ref') : '');
    if (s === 'BUILD') return (completing() ? 'Build complete - ' : 'Hours logged - ') + h.used + ' h used (' + h.status + ')';
    return val(DECISION_OF[s] || '') || 'Submitted';
  }
  function commit() {
    var s = stage(); if (isFinal(s)) return;
    var who = val('scr-current-user') || val('scr-req-name') || 'Unknown user', t = nowIso(), hist = json('scr-history-json', []);
    var prev = hist.length ? hist[hist.length - 1].t : (val('scr-created') || t), act = actionText(s), rt = route(s), nx = rt[0];
    syncProcess();
    var h = recalc(); setVal('scr-hourslog-json', JSON.stringify(h.rows));
    hist.push({ s: s, a: act, u: who, t: t, d: days(prev, t) });
    if (!val('scr-created')) setVal('scr-created', t);
    setVal('scr-route', routeCode());
    var txt = val('scr-newcomment'); if (txt) { var c = json('scr-comments-json', []); c.push({ s: s, u: who, t: t, c: txt }); setVal('scr-comments-json', JSON.stringify(c)); }
    if (DECISION_OF[nx]) setVal(DECISION_OF[nx], '');                       // fresh decision whenever a step is (re)entered
    setVal('scr-return-to', rt[1]);
    setVal('scr-history-json', JSON.stringify(hist));
    setVal('scr-last-action', s + '|' + act + '|' + who);
    setVal('scr-stage', nx);
    setVal('scr-current-user', ''); setVal('scr-current-login', '');
  }
  function draft() { setVal('scr-hourslog-json', JSON.stringify(recalc().rows)); setVal('scr-route', routeCode()); }
  function tidyComment() { var txt = val('scr-newcomment'), c = json('scr-comments-json', []); if (txt && c.length && c[c.length - 1].c === txt) setVal('scr-newcomment', ''); }

  /* ---------- 10. Events ---------- */
  var lastBtn = null, wired = false;
  function isDraft(b) { var t = ((b && (b.value || b.textContent)) || '') + ' ' + ((b && b.className) || ''); return /save|draft/i.test(t); }
  function refreshAll() { applyRoute(); applyStage(); renderHeader(); renderQuote(); }
  function wire() {
    if (wired) return; wired = true;
    document.addEventListener('click', function (e) {
      var tab = e.target.closest && e.target.closest('.scr-tab'); if (tab) { setView(tab.getAttribute('data-view')); return; }
      var hd = e.target.closest && e.target.closest('.scr-sec .cf-section-header'); if (hd) { var sc = hd.closest('.scr-sec'); sc.classList.toggle('scr-collapsed'); sc.setAttribute('data-scr-userfold', '1'); return; }
      var btn = e.target.closest && e.target.closest('.action-btn,input[type=submit],button[type=submit]'); if (btn) lastBtn = btn;
    }, true);
    document.addEventListener('input', function (e) { if (e.target.closest && e.target.closest('.scr-hours-log,.scr-hours-quoted')) recalc(); }, true);
    document.addEventListener('change', function (e) {
      var t = e.target;
      if (t.closest && t.closest('.scr-hours-log,.scr-hours-quoted,.scr-tolerance')) recalc();
      if (t.closest && t.closest('.scr-process-pick')) { syncProcess(); refreshAll(); return; }
      if (t.closest && t.closest('.scr-type,.scr-brd-req,.scr-change-type,.scr-stage')) { refreshAll(); return; }
      renderHeader(); renderQuote();
    });
    var tb = hoursTable(); if (tb && window.MutationObserver) new MutationObserver(function () { recalc(); }).observe(tb, { childList: true, subtree: true });
    document.addEventListener('submit', function (e) {
      if (isDraft(lastBtn)) { draft(); return; }
      if (!validate()) { e.preventDefault(); e.stopImmediatePropagation(); return false; }
      commit();
    }, true);
  }

  /* ---------- 11. Init ---------- */
  function init() {
    buildWidgets(); repaintWidgets(); wire(); watchPick(); tidyComment(); stamp(); applyRoute(); applyStage(); recalc();
    renderHeader(); renderQuote(); renderComments(); renderComments('scrDashComments', 4);
    setView(document.body.classList.contains('scr-view-dash') ? 'dash' : document.body.classList.contains('scr-view-comments') ? 'comments' : 'form');
  }
  window.SCR = { init: init, validate: validate, commit: commit, stage: stage, nextStage: nextStage, route: routeCode, path: path, setView: setView, val: val, setVal: setVal, hours: hours, recalc: recalc };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
  setTimeout(function () { watchPick(); ensureOther(); restorePick(); applyRoute(); renderHeader(); renderQuote(); recalc(); }, 1500);
})(window, document);
