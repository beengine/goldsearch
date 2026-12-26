// Remembers the language picked by the visitor. app.rb reads these cookies.
(function () {
  function remember(name, value) {
    var secure = location.protocol === 'https:' ? '; secure' : '';
    document.cookie = name + '=' + value + '; path=/; max-age=31536000; samesite=lax' + secure;
  }

  document.querySelectorAll('a[data-lang]').forEach(function (link) {
    link.addEventListener('click', function () { remember('lang', link.dataset.lang); });
  });

  var hint = document.querySelector('.lang-hint');
  if (hint) {
    hint.querySelector('button').addEventListener('click', function () {
      remember('lang_hint', 'off');
      hint.remove();
    });
  }

  var menu = document.querySelector('.lang-menu');
  document.addEventListener('click', function (event) {
    if (!menu.contains(event.target)) menu.open = false;
  });
  document.addEventListener('keydown', function (event) {
    if (event.key === 'Escape' && menu.open) {
      menu.open = false;
      menu.querySelector('summary').focus();
    }
  });
})();
