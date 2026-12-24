#!/bin/bash
# ./setup-ssh.sh IPAD_IP    put this Mac's public key on the iPad (asks for the
#                           iPad's root password once), then check that it works
set -euo pipefail
IP=${1:?usage: setup-ssh.sh IPAD_IP}
KEY=${KEY:-$HOME/.ssh/id_rsa}      # Cydia's OpenSSH 6.7 on iOS 9: RSA keys
OLD=(-o HostKeyAlgorithms=+ssh-rsa -o PubkeyAcceptedAlgorithms=+ssh-rsa)
[ -f "$KEY.pub" ] || ssh-keygen -t rsa -b 4096 -f "$KEY"
ssh "${OLD[@]}" "root@$IP" 'k=$(cat); mkdir -p /var/root/.ssh; f=/var/root/.ssh/authorized_keys; touch $f
grep -qF "$k" $f || echo "$k" >> $f; chmod 700 /var/root/.ssh; chmod 600 $f' < "$KEY.pub"
ssh "${OLD[@]}" -o BatchMode=yes -i "$KEY" "root@$IP" 'echo "ok: $(uname -m), key accepted"'
echo "Now change the default passwords: log in and run passwd, then passwd mobile."
