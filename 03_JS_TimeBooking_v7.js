/* =====================================================================================
   CSSD SOLUTIONS TIME BOOKING - CLASSIC DESIGNER JAVASCRIPT (v7)
   Paste in: Forms > [form] > CSS and JavaScript > JavaScript  (REPLACE EVERYTHING)
   -------------------------------------------------------------------------------------
   v7 FIXES
   - Script was cut off: sections 7 + 8, event bindings and the closing "});" were
     missing -> syntax error -> NOTHING ran (both cards stuck on "Loading").
   - parseISO() regex was damaged ("-\/.-\/.") -> rebuilt.
   - Time Not Booked add-on is now its OWN block after the main script (not inside it).
   - Cards never stay on "Loading": fallback render after 1.5 s and 4 s.
   - Work Date guard also uses the Time Not Booked list to detect booked days.

   v6 absence days | v5 hours slider | v4 decimals | v3 date parsing  (unchanged)

   FIELD CSS CLASSES USED
   Header : tb-pills + tb-atwork (I was at work), tb-workdate (Work Date)
   Lines  : tb-lines (collection) > tb-customer, tb-custcode, tb-active, tb-inex, tb-slahrs,
            tb-service, tb-servicerate, tb-toggle, tb-hours, tb-desc,
            tb-billhrs, tb-nbillhrs, tb-billval, tb-nbillval
   Totals : tb-total-billable, tb-total-nonbillable, tb-total-hours, tb-total-billval,
            tb-total-nbillval, tb-linecount, tb-linesjson
   Last booking lookup (TB_vw_001_LastBooking), hidden with tb-hide:
            tb-last-date (WorkDate), tb-last-status (AtWorkStatus), tb-last-ref (BookingRef),
            tb-last-total, tb-last-billable, tb-last-nonbillable, tb-last-monthhours,
            tb-last-submitted (CreatedDate - fallback date)
   Custom HTML: #tbLastCard, #tbSummary, #tbTnbCard

   RULE: every field this script WRITES to must NOT be read-only in the designer.
         Hide it with CSS class tb-hide instead (values are then still saved).
   ===================================================================================== */
$(document).ready(function () {
  'use strict';

  var CFG = {
    targetHours  : 8,      // working day
    maxRowHours  : 12,     // slider max per row
    step         : 0.25,   // 15 minutes
    alertDays    : 3,      // working days missed before the card turns red
    absenceTypes : ['Leave', 'Sick', 'Training', 'Trip'],
    absenceHours : 8,
    autoSubmit   : false   // true = submit the form as soon as an absence is selected
  };

  function absenceType(status) {
    var s = $.trim(status || '').toLowerCase(), hit = '';
    $.each(CFG.absenceTypes, function (i, t) {
      if (s === t.toLowerCase() || s.indexOf(t.toLowerCase()) === 0) { hit = t; return false; }
    });
    return hit;
  }

  var DEC2 = /^-?\d+(\.\d{1,2})?$/;
  var ROW_SEL = '.rpx, .cf-collection > div';
  var HOURS_SEL = '.tb-lines .tb-hours input:not(.tb-range):not([type=range])';

  /* ---------------------------------------------------------------------------------
     HELPERS
     --------------------------------------------------------------------------------- */
  function inp(cls, $ctx) {
    var sel = '.' + cls + ' input, .' + cls + ' select, .' + cls + ' textarea';
    return $ctx ? $ctx.find(sel) : $(sel);
  }
  function txt(cls, $ctx) {
    return inp(cls, $ctx).not('[type=checkbox],[type=radio],[type=range],.tb-range');
  }
  function val(cls, $ctx) { return $.trim(txt(cls, $ctx).first().val() || ''); }
  function setVal(cls, v, $ctx) { txt(cls, $ctx).val(v); }
  function radioVal(cls) { return inp(cls).filter(':checked').val() || ''; }

  function num(v) {
    if (v === null || v === undefined) { return 0; }
    var s = String(v).replace(/[^0-9,.\-]/g, '');
    if (!s) { return 0; }
    var lc = s.lastIndexOf(','), ld = s.lastIndexOf('.');
    if (lc > -1 && ld > -1) {
      s = lc > ld ? s.replace(/\./g, '').replace(',', '.') : s.replace(/,/g, '');
    } else if (lc > -1) {
      s = /^-?\d{1,3}(,\d{3})+$/.test(s) ? s.replace(/,/g, '') : s.replace(/,/g, '.');
    }
    var n = parseFloat(s);
    return isNaN(n) ? 0 : n;
  }
  function r2(n) { n = num(n); return Math.round((n + Number.EPSILON) * 100) / 100; }
  function f2(n) {
    var x = r2(n);
    if (!isFinite(x) || x === 0) { x = 0; }
    return x.toFixed(2);
  }
  function setNumber2(cls, n, $ctx, keepBlank) {
    txt(cls, $ctx).each(function () {
      var $f = $(this);
      if (keepBlank && $.trim($f.val() || '') === '') { return; }
      var clean = f2(n);
      if ($f.val() === clean) { return; }
      $f.val(clean).attr('value', clean).trigger('change').trigger('blur');
    });
  }

  var HEADER_NUM = [
    ['tb-total-billable', false], ['tb-total-nonbillable', false], ['tb-total-hours', false],
    ['tb-total-billval', false], ['tb-total-nbillval', false]
  ];
  var ROW_NUM = [
    ['tb-hours', false], ['tb-servicerate', true], ['tb-slahrs', true],
    ['tb-billhrs', false], ['tb-nbillhrs', false], ['tb-billval', false], ['tb-nbillval', false]
  ];
  var LAST_NUM = ['tb-last-total', 'tb-last-billable', 'tb-last-nonbillable', 'tb-last-monthhours'];

  function normalizeDecimalFields() {
    $.each(HEADER_NUM, function (i, f) { setNumber2(f[0], num(val(f[0])), null, f[1]); });
    rows().each(function () {
      var $r = $(this);
      $.each(ROW_NUM, function (i, f) { setNumber2(f[0], num(val(f[0], $r)), $r, f[1]); });
    });
    $.each(LAST_NUM, function (i, c) {
      txt(c).each(function () {
        var v = $.trim(this.value || '');
        if (v !== '' && !DEC2.test(v)) { this.value = f2(num(v)); }
      });
    });
  }
  function normalizeLookupNumbers() {
    rows().each(function () {
      var $r = $(this);
      setNumber2('tb-servicerate', num(val('tb-servicerate', $r)), $r, true);
      setNumber2('tb-slahrs', num(val('tb-slahrs', $r)), $r, true);
    });
  }
  window.tbCheckDecimals = function () {
    var bad = [];
    var all = $.map(HEADER_NUM.concat(ROW_NUM), function (f) { return f[0]; }).concat(LAST_NUM);
    $.each(all, function (i, c) {
      txt(c).each(function () {
        var v = $.trim(this.value || '');
        if (v !== '' && !DEC2.test(v)) { bad.push({ field: c, value: v }); }
      });
    });
    if (window.console) { (console.table || console.log).call(console, bad); }
    return bad.length ? bad : 'OK - all values have 0-2 decimals';
  };

  function hm(h) {
    var m = Math.round((h || 0) * 60);
    return Math.floor(m / 60) + ':' + ('0' + (m % 60)).slice(-2);
  }
  function esc(s) {
    return String(s === null || s === undefined ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }

  /* Date helpers (local time, no time portion) */
  var DAYS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
  var MONS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  /* v7: fixed regex - yyyy-mm-dd / yyyy/mm/dd / yyyy.mm.dd and dd/mm/yyyy / mm/dd/yyyy (+ optional time) */
  function parseISO(s) {
    s = $.trim(s || '');
    if (!s) { return null; }
    var m = /^(\d{4})[-\/.](\d{1,2})[-\/.](\d{1,2})/.exec(s);
    if (m) { return new Date(+m[1], +m[2] - 1, +m[3]); }
    m = /^(\d{1,2})[-\/.](\d{1,2})[-\/.](\d{4})/.exec(s);
    if (m) {
      var a = +m[1], b = +m[2], mo = a, d = b;
      if (a > 12) { d = a; mo = b; }
      return new Date(+m[3], mo - 1, d);
    }
    var t = Date.parse(s);
    if (!isNaN(t)) { var x = new Date(t); x.setHours(0, 0, 0, 0); return x; }
    return null;
  }
  function today() { var d = new Date(); d.setHours(0, 0, 0, 0); return d; }
  function isWeekday(d) { var w = d.getDay(); return w !== 0 && w !== 6; }
  function addDays(d, n) { var x = new Date(d); x.setDate(x.getDate() + n); return x; }
  function nextWorkday(d) { var x = addDays(d, 1); while (!isWeekday(x)) { x = addDays(x, 1); } return x; }
  function fmtISO(d) { return d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) + '-' + ('0' + d.getDate()).slice(-2); }
  function fmtNice(d) { return DAYS[d.getDay()] + ' ' + ('0' + d.getDate()).slice(-2) + ' ' + MONS[d.getMonth()] + ' ' + d.getFullYear(); }
  function workdaysBetween(from, to) {
    var c = 0, d = addDays(from, 1), guard = 0;
    while (d < to && guard < 400) { if (isWeekday(d)) { c++; } d = addDays(d, 1); guard++; }
    return c;
  }

  function rows() {
    var $r = $('.tb-lines .rpx');
    if (!$r.length) { $r = $('.tb-lines .cf-collection > div'); }
    return $r;
  }

  /* ---------------------------------------------------------------------------------
     1. PILL SELECTOR
     --------------------------------------------------------------------------------- */
  function paintPills() {
    $('.tb-pills input[type=radio]').each(function () {
      $(this).parent().toggleClass('tb-active', this.checked);
    });
  }

  /* ---------------------------------------------------------------------------------
     2 + 3. ROW UI (toggle badge + hours slider)
     --------------------------------------------------------------------------------- */
  function paintRange($rng) {
    if (!$rng.length) { return; }
    var pct = (num($rng.val()) / CFG.maxRowHours) * 100;
    $rng[0].style.setProperty('--tb-fill', Math.min(pct, 100) + '%');
    var $out = $rng.siblings('.tb-range-out'), t = hm(num($rng.val()));
    if ($out.text() !== t) { $out.text(t); }
  }
  function hoursFor($el) { return txt('tb-hours', $el.closest(ROW_SEL)).first(); }

  function ensureRowUi($row) {
    var $tgField = $row.find('.tb-toggle .cf-field').first();
    if ($tgField.length && !$tgField.find('.tb-toggle-state').length) {
      $tgField.append('<span class="tb-toggle-state">Billable</span>');
    }
    var $h = txt('tb-hours', $row).first();
    if (!$h.length) { return; }

    var $wraps = $row.find('.tb-range-wrap');
    if ($wraps.length > 1) { $wraps.slice(1).remove(); }
    var $wrap = $row.find('.tb-range-wrap').first();
    if (!$wrap.length) {
      $wrap = $('<div class="tb-range-wrap">' +
        '<input type="range" class="tb-range" min="0" max="' + CFG.maxRowHours +
        '" step="' + CFG.step + '" value="0">' +
        '<span class="tb-range-out">0:00</span>' +
        '</div>');
    }
    if (!$wrap.prev().is($h)) { $h.after($wrap); }

    var $rng = $wrap.find('.tb-range');
    if (!$row.data('tbAbsence')) { $rng.prop('disabled', false); }
    var v = Math.min(Math.max(num($h.val()), 0), CFG.maxRowHours);
    if (num($rng.val()) !== v) { $rng.val(v); }
    paintRange($rng);
  }

  function lockField($inputs, lock) {
    $inputs.each(function () {
      var $f = $(this);
      if (lock) {
        if (!$f.data('tbAutoRO')) { $f.data('tbAutoRO', true).attr('readonly', 'readonly').css('pointer-events', 'none'); }
      } else if ($f.data('tbAutoRO')) {
        $f.removeData('tbAutoRO').removeAttr('readonly').css('pointer-events', '');
      }
    });
  }

  function applyAbsence() {
    var status = radioVal('tb-atwork') || 'Yes';
    var absence = absenceType(status);
    var $r1 = rows().first();
    if (!$r1.length) { calcAll(); return; }

    var $hours = txt('tb-hours', $r1);
    var $desc = txt('tb-desc', $r1);
    var $svc = txt('tb-service', $r1);
    var $toggle = inp('tb-toggle', $r1);
    var $range = $r1.find('.tb-range');

    if (absence) {
      $hours.val(f2(CFG.absenceHours)).attr('value', f2(CFG.absenceHours));
      $desc.val(absence);
      if ($svc.is('select') && !$svc.find('option').filter(function () { return this.value === absence; }).length) {
        $svc.append($('<option>').val(absence).text(absence));
      }
      $svc.val(absence);
      $toggle.filter(':checked').prop('checked', false).trigger('change');
      $range.val(Math.min(CFG.absenceHours, CFG.maxRowHours)).prop('disabled', true);
      paintRange($range);
      lockField($hours.add($desc).add($svc), true);
      $toggle.prop('disabled', true).data('tbAutoRO', true);
      $r1.addClass('tb-row-absence').data('tbAbsence', absence);
      rows().not($r1).hide();
      $('.tb-lines .cf-collection-append').hide();
      $hours.add($desc).trigger('change');
    } else if ($r1.data('tbAbsence')) {
      var prev = $r1.data('tbAbsence');
      if ($desc.val() === prev) { $desc.val(''); }
      if ($svc.val() === prev) { $svc.val(''); }
      $hours.val('');
      lockField($hours.add($desc).add($svc), false);
      if ($toggle.data('tbAutoRO')) { $toggle.prop('disabled', false).removeData('tbAutoRO'); }
      $range.prop('disabled', false).val(0);
      paintRange($range);
      $r1.removeClass('tb-row-absence').removeData('tbAbsence');
      rows().show();
      $('.tb-lines .cf-collection-append').show();
      $hours.add($desc).trigger('change');
    }

    calcAll();
    if (absence && CFG.autoSubmit) {
      setTimeout(function () { $('.Submit, input[type=submit]').first().trigger('click'); }, 300);
    }
  }

  function initRows() {
    rows().each(function () { ensureRowUi($(this)); });
    var ab = absenceType(radioVal('tb-atwork'));
    var $r1 = rows().first();
    if (ab && $r1.length && $r1.data('tbAbsence') !== ab) { applyAbsence(); return; }
    calcAll();
  }

  /* ---------------------------------------------------------------------------------
     4. ROW MATHS
     --------------------------------------------------------------------------------- */
  function calcRow($row) {
    var hours = r2(Math.min(Math.max(num(val('tb-hours', $row)), 0), 24));
    var billable = inp('tb-toggle', $row).filter(':checked').length > 0;
    var rate = r2(Math.max(num(val('tb-servicerate', $row)), 0));
    var value = r2(hours * rate);

    setVal('tb-billhrs',  billable ? f2(hours) : '0.00', $row);
    setVal('tb-nbillhrs', billable ? '0.00' : f2(hours), $row);
    setVal('tb-billval',  billable ? f2(value) : '0.00', $row);
    setVal('tb-nbillval', billable ? '0.00' : f2(value), $row);

    $row.toggleClass('tb-row-b', billable).toggleClass('tb-row-nb', !billable);
    var $st = $row.find('.tb-toggle-state'), st = billable ? 'Billable' : 'Non-billable';
    if ($st.length && $st.text() !== st) { $st.text(st); }

    var act = val('tb-active', $row).toLowerCase();
    $row.toggleClass('tb-row-inactive', /^(no|n|0|false|inactive|in-active|not active)$/.test(act));
    return { hours: hours, billable: billable, rate: rate, value: value };
  }

  /* ---------------------------------------------------------------------------------
     5 + 6. TOTALS, SUMMARY, LINES JSON
     --------------------------------------------------------------------------------- */
  function calcAll() {
    var status = radioVal('tb-atwork') || 'Yes';
    var absence = absenceType(status);
    var atWork = status === 'Yes';
    var tb = 0, tnb = 0, vb = 0, vnb = 0, lines = [], n = 0;

    if (absence) {
      var $r1 = rows().first();
      n = 1;
      tnb = r2(CFG.absenceHours);
      if ($r1.length) {
        setVal('tb-billhrs', '0.00', $r1);
        setVal('tb-nbillhrs', f2(tnb), $r1);
        setVal('tb-billval', '0.00', $r1);
        setVal('tb-nbillval', '0.00', $r1);
      }
      lines.push({
        LineNumber: 1,
        Customer: $r1.length ? val('tb-customer', $r1) : '',
        CustomerCode: $r1.length ? val('tb-custcode', $r1) : '',
        CustomerActive: '',
        InternalExternal: 'Internal',
        ContractSLAHours: '',
        Service: absence,
        ServiceRate: 0,
        IsBillable: '0',
        Hours: tnb,
        Description: absence
      });
    } else if (atWork) {
      rows().each(function () {
        var $r = $(this);
        var c = calcRow($r);
        var customer = val('tb-customer', $r);
        if (c.hours <= 0 && !customer) { return; }
        n++;
        if (c.billable) { tb += c.hours; vb += c.value; } else { tnb += c.hours; vnb += c.value; }
        lines.push({
          LineNumber: n,
          Customer: customer,
          CustomerCode: val('tb-custcode', $r),
          CustomerActive: val('tb-active', $r),
          InternalExternal: val('tb-inex', $r),
          ContractSLAHours: val('tb-slahrs', $r) === '' ? '' : r2(val('tb-slahrs', $r)),
          Service: val('tb-service', $r),
          ServiceRate: c.rate,
          IsBillable: c.billable ? '1' : '0',
          Hours: c.hours,
          Description: val('tb-desc', $r)
        });
      });
    }

    setNumber2('tb-total-billable', tb);
    setNumber2('tb-total-nonbillable', tnb);
    setNumber2('tb-total-hours', tb + tnb);
    setNumber2('tb-total-billval', vb);
    setNumber2('tb-total-nbillval', vnb);
    setVal('tb-linecount', String(n));
    setVal('tb-linesjson', JSON.stringify(lines));

    renderSummary(atWork, status, r2(tb), r2(tnb), n, absence);
  }

  function renderSummary(atWork, status, tb, tnb, n, absence) {
    var $s = $('#tbSummary');
    if (!$s.length) { return; }
    if (absence) {
      $s.html('<div class="tb-alert tb-alert--info"><strong>' + esc(absence) + '</strong> &ndash; ' +
        hm(tnb) + ' non-billable booked automatically. Description: ' + esc(absence) + '.</div>');
      return;
    }
    if (!atWork) {
      $s.html('<div class="tb-alert tb-alert--info">Status: <strong>' + esc(status) +
        '</strong> &ndash; no work lines are required for this day.</div>');
      return;
    }
    var total = r2(tb + tnb);
    var pct = Math.min((total / 12) * 100, 100);
    var mark = (CFG.targetHours / 12) * 100;
    var barCls = total > CFG.targetHours ? 'tb-alert' : (total === CFG.targetHours ? 'tb-ok' : '');
    var msg;
    if (total > CFG.targetHours) {
      msg = '<div class="tb-alert tb-alert--alert">NB: hours exceed ' + CFG.targetHours +
        ' working hours! (' + hm(total) + ' booked)</div>';
    } else if (total === CFG.targetHours) {
      msg = '<div class="tb-alert tb-alert--ok">Full day booked (' + hm(total) + ').</div>';
    } else {
      msg = '<div class="tb-alert tb-alert--info">' + hm(CFG.targetHours - total) +
        ' remaining to reach ' + CFG.targetHours + ':00.</div>';
    }
    $s.html(
      '<div class="tb-sum-grid">' +
      '<div class="tb-sum-tile tb-sum-bill"><span>Billable</span><strong>' + hm(tb) + '</strong><em>' + f2(tb) + ' h</em></div>' +
      '<div class="tb-sum-tile tb-sum-nbill"><span>Non-billable</span><strong>' + hm(tnb) + '</strong><em>' + f2(tnb) + ' h</em></div>' +
      '<div class="tb-sum-tile"><span>Total</span><strong>' + hm(total) + '</strong><em>' + f2(total) + ' h</em></div>' +
      '<div class="tb-sum-tile"><span>Work lines</span><strong>' + n + '</strong><em>captured</em></div>' +
      '</div>' +
      '<div class="tb-progress">' +
      '<div class="tb-progress-bar ' + barCls + '" style="width:' + pct + '%"></div>' +
      '<span class="tb-progress-mark" style="left:' + mark + '%"></span>' +
      '</div>' + msg
    );
  }

  /* ---------------------------------------------------------------------------------
     7. LAST TIME BOOKING CARD (#tbLastCard)
     --------------------------------------------------------------------------------- */
  var $last = $('#tbLastCard');
  var LAST_ICON = $last.find('.tb-card-icon').html() || '';
  var COL = { ok: '#00B176', warn: '#F5B400', alert: '#F06400', grey: '#8A94A6' };

  function lastDate() {
    return parseISO(val('tb-last-date')) || parseISO(val('tb-last-submitted'));
  }

  function renderCard(force) {
    if (!$last.length) { return; }
    var d = lastDate();

    if (!d) {
      if (!force) { return; }  // wait for the lookup; fallback timers call with force=true
      $last.css('border-top-color', COL.grey).html(
        cardHead('No time booking found', 'Start by booking your first working day below.', 'grey', 'New'));
      return;
    }

    var t = today();
    var missed = workdaysBetween(d, t);
    var level = missed === 0 ? 'ok' : (missed < CFG.alertDays ? 'warn' : 'alert');
    var chip = missed === 0 ? 'Up to date' : missed + ' working day' + (missed === 1 ? '' : 's') + ' behind';
    var next = nextWorkday(d);
    var status = val('tb-last-status') || 'Yes';
    var ref = val('tb-last-ref');

    var sub = 'Last booked ' + fmtNice(d) + (status && status !== 'Yes' ? ' (' + status + ')' : '') +
              (ref ? ' &middot; ref ' + esc(ref) : '');

    var tiles =
      '<div class="tb-tnb-stats">' +
      tile(hm(num(val('tb-last-total'))), 'Total hours', '#6E3CBE') +
      tile(hm(num(val('tb-last-billable'))), 'Billable', '#00B176') +
      tile(hm(num(val('tb-last-nonbillable'))), 'Non-billable', '#F5B400') +
      tile(hm(num(val('tb-last-monthhours'))), 'This month', '#282828') +
      '</div>';

    var action = (next < t)
      ? '<div class="tb-tnb-foot"><span>Next day to book: <strong>' + fmtNice(next) + '</strong></span>' +
        '<span><button type="button" class="tb-tnb-tab tb-last-book" data-date="' + fmtISO(next) + '" aria-pressed="true">Book ' +
        fmtNice(next) + '</button></span></div>'
      : '';

    $last.css('border-top-color', COL[level]).html(cardHead('Your last time booking', sub, level, chip, true) + tiles + action);
  }

  function cardHead(title, sub, level, chip, subIsHtml) {
    var chipCls = level === 'grey' ? 'tb-chip--grey' : 'tb-chip--' + level;
    return '<div class="tb-card-head"><div class="tb-card-icon">' + LAST_ICON + '</div>' +
      '<div><div class="tb-card-title">' + esc(title) + '</div><div class="tb-card-sub">' +
      (subIsHtml ? sub : esc(sub)) + '</div></div>' +
      '<span class="tb-chip ' + chipCls + '">' + esc(chip) + '</span></div>';
  }
  function tile(v, l, c) {
    return '<div class="tb-tnb-stat" style="--c:' + c + ';cursor:default"><b>' + esc(v) + '</b><span>' + esc(l) + '</span></div>';
  }

  /* ---------------------------------------------------------------------------------
     8. WORK DATE GUARD
     --------------------------------------------------------------------------------- */
  function workDateInput() { return txt('tb-workdate').first(); }

  function missingDates() {
    var s = $.trim($('.tb-tnb-list').find('input, textarea').first().val() || ''), map = {};
    $.each(s.split(';'), function (i, p) { var d = $.trim(p.split('|')[0] || ''); if (d) { map[d] = 1; } });
    return map;
  }

  function dateMsg(text, kind) {
    var $w = workDateInput();
    if (!$w.length) { return; }
    var $host = $w.closest('.cf-field').length ? $w.closest('.cf-field') : $w.parent();
    var $m = $host.find('.tb-date-msg');
    if (!text) { $m.remove(); return; }
    if (!$m.length) { $m = $('<div class="tb-date-msg" role="status"></div>').appendTo($host); }
    var c = kind === 'alert' ? '#B54A00' : (kind === 'warn' ? '#8A6500' : '#00754F');
    var bg = kind === 'alert' ? '#FDEBDD' : (kind === 'warn' ? '#FEF5D9' : '#DDF6EC');
    $m.attr('style', 'margin-top:4px;padding:4px 8px;border-radius:6px;font-size:12px;font-weight:600;color:' + c + ';background:' + bg)
      .text(text);
  }

  /* returns false when the date must block submit */
  function checkWorkDate() {
    var $w = workDateInput();
    if (!$w.length) { return true; }
    var d = parseISO($w.val());
    if (!d) { dateMsg('', ''); return true; }
    var t = today();

    if (d > t) { dateMsg('Future dates cannot be booked. Choose today or an earlier day.', 'alert'); return false; }
    if (!isWeekday(d)) { dateMsg(fmtNice(d) + ' is a weekend day - check the date.', 'warn'); return true; }

    var iso = fmtISO(d), miss = missingDates(), hasList = !$.isEmptyObject(miss), ld = lastDate();
    var booked = hasList ? (!miss[iso] && ld && d <= ld) : (ld && fmtISO(ld) === iso);
    if (booked) { dateMsg(fmtNice(d) + ' already has a booking - this will add another booking for the day.', 'warn'); return true; }
    if (miss[iso]) { dateMsg(fmtNice(d) + ' has no time booked yet.', 'ok'); return true; }
    dateMsg('', '');
    return true;
  }

  /* ---------------------------------------------------------------------------------
     EVENTS
     --------------------------------------------------------------------------------- */
  $(document).on('change', '.tb-pills input[type=radio]', function () { paintPills(); applyAbsence(); });

  $(document).on('change', '.tb-lines .tb-toggle input', function () { calcAll(); });

  $(document).on('input change', HOURS_SEL, function () {
    var $row = $(this).closest(ROW_SEL);
    var $rng = $row.find('.tb-range');
    var v = Math.min(Math.max(num(this.value), 0), CFG.maxRowHours);
    if ($rng.length && num($rng.val()) !== v) { $rng.val(v); }
    paintRange($rng);
    calcAll();
  });

  $(document).on('input change', '.tb-lines .tb-range', function () {
    var $rng = $(this), $h = hoursFor($rng);
    if (!$h.length || $h.data('tbAutoRO')) { return; }
    var v = f2($rng.val());
    if ($h.val() !== v) { $h.val(v).attr('value', v).trigger('change'); }
    paintRange($rng);
  });

  $(document).on('change', '.tb-lines .tb-customer input, .tb-lines .tb-customer select, ' +
    '.tb-lines .tb-servicerate input, .tb-lines .tb-service input, .tb-lines .tb-service select, ' +
    '.tb-lines .tb-desc input, .tb-lines .tb-desc textarea', function () { calcAll(); });

  $(document).on('click', '.tb-lines .cf-collection-append', function () {
    setTimeout(initRows, 60);
    setTimeout(initRows, 400);
  });
  $(document).on('click', '.tb-lines .cf-collection-delete', function () { setTimeout(calcAll, 60); });

  $(document).on('change blur', '.tb-workdate input', function () { checkWorkDate(); });

  /* Last card "Book <date>" button */
  $(document).on('click', '.tb-last-book', function () {
    var $w = workDateInput();
    if (!$w.length) { return; }
    $w.val($(this).attr('data-date')).trigger('change');
    var pos = $w.closest('li, .form-q').offset();
    if (pos) { $('html, body').animate({ scrollTop: Math.max(0, pos.top - 90) }, 250); }
  });

  /* Lookups finished (rates, SLA, last booking, time not booked) */
  var lkTimer = null;
  $(document).on('lookupcomplete', function () {
    clearTimeout(lkTimer);
    lkTimer = setTimeout(function () {
      normalizeLookupNumbers();
      initRows();
      renderCard(false);
      checkWorkDate();
    }, 200);
  });

  /* Submit: final 2-decimal sweep + date check */
  $(document).on('click', '.Submit, input[type=submit].action-btn', function (e) {
    calcAll();
    normalizeDecimalFields();
    if (!checkWorkDate()) {
      e.preventDefault();
      e.stopImmediatePropagation();
      var $w = workDateInput();
      if ($w.length) { $('html, body').animate({ scrollTop: Math.max(0, $w.offset().top - 90) }, 200); }
      return false;
    }
  });

  /* ---------------------------------------------------------------------------------
     START
     --------------------------------------------------------------------------------- */
  paintPills();
  initRows();
  setTimeout(initRows, 300);
  setTimeout(initRows, 1200);
  setTimeout(function () { renderCard(false); }, 1500);
  setTimeout(function () { renderCard(true); checkWorkDate(); }, 4000);   // never stay on "Loading"

  window.tbRenderLastCard = function () { renderCard(true); };
});


/* =====================================================================================
   TB - TIME NOT BOOKED CARD  |  JavaScript add-on v1.2   (separate block - keep it here)
   Hidden fields (class tb-hide + class below), filled by lookup L-TNB from
   dbo.TB_vw_007_TimeNotBookedSummary WHERE UserName = UserName field:
     tb-tnb-total   MissingTotal        tb-tnb-oldest   OldestMissing
     tb-tnb-month   MissingThisMonth    tb-tnb-latest   LatestMissing
     tb-tnb-30      MissingLast30       tb-tnb-list     MissingList   (Multi Line, 4000 chars)
     tb-tnb-nobook  MissingNoBooking    tb-tnb-checked  LastCheckedOn
     tb-tnb-zero    MissingZeroHours
   ===================================================================================== */
$(document).ready(function () {
  'use strict';

  var CFG = {
    WORKDATE:   '.tb-workdate input',
    SHOW_FIRST: 40,
    ALERT_AT:   5
  };

  var $card = $('#tbTnbCard');
  if (!$card.length) { return; }

  var ICON = $card.find('.tb-card-icon').html() || '';
  var state = { tab: 'nobook', showAll: false, selected: '' };
  var debounce = null, drawn = false;

  var MON = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  var MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
  var DAYS = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];

  function fv(cls) {
    var $i = $('.' + cls).find('input, textarea').first();
    return $.trim($i.length ? ($i.val() || '') : '');
  }
  function n(cls) { var x = parseInt(fv(cls), 10); return isFinite(x) && x > 0 ? x : 0; }
  function esc(s) {
    return String(s == null ? '' : s).replace(/[&<>"']/g, function (c) {
      return { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c];
    });
  }
  function parts(iso)  { return /^(\d{4})-(\d{2})-(\d{2})/.exec(iso || ''); }
  function nice(iso)   { var m = parts(iso); return m ? (+m[3]) + ' ' + MON[+m[2] - 1] + ' ' + m[1] : (iso || ''); }
  function shortD(iso) { var m = parts(iso); return m ? (+m[3]) + ' ' + MON[+m[2] - 1] : iso; }
  function dayName(iso){ var m = parts(iso); return m ? DAYS[new Date(+m[1], +m[2] - 1, +m[3]).getDay()] : ''; }
  function isoOf(d)    { return d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) + '-' + ('0' + d.getDate()).slice(-2); }
  function thisMonth(iso) { return iso.indexOf(isoOf(new Date()).slice(0, 7)) === 0; }
  function last30From() { var d = new Date(); d.setDate(d.getDate() - 30); return isoOf(d); }

  function parseList(s) {
    if (!s) { return []; }
    var seen = {};
    return s.split(';').map(function (p) {
      var a = p.split('|'), d = $.trim(a[0] || '');
      if (!/^\d{4}-\d{2}-\d{2}$/.test(d) || seen[d]) { return null; }
      seen[d] = 1;
      var code = $.trim(a[a.length - 1] || 'N');
      var zero = code === 'Z' || /0 hours/i.test(code);
      return { date: d, day: dayName(d), zero: zero };
    }).filter(Boolean).sort(function (x, y) { return x.date < y.date ? 1 : -1; });
  }

  function filterList(list) {
    return list.filter(function (x) {
      switch (state.tab) {
        case 'month':  return thisMonth(x.date);
        case 'last30': return x.date >= last30From();
        case 'nobook': return !x.zero;
        case 'zero':   return x.zero;
        default:       return true;
      }
    });
  }

  function setWorkDate(iso) {
    var $w = $(CFG.WORKDATE).first();
    if (!$w.length) { window.alert('Work Date field not found - check CFG.WORKDATE in the Time Not Booked script.'); return; }
    var m = parts(iso), v = iso;
    var fmt = $w.attr('data-date-format') || $w.attr('placeholder') || '';
    if (m && /^d/i.test(fmt)) { v = m[3] + '/' + m[2] + '/' + m[1]; }
    else if (m && /^m/i.test(fmt)) { v = m[2] + '/' + m[3] + '/' + m[1]; }
    $w.val(v).trigger('change').trigger('blur');
    state.selected = iso;
    var pos = $w.closest('li, .form-q').offset();
    if (pos) { $('html, body').animate({ scrollTop: Math.max(0, pos.top - 90) }, 250); }
    render();
  }

  function render() {
    var total = n('tb-tnb-total'), list = parseList(fv('tb-tnb-list'));
    var checked = fv('tb-tnb-checked');
    if (!total) { total = list.length; }

    $card.removeClass('tb-tnb--ok tb-tnb--warn tb-tnb--alert');

    if (!total) {
      $card.addClass('tb-tnb--ok').html(
        head('All weekdays booked', 'No missing time on working days (weekends and public holidays excluded).', 'ok', 'Up to date') +
        '<div class="tb-tnb-okmsg">Well done - every working day has time logged.</div>' +
        '<div class="tb-tnb-foot"><span></span><span>Weekends &amp; public holidays excluded' +
        (checked ? ' &middot; checked ' + esc(checked) : '') + '</span></div>');
      return;
    }

    var level = total >= CFG.ALERT_AT ? 'alert' : 'warn';
    $card.addClass('tb-tnb--' + level);

    var cnt = {
      all:    list.length,
      month:  list.filter(function (x) { return thisMonth(x.date); }).length,
      last30: list.filter(function (x) { return x.date >= last30From(); }).length,
      nobook: list.filter(function (x) { return !x.zero; }).length,
      zero:   list.filter(function (x) { return x.zero; }).length
    };
    var tMonth = list.length ? cnt.month  : n('tb-tnb-month');
    var t30    = list.length ? cnt.last30 : n('tb-tnb-30');
    var tZero  = list.length ? cnt.zero   : n('tb-tnb-zero');

    var shown = filterList(list);
    var limit = state.showAll ? shown.length : Math.min(shown.length, CFG.SHOW_FIRST);

    var html = '', curMonth = '';
    shown.slice(0, limit).forEach(function (x) {
      var mk = x.date.slice(0, 7);
      if (mk !== curMonth) {
        curMonth = mk;
        var c = shown.filter(function (y) { return y.date.indexOf(mk) === 0; }).length;
        html += '<div class="tb-tnb-month">' + MONTHS[+mk.slice(5, 7) - 1] + ' ' + mk.slice(0, 4) +
                '<span>' + c + ' day' + (c === 1 ? '' : 's') + '</span></div>';
      }
      html += '<button type="button" class="tb-tnb-day' + (x.zero ? ' is-zero' : '') + (x.date === state.selected ? ' is-sel' : '') +
        '" data-date="' + esc(x.date) + '" title="Click to book time for ' + esc(x.day + ' ' + nice(x.date)) + '">' +
        '<span class="d">' + esc(shortD(x.date)) + '</span><span class="w">' + esc(x.day) + '</span>' +
        '<span class="r">' + (x.zero ? '0 hours booked' : 'Not booked') + '</span></button>';
    });

    var empty = list.length
      ? 'No days for this filter - choose another filter.'
      : total + ' days are missing but the date list is empty. Check that lookup L-TNB fills MissingList into the ' +
        'tb-tnb-list field, and that the field is Multi Line (or max length 4000).';

    var oldest = fv('tb-tnb-oldest') || (list.length ? list[list.length - 1].date : '');
    var sub = total + ' working day' + (total === 1 ? '' : 's') + ' without time' +
              (oldest ? ' - oldest ' + nice(oldest) : '') + '. Click a date to book it.';

    $card.html(
      head('Time not booked', sub, level, total + ' day' + (total === 1 ? '' : 's')) +
      '<div class="tb-tnb-stats">' +
        stat(total,  'Total missing',   '#F06400', 'all') +
        stat(tMonth, 'This month',      '#6E3CBE', 'month') +
        stat(t30,    'Last 30 days',    '#282828', 'last30') +
        stat(tZero,  '0-hour bookings', '#F5B400', 'zero') +
      '</div>' +
      '<div class="tb-tnb-tabs" role="group" aria-label="Filter missing days">' +
        tab('all',    'All (' + cnt.all + ')') +
        tab('month',  'This month (' + cnt.month + ')') +
        tab('nobook', 'Not booked (' + cnt.nobook + ')') +
        tab('zero',   '0 hours (' + cnt.zero + ')') +
      '</div>' +
      (html ? '<div class="tb-tnb-days">' + html + '</div>' : '<div class="tb-tnb-empty">' + esc(empty) + '</div>') +
      '<div class="tb-tnb-foot"><span><i style="background:#F06400"></i>Not booked<i style="background:#F5B400"></i>0 hours booked' +
        (total > list.length && list.length ? ' &middot; list shows the latest ' + list.length + ' days' : '') + '</span><span>' +
        (shown.length > CFG.SHOW_FIRST ? '<button type="button" class="tb-tnb-more">' +
          (state.showAll ? 'Show less' : 'Show all ' + shown.length) + '</button> &middot; ' : '') +
        'Weekends &amp; public holidays excluded' + (checked ? ' &middot; checked ' + esc(checked) : '') + '</span></div>');
  }
  function head(title, sub, level, chip) {
    return '<div class="tb-card-head"><div class="tb-card-icon">' + ICON + '</div>' +
      '<div><div class="tb-card-title">' + esc(title) + '</div><div class="tb-card-sub">' + esc(sub) + '</div></div>' +
      '<span class="tb-chip tb-chip--' + level + '">' + esc(chip) + '</span></div>';
  }
  function stat(v, l, c, t) {
    return '<button type="button" class="tb-tnb-stat' + (state.tab === t ? ' is-on' : '') + '" data-tab="' + t +
           '" style="--c:' + c + '" title="Show these dates"><b>' + v + '</b><span>' + esc(l) + '</span></button>';
  }
  function tab(k, l) {
    return '<button type="button" class="tb-tnb-tab" data-tab="' + k + '" aria-pressed="' + (state.tab === k) + '">' + esc(l) + '</button>';
  }

  $card.on('click', '.tb-tnb-day', function () { setWorkDate($(this).attr('data-date')); });
  $card.on('click', '.tb-tnb-tab, .tb-tnb-stat', function () { state.tab = $(this).attr('data-tab'); state.showAll = false; render(); });
  $card.on('click', '.tb-tnb-more', function () { state.showAll = !state.showAll; render(); });

  function schedule() { clearTimeout(debounce); debounce = setTimeout(function () { drawn = true; render(); }, 250); }
  $(document).on('lookupcomplete', schedule);
  $(document).on('change', '.tb-tnb-list input, .tb-tnb-list textarea, .tb-tnb-total input', schedule);
  setTimeout(function () { if (!drawn) { schedule(); } }, 1500);
  setTimeout(function () { if (!drawn) { schedule(); } }, 4000);

  window.tbTnbRender = render;
});
