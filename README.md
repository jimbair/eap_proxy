# eap_proxy

[![ShellCheck](https://github.com/jimbair/eap_proxy/actions/workflows/shellcheck.yml/badge.svg)](https://github.com/jimbair/eap_proxy/actions/workflows/shellcheck.yml) [![Tests](https://github.com/jimbair/eap_proxy/actions/workflows/tests.yml/badge.svg)](https://github.com/jimbair/eap_proxy/actions/workflows/tests.yml) [![Dependabot Updates](https://github.com/jimbair/eap_proxy/actions/workflows/dependabot/dependabot-updates/badge.svg)](https://github.com/jimbair/eap_proxy/actions/workflows/dependabot/dependabot-updates)

eap_proxy lets an EdgeRouter bypass the AT&T router on AT&T Fiber. The AT&T router stays plugged into the EdgeRouter only to authenticate: eap_proxy relays its 802.1X (EAP) packets to and from the ONT.

This is my personal fork of [jaysoffian/eap_proxy](https://github.com/jaysoffian/eap_proxy). Jay Soffian wrote eap_proxy in 2017 and has since archived it. I still run it on an EdgeRouter 4 with EdgeOS v3.0.1 (Python 2.7.13), so I keep this fork for small fixes and to document my setup.

I only target Python 2.7 on EdgeOS v3.x. Known problems on Python 3, UniFi OS and generic Linux aren't fixed here.

- `main`, the default branch, has the changes listed below.
- `master` remains identical to the upstream's final state.

## Changes from upstream

- A WAN ping (`--ping-gateway` or `--ping-ip`) that fails with a socket error, such as no route, now counts as "WAN down" and is logged. Before, it dropped the EAP frame being handled and restarted the relay.
- A malformed EAPOL frame, an EAP packet too short for its own header, no longer crashes the relay. It's passed through like any other frame.
- `--daemon` no longer creates a world-writable pidfile, and `eap_proxy.sh.example` only passes a plain PID to `kill`.
- `eap_proxy.sh.example` now waits for the running eap_proxy to exit before it starts a new one. Before, re-running it could leave no eap_proxy running: the new one found the old one still alive and quit.
- `--restart-dhcp` no longer leaks eap_proxy's packet sockets into dhclient on Python 2.
- The [sample configuration](#sample-configuration) includes native IPv6 (DHCPv6-PD), from my upstream [PR #36](https://github.com/jaysoffian/eap_proxy/pull/36), which was never merged. It's updated to the config that works today.
- GitHub Actions runs an [end-to-end test](#testing) of eap_proxy on Python 2.7.13, plus ShellCheck.

## Setup

Firmware updates keep `/config`, where eap_proxy and its settings live, so you only need these steps after a factory reset or on a new router. If an update breaks something, for example by dropping Python 2, you can usually go back to the previous firmware, which EdgeOS keeps: run `show system image`, then `set system image default-boot` and `reboot`. To stay online while you rebuild, plug the AT&T router straight into the ONT.

These steps cover what eap_proxy needs. For the rest of your setup, keep a full config backup (System → Back Up Config in the web UI). Keep it private: it holds your MAC address, DUID and password hashes.

1. Run the Basic Setup wizard. Use `eth0` as the internet port, with DHCP and the default firewall but without IPv6, which the sample configuration adds. Put your LAN on `eth1` only, leaving `eth2` for the AT&T router. The wizard creates the `WAN_IN` and `WAN_LOCAL` firewall rules that the sample configuration uses.
2. On the router, run `configure` and `delete interfaces ethernet eth0 address dhcp`, since the WAN gets its address on `eth0.0` instead. Paste the [sample configuration](#sample-configuration), filling in the AT&T router's MAC address, its DUID and your LAN address, then run `commit`, `save` and `exit`.
3. In this repo on your computer, copy `eap_proxy.sh.example` to `eap_proxy.sh`. Its defaults (`IF_WAN=eth0` for the ONT, `IF_ROUTER=eth2` for the AT&T router) match the sample configuration, and `CONFIG_OPTIONS` and `DAEMON_OPTIONS` don't normally need changing.
4. Run `./copy_to_router.sh <router>`, where `<router>` is the router's SSH address, such as `ubnt@192.168.1.1`. It copies `eap_proxy.py` to `/config/scripts/`, and `eap_proxy.sh` to `/config/scripts/post-config.d/`, where EdgeOS runs it at every boot. If you copy them by hand instead, make both executable (`chmod 755`).
5. Connect the ONT to `eth0`, and connect the AT&T router to `eth2` using the port that normally goes to the ONT. Then start eap_proxy by rebooting, or with `sudo /config/scripts/post-config.d/eap_proxy.sh`.
6. Within a few minutes, `show interfaces` should show your public IPv4 address on `eth0.0` and, with IPv6, an address from your AT&T prefix on `eth1`. If not, check that eap_proxy is running (`ps aux | grep eap_proxy`), read its log (`sudo grep eap_proxy /var/log/messages`), and power-cycle the AT&T router so it authenticates again.

## Sample configuration

This is the generic part of my configuration, with the AT&T router's MAC address and DUID masked.

### IPv4

```
set interfaces ethernet eth0 description WAN
set interfaces ethernet eth0 duplex auto
set interfaces ethernet eth0 firewall in name WAN_IN
set interfaces ethernet eth0 firewall local name WAN_LOCAL
set interfaces ethernet eth0 speed auto
set interfaces ethernet eth0 vif 0 address dhcp
set interfaces ethernet eth0 vif 0 description 'WAN VLAN 0'
set interfaces ethernet eth0 vif 0 dhcp-options default-route update
set interfaces ethernet eth0 vif 0 dhcp-options default-route-distance 210
set interfaces ethernet eth0 vif 0 dhcp-options name-server update
set interfaces ethernet eth0 vif 0 firewall in name WAN_IN
set interfaces ethernet eth0 vif 0 firewall local name WAN_LOCAL
set interfaces ethernet eth0 vif 0 mac 'aa:bb:cc:dd:ee:ff'
set interfaces ethernet eth1 address 192.168.1.1/24
set interfaces ethernet eth1 description LAN
set interfaces ethernet eth1 duplex auto
set interfaces ethernet eth1 speed auto
set interfaces ethernet eth2 description 'AT&T router'
set interfaces ethernet eth2 duplex auto
set interfaces ethernet eth2 speed auto
set service nat rule 5010 description 'masquerade for WAN'
set service nat rule 5010 outbound-interface eth0.0
set service nat rule 5010 protocol all
set service nat rule 5010 type masquerade
set system offload ipv4 vlan enable
```

Update the MAC address for `eth0 vif 0` to that of your AT&T router, or let `eap_proxy` do it with the `--set-mac` option. I prefer to set it in my router config.

If your LAN isn't `192.168.1.1/24`, change that line to match it: `set` adds a second address to `eth1` rather than replacing the first.

Note the `set system offload ipv4 vlan enable` command or you'll have horrible routing performance.

Don't forget to update the rest of your config to reference `eth0.0` as your WAN interface as needed.

### IPv6

This part is optional. It adds native IPv6 by DHCPv6 prefix delegation.

```
set firewall ipv6-name WAN6_IN default-action drop
set firewall ipv6-name WAN6_IN description 'WAN to internal'
set firewall ipv6-name WAN6_IN enable-default-log
set firewall ipv6-name WAN6_IN rule 10 action accept
set firewall ipv6-name WAN6_IN rule 10 description 'Allow established/related'
set firewall ipv6-name WAN6_IN rule 10 state established enable
set firewall ipv6-name WAN6_IN rule 10 state related enable
set firewall ipv6-name WAN6_IN rule 20 action drop
set firewall ipv6-name WAN6_IN rule 20 description 'Drop invalid state'
set firewall ipv6-name WAN6_IN rule 20 log enable
set firewall ipv6-name WAN6_IN rule 20 state invalid enable
set firewall ipv6-name WAN6_IN rule 30 action accept
set firewall ipv6-name WAN6_IN rule 30 description 'Allow ICMPv6 destination-unreachable'
set firewall ipv6-name WAN6_IN rule 30 icmpv6 type destination-unreachable
set firewall ipv6-name WAN6_IN rule 30 protocol icmpv6
set firewall ipv6-name WAN6_IN rule 31 action accept
set firewall ipv6-name WAN6_IN rule 31 description 'Allow ICMPv6 packet-too-big'
set firewall ipv6-name WAN6_IN rule 31 icmpv6 type packet-too-big
set firewall ipv6-name WAN6_IN rule 31 protocol icmpv6
set firewall ipv6-name WAN6_IN rule 32 action accept
set firewall ipv6-name WAN6_IN rule 32 description 'Allow ICMPv6 time-exceeded'
set firewall ipv6-name WAN6_IN rule 32 icmpv6 type time-exceeded
set firewall ipv6-name WAN6_IN rule 32 protocol icmpv6
set firewall ipv6-name WAN6_IN rule 33 action accept
set firewall ipv6-name WAN6_IN rule 33 description 'Allow ICMPv6 parameter-problem'
set firewall ipv6-name WAN6_IN rule 33 icmpv6 type parameter-problem
set firewall ipv6-name WAN6_IN rule 33 protocol icmpv6
set firewall ipv6-name WAN6_IN rule 34 action accept
set firewall ipv6-name WAN6_IN rule 34 description 'Allow ICMPv6 echo-request'
set firewall ipv6-name WAN6_IN rule 34 icmpv6 type echo-request
set firewall ipv6-name WAN6_IN rule 34 limit burst 1
set firewall ipv6-name WAN6_IN rule 34 limit rate 600/minute
set firewall ipv6-name WAN6_IN rule 34 protocol icmpv6
set firewall ipv6-name WAN6_IN rule 35 action accept
set firewall ipv6-name WAN6_IN rule 35 description 'Allow ICMPv6 echo-reply'
set firewall ipv6-name WAN6_IN rule 35 icmpv6 type echo-reply
set firewall ipv6-name WAN6_IN rule 35 limit burst 1
set firewall ipv6-name WAN6_IN rule 35 limit rate 600/minute
set firewall ipv6-name WAN6_IN rule 35 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL default-action drop
set firewall ipv6-name WAN6_LOCAL description 'WAN to router'
set firewall ipv6-name WAN6_LOCAL enable-default-log
set firewall ipv6-name WAN6_LOCAL rule 10 action accept
set firewall ipv6-name WAN6_LOCAL rule 10 description 'Allow established/related'
set firewall ipv6-name WAN6_LOCAL rule 10 state established enable
set firewall ipv6-name WAN6_LOCAL rule 10 state related enable
set firewall ipv6-name WAN6_LOCAL rule 20 action drop
set firewall ipv6-name WAN6_LOCAL rule 20 description 'Drop invalid state'
set firewall ipv6-name WAN6_LOCAL rule 20 state invalid enable
set firewall ipv6-name WAN6_LOCAL rule 30 action accept
set firewall ipv6-name WAN6_LOCAL rule 30 description 'Allow ICMPv6 destination-unreachable'
set firewall ipv6-name WAN6_LOCAL rule 30 icmpv6 type destination-unreachable
set firewall ipv6-name WAN6_LOCAL rule 30 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 31 action accept
set firewall ipv6-name WAN6_LOCAL rule 31 description 'Allow ICMPv6 packet-too-big'
set firewall ipv6-name WAN6_LOCAL rule 31 icmpv6 type packet-too-big
set firewall ipv6-name WAN6_LOCAL rule 31 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 32 action accept
set firewall ipv6-name WAN6_LOCAL rule 32 description 'Allow ICMPv6 time-exceeded'
set firewall ipv6-name WAN6_LOCAL rule 32 icmpv6 type time-exceeded
set firewall ipv6-name WAN6_LOCAL rule 32 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 33 action accept
set firewall ipv6-name WAN6_LOCAL rule 33 description 'Allow ICMPv6 parameter-problem'
set firewall ipv6-name WAN6_LOCAL rule 33 icmpv6 type parameter-problem
set firewall ipv6-name WAN6_LOCAL rule 33 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 34 action accept
set firewall ipv6-name WAN6_LOCAL rule 34 description 'Allow ICMPv6 echo-request'
set firewall ipv6-name WAN6_LOCAL rule 34 icmpv6 type echo-request
set firewall ipv6-name WAN6_LOCAL rule 34 limit burst 5
set firewall ipv6-name WAN6_LOCAL rule 34 limit rate 5/second
set firewall ipv6-name WAN6_LOCAL rule 34 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 35 action accept
set firewall ipv6-name WAN6_LOCAL rule 35 description 'Allow ICMPv6 echo-reply'
set firewall ipv6-name WAN6_LOCAL rule 35 icmpv6 type echo-reply
set firewall ipv6-name WAN6_LOCAL rule 35 limit burst 5
set firewall ipv6-name WAN6_LOCAL rule 35 limit rate 5/second
set firewall ipv6-name WAN6_LOCAL rule 35 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 36 action accept
set firewall ipv6-name WAN6_LOCAL rule 36 description 'Allow ICMPv6 Router Advertisement'
set firewall ipv6-name WAN6_LOCAL rule 36 icmpv6 type router-advertisement
set firewall ipv6-name WAN6_LOCAL rule 36 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 37 action accept
set firewall ipv6-name WAN6_LOCAL rule 37 description 'Allow ICMPv6 Neighbor Solicitation'
set firewall ipv6-name WAN6_LOCAL rule 37 icmpv6 type neighbor-solicitation
set firewall ipv6-name WAN6_LOCAL rule 37 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 38 action accept
set firewall ipv6-name WAN6_LOCAL rule 38 description 'Allow ICMPv6 Neighbor Advertisement'
set firewall ipv6-name WAN6_LOCAL rule 38 icmpv6 type neighbor-advertisement
set firewall ipv6-name WAN6_LOCAL rule 38 protocol icmpv6
set firewall ipv6-name WAN6_LOCAL rule 50 action accept
set firewall ipv6-name WAN6_LOCAL rule 50 description 'Allow DHCPv6'
set firewall ipv6-name WAN6_LOCAL rule 50 destination port 546
set firewall ipv6-name WAN6_LOCAL rule 50 protocol udp
set firewall ipv6-name WAN6_LOCAL rule 50 source port 547
set firewall ipv6-receive-redirects disable
set firewall ipv6-src-route disable
set interfaces ethernet eth0 vif 0 dhcpv6-pd duid 'xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx:xx'
set interfaces ethernet eth0 vif 0 dhcpv6-pd pd 1 interface eth1 host-address '::1'
set interfaces ethernet eth0 vif 0 dhcpv6-pd pd 1 interface eth1 no-dns
set interfaces ethernet eth0 vif 0 dhcpv6-pd pd 1 interface eth1 prefix-id ':0'
set interfaces ethernet eth0 vif 0 dhcpv6-pd pd 1 interface eth1 service slaac
set interfaces ethernet eth0 vif 0 dhcpv6-pd pd 1 prefix-length 60
set interfaces ethernet eth0 vif 0 dhcpv6-pd rapid-commit disable
set interfaces ethernet eth0 vif 0 egress-qos '0:0'
set interfaces ethernet eth0 vif 0 firewall in ipv6-name WAN6_IN
set interfaces ethernet eth0 vif 0 firewall local ipv6-name WAN6_LOCAL
set interfaces ethernet eth0 vif 0 ipv6 dup-addr-detect-transmits 1
set system offload ipv6 forwarding enable
set system offload ipv6 vlan enable
```

Be sure to change the duid value to the duid of your AT&T router, or wait for the old lease to expire to get a fresh lease (about two weeks when I set this up in 2020). You can sniff the traffic from your AT&T router to find the duid, or generate one with a script like gen-duid.sh from pfatt on github. Like the MAC address, the duid is specific to your router, so it's masked here.

For firewall rules, note that the setup wizard creates rules named `WANv6_*` if you check the box to enable IPv6, whereas the above rules are `WAN6_*`.

This IPv6 config first appeared in my upstream [PR #36](https://github.com/jaysoffian/eap_proxy/pull/36) in 2020. It stopped working for me in April 2023 and has worked again since July 2026, on an EdgeRouter 4 running EdgeOS v3.0.1. Compared with the 2020 version, it adds `egress-qos '0:0'` on the WAN VLAN and drops `dhcpv6-pd prefix-only` and the dnsmasq router-advertisement options, since `service slaac` already sends router advertisements on `eth1`.

## Usage

```
usage: eap_proxy [-h] [--ping-gateway] [--ping-ip PING_IP]
                 [--ignore-when-wan-up] [--ignore-start] [--ignore-logoff]
                 [--restart-dhcp] [--set-mac] [--vlan-id VLAN_ID] [--daemon]
                 [--pidfile PIDFILE] [--syslog] [--run-as USER[:GROUP]]
                 [--promiscuous] [--debug] [--debug-packets]
                 IF_WAN IF_ROUTER

positional arguments:
  IF_WAN                interface of the AT&T ONT/WAN
  IF_ROUTER             interface of the AT&T router

optional arguments:
  -h, --help            show this help message and exit

checking whether WAN is up:
  --ping-gateway        normally the WAN is considered up if the IF_WAN VLAN
                        has an address; this option additionally requires that
                        there is a route via IF_WAN with a gateway (next-hop)
                        that responds to a ping
  --ping-ip PING_IP     normally the WAN is considered up if the IF_WAN VLAN
                        has an address; this option additionally requires that
                        PING_IP responds to a ping

ignoring router packets:
  --ignore-when-wan-up  ignore router packets when WAN is up (see --ping-
                        gateway)
  --ignore-start        always ignore EAPOL-Start from router
  --ignore-logoff       always ignore EAPOL-Logoff from router

configuring IF_WAN VLAN:
  --restart-dhcp        check whether WAN is up after receiving EAP-Success on
                        IF_WAN VLAN (see --ping-gateway); if not, restart
                        dhclient on IF_WAN VLAN
  --set-mac             set IF_WAN VLAN MAC (ether) address to router's MAC
                        address
  --vlan-id VLAN_ID     set IF_WAN VLAN ID (default is 0)

process management:
  --daemon              fork into background and attempt to run forever until
                        killed; implies --syslog
  --pidfile PIDFILE     record pid to PIDFILE
  --syslog              log to syslog instead of stderr
  --run-as USER[:GROUP]
                        switch to USER[:GROUP] after opening sockets;
                        incompatible with --daemon

debugging:
  --promiscuous         place interfaces into promiscuous mode instead of
                        multicast
  --debug               enable debug-level logging
  --debug-packets       print packets in hex format to assist with debugging;
                        implies --debug
```

## Testing

GitHub Actions runs two checks on every push to `main` and on pull requests:

- An end-to-end test, in `ci/e2e`, runs eap_proxy in a Debian 9 container, whose Python 2.7.13 matches EdgeOS v3.0.1's. The container has interfaces named like the router's, and `eap_proxy.sh.example` starts eap_proxy with its usual options. The test plays the ONT and the AT&T router. It checks relaying in both directions, the ignore options, the dhclient restart, the `eap_proxy.py` fixes listed above, and restarting through the startup script.
- ShellCheck checks the shell scripts.

You can run the end-to-end test yourself with Docker, from the top of the repo:

```
docker build -t eap-proxy-e2e ci/e2e
docker run --rm --init --network none --cap-add NET_ADMIN \
    -v "$PWD:/src:ro" eap-proxy-e2e /src/ci/e2e/run.sh
```
