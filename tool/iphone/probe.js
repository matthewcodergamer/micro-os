// Only in tool/iphone tests: writes down what the page sees, as requests the
// test's server logs.
(function () {
  var began = Date.now(), lines = [];
  function log(text) { lines.push(((Date.now() - began) / 1000).toFixed(1) + ' ' + text); }
  setInterval(function () {
    if (!lines.length) return;
    var text = lines.splice(0, 40).join('|');
    new Image().src = '/log?' + encodeURIComponent(text).slice(0, 7000);
  }, 700);
  log('page ' + location.search + ' ' + innerWidth + 'x' + innerHeight + ' ' + navigator.userAgent);
  function name(el) { return el && el.tagName ? el.tagName + (el.className && el.className.split ? '.' + el.className.split(' ')[0] : '') : String(el); }
  ['touchstart', 'touchend', 'pointerup', 'click', 'focusin', 'focusout'].forEach(function (type) {
    window.addEventListener(type, function (e) { log(type + ' ' + name(e.target) + (e.relatedTarget ? ' to/from ' + name(e.relatedTarget) : '')); }, true);
  });
  window.addEventListener('error', function (e) { log('ERROR ' + e.message); });
  window.addEventListener('unhandledrejection', function (e) { log('REJECTED ' + (e.reason && e.reason.message || e.reason)); });
  visualViewport.addEventListener('resize', function () { log('viewport ' + Math.round(visualViewport.height) + ' of ' + innerHeight); });
  function wrap(object, key, note) {
    var real = object[key];
    object[key] = function () { log(note(arguments)); return real.apply(object, arguments); };
  }
  var tries = setInterval(function () {
    var kb = window.mistyKeyboard;
    if (kb && !kb.probed) {
      kb.probed = true;
      wrap(kb, 'asked', function () { return 'asked'; });
      wrap(kb, 'prepare', function () { return 'prepare'; });
    }
    var vm = window.mistyLinux;
    if (!vm || vm.probed) return;
    vm.probed = true;
    vm.onStatus(function (status, detail) { if (status !== 'loading') log('linux ' + status + ' ' + (detail || '')); });
    [0, 1].forEach(function (port) {
      var bytes = 0;
      vm.onData(port, function (text) { if (!bytes) setTimeout(function () { log('tty' + port + ' +' + bytes); bytes = 0; }, 500); bytes += text.length; });
    });
    wrap(vm, 'send', function (a) { return 'send tty' + a[0] + ' ' + JSON.stringify(a[1]); });
    wrap(vm, 'resize', function (a) { return 'resize tty' + a[0] + ' ' + a[1] + 'x' + a[2]; });
  }, 50);
})();
