// Image picker for the admin panel: choose a file, crop it, shrink it in the browser, upload it.
// Form fields:  <input type="hidden" data-image-upload data-crop="16:9">  (data-removable adds a remove button)
// Other code:   ImageUpload.pick({ratio, maxWidth}).then(url => ...)   url is null when cancelled
(function () {
  'use strict';

  var QUALITY = 0.85;

  function el(tag, props, children) {
    var node = Object.assign(document.createElement(tag), props);
    (children || []).forEach(function (child) { node.appendChild(child); });
    return node;
  }

  function chooseFile() {
    return new Promise(function (resolve) {
      var input = el('input', { type: 'file', accept: 'image/*' });
      input.onchange = function () { resolve(input.files[0]); };
      input.oncancel = function () { resolve(null); };
      input.click();
    });
  }

  function toBlob(canvas, type) {
    return new Promise(function (resolve) { canvas.toBlob(resolve, type, QUALITY); });
  }

  // Safari cannot encode WebP and silently returns PNG: use JPEG there, unless the source may be transparent.
  function encode(canvas, sourceType) {
    return toBlob(canvas, 'image/webp').then(function (blob) {
      if (blob && blob.type === 'image/webp') return blob;
      return toBlob(canvas, /png|webp|gif|svg/.test(sourceType) ? 'image/png' : 'image/jpeg');
    });
  }

  function send(blob) {
    return fetch('/admin/upload', { method: 'POST', body: blob, headers: { 'Content-Type': blob.type } })
      .then(function (response) {
        if (response.redirected) throw new Error('Сесія закінчилась, увійдіть знову');
        return response.json().catch(function () { throw new Error('Помилка сервера ' + response.status); });
      })
      .then(function (result) {
        if (!result.url) throw new Error(result.error || 'Не вдалося завантажити');
        return result.url;
      });
  }

  function cropAndSend(file, options) {
    return new Promise(function (resolve) {
      var source = URL.createObjectURL(file);
      var image = el('img', { src: source });
      var message = el('p', { className: 'image-upload-message' });
      var save = el('button', { type: 'button', textContent: 'Завантажити', disabled: true });
      var cancel = el('button', { type: 'button', textContent: 'Скасувати' });
      var dialog = el('dialog', { className: 'image-upload-dialog' }, [
        el('div', { className: 'image-upload-area' }, [image]), message, save, cancel
      ]);
      var cropper;
      var busy = false;

      function finish(url) {
        if (cropper) cropper.destroy();
        URL.revokeObjectURL(source);
        dialog.remove();
        resolve(url);
      }

      function setBusy(value, text) {
        busy = value;
        save.disabled = cancel.disabled = value;
        message.textContent = text;
      }

      image.onload = function () {
        image.onload = null;
        cropper = new Cropper(image, {
          aspectRatio: options.ratio || NaN, viewMode: 1, autoCropArea: 1, zoomable: false,
          ready: function () { save.disabled = false; }
        });
      };
      image.onerror = function () { message.textContent = 'Браузер не може відкрити цей файл як фото'; };
      cancel.onclick = function () { finish(null); };
      dialog.oncancel = function (event) {
        event.preventDefault();
        if (!busy) finish(null);
      };
      save.onclick = function () {
        setBusy(true, 'Завантаження…');
        var canvas = cropper.getCroppedCanvas({ maxWidth: options.maxWidth, imageSmoothingQuality: 'high' });
        encode(canvas, file.type).then(send).then(finish, function (error) { setBusy(false, error.message); });
      };

      document.body.appendChild(dialog);
      dialog.showModal();
    });
  }

  function pick(options) {
    return chooseFile().then(function (file) { return file ? cropAndSend(file, options) : null; });
  }

  function parseRatio(text) {
    var parts = (text || '').split(':');
    return parts.length === 2 ? parts[0] / parts[1] : null;
  }

  function enhance(input) {
    var preview = el('img', { className: 'image-upload-preview', alt: '' });
    var choose = el('button', { type: 'button' });
    var remove = el('button', { type: 'button', textContent: 'Прибрати' });

    function show() {
      preview.hidden = remove.hidden = !input.value;
      if (input.value) preview.src = input.value;
      choose.textContent = input.value ? 'Замінити фото' : 'Вибрати фото';
    }

    function set(url) {
      input.value = url;
      show();
      input.dispatchEvent(new Event('change', { bubbles: true }));
    }

    choose.onclick = function () {
      pick({ ratio: parseRatio(input.dataset.crop), maxWidth: 800 }).then(function (url) {
        if (url) set(url);
      });
    };
    remove.onclick = function () { set(''); };

    input.after(el('span', { className: 'image-upload' },
      [preview, choose].concat('removable' in input.dataset ? [remove] : [])));
    show();
  }

  window.ImageUpload = { pick: pick };
  document.addEventListener('DOMContentLoaded', function () {
    document.querySelectorAll('input[data-image-upload]').forEach(enhance);
  });
}());
