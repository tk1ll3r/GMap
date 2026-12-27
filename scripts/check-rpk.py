#!/usr/bin/env python3
"""Whether the packed Band app inside the iPhone app is one that a Band takes as an update: scripts/check-rpk.py [file.rpk]

It has to have the version that both sources name, and the signature of all versions before it (watch/certificate.sha256).
The key is only on the maintainer's machine, so CI cannot pack the app itself: it can only check what has been committed.
"""
import base64, hashlib, json, pathlib, re, sys, zipfile

root = pathlib.Path(__file__).resolve().parent.parent
path = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else root / 'App/Resources/DuongDi.rpk'
package = zipfile.ZipFile(path)
packed = json.loads(package.read('manifest.json'))['versionCode']
source = json.loads((root / 'watch/src/manifest.json').read_text())['versionCode']
phone = int(re.search(r'watchVersion = (\d+)', (root / 'App/Model/BandManager.swift').read_text())[1])
if not packed == source == phone:
    sys.exit(f'Phiên bản lệch nhau: gói {packed}, watch/src/manifest.json {source}, BandManager.swift {phone}. Chạy scripts/watch.sh.')

# The fingerprint is that of the PEM file, as openssl writes it.
wanted = (root / 'watch/certificate.sha256').read_text().strip()
def pem(der):
    text = base64.b64encode(der).decode()
    return '-----BEGIN CERTIFICATE-----\n' + '\n'.join(text[i:i + 64] for i in range(0, len(text), 64)) + '\n-----END CERTIFICATE-----\n'
def certificates(data):
    """Every DER sequence with a two-byte length that may be one."""
    for m in re.finditer(rb'\x30\x82(..)\x30\x82', data, re.S):
        yield data[m.start():m.start() + 4 + int.from_bytes(m[1], 'big')]
places = [path.read_bytes(), package.read('META-INF/CERT')]
if not any(hashlib.sha256(pem(c).encode()).hexdigest() == wanted for data in places for c in certificates(data)):
    sys.exit('Gói không ký bằng chứng chỉ của các bản trước: vòng sẽ từ chối cập nhật.')
if any(name.endswith('private.pem') for name in package.namelist()):
    sys.exit('Khoá riêng nằm trong gói!')
print(f'{path.name}: bản {packed}, đúng chứng chỉ')
