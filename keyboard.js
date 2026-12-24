// The phone's own keyboard in the browser edition.
//
// Safari opens the iPhone's keyboard only when a text box gets the focus
// while a finger lifts. Flutter types into one hidden box, and gives it the
// focus once: from then on "show the keyboard" does nothing, so a box that
// got the focus at another moment (a window that opened by itself, a Terminal
// that asks when the finger comes down) never got a keyboard at all.
//
// Misty calls asked() for every "show the keyboard" (lib/web/phone_keyboard),
// and this gives the box the focus again as the finger lifts.
(function () {
  if (!('ontouchend' in window)) return;
  var OFF = 'translate(-9999px, -9999px)';
  var askedAt = 0, opened = 0, start = null, tap = false, lifting = false, swapping = false, timer = 0;
  var full = {};

  // Takes the focus for a moment. 16 px, or Safari zooms in on it.
  var stand = document.createElement('input');
  stand.type = 'text';
  stand.tabIndex = -1;
  stand.setAttribute('aria-hidden', 'true');
  stand.setAttribute('autocomplete', 'off');
  stand.style.cssText = 'position:fixed;left:0;top:0;width:1px;height:1px;padding:0;border:0;opacity:0;font-size:16px;pointer-events:none;';
  document.body.appendChild(stand);

  /// Flutter's hidden text box, when it has the focus.
  function box() {
    var el = document.activeElement;
    while (el && el.shadowRoot && el.shadowRoot.activeElement) el = el.shadowRoot.activeElement;
    return el && el !== stand && /^(INPUT|TEXTAREA)$/.test(el.tagName) ? el : null;
  }

  function isUp() {
    var view = window.visualViewport;
    if (!view) return false;
    var side = window.innerWidth > window.innerHeight ? 'wide' : 'tall';
    full[side] = Math.max(full[side] || 0, view.height, window.innerHeight);
    return full[side] - view.height > 160;
  }

  // What happens to the stand-in is nobody's business: Flutter would close
  // the text field when it sees its box lose the focus.
  ['focus', 'blur', 'focusin', 'focusout'].forEach(function (name) {
    window.addEventListener(name, function (event) {
      if (swapping || event.target === stand) event.stopImmediatePropagation();
      else if (name === 'focusin' && lifting && event.target === box()) opened = Date.now();
    }, true);
  });

  function swap(work) {
    swapping = true;
    try { work(); } finally { swapping = false; }
  }

  function raise() {
    askedAt = 0;
    var el = box();
    // Already open, or on its way because Flutter's own focus came in time.
    if (!el || isUp() || Date.now() - opened < 700) return;
    // Out of the way first, as Flutter does, or Safari scrolls the page to it.
    var place = el.style.transform;
    el.style.transform = OFF;
    swap(function () {
      stand.focus({ preventScroll: true });
      el.focus({ preventScroll: true });
    });
    opened = Date.now();
    setTimeout(function () { if (el.style.transform === OFF) el.style.transform = place; }, 150);
  }

  window.addEventListener('touchstart', function (event) {
    var touch = event.touches[0];
    tap = event.touches.length === 1;
    start = tap ? { x: touch.clientX, y: touch.clientY } : null;
    isUp(); // learns the full height
  }, { capture: true, passive: true });
  window.addEventListener('touchmove', function (event) {
    var touch = event.touches[0];
    if (start && Math.hypot(touch.clientX - start.x, touch.clientY - start.y) > 12) tap = false;
  }, { capture: true, passive: true });
  ['pointerup', 'touchend', 'click'].forEach(function (name) {
    window.addEventListener(name, function () {
      lifting = true;
      setTimeout(function () { lifting = false; }, 0);
      if (name !== 'pointerup' && tap && askedAt && Date.now() - askedAt < 1200) raise();
    }, true);
  });

  window.mistyKeyboard = {
    /// Flutter asked for the keyboard.
    asked: function () { askedAt = Date.now(); },
    /// A tap is about to open something to type in, but only after this event
    /// is over. Opens the keyboard now; Flutter's box takes it over.
    prepare: function () {
      if (!lifting || isUp()) return;
      var before = box();
      swap(function () { stand.focus({ preventScroll: true }); });
      clearTimeout(timer);
      timer = setTimeout(function () {
        if (document.activeElement !== stand) return;
        swap(function () { if (before && before.isConnected) before.focus({ preventScroll: true }); else stand.blur(); });
      }, 1500);
    }
  };
})();
