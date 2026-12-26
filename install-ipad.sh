#!/bin/bash
# bash install-ipad.sh IPAD_IP    download the latest release and install it on a jailbroken
#                                 iPad with OpenSSH, from a Mac or Linux.  Updates it too.
#                                 Needs no other file of this repository.
# On Windows: install-ipad.cmd, which does the same.
set -euo pipefail
IP=${1:?usage: install-ipad.sh IPAD_IP    (on the iPad: Settings > Wi-Fi > the i)}
case $IP in -*|*[!0-9A-Za-z.:-]*) echo "not an address: $IP" >&2; exit 2 ;; esac
R=https://github.com/dhruvb14/immich-slideshow-old-devices-native-app/releases
V=$(curl -fsS -o /dev/null -w '%{redirect_url}' "$R/latest"); V=${V##*/v}
[ -n "$V" ] || { echo "found no release at $R" >&2; exit 1; }
D=$(mktemp -d); trap 'rm -rf "${D:?}"' EXIT
echo "Downloading Photo Frame $V..."
curl -fsSL -o "$D/p.deb" "$R/download/v$V/PhotoFrame-$V-ios9.deb" || {
	echo "release $V has no file for the iPad (yet): try again later" >&2; exit 1; }
echo "Installing on $IP. The password it asks for is the iPad's: alpine, unless you changed it."
# the iPad's OpenSSH is from 2014: ssh-rsa, and the option's name from before OpenSSH 8.5
ssh -o ConnectTimeout=15 -o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedKeyTypes=+ssh-rsa "root@$IP" \
	"cat > /tmp/p.deb && dpkg -i /tmp/p.deb; r=\$?; rm -f /tmp/p.deb; exit \$r" < "$D/p.deb" || {
	echo "Not installed. If ldid or uikittools is missing above: install Link Identity Editor or
UIKit Tools in Cydia, and run this again." >&2; exit 1; }
echo "Done: Photo Frame $V is on the iPad, and opens by itself."
