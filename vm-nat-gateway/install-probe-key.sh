#!/bin/bash
# Usage: sudo bash install-probe-key.sh client|gateway "PUBLIC_KEY" "CONTROLLER_IP"
set -euo pipefail
mode=$1
public_key=$2
controller_ip=$3
case "$mode" in client|gateway) ;; *) exit 2 ;; esac
[[ "$controller_ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || exit 2
[[ "$public_key" == ssh-ed25519\ * ]] || exit 2
install -m 755 /tmp/controller-probe.sh /usr/local/sbin/controller-probe
install -d -m 700 -o ubuntu -g ubuntu /home/ubuntu/.ssh
keyfile=/home/ubuntu/.ssh/authorized_keys
touch "$keyfile"
if ! grep -Fq "$public_key" "$keyfile"; then
  printf 'from="%s",restrict,command="sudo /usr/local/sbin/controller-probe %s" %s\n' \
    "$controller_ip" "$mode" "$public_key" >> "$keyfile"
fi
chown ubuntu:ubuntu "$keyfile"
chmod 600 "$keyfile"
if [ "$mode" = gateway ]; then
  iptables -w -C VM_NAT_INPUT -s "$controller_ip/32" -p tcp --dport 22 -j ACCEPT 2>/dev/null ||
    iptables -w -I VM_NAT_INPUT 1 -s "$controller_ip/32" -p tcp --dport 22 -j ACCEPT
  install -d /etc/systemd/system/vm-nat.service.d
  printf '[Service]\nExecStartPost=/bin/sh -c "iptables -w -C VM_NAT_INPUT -s %s/32 -p tcp --dport 22 -j ACCEPT 2>/dev/null || iptables -w -I VM_NAT_INPUT 1 -s %s/32 -p tcp --dport 22 -j ACCEPT"\n' \
    "$controller_ip" "$controller_ip" > /etc/systemd/system/vm-nat.service.d/controller.conf
  systemctl daemon-reload
fi
