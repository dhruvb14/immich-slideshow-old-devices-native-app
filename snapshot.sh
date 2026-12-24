#!/bin/bash
# ./snapshot.sh IPAD_IP [settings]   save what the frame shows as snapshot.png
set -euo pipefail
cd "$(dirname "$0")"
IP=${1:?usage: snapshot.sh IPAD_IP [settings]}
WHAT=screen; [ "${2:-}" = settings ] && WHAT=settings
D=/var/mobile/Library/ImmichFrame
ssh -o BatchMode=yes -o ConnectTimeout=10 -o LogLevel=ERROR -o HostKeyAlgorithms=+ssh-rsa \
	-o PubkeyAcceptedAlgorithms=+ssh-rsa -i "${KEY:-$HOME/.ssh/id_rsa}" "root@$IP" \
	"rm -f $D/snapshot.png; echo $WHAT > $D/snapshot-request; chown mobile $D/snapshot-request
	n=0; while [ ! -f $D/snapshot.png ] && [ \$n -lt 25 ]; do sleep 1; n=\$((n+1)); done; cat $D/snapshot.png" > snapshot.png
echo "saved snapshot.png"
