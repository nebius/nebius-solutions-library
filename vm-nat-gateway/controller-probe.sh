#!/bin/sh
# Fixed command for the controller's restricted SSH key. No caller input is run.
set -eu
case "$1" in
  gateway)
    [ "$(sysctl -n net.ipv4.ip_forward)" = 1 ]
    iptables -w 2 -t nat -C POSTROUTING -j VM_NAT
    iptables -w 2 -C FORWARD -j VM_NAT_FORWARD
    ;;
  client) ;;
  *) exit 2 ;;
esac
exec curl -4fsS --connect-timeout 3 --max-time 8 -o /dev/null https://docs.nebius.com
