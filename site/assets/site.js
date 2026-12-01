// Copy buttons and tabs. The pages work without this script.
(function () {
  // On a phone the tutorial list starts closed so the page content comes first.
  if (window.matchMedia('(max-width: 760px)').matches) {
    document.querySelectorAll('.sidebar details[open]').forEach(function (d) { d.open = false; });
  }

  document.querySelectorAll('[data-copy]').forEach(function (btn) {
    btn.addEventListener('click', function () {
      var target = document.getElementById(btn.getAttribute('data-copy'));
      if (!target || !navigator.clipboard) return;
      navigator.clipboard.writeText(target.innerText.trim()).then(function () {
        var label = btn.querySelector('.label');
        var old = label ? label.textContent : '';
        btn.setAttribute('data-done', '');
        if (label) label.textContent = 'Copied';
        setTimeout(function () {
          btn.removeAttribute('data-done');
          if (label) label.textContent = old;
        }, 1600);
      });
    });
  });

  document.querySelectorAll('.tabs').forEach(function (tabs) {
    var buttons = tabs.querySelectorAll('[role="tab"]');
    function select(btn) {
      buttons.forEach(function (b) {
        var on = b === btn;
        b.setAttribute('aria-selected', on ? 'true' : 'false');
        b.tabIndex = on ? 0 : -1;
        document.getElementById(b.getAttribute('aria-controls')).hidden = !on;
      });
    }
    buttons.forEach(function (btn, i) {
      btn.addEventListener('click', function () { select(btn); });
      btn.addEventListener('keydown', function (e) {
        var d = e.key === 'ArrowRight' ? 1 : e.key === 'ArrowLeft' ? -1 : 0;
        if (!d) return;
        var next = buttons[(i + d + buttons.length) % buttons.length];
        select(next); next.focus();
      });
    });
  });
})();
