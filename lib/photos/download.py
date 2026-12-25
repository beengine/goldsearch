"""Download Uploadcare originals once each. Usage: python3 -I download.py URL_LIST OUT_DIR
Sequential; at most two retries; files already present are skipped."""
import hashlib, json, os, re, sys, time, urllib.request, urllib.error

UUID = re.compile(r'ucarecdn\.com/([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})(?![0-9a-f~])', re.I)


def ext_of(b):
    if b[:3] == b'\xff\xd8\xff': return 'jpg'
    if b[:8] == b'\x89PNG\r\n\x1a\n': return 'png'
    if b[:4] == b'GIF8': return 'gif'
    if b[:4] == b'RIFF' and b[8:12] == b'WEBP': return 'webp'
    if b[:5] == b'%PDF-': return 'pdf'
    if b[4:8] == b'ftyp': return 'heic' if b[8:11] in (b'hei', b'mif') else 'mp4'
    if b[:4] in (b'II*\0', b'MM\0*'): return 'tif'
    if b[:2] == b'BM': return 'bmp'
    if b'<svg' in b[:1000]: return 'svg'
    return 'bin'


def main(src, out):
    log = os.path.join(out, '..', 'downloads.json')
    st = json.load(open(log)) if os.path.exists(log) else {}
    for u in sorted({m.lower() for m in UUID.findall(open(src).read())}):
        r = st.get(u, {})
        if r.get('file') and os.path.exists(os.path.join(out, r['file'])):
            continue
        for attempt in range(3):
            try:
                req = urllib.request.Request(f'https://ucarecdn.com/{u}/', headers={'User-Agent': 'curl/8'})
                with urllib.request.urlopen(req, timeout=60) as resp:
                    b, h = resp.read(), resp.headers
                f = f'{u}.{ext_of(b)}'
                with open(os.path.join(out, f), 'wb') as fh: fh.write(b)
                r = dict(file=f, bytes=len(b), sha256=hashlib.sha256(b).hexdigest(), content_type=h.get('Content-Type'))
                break
            except urllib.error.HTTPError as e:
                r = dict(error=f'HTTP {e.code}')
                if e.code in (404, 410): break
            except Exception as e:
                r = dict(error=repr(e))
            time.sleep(2)
        st[u] = r
        json.dump(st, open(log, 'w'), indent=1)
        print(u, r.get('file') or r['error'], r.get('bytes', ''), flush=True)


main(*sys.argv[1:3])
