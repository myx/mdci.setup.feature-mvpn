# MAGIC.md — setup.feature-mvpn

Maintainer notes. Users read `README.md`. How the packages compose: `../MAGIC.md`.

## How a fragment runs

- The deploy runs each fragment under `bash`, as a quoted heredoc evaluated in its own subshell with `set -e`. The shebang of a fragment is inert.
- So a fragment that ends with `exit 0` ends only itself, and a failing command stops the deploy.
- That heredoc is scanned again by bash: an unbalanced quote or parenthesis in a fragment stops the whole deploy script. A `case` arm is written with both parentheses.
- Every check in `sh-test/` runs a fragment in that same wrapping.

## Switches

- `feature-mvpn.0.switches.txt` is the first fragment. It stops the install unless each of `MVPN_IKEV2`, `MVPN_IKEV1`, `MVPN_WIREGUARD`, `MVPN_AMNEZIAWG`, `MVPN_SSTP` and `MVPN_OPENVPN` is `yes` or `no`.
- `project.inf` gives no switch a value, and a check holds that.
- `MVPN_SSTP` or `MVPN_OPENVPN` set to `yes` stops the install: no server for either is in the package.
- A protocol set to `no` installs and writes nothing, and removes nothing a former deploy left.

## Settings files and rule files

- A protocol that is on writes `/usr/local/etc/mvpn/<protocol>.conf` whole: shell assignments of its port and pools, named `mvpn<Protocol>...`. The protocol names are `ike`, `wireguard` and `amneziawg`.
- `data/ipfw.d/ipfw-mvpn-<protocol>.sh` reaches every host through the FreeBSD floor, which places `data/ipfw.d` of every project in `/usr/local/etc/ipfw.d`. A rule file adds its rules only where its settings file stands.
- A rule file is sourced by a firewall script that sets `fwcmd`: the standard one of `myx.common` on a router, the own script of the machine on an mvpn server.
- The rule numbers are the ones a swan server has: 310 to 312 the IPv6 pools, 348 the AmneziaWG counter, 504 to 507 the ports. The text after `//` in a rule is kept by ipfw, and the traffic reports find a counter by it.
- The NAT rows of a pool are not here. They belong to the firewall script of the host that does the NAT.

## Server keys

- WireGuard: a conf the host holds keeps its key, and only its address line is renewed. A host with no conf takes `MVPN_WIREGUARD_PKEY` where the instance project holds it, else runs `wg genkey`.
- AmneziaWG: the conf is written whole on every deploy, and the application puts its peers back when it starts. The key is `MVPN_AMNEZIAWG_PKEY`, else the key of the conf the host holds, else `awg genkey`.
- `sh-scripts/mvpn-keys.fn.sh` reads the keys over the ssh target of the instance project as root, through `data/os-commands/mvpn-keys`, and writes them under `secrets/` of the project with mode 600. It prints no key and refuses a host key that differs from the file the project holds.
- New interface files and folders belong to root alone. The machine gives its service group the access.

## Against the package it came from

- The source is `setup.machine-mvpn` of `mel/mdci-packages-mel`. The templates under `data/mvpn-swanctl/` were cut from its strongSwan fragment by line range.
- With both IKE switches on, the assembled `swanctl.conf` is byte-identical to what that fragment writes for the same name and addresses.
- Deploy inputs are named `MVPN_`, where they were `SWAN_`. The fallbacks to `hostname` and to `ifconfig wan` are gone: a missing input stops the install.
- `eap-radius.conf` is closed to others, since it holds the RADIUS secret.
- Nothing here ran on a host yet.

## Scope

- The protocol data plane only: the switches, strongSwan with the IKEv2 and IKEv1 connections and its RADIUS client settings, the WireGuard and AmneziaWG interfaces, and one firewall rule file a protocol.
- It holds no account store, no RADIUS server, no certificate owner and no application. `setup.machine-mvpn` adds those. A host that requires the feature alone must bring its own.
- It restarts no service and does not put certificate names into `swanctl.conf`. The machine does both after it.
- It provides `standard/setup.feature-mvpn`.
