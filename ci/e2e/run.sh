#!/bin/bash
# End-to-end test of eap_proxy on Python 2.7.13, run in the container built
# from this directory's Dockerfile:
#
#   docker build -t eap-proxy-e2e ci/e2e
#   docker run --rm --init --network none --cap-add NET_ADMIN \
#       -v "$PWD:/src:ro" eap-proxy-e2e /src/ci/e2e/run.sh
#
# The container stands in for the ER-4: eth0 faces the ONT, eth0.0 is the WAN
# VLAN with the public address, and eth2 faces the AT&T router. Their far
# ends, ont and att, are where this script plays the ONT and the AT&T router.
set -euo pipefail

SRC=${SRC:-/src}  # the repo checkout
HERE=$(cd "$(dirname "$0")" && pwd)
PIDFILE=/var/run/eap_proxy.pid
SYSLOG=/tmp/syslog
export DHCLIENT_LOG=/tmp/dhclient.log  # the stand-in dhclient writes here
GATEWAY=192.0.2.1
# The command line the ER-4 runs eap_proxy with
CMDLINE="/usr/bin/python /config/scripts/eap_proxy.py eth0 eth2 --restart-dhcp"
CMDLINE+=" --ignore-when-wan-up --ignore-logoff --ping-gateway --daemon"
CMDLINE+=" --pidfile $PIDFILE --syslog"

failures=0
check() {  # check DESCRIPTION COMMAND...
  local what=$1
  shift
  if "$@"; then
    echo "ok   $what"
  else
    echo "FAIL $what"
    failures=$((failures + 1))
  fi
}
not() { ! "$@"; }
eapol() { python "$HERE/eapol.py" "$@"; }
wan_up() { ip addr add "$GATEWAY/32" dev isp; }  # the gateway answers pings
wan_down() { ip addr del "$GATEWAY/32" dev isp; }
cmdline_of() { tr '\0' ' ' <"/proc/$1/cmdline" | sed 's/ $//'; }
gone() {  # gone PID: wait for PID to exit
  for _ in {1..50}; do
    kill -0 "$1" 2>/dev/null || return 0
    sleep 0.1
  done
  return 1
}
settle() {  # settle PID: if PID restarted its relay, wait until it's back
  local starts restarts
  for _ in {1..150}; do
    starts=$(grep -c "eap_proxy\[$1\]: starting proxy_loop" "$SYSLOG")
    restarts=$(grep -c "eap_proxy\[$1\]: .*restarting in" "$SYSLOG" || true)
    ((starts > restarts)) && return 0
    sleep 0.1
  done
}
dhclient_ran_clean() {  # dhclient ran, and inherited no sockets
  grep -q '^dhclient -q -nw .* eth0\.0$' "$DHCLIENT_LOG" &&
    not grep -q 'socket:' "$DHCLIENT_LOG"
}
wait_for_proxy() {  # wait_for_proxy [OLD_PID]: print a new eap_proxy's PID
  local pid
  for _ in {1..100}; do
    pid=$(head -n 1 "$PIDFILE" 2>/dev/null || true)
    if [[ -n "$pid" && "$pid" != "${1:-}" ]] &&
      grep -q "eap_proxy\[$pid\]: starting proxy_loop" "$SYSLOG"; then
      echo "$pid"
      return 0
    fi
    sleep 0.1
  done
  return 1
}
dump() {
  echo "--- syslog"
  cat "$SYSLOG"
  echo "--- dhclient calls"
  cat "$DHCLIENT_LOG"
  echo "--- processes"
  ps -eo pid,ppid,args
}

echo "$(python --version 2>&1) on Debian $(</etc/debian_version)"

# The router's interfaces. eth0.0 is a veth too, since a container can't
# load the 8021q module; eap_proxy only reads its address and route.
ip link add eth0 type veth peer name ont
ip link add eth2 type veth peer name att
ip link add eth0.0 type veth peer name isp
for dev in eth0 ont eth2 att eth0.0 isp; do ip link set "$dev" up; done
ip addr add 192.0.2.2/24 dev eth0.0
ip route add default via "$GATEWAY" dev eth0.0  # nothing answers: WAN down

# --daemon logs to syslog
: >"$SYSLOG"
python "$HERE/syslogd.py" /dev/log "$SYSLOG" &
for _ in {1..50}; do
  [[ -S /dev/log ]] && break
  sleep 0.1
done

# A stand-in dhclient that logs how it was run and the fds it inherited
: >"$DHCLIENT_LOG"
cat >/sbin/dhclient <<'EOF'
#!/bin/sh
{
  echo "dhclient $*"
  for fd in /proc/$$/fd/*; do echo "  fd ${fd##*/} -> $(readlink "$fd")"; done
} >>"$DHCLIENT_LOG"
EOF
chmod 755 /sbin/dhclient

# Install the files where copy_to_router.sh puts them
mkdir -p /config/scripts/post-config.d
install -m 755 "$SRC/eap_proxy.py" /config/scripts/eap_proxy.py
install -m 755 "$SRC/eap_proxy.sh.example" \
  /config/scripts/post-config.d/eap_proxy.sh

# Start it as the README says, over a world-writable pidfile left behind by
# a process that's gone
echo 99999 >"$PIDFILE"
chmod 666 "$PIDFILE"
/config/scripts/post-config.d/eap_proxy.sh
if ! pid=$(wait_for_proxy); then
  echo "FAIL eap_proxy didn't start"
  dump
  exit 1
fi
check "startup script runs eap_proxy with the router's command line" \
  test "$(cmdline_of "$pid")" = "$CMDLINE"
check "the leftover pidfile is replaced, with mode 644" \
  test "$(stat -c %a "$PIDFILE")" = 644

check "router EAPOL-Start reaches the ONT while the WAN is down" \
  eapol start att ont relayed
check "ONT EAP-Request reaches the router" eapol request ont att relayed
check "router EAPOL-Logoff is dropped (--ignore-logoff)" \
  eapol logoff att ont dropped

: >"$DHCLIENT_LOG"
check "ONT EAP-Success reaches the router" eapol success ont att relayed
check "EAP-Success with the WAN down restarts dhclient on eth0.0," \
  grep -q '^dhclient -q -nw .* eth0\.0$' "$DHCLIENT_LOG"
check "  which inherits no sockets from eap_proxy" dhclient_ran_clean

wan_up
check "router EAPOL-Start is dropped while the WAN is up" \
  eapol start att ont dropped
: >"$DHCLIENT_LOG"
check "ONT EAP-Success reaches the router" eapol success ont att relayed
check "EAP-Success with the WAN up leaves dhclient alone" \
  test ! -s "$DHCLIENT_LOG"
wan_down

# The last two can make an unfixed eap_proxy restart its relay, so each
# waits for it to come back
check "a truncated EAP packet from the ONT is relayed" \
  eapol truncated ont att relayed
settle "$pid"

ip route add unreachable "$GATEWAY/32"
check "router EAPOL-Start is relayed when the WAN ping gets 'no route'," \
  eapol start att ont relayed
check "  and the ping error is logged" \
  grep -q "eap_proxy\[$pid\]: ping: .*No route to host" "$SYSLOG"
ip route del unreachable "$GATEWAY/32"
settle "$pid"

check "the relay never restarted" not grep -q 'restarting in' "$SYSLOG"
check "eap_proxy is still running" kill -0 "$pid"

# Re-running the startup script replaces the running eap_proxy
/config/scripts/post-config.d/eap_proxy.sh
if new=$(wait_for_proxy "$pid"); then
  check "re-running the startup script stops the old eap_proxy" gone "$pid"
  check "exactly one eap_proxy is left" \
    test "$(pgrep -fc /config/scripts/eap_proxy.py)" = 1
  check "the new eap_proxy (pid $new) relays" eapol start att ont relayed
else
  check "re-running the startup script starts a new eap_proxy" false
fi

if ((failures > 0)); then
  dump
  echo "$failures check(s) failed"
  exit 1
fi
echo "all checks passed"
