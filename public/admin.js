// Admin panel: language tabs, comparison panel, unsaved changes, order of lists, dialogs, notices.
(function () {
  'use strict';

  function all(selector, root) { return Array.from((root || document).querySelectorAll(selector)); }
  function one(selector, root) { return (root || document).querySelector(selector); }

  // --- Notices

  var toast = one('.toast');
  var toastTimer;

  function notify(text) {
    clearTimeout(toastTimer);
    toast.textContent = text;
    toast.hidden = !text;
    toastTimer = setTimeout(function () { toast.hidden = true; }, 5000);
  }
  notify(toast.textContent);

  // --- Dialogs

  all('[data-open]').forEach(function (button) {
    button.onclick = function () { document.getElementById(button.dataset.open).showModal(); };
  });
  all('[data-close]').forEach(function (button) {
    button.onclick = function () { button.closest('dialog').close(); };
  });

  // --- Lists

  function setUpList(list) {
    var filter = one('[data-filter]');
    var dragged = null;
    var saving = Promise.resolve();

    function refresh() {
      all('li', list).forEach(function (item) {
        one('[data-move="-1"]', item).disabled = !item.previousElementSibling;
        one('[data-move="1"]', item).disabled = !item.nextElementSibling;
      });
    }

    // Requests go one after another, so the last order wins.
    function save() {
      refresh();
      var ids = all('li', list).map(function (item) { return item.dataset.id; });
      saving = saving.then(function () {
        return fetch(list.dataset.sortable, { method: 'POST', body: JSON.stringify({ ids: ids }), headers: { 'Content-Type': 'application/json' } });
      }).then(function (response) {
        if (response.redirected) throw new Error('Сесія закінчилась, увійдіть знову');
        return response.json().catch(function () { throw new Error('Помилка сервера ' + response.status); });
      }).then(function (result) {
        if (!result.ok) throw new Error(result.error);
        notify('Порядок збережено');
      }).catch(function (error) {
        notify('Порядок не збережено. ' + error.message);
      });
    }

    list.addEventListener('click', function (event) {
      var button = event.target.closest('[data-move]');
      if (!button) return;
      var item = button.closest('li');
      if (button.dataset.move === '1') item.nextElementSibling.after(item);
      else item.previousElementSibling.before(item);
      save();
      (button.disabled ? one('[data-move]:not(:disabled)', item) : button).focus();
    });

    function target(event) {
      var item = event.target.closest('li');
      // Over a nested row of another top-level item: that item is the target.
      while (item && dragged && item.parentNode !== dragged.parentNode) item = item.parentNode.closest('li');
      return item && item !== dragged ? item : null;
    }

    function clearMarks() {
      all('.drop-before, .drop-after', list).forEach(function (item) { item.classList.remove('drop-before', 'drop-after'); });
    }

    function isAfter(event, item) {
      var box = item.getBoundingClientRect();
      return event.clientY > box.top + box.height / 2;
    }

    list.addEventListener('dragstart', function (event) {
      if (!event.target.matches('.row')) return;
      dragged = event.target.closest('li');
      event.dataTransfer.effectAllowed = 'move';
      event.dataTransfer.setData('text/plain', dragged.dataset.id);
      dragged.classList.add('dragged');
    });
    list.addEventListener('dragover', function (event) {
      if (!dragged) return;
      clearMarks();
      var item = target(event);
      if (!item) return;
      event.preventDefault();
      item.classList.add(isAfter(event, item) ? 'drop-after' : 'drop-before');
    });
    list.addEventListener('drop', function (event) {
      var item = dragged && target(event);
      if (!item) return;
      event.preventDefault();
      if (isAfter(event, item)) item.after(dragged); else item.before(dragged);
      save();
    });
    list.addEventListener('dragend', function () {
      clearMarks();
      if (dragged) dragged.classList.remove('dragged');
      dragged = null;
    });

    // While rows are hidden, their neighbours are not visible, so the order cannot be changed.
    if (filter) {
      var text = filter.textContent;
      filter.onclick = function () {
        var on = list.classList.toggle('only-missing');
        filter.setAttribute('aria-pressed', on);
        filter.textContent = on ? 'Показати всі' : text;
        all('.row', list).forEach(function (row) { row.draggable = !on; });
      };
    }
    refresh();
  }

  // --- Document form

  // "Prospecção de ouro" => "prospeccao-de-ouro"; Cyrillic letters stay as they are.
  function slugify(text) {
    return text.toLowerCase()
      .replace(/([а-яёіїєґ])['’ʼ](?=[а-яёіїєґ])/g, '$1')
      .replace(/[\u00c0-\u024f]/g, function (letter) { return letter.normalize('NFD').replace(/[\u0300-\u036f]/g, ''); })
      .replace(/[^\p{L}\p{N}]+/gu, '-').replace(/^-|-$/g, '');
  }

  function setUpForm(form) {
    var panels = all('.panel', form);
    var tabs = all('[data-tab]', form);
    var compare = one('.compare', form);
    var compareLang = one('#compare-lang', form);
    var view = one('[data-view]');
    var state = one('.state', form);
    var current = form.elements.lang.value;
    var submitting = false;

    function panel(lang) { return panels.find(function (item) { return item.dataset.lang === lang; }); }
    function editorOf(textarea) { return window.CKEDITOR && CKEDITOR.instances[textarea.id]; }
    function isChanged() { return 'changed' in form.dataset || panels.some(function (item) { return 'changed' in item.dataset; }); }

    function showState() {
      state.textContent = isChanged() ? 'Є незбережені зміни' : '';
      tabs.forEach(function (tab) { tab.classList.toggle('changed', 'changed' in panel(tab.dataset.tab).dataset); });
    }

    function markChanged(element) {
      (element.closest('.panel') || form).dataset.changed = '';
      showState();
    }

    // The editor is created when its tab is first opened: it does not work in a hidden panel.
    function startEditors(item) {
      if (!window.CKEDITOR) return;
      all('[data-html]', item).forEach(function (textarea) {
        if (editorOf(textarea)) return;
        if (!CKEDITOR.plugins.externals.image_upload) {
          CKEDITOR.addCss('img, iframe { max-width: 100%; } img { height: auto !important; }');
          CKEDITOR.plugins.addExternal('embed', '/embed/', 'plugin.js');
          CKEDITOR.plugins.addExternal('image_upload', '/image_upload/', 'plugin.js');
        }
        var editor = CKEDITOR.replace(textarea, {
          height: 480, extraPlugins: 'embed,image_upload', autoUpdateElement: false,
          allowedContent: true, // otherwise the editor drops the videos (iframe) of existing articles
          embed_provider: '//ckeditor.iframe.ly/api/oembed?url={url}&callback={callback}'
        });
        editor.on('change', function () { if (editor.checkDirty()) markChanged(textarea); });
      });
    }

    function field(textarea) {
      var editor = editorOf(textarea);
      return editor && editor.checkDirty() ? editor.getData() : textarea.value;
    }

    // Videos do not play in the comparison panel.
    function withoutVideos(html) {
      var body = new DOMParser().parseFromString(html, 'text/html').body;
      all('iframe', body).forEach(function (video) { video.replaceWith('[Відео]'); });
      return body.innerHTML;
    }

    function showComparison() {
      var on = localStorage.getItem('admin-compare') !== 'off';
      compare.hidden = !on;
      one('[data-compare-show]', form).hidden = on;
      if (!on) return;

      Array.from(compareLang.options).forEach(function (option) { option.hidden = option.disabled = option.value === current; });
      if (compareLang.value === current || !compareLang.value) {
        compareLang.value = tabs.map(function (tab) { return tab.dataset.tab; }).find(function (lang) {
          return lang !== current && !one('[data-tab="' + lang + '"]', form).classList.contains('absent');
        }) || tabs.find(function (tab) { return tab.dataset.tab !== current; }).dataset.tab;
      }
      var text = one('.compare-text', compare);
      text.replaceChildren();
      all('.field', panel(compareLang.value)).forEach(function (source) {
        var input = one('input, textarea', source);
        var value = field(input);
        if (!value.trim() || source.dataset.type === 'slug') return;
        var heading = document.createElement('h3');
        heading.textContent = one('label', source).textContent;
        var content;
        if (source.dataset.type === 'html') {
          content = document.createElement('iframe');
          content.setAttribute('sandbox', '');
          content.title = heading.textContent;
          content.srcdoc = '<meta charset="utf-8"><style>body{margin:0;font:16px/1.6 "Open Sans",sans-serif;color:#1c282e}img,iframe,table{max-width:100%}img{height:auto}</style>' + withoutVideos(value);
        } else {
          content = document.createElement('p');
          content.textContent = value;
        }
        text.append(heading, content);
      });
      if (!text.children.length) text.textContent = 'Цією мовою тексту ще немає.';
    }

    function open(lang) {
      current = form.elements.lang.value = lang;
      panels.forEach(function (item) { item.hidden = item.dataset.lang !== lang; });
      tabs.forEach(function (tab) {
        var on = tab.dataset.tab === lang;
        tab.setAttribute('aria-pressed', on);
        if (on && view) {
          view.hidden = !tab.dataset.url;
          view.href = tab.dataset.url;
        }
      });
      startEditors(panel(lang));
      showComparison();
    }

    tabs.forEach(function (tab) {
      tab.onclick = function () {
        open(tab.dataset.tab);
        history.replaceState(null, '', '?lang=' + tab.dataset.tab);
      };
    });
    compareLang.onchange = function (event) { event.stopPropagation(); showComparison(); };
    all('[data-compare]', form).forEach(function (button) {
      button.onclick = function () {
        localStorage.setItem('admin-compare', compare.hidden ? 'on' : 'off');
        showComparison();
      };
    });

    function showSlug(input) {
      var output = one('[data-slug-of="' + input.id + '"]', form);
      if (output) output.textContent = input.value;
    }
    ['input', 'change'].forEach(function (type) {
      form.addEventListener(type, function (event) {
        if (event.target.closest('.compare')) return;
        markChanged(event.target);
        showSlug(event.target);
      });
    });
    all('[data-suggest]', form).forEach(function (button) {
      button.onclick = function () {
        var input = one('input', button.parentNode);
        input.value = slugify(document.getElementById(button.dataset.suggest).value);
        showSlug(input);
        markChanged(input);
      };
    });

    // Only changed languages are sent, and only changed texts are taken from the editor:
    // it reformats the HTML of every text it opens.
    form.addEventListener('submit', function (event) {
      if (submitting) return event.preventDefault();
      submitting = true;
      panels.forEach(function (item) {
        all('[data-html]', item).forEach(function (textarea) { textarea.value = field(textarea); });
        item.disabled = !('changed' in item.dataset);
      });
    });
    // "Back" may bring the page back as it was when it was sent.
    window.addEventListener('pageshow', function (event) {
      if (!event.persisted) return;
      submitting = false;
      panels.forEach(function (item) { item.disabled = false; });
    });
    window.addEventListener('beforeunload', function (event) {
      if (!submitting && isChanged()) event.preventDefault();
    });
    // Deleting the document discards its changes.
    all('dialog form').forEach(function (other) { other.addEventListener('submit', function () { submitting = true; }); });

    open(current);
    showState();
  }

  all('[data-sortable]').forEach(setUpList);
  all('form.editor').forEach(setUpForm);
}());
