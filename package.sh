#!/bin/bash
# Builds build/PhotoFrame-VERSION-ios9.deb, for Filza, or dpkg -i on the iPad.
# A .deb is an "ar" of two tar files, so this needs no dpkg.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
python3 - "$(cat VERSION)" <<'P'
import gzip, io, sys, tarfile
v = sys.argv[1]

def pack(files):        # everything is root's, and the same files give the same package
    t = io.BytesIO()
    with tarfile.open(fileobj=t, mode='w', format=tarfile.USTAR_FORMAT) as tar:
        dirs = set()
        for name, mode, data in files:
            parts = name.split('/')[:-1]
            for i in range(1, len(parts) + 1):
                d = '/'.join(parts[:i])
                if d not in dirs:
                    dirs.add(d)
                    e = tarfile.TarInfo('./' + d); e.type = tarfile.DIRTYPE; e.mode = 0o755; e.gname = 'wheel'; e.uname = 'root'
                    tar.addfile(e)
            e = tarfile.TarInfo('./' + name); e.mode = mode; e.size = len(data); e.uname = 'root'; e.gname = 'wheel'
            tar.addfile(e, io.BytesIO(data))
    return gzip.compress(t.getvalue(), 9, mtime=0)

read = lambda p: open(p, 'rb').read()
app = 'Applications/ImmichFrame.app/'
data = pack([(app + 'ImmichFrame', 0o755, read('build/ImmichFrame.app/ImmichFrame'))]
    + [(app + f, 0o644, read('build/ImmichFrame.app/' + f)) for f in ('Info.plist', 'icon.png', 'icon@2x.png', 'page.html')]
    + [('Library/LaunchDaemons/org.immichframe.keeper.plist', 0o644, read('pkg/org.immichframe.keeper.plist')),
       ('usr/libexec/immichframe-keeper', 0o755, read('build/immichframe-keeper')),
       ('usr/libexec/immichframe-keeper.entitlements', 0o644, read('pkg/keeper.entitlements'))])
control = pack([('control', 0o644, read('pkg/deb/control').replace(b': VERSION', b': ' + v.encode()))]
    + [(f, 0o755, read('pkg/deb/' + f)) for f in ('preinst', 'postinst', 'prerm', 'postrm')])
out = f'build/PhotoFrame-{v}-ios9.deb'
with open(out, 'wb') as f:
    f.write(b'!<arch>\n')
    for name, d in (('debian-binary', b'2.0\n'), ('control.tar.gz', control), ('data.tar.gz', data)):
        f.write(f'{name:<16}{0:<12}{0:<6}{0:<6}{"100644":<8}{len(d):<10}`\n'.encode() + d + b'\n' * (len(d) % 2))
print('ok:', out, len(data) + len(control), 'bytes')
P
