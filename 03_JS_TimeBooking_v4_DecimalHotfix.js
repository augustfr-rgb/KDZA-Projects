/* =====================================================================================
   CSSD SOLUTIONS TIME BOOKING  -  CLASSIC DESIGNER JAVASCRIPT v4 - DECIMAL HOTFIX
   Paste in: Forms > [form] > CSS and JavaScript > JavaScript   (Classic designer, jQuery)

   WHAT THIS SCRIPT DOES
     1. Pill selector for "I was at work" (tb-pills)
     2. Billable toggle slider per collection row (tb-toggle) + state badge
     3. Hours RANGE SLIDER injected under every Hours field (tb-hours), synced both ways
     4. Row maths -> hidden BillableHours / NonBillableHours / BillableValue / NonBillableValue
     5. Daily totals -> hidden totals + Daily Summary card (#tbSummary) + "> 8 hours" warning
     6. LinesJson    -> hidden multi-line field, sent to SQL in ONE workflow call
     7. LAST TIME BOOKING CARD (#tbLastCard) from the TB_vw_001_LastBooking lookup
     8. Work Date guard: blocks future dates, warns when the date is already booked

   RULE: every field this script WRITES to must NOT be read-only in the designer.
         Hide it with CSS class tb-hide instead (values are then still saved).
   ===================================================================================== */
$(document).ready(function () {
    'use strict';

    var CFG = {
        targetHours : 8,      // working day
        maxRowHours : 12,     // slider max per row
        step        : 0.25,   // 15 minutes
        alertDays   : 3       // working days missed before the card turns red
    };

    /* ---------------------------------------------------------------------------------
       HELPERS
       --------------------------------------------------------------------------------- */
    function inp(cls, $ctx) {
        var sel = '.' + cls + ' input, .' + cls + ' select, .' + cls + ' textarea';
        return $ctx ? $ctx.find(sel) : $(sel);
    }
    function txt(cls, $ctx) {
        return inp(cls, $ctx).not('[type=checkbox],[type=radio],.tb-range');
    }
    function val(cls, $ctx) {
        return $.trim(txt(cls, $ctx).first().val() || '');
    }
    function setVal(cls, v, $ctx) {
        txt(cls, $ctx).first().val(v);
    }
    function radioVal(cls) {
        return inp(cls).filter(':checked').val() || '';
    }
    function num(v) {
        if (v === null || v === undefined) { return 0; }
        var s = String(v).replace(/[^0-9,.\-]/g, '');
        if (s.indexOf(',') > -1 && s.indexOf('.') > -1) { s = s.replace(/,/g, ''); }
        else { s = s.replace(',', '.'); }
        var n = parseFloat(s);
        return isNaN(n) ? 0 : n;
    }
    function r2(n) {
        n = num(n);
        return Math.round((n + Number.EPSILON) * 100) / 100;
    }
    function f2(n) {
        var x = r2(n);
        if (!isFinite(x)) { x = 0; }
        return x.toFixed(2);
    }
    function setNumber2(cls, n, $ctx) {
        var $f = txt(cls, $ctx).first();
        if (!$f.length) { return; }

        var rounded = r2(n);
        if (!isFinite(rounded)) { rounded = 0; }

        /* Laserfiche accepts plain zero for any decimal precision. Non-zero
           values are stored with no more than two decimal places. Do not
           trigger change here because calcAll is itself bound to change. */
        var clean = rounded === 0 ? '0' : String(rounded);
        $f.each(function () {
            this.value = clean;
            this.setAttribute('value', clean);
        });
    }
    function normalizeDecimalFields() {
        setNumber2('tb-total-billable', num(val('tb-total-billable')));
        setNumber2('tb-total-nonbillable', num(val('tb-total-nonbillable')));
        setNumber2('tb-total-hours', num(val('tb-total-hours')));
        setNumber2('tb-total-billval', num(val('tb-total-billval')));
        setNumber2('tb-total-nbillval', num(val('tb-total-nbillval')));
        rows().each(function () {
            var $r = $(this);
            setNumber2('tb-hours', num(val('tb-hours', $r)), $r);
            setNumber2('tb-billhrs', num(val('tb-billhrs', $r)), $r);
            setNumber2('tb-nbillhrs', num(val('tb-nbillhrs', $r)), $r);
            setNumber2('tb-billval', num(val('tb-billval', $r)), $r);
            setNumber2('tb-nbillval', num(val('tb-nbillval', $r)), $r);
        });
    }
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
    function parseISO(s) {
        var m = /^(\d{4})-(\d{1,2})-(\d{1,2})/.exec($.trim(s || '').replace(/\//g, '-'));
        return m ? new Date(+m[1], +m[2] - 1, +m[3]) : null;
    }
    function today() { var d = new Date(); d.setHours(0, 0, 0, 0); return d; }
    function isWeekday(d) { var w = d.getDay(); return w !== 0 && w !== 6; }
    function addDays(d, n) { var x = new Date(d); x.setDate(x.getDate() + n); return x; }
    function nextWorkday(d) { var x = addDays(d, 1); while (!isWeekday(x)) { x = addDays(x, 1); } return x; }
    function fmtISO(d) { return d.getFullYear() + '-' + ('0' + (d.getMonth() + 1)).slice(-2) + '-' + ('0' + d.getDate()).slice(-2); }
    function fmtNice(d) { return DAYS[d.getDay()] + ' ' + ('0' + d.getDate()).slice(-2) + ' ' + MONS[d.getMonth()] + ' ' + d.getFullYear(); }
    /* Weekdays strictly after "from" and strictly before "to" */
    function workdaysBetween(from, to) {
        var c = 0, d = addDays(from, 1), guard = 0;
        while (d < to && guard < 400) { if (isWeekday(d)) { c++; } d = addDays(d, 1); guard++; }
        return c;
    }

    /* Collection rows (Classic renders each row as .rpx) */
    function rows() {
        var $r = $('.tb-lines .rpx');
        if (!$r.length) { $r = $('.tb-lines .cf-collection > div'); }
        return $r;
    }

    /* ---------------------------------------------------------------------------------
       1. PILL SELECTOR  ("I was at work")
       --------------------------------------------------------------------------------- */
    function paintPills() {
        $('.tb-pills input[type=radio]').each(function () {
            $(this).parent().toggleClass('tb-active', this.checked);
        });
    }

    /* ---------------------------------------------------------------------------------
       2 + 3. ROW UI  (toggle state badge + hours range slider)
       --------------------------------------------------------------------------------- */
    function paintRange($rng) {
        var pct = (num($rng.val()) / CFG.maxRowHours) * 100;
        $rng[0].style.setProperty('--tb-fill', Math.min(pct, 100) + '%');
        var $out = $rng.siblings('.tb-range-out'), t = hm(num($rng.val()));
        if ($out.text() !== t) { $out.text(t); }   // guard: avoids MutationObserver loops
    }

    function ensureRowUi($row) {
        /* Toggle badge */
        var $tgField = $row.find('.tb-toggle .cf-field').first();
        if ($tgField.length && !$tgField.find('.tb-toggle-state').length) {
            $tgField.append('<span class="tb-toggle-state">Billable</span>');
        }

        /* Hours slider - remove cloned (unbound) copies from a newly added row first */
        var $h = txt('tb-hours', $row).first();
        if (!$h.length) { return; }
        $row.find('.tb-range-wrap').filter(function () { return !$(this).data('tbBound'); }).remove();
        if ($h.data('tbSlider')) { return; }

        var $wrap = $('<div class="tb-range-wrap">' +
                        '<input type="range" class="tb-range" min="0" max="' + CFG.maxRowHours + '" step="' + CFG.step + '">' +
                        '<span class="tb-range-out">0:00</span>' +
                      '</div>');
        $wrap.data('tbBound', true);
        $h.data('tbSlider', true).after($wrap);

        var $rng = $wrap.find('.tb-range');
        $rng.val(num($h.val()));
        paintRange($rng);

        if ($h.is('[readonly],[disabled]')) { $rng.prop('disabled', true); }

        $rng.on('input change', function () {
            $h.val(f2(num(this.value)));
            paintRange($rng);
            $h.trigger('change');
        });
        $h.on('change keyup', function () {
            var v = Math.min(Math.max(num($h.val()), 0), CFG.maxRowHours);
            $rng.val(v);
            paintRange($rng);
        });
    }

    function initRows() {
        rows().each(function () { ensureRowUi($(this)); });
        calcAll();
    }

    /* ---------------------------------------------------------------------------------
       4. ROW MATHS
       --------------------------------------------------------------------------------- */
    function calcRow($row) {
        var hours    = Math.min(Math.max(num(val('tb-hours', $row)), 0), 24);
        var billable = inp('tb-toggle', $row).filter(':checked').length > 0;
        var rate     = num(val('tb-servicerate', $row));

        setVal('tb-billhrs',  billable ? f2(hours) : '0.00', $row);
        setVal('tb-nbillhrs', billable ? '0.00' : f2(hours), $row);
        setVal('tb-billval',  billable ? f2(hours * rate) : '0.00', $row);
        setVal('tb-nbillval', billable ? '0.00' : f2(hours * rate), $row);

        $row.toggleClass('tb-row-b', billable).toggleClass('tb-row-nb', !billable);
        var $st = $row.find('.tb-toggle-state'), st = billable ? 'Billable' : 'Non-billable';
        if ($st.length && $st.text() !== st) { $st.text(st); }   // guard: avoids MutationObserver loops


        return { hours: hours, billable: billable, rate: rate };
    }

    /* ---------------------------------------------------------------------------------
       5 + 6. TOTALS, SUMMARY CARD, LINES JSON
       --------------------------------------------------------------------------------- */
    function calcAll() {
        var status = radioVal('tb-atwork') || 'Yes';
        var atWork = status === 'Yes';
        var tb = 0, tnb = 0, vb = 0, vnb = 0, lines = [], n = 0;

        if (atWork) {
            rows().each(function () {
                var $r = $(this);
                var c  = calcRow($r);
                var customer = val('tb-customer', $r);
                if (c.hours <= 0 && !customer) { return; }
                n++;
                if (c.billable) { tb += c.hours; vb += c.hours * c.rate; }
                else            { tnb += c.hours; vnb += c.hours * c.rate; }
                lines.push({
                    LineNumber       : n,
                    Customer         : customer,
                    CustomerCode     : val('tb-custcode', $r),
                    InternalExternal : val('tb-inex', $r),
                    ContractSLAHours : val('tb-slahrs', $r),
                    Service          : val('tb-service', $r),
                    ServiceRate      : r2(c.rate),
                    IsBillable       : c.billable ? '1' : '0',
                    Hours            : r2(c.hours),
                    Description      : val('tb-desc', $r)
                });
            });
        }

        setNumber2('tb-total-billable', tb);
        setNumber2('tb-total-nonbillable', tnb);
        setNumber2('tb-total-hours', tb + tnb);
        setNumber2('tb-total-billval', vb);
        setNumber2('tb-total-nbillval', vnb);
        setVal('tb-linecount',         String(n));
        setVal('tb-linesjson',         JSON.stringify(lines));

        renderSummary(atWork, status, tb, tnb, n);
    }

    function renderSummary(atWork, status, tb, tnb, n) {
        var $s = $('#tbSummary');
        if (!$s.length) { return; }

        if (!atWork) {
            $s.html('<div class="tb-alert tb-alert--info">Status: <strong>' + esc(status) +
                    '</strong> &ndash; no work lines are required for this day.</div>');
            return;
        }

        var total = tb + tnb;
        var pct   = Math.min((total / 12) * 100, 100);
        var mark  = (CFG.targetHours / 12) * 100;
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
       7. LAST TIME BOOKING CARD
       --------------------------------------------------------------------------------- */
    var CLOCK = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zm0 18a8 8 0 1 1 0-16 8 8 0 0 1 0 16zm.5-13H11v6l5.2 3.2.8-1.3-4.5-2.7V7z"/></svg>';

    function renderCard() {
        var $c = $('#tbLastCard');
        if (!$c.length) { return; }

        var last      = parseISO(val('tb-last-workdate'));
        var submitted = val('tb-last-submitted');
        var ref       = val('tb-last-ref');
        var status    = val('tb-last-status');
        var source    = val('tb-last-source');
        var tot       = num(val('tb-last-total'));
        var bil       = num(val('tb-last-billable'));
        var nbil      = num(val('tb-last-nonbillable'));
        var mHours    = num(val('tb-last-monthhours'));
        var mCount    = num(val('tb-last-monthcount'));
        var t         = today();

        var mod = 'grey', chip = 'No booking found', big, sub, btn = '';

        if (!last) {
            big = 'No time booking on record';
            sub = 'This will be your first booking on the new process.';
            if (isWeekday(t)) {
                btn = '<a href="#" class="tb-btn" id="tbBookNext" data-date="' + fmtISO(t) + '">Book for today</a>';
            }
        } else {
            var calDays = Math.round((t - last) / 86400000);
            var missed  = last >= t ? 0 : workdaysBetween(last, t);
            var agoTxt  = calDays <= 0 ? 'today' : (calDays === 1 ? 'yesterday' : calDays + ' days ago');

            big = fmtNice(last);
            sub = 'Last day booked (' + agoTxt + ')' + (ref ? ' &middot; ' + esc(ref) : '');

            if (last >= t) {
                mod = 'ok';   chip = 'Booked up to today';
            } else if (missed === 0) {
                mod = 'ok';   chip = isWeekday(t) ? 'Up to date - today open' : 'Up to date';
            } else if (missed < CFG.alertDays) {
                mod = 'warn'; chip = missed + ' working day' + (missed > 1 ? 's' : '') + ' not booked';
            } else {
                mod = 'alert'; chip = missed + ' working days not booked';
            }

            var next = nextWorkday(last);
            if (next <= t) {
                btn = '<a href="#" class="tb-btn" id="tbBookNext" data-date="' + fmtISO(next) + '">Book next day: ' + fmtNice(next) + '</a>';
            }
        }

        var stats = '';
        if (last && source !== 'Legacy') {
            stats =
              '<div class="tb-card-grid">' +
                '<div class="tb-stat"><span>Status</span><strong>' + esc(status || '-') + '</strong></div>' +
                '<div class="tb-stat"><span>Total</span><strong>' + hm(tot) + '</strong></div>' +
                '<div class="tb-stat"><span>Billable</span><strong>' + hm(bil) + '</strong></div>' +
                '<div class="tb-stat"><span>Non-billable</span><strong>' + hm(nbil) + '</strong></div>' +
                '<div class="tb-stat"><span>This month</span><strong>' + hm(mHours) + ' / ' + mCount + ' day' + (mCount === 1 ? '' : 's') + '</strong></div>' +
              '</div>';
        }

        var foot = '<div class="tb-card-foot">' +
                     (submitted ? '<span>Submitted ' + esc(submitted) + '</span>' : '') +
                     (source === 'Legacy' ? '<span class="tb-chip tb-chip--grey">From previous system</span>' : '') +
                     btn +
                   '</div>';

        $c.attr('class', 'tb-card tb-card--' + mod).html(
            '<div class="tb-card-head">' +
              '<div class="tb-card-icon">' + CLOCK + '</div>' +
              '<div><div class="tb-card-title">Your last time booking</div><div class="tb-card-sub">' + sub + '</div></div>' +
              '<span class="tb-chip tb-chip--' + mod + '">' + esc(chip) + '</span>' +
            '</div>' +
            '<div class="tb-card-big">' + esc(big) + '</div>' +
            stats + foot
        );
        checkWorkDate();
    }

    /* ---------------------------------------------------------------------------------
       8. WORK DATE GUARD
       --------------------------------------------------------------------------------- */
    function setWorkDate(iso) {
        txt('tb-workdate').first().val(iso).trigger('change').trigger('blur');
        $('html, body').animate({ scrollTop: $('.tb-workdate').offset().top - 80 }, 250);
    }

    function checkWorkDate() {
        var $wd = $('.tb-workdate .cf-field').first();
        if (!$wd.length) { return; }
        var $note = $wd.find('.tb-date-note');
        if (!$note.length) { $note = $('<div class="tb-date-note"></div>').appendTo($wd); }

        var d    = parseISO(val('tb-workdate'));
        var last = parseISO(val('tb-last-workdate'));
        $note.removeClass('tb-date-note--warn tb-date-note--alert').text('');
        if (!d) { return; }

        if (d > today()) {
            txt('tb-workdate').first().val('');
            $note.addClass('tb-date-note--alert').text('Future dates are not allowed. Please select today or an earlier date.');
        } else if (last && d.getTime() === last.getTime()) {
            $note.addClass('tb-date-note--warn').text('You already submitted a booking for ' + fmtNice(d) +
                (val('tb-last-ref') ? ' (' + val('tb-last-ref') + ')' : '') + '. Submitting again adds another booking.');
        } else if (!isWeekday(d)) {
            $note.addClass('tb-date-note--warn').text('Note: ' + fmtNice(d) + ' is a weekend day.');
        }
    }

    /* ---------------------------------------------------------------------------------
       EVENTS
       --------------------------------------------------------------------------------- */
    $(document).on('change input', '.tb-lines .tb-hours input, .tb-lines .tb-toggle input', calcAll);
    $(document).on('change', '.tb-lines .tb-servicerate input, ' +
                             '.tb-lines .tb-customer input, .tb-lines .tb-service input, .tb-lines .tb-desc textarea', calcAll);
    $(document).on('change', '.tb-atwork input', function () { paintPills(); calcAll(); });
    $(document).on('change', '.tb-workdate input', checkWorkDate);
    $(document).on('change', '.tb-last input', renderCard);

    $(document).on('click', '#tbBookNext', function (e) {
        e.preventDefault();
        setWorkDate($(this).data('date'));
    });

    /* New / deleted collection rows */
    $(document).on('click', '.cf-collection-append', function () {
        setTimeout(initRows, 60);
        setTimeout(initRows, 400);
    });
    $(document).on('click', '.cf-collection-delete', function () { setTimeout(calcAll, 80); });

    if (window.MutationObserver && $('.tb-lines').length) {
        var tmr = null;
        new MutationObserver(function () {
            clearTimeout(tmr);
            tmr = setTimeout(initRows, 120);
        }).observe($('.tb-lines')[0], { childList: true, subtree: true });
    }

    /* Lookups (Last booking, Customer, Service) */
    $(document).on('lookupcomplete', function () {
        setTimeout(function () { renderCard(); initRows(); }, 60);
    });

    /* Always rebuild totals + JSON right before submit */
    $(document).on('mousedown click', '.Submit, input[type=submit]', function () {
        calcAll();
        normalizeDecimalFields();
    });
    $('form').on('submit', function () {
        calcAll();
        normalizeDecimalFields();
    });
    if (document.querySelector('form')) {
        document.querySelector('form').addEventListener('submit', function () {
            calcAll();
            normalizeDecimalFields();
        }, true);
    }

    /* ---------------------------------------------------------------------------------
       INIT
       --------------------------------------------------------------------------------- */
    paintPills();
    initRows();
    renderCard();
    setTimeout(renderCard, 1500);   // fallback if lookupcomplete fired before binding
    setTimeout(renderCard, 4000);
});
