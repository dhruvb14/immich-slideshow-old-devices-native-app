#!/bin/bash
# ./install.sh IPAD_IP            install or update the app and the keeper
# ./install.sh IPAD_IP remove     take both off again (photos and settings too)
# Settings already on the iPad are kept; sources.local.json is used only when
# there are none yet.
set -euo pipefail
trap 'echo "FAILED at line $LINENO: nothing more was done. Just restarted? Give the iPad a minute and run this again." >&2' ERR
cd "$(dirname "$0")"
IP=${1:?usage: install.sh IPAD_IP [remove]}
ipad() { ssh -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR -o HostKeyAlgorithms=+ssh-rsa \
	-o PubkeyAcceptedAlgorithms=+ssh-rsa -i "${KEY:-$HOME/.ssh/id_rsa}" "root@$IP" "$@"; }
PL=/Library/LaunchDaemons/org.immichframe.keeper.plist
D=/var/mobile/Library/ImmichFrame
STOP="[ -f $PL ] && launchctl unload $PL 2>/dev/null; killall ImmichFrame 2>/dev/null"

if [ "${2:-}" = remove ]; then
	ipad "$STOP; rm -rf /Applications/ImmichFrame.app $PL /usr/libexec/immichframe-keeper $D; su mobile -c uicache; true"
	echo "removed"; exit
fi
[ -x build/ImmichFrame.app/ImmichFrame ] || ./build.sh
S=/var/root/immichframe-new
ipad "rm -rf $S; mkdir -p $S"
COPYFILE_DISABLE=1 tar czf - --no-xattrs -C build ImmichFrame.app immichframe-keeper -C ../pkg keeper.entitlements org.immichframe.keeper.plist | ipad "tar xzf - -C $S"
if [ -f sources.local.json ]; then ipad "cat > $S/config.json" < sources.local.json; fi
ipad "set -e
cd $S
ldid -S ImmichFrame.app/ImmichFrame
ldid -Skeeper.entitlements immichframe-keeper
( set +e; $STOP; true )
mkdir -p $D
if [ -f config.json ] && [ ! -f $D/config.json ]; then cp config.json $D/config.json; fi
chown -R mobile:mobile $D
rm -rf /Applications/ImmichFrame.app
cp -R ImmichFrame.app /Applications/
chown -R root:wheel /Applications/ImmichFrame.app
chmod 755 /Applications/ImmichFrame.app /Applications/ImmichFrame.app/ImmichFrame
cp immichframe-keeper /usr/libexec/immichframe-keeper; chown root:wheel /usr/libexec/immichframe-keeper; chmod 755 /usr/libexec/immichframe-keeper
cp org.immichframe.keeper.plist $PL; chown root:wheel $PL; chmod 644 $PL
cd /
su mobile -c uicache
launchctl load $PL
rm -rf $S; sync"
echo "installed on $IP"
