# setup.feature-mvpn

The VPN protocols of an mvpn server, as a feature a host bolts on: IKEv2 on strongSwan, WireGuard and AmneziaWG. `setup.machine-mvpn` requires it and adds everything else a whole server needs. A router can require it alone and carry some of the protocols.

## Switching a protocol

The instance project sets every switch, each on a line of its own. Nothing is on or off by default, and a switch that is unset or holds another word stops the install before anything is installed.

```
image-install:context-variable:MVPN_IKEV2:define:yes \
image-install:context-variable:MVPN_WIREGUARD:define:yes \
image-install:context-variable:MVPN_AMNEZIAWG:define:no \
image-install:context-variable:MVPN_SSTP:define:no \
image-install:context-variable:MVPN_OPENVPN:define:no \
```

`MVPN_SSTP` and `MVPN_OPENVPN` must be `no`: the package has no server for either yet, and `yes` stops the install.

## What a protocol needs

| Protocol | The instance project gives | Has a default |
| --- | --- | --- |
| IKEv2 | `MVPN_NAME`, `MVPN_IPV4`, `MVPN_IPV6`, `MVPN_RADIUS_ADDRESS`, `MVPN_RADIUS_SECRET`, `MVPN_POOL_IPV4_IKE`, `MVPN_POOL_IPV6_IKE`, and a ports tree on the host | |
| WireGuard | `MVPN_POOL_IPV4_WIREGUARD`, `MVPN_POOL_IPV6_WIREGUARD` | `MVPN_WIREGUARD_PORT` |
| AmneziaWG | `MVPN_AMNEZIAWG_PORT`, `MVPN_POOL_IPV4_AMNEZIAWG`, `MVPN_POOL_IPV6_AMNEZIAWG` | the nine `MVPN_AMNEZIAWG_J*`, `_S*` and `_H*` values |

A missing one stops the fragment of its protocol with a message that names it.

On a router with the standard firewall of `myx.common`, IKEv2 clients pass the drop of `10.0.0.0/8` on `wan`: only what IPsec decrypted, from the IKE pool.

## Server keys

A tunnel makes its own server key on the host at the first deploy and keeps it there. `mvpn-keys.fn.sh <instance project path under source>` then brings the keys into `secrets/` of the instance project and names the `project.inf` lines to add. With those lines in, a rebuilt host gets the same keys. The command prints no key.

## A mesh

A mesh joins hosts over an open network. A node runs tinc and connects to every other node. A client is this feature connecting by WireGuard to one node. A host is in a mesh because `mvpn-mesh` rows say so, and by no other switch.

One project declares the mesh, a line each under `Provides`:

```
mvpn-mesh:<mesh>:network4:10.255.0.0/24 \
mvpn-mesh:<mesh>:network6:fc10:ffff::/64 \
mvpn-mesh:<mesh>:port:656 \
mvpn-mesh:<mesh>:mtu:1420 \
```

The mesh name is at most 14 characters of `a-z`, `0-9` and `-`, starting with a letter. Each member project says, under `Provides`:

| Row, after `mvpn-mesh:<mesh>:` | Says | Needed |
| --- | --- | --- |
| `member:<host>` | the name the host answers to as `hostname` | yes |
| `role:node` or `role:client` | what it is in the mesh | yes |
| `ip4:<address>`, `ip6:<address>` | its address in the mesh networks | yes |
| `group:<name>` | members of one group know each other; without it the group is `default` | no |
| `subnet4:<cidr>`, `subnet6:<cidr>` | what a node routes to the mesh; it holds the pools of the node | with pools |
| `via:<node host>` | the node a client connects to | where several nodes serve WireGuard |
| `external:<host>` | a member the workspace does not deploy | for such a member |
| `name:<name>` | what a portal calls the server; without it the host | no |
| `country:<name>` | the country a portal shows, `_` for a space; an external server is listed only with it | no |
| `keyword:<word>` | the keyword a portal user needs to see the server | no |

A member project that the workspace deploys also takes its built list:

```
image-prepare:sync-export-files:<project path>/mvpn-mesh:mvpn-mesh
image-install:deploy-sync-files:mvpn-mesh:/usr/local/mdci-files/mvpn-mesh
```

Its public key stands in `keys/mvpn-mesh/<mesh>.pub` of the member project. A node that clients connect to also has `keys/mvpn-mesh/<mesh>.wg.pub`, the public key of its WireGuard server. A client sets every protocol switch to `no`.

The commands of the rig:

- `mvpn-mesh-keys.fn.sh <instance project path under source>` reads the public keys of a member from its host into `keys/mvpn-mesh/`, making a key the host lacks. Build after it.
- `mvpn-mesh-spread.fn.sh <mesh>` brings every member the list of the last build and applies it there.
- `mvpn-mesh-status.fn.sh <mesh>` says which member holds that list.
- `MvpnLogin.fn.sh <mesh> <user> <device> [--exit <node host>]` makes a login, or resets the password of one that stands. It runs `mvpn-login` on each node of the group that serves a protocol, with one new password on the input of the connection, and prints the password and the profiles. Where the serving nodes are in several groups, `--exit` says which one.

On a host, `mvpn-login <user> <device> [--exit <node>]`, run as root, does the same for that host alone. It needs the login store of the manager, which `setup.machine-mvpn` installs: a host without it says so and makes nothing.

`MvpnServerList.fn.sh <mesh>` prints the server list of a portal, built from the rows of the workspace, as `{"servers":[{"name","host","keyword","country"}]}`. It lists each node that serves a protocol, and an external node that has a `country` row. It reaches no host.

A deploy applies the lists by itself. A node restarts tinc of the one mesh whose files changed, and says so.

## What is here

- `host/install/` — the switches fragment, one fragment a protocol family, then the mesh fragment.
- `builders/image-prepare/`, `sh-lib/` — the reader of the mesh rows, which builds the lists.
- `data/os-commands/mvpn-mesh`, `data/sudoers.d/` — makes a host a member from its list; `mdci` may run it as root.
- `data/os-commands/mvpn-mesh-key` — the host half of the mesh key command.
- `data/os-commands/mvpn-login`, `sh-scripts/MvpnLogin.fn.sh` — the two halves of the login command.
- `data/mvpn-swanctl/` — the strongSwan templates the IKE fragment fills.
- `data/ipfw.d/` — one firewall rule file a protocol. The FreeBSD floor places them on every host, and each adds its rules only where its protocol is installed.
- `data/os-commands/mvpn-keys`, `sh-scripts/mvpn-keys.fn.sh` — the two halves of the key command.
- `sh-test/` — the checks. Each runs with `bash <file>` and needs no host.

Depth is in `MAGIC.md`.
