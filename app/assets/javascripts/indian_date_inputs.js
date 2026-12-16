// Indian date format (DD/MM/YYYY) for every <input type="date"> in the app.
//
// Native date inputs follow the browser's locale, so on US-English browsers they
// show mm/dd/yyyy and can't be changed from the page. Each one is upgraded to a
// flatpickr picker that shows/accepts DD/MM/YYYY while the real (now hidden)
// input still submits YYYY-MM-DD, so controllers and models need no changes.
//
// Upgraded inputs get data-ddmm-date, because their type changes to "hidden" —
// select them with 'input[type=date], input[data-ddmm-date]'.
(function () {
  if (typeof window.flatpickr !== 'function') return;

  var nativeValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');

  // Accepts 15/08/1990, 15-08-1990, 15.08.1990, 15/08/90 and ISO 1990-08-15
  function parseDate(str) {
    if (!str) return undefined;
    str = String(str).trim();
    var m = str.match(/^(\d{4})-(\d{1,2})-(\d{1,2})/);
    if (m) return buildDate(+m[1], +m[2], +m[3]);
    m = str.match(/^(\d{1,2})[\/\-. ](\d{1,2})[\/\-. ](\d{2}|\d{4})$/);
    if (!m) return undefined;
    var year = +m[3];
    if (m[3].length === 2) year += (year > (new Date().getFullYear() % 100) ? 1900 : 2000);
    return buildDate(year, +m[2], +m[1]);
  }

  function buildDate(y, mo, d) {
    var date = new Date(y, mo - 1, d);
    // Reject roll-overs like 31/02/2020
    if (date.getFullYear() !== y || date.getMonth() !== mo - 1 || date.getDate() !== d) return undefined;
    return date;
  }

  function upgrade(input) {
    if (input._flatpickr || input.dataset.nativeDate !== undefined) return;

    var fp = window.flatpickr(input, {
      dateFormat: 'Y-m-d',
      altInput: true,
      altFormat: 'd/m/Y',
      altInputClass: input.className,
      allowInput: true,
      disableMobile: true,
      minDate: input.min || null,
      maxDate: input.max || null,
      parseDate: parseDate
    });

    input.setAttribute('data-ddmm-date', '');
    if (!fp.altInput.placeholder) fp.altInput.placeholder = 'DD/MM/YYYY';
    fp.altInput.autocomplete = 'off';
    if (input.readOnly) { fp.altInput.readOnly = true; fp.set('clickOpens', false); }

    // Clicking a <label for=id> should focus the visible field
    if (input.id) {
      document.querySelectorAll('label[for="' + input.id + '"]').forEach(function (label) {
        label.addEventListener('click', function (e) { e.preventDefault(); fp.altInput.focus(); });
      });
    }

    // Existing page scripts set input.value = 'YYYY-MM-DD' directly (autofill,
    // AI upload review, copying DOB to nominee, ...). Keep the picker in sync.
    var syncing = false;
    Object.defineProperty(input, 'value', {
      configurable: true,
      get: function () { return nativeValue.get.call(input); },
      set: function (v) {
        nativeValue.set.call(input, v);
        var current = fp.selectedDates[0] ? fp.formatDate(fp.selectedDates[0], 'Y-m-d') : '';
        if (syncing || (v || '') === current) return;
        syncing = true;
        try {
          if (v) fp.setDate(v, false, 'Y-m-d'); else fp.clear(false);
        } finally { syncing = false; }
      }
    });

    // Mirror scripted class (is-invalid, ...)/disabled/required/min/max changes onto the visible field
    new MutationObserver(function () {
      var open = fp.altInput.classList.contains('active');
      fp.altInput.className = input.className.replace(/\bflatpickr-input\b/, '').trim();
      if (open) fp.altInput.classList.add('active');
      fp.altInput.disabled = input.disabled;
      fp.altInput.required = input.required;
      fp.set('minDate', input.min || null);
      fp.set('maxDate', input.max || null);
    }).observe(input, { attributes: true, attributeFilter: ['class', 'disabled', 'required', 'min', 'max'] });
  }

  function upgradeAll(root) {
    if (!root.querySelectorAll) return;
    if (root.matches && root.matches('input[type="date"]')) upgrade(root);
    root.querySelectorAll('input[type="date"]').forEach(upgrade);
  }

  function start() {
    upgradeAll(document);
    // Rows added later (family members, modals, AJAX partials)
    new MutationObserver(function (mutations) {
      mutations.forEach(function (m) { m.addedNodes.forEach(upgradeAll); });
    }).observe(document.body, { childList: true, subtree: true });
  }

  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', start);
  else start();
  document.addEventListener('turbo:load', function () { upgradeAll(document); });
})();
