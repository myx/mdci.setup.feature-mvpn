# MAGIC.md — setup.feature-mvpn

Maintainer notes. Users read `README.md`. How the packages compose: `../MAGIC.md`.

## How a fragment runs

- The deploy runs each fragment under `bash`, as a quoted heredoc evaluated in its own subshell with `set -e`. The shebang of a fragment is inert.
- So a fragment that ends with `exit 0` ends only itself, and a failing command stops the deploy.
- That heredoc is scanned again by bash: an unbalanced quote or parenthesis in a fragment stops the whole deploy script. A `case` arm is written with both parentheses.
- Every check in `sh-test/` runs a fragment in that same wrapping.

## Switches

- `feature-mvpn.0.switches.txt` is the first fragment. It stops the install unless each of `MVPN_IKEV2`, `MVPN_WIREGUARD`, `MVPN_AMNEZIAWG`, `MVPN_SSTP` and `MVPN_OPENVPN` is `yes` or `no`.
- `project.inf` gives no switch a value, and a check holds that.
- `MVPN_SSTP` set to `yes` stops the install: no server for it is in either package.
- `MVPN_OPENVPN` set to `yes` passes only where the deploy brings `mvpn-openvpn`, the files of `setup.machine-mvpn`. A node therefore serves no OpenVPN.
- A protocol set to `no` installs and writes nothing, and removes nothing a former deploy left.

## Settings files and rule files

- A protocol that is on writes `/usr/local/etc/mvpn/<protocol>.conf` whole: shell assignments of its port and pools, named `mvpn<Protocol>...`. The protocol names are `ike`, `wireguard` and `amneziawg`.
- `data/ipfw.d/ipfw-mvpn-<protocol>.sh` reaches every host through the FreeBSD floor, which places `data/ipfw.d` of every project in `/usr/local/etc/ipfw.d`. A rule file adds its rules only where its settings file stands.
- A rule file is sourced by a firewall script that sets `fwcmd`: the standard one of `myx.common` on a router, the own script of the machine on an mvpn server.
- The rule numbers are the ones a swan server has: 310 to 312 the IPv6 pools, 348 the AmneziaWG counter, 504 to 507 the ports. The text after `//` in a rule is kept by ipfw, and the traffic reports find a counter by it.
- Rule 230 of the IKE file jumps to 232, past the drops the standard script numbers 231. It takes only traffic of the IKE pool that arrives on `wan` and that IPsec decrypted (`ipsec`). It jumps instead of allowing, so later rules still apply. The machine script has no rule 231, so the jump passes over nothing there.
- The NAT rows of a pool are not here. They belong to the firewall script of the host that does the NAT.
- A fragment writes its settings file, `swanctl.conf`, `eap-radius.conf`, `wg0.conf` and `awg0.conf` to a temp file beside the target, then renames it over. An existing file keeps its owner, group and mode. `eap-radius.conf` is always 600.

## Server keys

- WireGuard: a conf the host holds keeps its key, and only its address line is renewed. A host with no conf takes `MVPN_WIREGUARD_PKEY` where the instance project holds it, else runs `wg genkey`.
- AmneziaWG: the conf is written whole on every deploy, and the application puts its peers back when it starts. The key is `MVPN_AMNEZIAWG_PKEY`, else the key of the conf the host holds, else `awg genkey`.
- `sh-scripts/mvpn-keys.fn.sh` reads the keys over the ssh target of the instance project as root, through `data/os-commands/mvpn-keys`, and writes them under `secrets/` of the project with mode 600. It prints no key and refuses a host key that differs from the file the project holds.
- New interface files and folders belong to root alone. The machine gives its service group the access.

## Against the package it came from

- The source is `setup.machine-mvpn` of `mel/mdci-packages-mel`. The templates under `data/mvpn-swanctl/` were cut from its strongSwan fragment by line range.
- The package serves IKEv2 only: it carries no IKEv1 connection and no XAuth section of that source.
- Deploy inputs are named `MVPN_`, where they were `SWAN_`. The fallbacks to `hostname` and to `ifconfig wan` are gone: a missing input stops the install.
- `eap-radius.conf` is closed to others, since it holds the RADIUS secret.
- Nothing here ran on a host yet.

## Scope

- The protocol data plane and the mesh: the switches, strongSwan with the IKEv2 connections and its RADIUS client settings, the WireGuard and AmneziaWG interfaces, one firewall rule file a protocol, and the membership of a host in a mesh.
- It holds no account store, no RADIUS server, no certificate owner and no application. `setup.machine-mvpn` adds those. A host that requires the feature alone must bring its own.
- It restarts no service of a protocol and does not put certificate names into `swanctl.conf`. The machine does both after it. `mvpn-mesh apply` restarts what its mesh change needs.
- It provides `standard/setup.feature-mvpn`.

## Mesh

- `builders/image-prepare/3881-mvpn-mesh-lists.sh` passes `sh-lib/MvpnMeshRead.awk` to the merged provides index read, and writes each row as it comes. It needs the index operation to return the `awk` status. One fault stops the build and writes no list.
- A list covers one mesh and one group, and is the same bytes for every member of it. Its `tinc` object is the form the manager reads from `swan-cluster.conf`.
- `mvpn-mesh apply <mesh>` takes the list on stdin, from the deploy fragment or from `mvpn-mesh-spread`. It refuses a list that does not name `hostname`, and a value outside the readable characters, since values go into scripts that root runs.
- The list is installed last, so `mvpn-mesh-status` calls a host current only after it was applied. A `restart-`, `sync-` or `manager-` file under `/usr/local/etc/mvpn` marks work the next run must finish.
- A tinc folder is owned by the mesh where `tinc.conf` holds `# mvpn-mesh <mesh>`. A folder with other content is refused, a network the former mesh hook wrote included.
- It keeps every other tinc network, WireGuard interface and peer. In `wg0.conf` it owns the block between `# mvpn-mesh <mesh> begin` and `end`.
- A client gets the interface `<mesh>`, routed to the mesh networks and node subnets alone.
- Routes are set by `tinc-up`, so a changed node restarts tinc of that mesh. No two-host test of adding a member ran.
- Where `/usr/local/etc/vpnmanager` exists, the list is written to `swan-cluster.conf`. A manager holds the list of one mesh.
- The mesh fragment is `exec-update-after`: a machine makes the manager folder in the first stage, after the fragments of the feature.
- `tinc` and `jq` come by `OS_PACKAGES`. `setup.feature-tincd` is not required: its fragment fails where `TINCD_NETWORK_NAME` is unset.
- `sh-lib/MvpnMeshRead.awk` with `-v serverMesh=<mesh>` prints the portal server list instead of the member lists, so `MvpnServerList.fn.sh` reads the rows under the same checks as the build.
- `sh-lib/MvpnMeshRead.awk` with `-v loginMesh=` prints the nodes a login is for, for `MvpnLogin.fn.sh`. `-v loginNamed=`, the `--node` hosts, narrows them to those alone.
