#!/bin/bash
# ./uninstall.sh IPAD_IP          take the app, its background job, the settings
#                                 and the photos saved on the iPad off again
# ./uninstall.sh IPAD_IP keep     the same, but leave settings and photos for a
#                                 later install.sh
# The photos on your server, the jailbreak and OpenSSH are not touched.
set -euo pipefail
IP=${1:?usage: uninstall.sh IPAD_IP [keep]}
D=/var/mobile/Library/ImmichFrame
PL=/Library/LaunchDaemons/org.immichframe.keeper.plist
DATA="$D /var/mobile/Library/Preferences/org.immichframe.app.plist"
case ${2:-} in
	'') ;;
	keep) DATA= ;;
	*) echo "usage: uninstall.sh IPAD_IP [keep]" >&2; exit 2 ;;
esac
# the job first: it would open the app again
ssh -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR -o HostKeyAlgorithms=+ssh-rsa \
	-o PubkeyAcceptedAlgorithms=+ssh-rsa -i "${KEY:-$HOME/.ssh/id_rsa}" "root@$IP" "
[ -f $PL ] && launchctl unload $PL 2>/dev/null
killall immichframe-keeper ImmichFrame 2>/dev/null
dpkg -s org.immichframe.app >/dev/null 2>&1 && dpkg -r org.immichframe.app      # installed as a package
rm -rf /Applications/ImmichFrame.app $PL /usr/libexec/immichframe-keeper /var/log/immichframe-keeper.log /var/root/immichframe-new $DATA
cd /; su mobile -c uicache
for f in /Applications/ImmichFrame.app $PL /usr/libexec/immichframe-keeper $DATA; do
	[ -e \$f ] && { echo \"still there: \$f\" >&2; exit 1; }
done; sync; true"
echo "removed from $IP${2:+, settings and photos kept}"
