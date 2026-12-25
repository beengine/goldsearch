// CKEditor 4 button: uploads a photo with ImageUpload (uploader.js) and inserts it, or replaces the selected one.
CKEDITOR.plugins.add('image_upload', {
  init: function (editor) {
    editor.addCommand('imageUpload', {
      allowedContent: 'img[!src,alt]{width,height}',
      requiredContent: 'img[src]',
      exec: function () {
        var selected = editor.getSelection() && editor.getSelection().getSelectedElement();
        if (selected && !selected.is('img')) selected = null;

        ImageUpload.pick({ maxWidth: 1600 }).then(function (url) {
          if (!url) return;
          editor.focus();
          editor.fire('saveSnapshot');
          if (selected) {
            selected.setAttributes({ src: url, 'data-cke-saved-src': url });
            selected.removeStyle('height');
            selected.removeAttribute('height');
          } else {
            editor.insertHtml('<img src="' + url + '" alt="" /><br>', 'unfiltered_html');
          }
          editor.fire('saveSnapshot');
        });
      }
    });

    editor.ui.addButton('ImageUpload', {
      label: 'Завантажити фото', command: 'imageUpload', toolbar: 'insert', icon: this.path + 'icon.svg'
    });
  }
});
