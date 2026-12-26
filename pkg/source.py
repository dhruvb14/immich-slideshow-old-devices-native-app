#!/usr/bin/env python3
"""pkg/source.py FILE.deb FOLDER URL    make FOLDER a source for Cydia with that package in it.
.github/workflows/cydia.yml puts it on GitHub Pages, at URL."""
import bz2, gzip, hashlib, html, io, os, shutil, sys, tarfile

deb, out, url = sys.argv[1:]
data = open(deb, 'rb').read()
assert data[:8] == b'!<arch>\n', 'not a .deb'
at, control = 8, None
while at < len(data):       # an "ar": see package.sh
    name, size = data[at:at + 16].decode().strip().rstrip('/'), int(data[at + 48:at + 58])
    if name == 'control.tar.gz':
        with tarfile.open(fileobj=io.BytesIO(data[at + 60:at + 60 + size])) as t:
            control = t.extractfile('./control').read().decode().strip()
    at += 60 + size + size % 2
field = {k: v for k, v in (l.split(': ', 1) for l in control.split('\n') if l[0] != ' ')}
file = f"{field['Package']}_{field['Version']}_{field['Architecture']}.deb"

os.makedirs(out)            # a new one: nothing old gets published
shutil.copyfile(deb, os.path.join(out, file))
def write(name, content): open(os.path.join(out, name), 'wb').write(content)
packages = (f"{control}\nFilename: ./{file}\nSize: {len(data)}\nMD5sum: {hashlib.md5(data).hexdigest()}\n"
    f"SHA1: {hashlib.sha1(data).hexdigest()}\nSHA256: {hashlib.sha256(data).hexdigest()}\nDepiction: {url}\n\n").encode()
write('Packages', packages)
write('Packages.gz', gzip.compress(packages, 9, mtime=0))
write('Packages.bz2', bz2.compress(packages))
write('Release', b"""Origin: Photo Frame
Label: Photo Frame
Suite: stable
Version: 1.0
Codename: ios
Architectures: iphoneos-arm
Components: main
Description: Photo frame for immich-slideshow-old-devices servers
""")
here = os.path.dirname(os.path.abspath(__file__))
shutil.copyfile(os.path.join(here, 'icon@2x.png'), os.path.join(out, 'CydiaIcon.png'))
home, u = field['Homepage'], html.escape(url)
# also what Cydia shows on the package's page: for iOS 9's Safari
write('index.html', f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<title>Photo Frame for old iPads</title>
<style>body {{ font: 17px/1.5 -apple-system, Helvetica, sans-serif; max-width: 34em; margin: 1em auto; padding: 0 1em; color: #222 }}
a {{ color: #007aff }} code {{ word-wrap: break-word; background: #f2f2f7; padding: 2px 4px }}</style></head><body>
<h1>Photo Frame</h1>
<p>Makes an old iPad a photo frame for
<a href="https://github.com/damarte/immich-slideshow-old-devices">immich-slideshow-old-devices</a> servers.
Version {html.escape(field['Version'])}, for iPads with a 32-bit processor, iOS 9 and a jailbreak.</p>
<p>This is a source for Cydia. On the iPad, tap
<a href="cydia://url/https://cydia.saurik.com/api/share#?source={u}">Add it to Cydia</a>, or in Cydia go to
Sources, Edit, Add, and enter:</p>
<p><code>{u}</code></p>
<p>Then search for <b>Photo Frame</b> there and install it.</p>
<p><a href="{html.escape(home)}">Instructions, source code, and the version for Android</a></p>
</body></html>
""".encode())
print('ok:', field['Package'], field['Version'], 'in', out)
