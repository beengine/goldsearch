"""Build processed/, manifest.json and preview.html from extract_urls.sql output and originals.
Usage: python3 -I process.py DB_OUTPUT PHOTOS_DIR   (needs Pillow with WebP and littlecms)"""
import base64, hashlib, html, io, json, os, re, sys, urllib.parse
from PIL import Image, ImageCms, ImageOps

Image.MAX_IMAGE_PIXELS = 200_000_000
UUID = r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}'
# engineers.image is also shown on the engineer page in a 2/7 column (~365 px of a 1280 px page), so 800 covers 2x.
WIDTH = {'card': 800, 'article': 1600}
QUALITY = 82
SRGB = ImageCms.ImageCmsProfile(ImageCms.createProfile('sRGB'))

raw, root = sys.argv[1:3]
text = open(raw, encoding='utf8').read()
dec = lambda s: base64.b64decode(s).decode()
slugs = {(t, i): (x, dec(s)) for t, i, x, s in re.findall(r'@@R\|(\w+)\|(\d+)\|([\d:]*)\|([\w+/=]*)$', text, re.M)}
for (t, i), (x, s) in list(slugs.items()):   # engineers have no slug: use the English translation's
    if t == 'engineer_translations' and x.endswith(':0'): slugs['engineers', x.split(':')[0]] = ('', s)
usage = {}
for t, c, i, u in re.findall(r'@@U\|(\w+)\|(\w+)\|(\d+)\|([\w+/=]+)$', text, re.M):
    extra, slug = slugs.get((t, i), ('', ''))
    usage.setdefault(dec(u), []).append(dict(table=t, column=c, id=int(i), lang=extra.split(':')[-1] or None, slug=slug or None))
for t, c, n in re.findall(r'@@N\|(\w+)\|(\w+)\|\d+\|(\d+)\|\d+$', text, re.M):
    got = sum(x['table'] == t and x['column'] == c for us in usage.values() for x in us)
    assert got == int(n), f'{t}.{c}: parsed {got}, server counted {n}'

downloads = json.load(open(f'{root}/downloads.json'))
kind = lambda x: 'article' if x['column'] in ('body', 'desc') else 'card'
variants = {}   # uuid -> list of distinct (crop, kind), to suffix extra outputs
entries = []
for url, uses in sorted(usage.items()):
    flags, e = [], dict(url=url, uuid=None, usage=uses, status='failed', flags=[])
    e['flags'] = flags
    entries.append(e)
    m = re.search(rf'ucarecdn\.com/({UUID})(?![0-9a-f~])(.*)$', url)
    if not m: flags.append('no uuid in URL'); continue
    uid, ops = m.group(1), m.group(2)
    c = re.search(r'/-/crop/(\d+)x(\d+)/(\d+),(\d+)/', ops)
    crop = [int(v) for v in c.groups()] if c else None
    if re.sub(r'/-/crop/\d+x\d+/\d+,\d+/|/?-/preview/', '', ops).count('/-/'): flags.append(f'unknown operations: {ops}')
    k = 'article' if any(kind(x) == 'article' for x in uses) else 'card'
    if len({kind(x) for x in uses}) > 1: flags.append('used as card and article: larger width used')
    e.update(uuid=uid, crop=crop, kind=k)
    d = downloads.get(uid, {})
    if not d.get('file'): flags.append('download: ' + d.get('error', 'not attempted')); continue
    src = f"{root}/originals/{d['file']}"
    data = open(src, 'rb').read()
    assert hashlib.sha256(data).hexdigest() == d['sha256'], src
    e.update(original='originals/' + d['file'], original_bytes=len(data), original_sha256=d['sha256'])
    vs = variants.setdefault(uid, [])
    if (crop, k) not in vs: vs.append((crop, k))
    n = vs.index((crop, k))
    name = uid + (f'-{n + 1}' if n else '')
    try:
        im = Image.open(io.BytesIO(data)); im.load()
    except Exception as x:
        flags.append(f'not a readable image: {x!r}'); continue
    if getattr(im, 'n_frames', 1) > 1 and im.format != 'MPO':
        out = f"processed/{name}.{d['file'].rsplit('.')[-1]}"
        open(f'{root}/{out}', 'wb').write(data)
        flags.append('animated: kept as is')
        e.update(status='kept', file=out, bytes=len(data), width=im.width, height=im.height); continue
    orient = im.getexif().get(0x112, 1)
    if orient not in (0, 1): flags.append(f'EXIF orientation {orient}')
    icc = im.info.get('icc_profile')
    im = ImageOps.exif_transpose(im)
    e['original_size'] = [im.width, im.height]
    if crop:
        w, h, x, y = crop
        if x + w > im.width or y + h > im.height: flags.append('crop outside original'); continue
        im = im.crop((x, y, x + w, y + h))
    alpha = im.mode in ('RGBA', 'LA', 'PA') or 'transparency' in im.info
    mode = 'RGBA' if alpha else 'RGB'
    if icc:
        prof = ImageCms.ImageCmsProfile(io.BytesIO(icc))
        desc = ImageCms.getProfileDescription(prof).strip()
        if 'srgb' not in desc.lower(): flags.append(f'converted from {desc}')
        if im.mode in ('P', 'PA', 'LA'): im = im.convert(mode)
        im = ImageCms.profileToProfile(im, prof, SRGB, outputMode=mode)
    elif im.mode == 'CMYK': flags.append('CMYK without profile')
    im = im.convert(mode)
    want = im.width / im.height
    if im.width > WIDTH[k]:
        im = im.resize((WIDTH[k], round(im.height * WIDTH[k] / im.width)), Image.LANCZOS)
    im.info = {}
    out = f'processed/{name}.webp'
    im.save(f'{root}/{out}', 'WEBP', quality=QUALITY, method=6)
    chk = Image.open(f'{root}/{out}'); chk.load()
    assert chk.size == im.size and abs(chk.width / chk.height - want) < 0.01 * want, out
    assert not chk.info.get('exif') and not chk.info.get('xmp') and not chk.info.get('icc_profile'), out
    b = os.path.getsize(f'{root}/{out}')
    if im.width < (400 if k == 'card' else 500): flags.append('small image')
    if b > len(data): flags.append('processed larger than original')
    e.update(status='ok', file=out, bytes=b, width=im.width, height=im.height,
             sha256=hashlib.sha256(open(f'{root}/{out}', 'rb').read()).hexdigest())

assert len(entries) == len(usage)
json.dump(entries, open(f'{root}/manifest.json', 'w'), ensure_ascii=False, indent=1)
q = lambda s: html.escape(str(s))
rows = ''
for e in sorted(entries, key=lambda e: (e['status'] == 'ok', e['usage'][0]['table'], e['usage'][0]['id'], e['usage'][0]['column'])):
    use = '<br>'.join(q(f"{x['table']}.{x['column']} #{x['id']} {x['slug'] or ''}") for x in e['usage'])
    pic = lambda p: f'<a href="{urllib.parse.quote(p)}"><img loading="lazy" src="{urllib.parse.quote(p)}"></a>' if p else '<b>none</b>'
    rows += (f"<tr class={e['status']}><td>{pic(e.get('file'))}<td>{pic(e.get('original'))}<td><b>{e['status']}</b> <code>{q(e['uuid'])}</code><br>{use}<br>"
             f"{e.get('width')}x{e.get('height')}, {e.get('bytes', 0) // 1024} KB; original {e.get('original_size')}, {e.get('original_bytes', 0) // 1024} KB<br>"
             f"crop: {e.get('crop')}<br><mark>{q('; '.join(e['flags']))}</mark><br><small>{q(e['url'])}</small>")
open(f'{root}/preview.html', 'w').write('<!doctype html><meta charset=utf-8><title>Photo preview</title><style>body{font:14px sans-serif}'
    'img{max-width:420px;max-height:340px}td{vertical-align:top;border-top:1px solid #ccc;padding:8px}.failed{background:#fdd}mark:empty{display:none}</style>'
    f'<h1>{len(entries)} photos</h1><table><tr><th>Processed<th>Original<th>Details{rows}</table>')
ok = [e for e in entries if e['status'] != 'failed']
print(len(entries), 'entries,', len(ok), 'usable; bytes', sum(e['original_bytes'] for e in ok), '->', sum(e['bytes'] for e in ok))
for e in entries:
    if e['flags']: print(e['status'], e['uuid'], [(x['table'], x['column'], x['id'], x['slug']) for x in e['usage']], e['flags'])
