/* CSSD Solutions Time Booking - q15 required-field update
   Load this after the main Classic Designer JavaScript, or paste it at the end
   of the JavaScript area. It safely reapplies the requirement after Laserfiche
   lookups and DOM re-rendering.
*/
(function ($) {
    'use strict';

    function makeQ15Required() {
        var $field = $('#q15');
        if (!$field.length) { return; }

        var $controls = $field.find('input, select, textarea').filter(function () {
            var type = String($(this).attr('type') || '').toLowerCase();
            return type !== 'hidden' && type !== 'button' && type !== 'submit' &&
                   !$(this).hasClass('tb-range');
        });

        if (!$controls.length) { return; }

        $controls.prop('required', true).attr('aria-required', 'true');
        $field.addClass('required cf-required');

        var $label = $field.find('.cf-label, .cf-label label, > label, legend').first();
        if ($label.length && !$label.find('.tb-required-marker').length) {
            $label.append('<span class="tb-required-marker" aria-hidden="true" style="color:#c62828;margin-left:4px;">*</span>');
        }
    }

    function validateQ15(e) {
        makeQ15Required();

        var $field = $('#q15');
        var $controls = $field.find('input, select, textarea').not('[type=hidden],[type=button],[type=submit],.tb-range');
        if (!$controls.length) { return true; }

        var valid;
        var $checks = $controls.filter('[type=radio],[type=checkbox]');

        if ($checks.length) {
            valid = $checks.filter(':checked').length > 0;
        } else {
            valid = false;
            $controls.each(function () {
                if ($.trim($(this).val() || '') !== '') { valid = true; return false; }
            });
        }

        $field.toggleClass('validation-failed tb-required-invalid', !valid);
        $field.find('.tb-q15-error').remove();

        if (!valid) {
            $field.find('.cf-field').first().append('<div class="tb-q15-error" role="alert" style="color:#c62828;margin-top:6px;font-weight:600;">This field is required.</div>');
            var $focus = $controls.filter(':visible:enabled').first();
            if ($focus.length) { $focus.focus(); }
            if (e) { e.preventDefault(); e.stopImmediatePropagation(); }
            return false;
        }

        return true;
    }

    $(function () {
        makeQ15Required();
        setTimeout(makeQ15Required, 300);
        setTimeout(makeQ15Required, 1200);

        $(document).on('lookupcomplete', function () {
            setTimeout(makeQ15Required, 60);
        });

        $(document).on('change input', '#q15 input, #q15 select, #q15 textarea', function () {
            validateQ15();
        });

        $(document).on('mousedown click', '.Submit, input[type=submit], button[type=submit]', function (e) {
            validateQ15(e);
        });

        $('form').on('submit.q15Required', function (e) {
            return validateQ15(e);
        });

        if (window.MutationObserver && document.body) {
            var timer;
            new MutationObserver(function () {
                clearTimeout(timer);
                timer = setTimeout(makeQ15Required, 120);
            }).observe(document.body, { childList: true, subtree: true });
        }
    });
}(jQuery));
