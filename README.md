# setup.feature-mvpn

The VPN protocols of an mvpn server, as a feature a host bolts on: IKEv2 and IKEv1 on strongSwan, WireGuard and AmneziaWG. `setup.machine-mvpn` requires it and adds everything else a whole server needs. A router can require it alone and carry some of the protocols.

## Switching a protocol

The instance project sets every switch, each on a line of its own. Nothing is on or off by default, and a switch that is unset or holds another word stops the install before anything is installed.

```
image-install:context-variable:MVPN_IKEV2:define:yes \
image-install:context-variable:MVPN_IKEV1:define:no \
image-install:context-variable:MVPN_WIREGUARD:define:yes \
image-install:context-variable:MVPN_AMNEZIAWG:define:no \
image-install:context-variable:MVPN_SSTP:define:no \
image-install:context-variable:MVPN_OPENVPN:define:no \
```

`MVPN_SSTP` and `MVPN_OPENVPN` must be `no`: the package has no server for either yet, and `yes` stops the install.

## What a protocol needs

| Protocol | The instance project gives | Has a default |
| --- | --- | --- |
| IKEv2, IKEv1 | `MVPN_NAME`, `MVPN_IPV4`, `MVPN_IPV6`, `MVPN_RADIUS_ADDRESS`, `MVPN_RADIUS_SECRET`, `MVPN_POOL_IPV4_IKE`, `MVPN_POOL_IPV6_IKE`, and a ports tree on the host | |
| WireGuard | `MVPN_POOL_IPV4_WIREGUARD`, `MVPN_POOL_IPV6_WIREGUARD` | `MVPN_WIREGUARD_PORT` |
| AmneziaWG | `MVPN_AMNEZIAWG_PORT`, `MVPN_POOL_IPV4_AMNEZIAWG`, `MVPN_POOL_IPV6_AMNEZIAWG` | the nine `MVPN_AMNEZIAWG_J*`, `_S*` and `_H*` values |

A missing one stops the fragment of its protocol with a message that names it.

## Server keys

A tunnel makes its own server key on the host at the first deploy and keeps it there. `mvpn-keys.fn.sh <instance project path under source>` then brings the keys into `secrets/` of the instance project and names the `project.inf` lines to add. With those lines in, a rebuilt host gets the same keys. The command prints no key.

## What is here

- `host/install/` — the switches fragment, then one fragment a protocol family.
- `data/mvpn-swanctl/` — the strongSwan templates the IKE fragment fills.
- `data/ipfw.d/` — one firewall rule file a protocol. The FreeBSD floor places them on every host, and each adds its rules only where its protocol is installed.
- `data/os-commands/mvpn-keys`, `sh-scripts/mvpn-keys.fn.sh` — the two halves of the key command.
- `sh-test/` — the checks. Each runs with `bash <file>` and needs no host.

Depth is in `MAGIC.md`.
