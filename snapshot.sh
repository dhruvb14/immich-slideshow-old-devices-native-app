#!/bin/bash
# ./snapshot.sh IPAD_IP [bar|settings|storage|staying|albums|mix]   save what the frame shows as
#                                              snapshot.png, or one of its panels
set -euo pipefail
cd "$(dirname "$0")"
IP=${1:?usage: snapshot.sh IPAD_IP [bar|settings|storage|staying|albums|mix]}
WHAT=${2:-screen}
case $WHAT in screen|bar|settings|storage|staying|albums|mix) ;; *) echo "no such panel: $WHAT" >&2; exit 2 ;; esac
D=/var/mobile/Library/ImmichFrame
ssh -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR -o HostKeyAlgorithms=+ssh-rsa \
	-o PubkeyAcceptedAlgorithms=+ssh-rsa -i "${KEY:-$HOME/.ssh/id_rsa}" "root@$IP" \
	"rm -f $D/snapshot.png; echo $WHAT > $D/snapshot-request; chown mobile $D/snapshot-request
	n=0; while [ ! -f $D/snapshot.png ] && [ \$n -lt 25 ]; do sleep 1; n=\$((n+1)); done; cat $D/snapshot.png" > snapshot.png
echo "saved snapshot.png"
