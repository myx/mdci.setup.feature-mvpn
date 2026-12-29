#!/usr/bin/env bash
#
# The host command mvpn-mesh apply, run with /usr/local/etc and /var/run moved
# into the check folder and host commands as stubs. jq, awk and base64 are the
# host's own.

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
meshCommand="$featureRoot/data/os-commands/mvpn-mesh"
[ -f "$meshCommand" ] || { echo 'FAIL no mvpn-mesh command to check' ; exit 1 ; }
[ -f "$featureRoot/data/ipfw.d/ipfw-mvpn-mesh.sh" ] || { echo 'FAIL no mesh firewall rule file to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnMeshApplyCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir -p "$checkRoot/bin"
for stubName in service sysctl kldload ipfw pkg logger route wg-quick ; do
	printf '%s\n' '#!/bin/sh' "echo \"$stubName \$*\" >> \"$checkRoot/calls.log\"" "[ \"\${STUB_FAIL:-}\" != $stubName ]" > "$checkRoot/bin/$stubName"
done
printf '%s\n' '#!/bin/sh' 'echo "$STUB_HOST"' > "$checkRoot/bin/hostname"
printf '%s\n' '#!/bin/sh' '[ "${STUB_FAIL:-}" != sysrc ] || exit 1' "[ \"\$1\" != -n ] || { sed -n \"s/^\$2=//p\" \"$checkRoot/rc.conf\" ; exit 0 ; }" "for word ; do sed \"/^\${word%%=*}=/d\" \"$checkRoot/rc.conf\" > \"$checkRoot/rc.new\" ; echo \"\$word\" >> \"$checkRoot/rc.new\" ; mv \"$checkRoot/rc.new\" \"$checkRoot/rc.conf\" ; done" > "$checkRoot/bin/sysrc"
# the daemon of the stub is a sleep, and it goes a second after it is told to
cat > "$checkRoot/bin/tincd" <<-EOF
	#!/bin/sh
	echo "tincd \$*" >> "$checkRoot/calls.log"
	pidFile="$checkRoot/run/tinc.\$2.pid"
	case "\$*" in
		*-K*) echo private > "$checkRoot/etc/tinc/\$2/rsa_key.priv" ;;
		*-k*) oldPid="\$( cat "\$pidFile" )" ; echo "\$oldPid" > "$checkRoot/run/old.pid" ; rm -f "\$pidFile" ; ( sleep 1 ; kill "\$oldPid" ) > /dev/null 2>&1 & ;;
		*)
			[ "\${STUB_FAIL:-}" != tincd ] || exit 1
			[ ! -f "$checkRoot/run/old.pid" ] || ! kill -0 "\$( cat "$checkRoot/run/old.pid" )" 2> /dev/null || echo "tincd started over a running one" >> "$checkRoot/calls.log"
			sleep 20 > /dev/null 2>&1 &
			echo "\$!" > "\$pidFile"
		;;
	esac
EOF
printf '%s\n' '#!/bin/sh' 'case "$*" in *-check*) grep -q private "$3" ;; *) [ "${STUB_FAIL:-}" != openssl ] && echo "PEM $( cat )" ;; esac' > "$checkRoot/bin/openssl"
printf '%s\n' '#!/bin/sh' "echo \"wg \$*\" >> \"$checkRoot/calls.log\"" 'case "$1" in genkey) echo made-key ;; show) exit "${STUB_WG_DOWN:-0}" ;; syncconf) cat > /dev/null ; [ "${STUB_FAIL:-}" != syncconf ] ;; esac' > "$checkRoot/bin/wg"
chmod +x "$checkRoot/bin"/*
failCount=0

check() {
	if eval "$2" ; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failCount=$(( failCount + 1 ))
	fi
}

# the command and the files that stand beside it
for meshFile in "$meshCommand" "$meshCommand"-wg0 "$meshCommand"-rows.jq "$meshCommand"-block.awk ; do
	sed -e "s|^PATH=|PATH=$checkRoot/bin:$PATH:|" -e "s|/usr/local/etc/|$checkRoot/etc/|g" -e "s|/usr/local/etc\([ \"]\)|$checkRoot/etc\1|g" -e "s|/var/run/|$checkRoot/run/|g" "$meshFile" > "$checkRoot/${meshFile##*/}"
done

# the command that takes the lists into the firewall is a stub: it says whether the list stood by then
printf '%s\n' '#!/bin/sh' "[ ! -s \"$checkRoot/etc/mvpn/mesh/fx.json\" ] || echo 'mvpn-mesh-table after the list' >> \"$checkRoot/calls.log\"" > "$checkRoot/mvpn-mesh-table"
chmod +x "$checkRoot/mvpn-mesh-table"

freshHost() {
	rm -rf -- "$checkRoot/etc" "$checkRoot/run"
	mkdir -p "$checkRoot/etc" "$checkRoot/run"
	printf '%s\n' 'tincd_cfg=tap-l6' 'wireguard_interfaces=wg9' > "$checkRoot/rc.conf"
	: > "$checkRoot/calls.log"
}

# $1 host name, stdin the list, the rest the arguments
runApply() {
	local hostName="$1" ; shift
	: > "$checkRoot/calls.log"
	env -i PATH="$checkRoot/bin:$PATH" STUB_HOST="$hostName" STUB_FAIL="${STUB_FAIL:-}" sh "$checkRoot/mvpn-mesh" "$@" > "$checkRoot/run.out" 2>&1
}

meshHead='{"mesh":{"name":"fx","group":"default","network4":"10.255.0.0/24","network6":"fc10:ffff::/64","port":"656","mtu":"1420"},"tinc":{'
nodeA='"a.fx.test":{"ip":"10.255.0.1","ip6":"fc10:ffff::1","subnet":"10.1.0.0/16","subnet6":"fd00:1::/64","key":"a2V5QQ==","wgKey":"wgA=","wgPort":"40999","protocols":["wireguard"]}'
nodeB='"b-2.fx.test":{"ip":"10.255.0.2","ip6":"fc10:ffff::2","subnet":"10.2.0.0/16","subnet6":"fd00:2::/64","key":"a2V5Qg==","wgKey":"","wgPort":"","protocols":[]}'
meshTail='},"clients":{"c.fx.test":{"ip":"10.255.0.100","ip6":"fc10:ffff::100","via":"a.fx.test","key":"clientPub="}}}'
listFull="$meshHead$nodeA,$nodeB$meshTail"
listTwo="$meshHead$nodeA$meshTail"

freshHost
check "a list that does not name the host is refused, and nothing is written" '! runApply other.fx.test apply fx <<< "$listFull" && grep -q "ERROR: mvpn-mesh: other.fx.test is no member" "$checkRoot/run.out" && [ -z "$( ls -A "$checkRoot/etc" )" ]'
check "a list of another mesh is refused" '! runApply a.fx.test apply other <<< "$listFull" && grep -q "ERROR: mvpn-mesh: the list is not of the mesh other" "$checkRoot/run.out" && [ -z "$( ls -A "$checkRoot/etc" )" ]'
check "a value the shell would read is refused" '! runApply a.fx.test apply fx <<< "${listFull/10.1.0.0\/16/\$(id)}" && grep -q "ERROR: mvpn-mesh: the list holds a value" "$checkRoot/run.out" && [ -z "$( ls -A "$checkRoot/etc" )" ]'
check "a mesh name that is a path is refused" '! runApply a.fx.test apply ../x <<< "$listFull" && grep -q "ERROR: mvpn-mesh: no mesh name" "$checkRoot/run.out"'
check "a mesh name with a capital is refused under a UTF-8 locale too" '! env -i LANG=en_US.UTF-8 PATH="$checkRoot/bin:$PATH" STUB_HOST=a.fx.test sh "$checkRoot/mvpn-mesh" apply fX <<< "$listFull" > "$checkRoot/run.out" 2>&1 && grep -q "ERROR: mvpn-mesh: no mesh name" "$checkRoot/run.out"'
check "text that is no list is refused" '! runApply a.fx.test apply fx <<< "nothing" && [ -z "$( ls -A "$checkRoot/etc" )" ]'
check "a node with a client of its own and no wg0.conf is refused" '! runApply a.fx.test apply fx <<< "$listFull" && grep -q "ERROR: mvpn-mesh: clients connect to this node and it has no" "$checkRoot/run.out" && [ ! -e "$checkRoot/etc/tinc" ]'

freshHost
mkdir -p "$checkRoot/etc/wireguard"
printf '%s\n' '[Interface]' 'PrivateKey = kept' '#account-one' '[Peer]' 'PublicKey = person' > "$checkRoot/etc/wireguard/wg0.conf"
check "a node applies its list" 'runApply a.fx.test apply fx <<< "$listFull"'
check "the firewall takes the list after it stands" 'grep -q -x "mvpn-mesh-table after the list" "$checkRoot/calls.log"'
check "the list stands on the host as it came" '[ "$( < "$checkRoot/etc/mvpn/mesh/fx.json" )" = "$listFull" ]'
check "tinc.conf names the host, the port and each other node" '[ "$( < "$checkRoot/etc/tinc/fx/tinc.conf" )" = "# mvpn-mesh fx
Name = a_fx_test
Mode = switch
Port = 656
ProcessPriority = high
Device = /dev/tap
GraphDumpFile = /root/fx.graph
PingInterval = 5
PingTimeout = 2
ConnectTo = b_2_fx_test" ]'
check "a host file holds the address, the subnets and the key" '[ "$( < "$checkRoot/etc/tinc/fx/hosts/b_2_fx_test" )" = "Address = b-2.fx.test
Port = 656
Subnet = 10.255.0.2
Subnet = 10.2.0.0/16
Compression = 0

PEM keyB" ]'
check "tinc-up sets the address and routes the subnets and the clients" '[ "$( sed -n "/^ifconfig/,\$p" "$checkRoot/etc/tinc/fx/tinc-up" )" = "ifconfig \$INTERFACE 10.255.0.1/24 mtu 1420
ifconfig \$INTERFACE inet6 fc10:ffff::1/64
ifconfig \$INTERFACE up
route add 10.2.0.0/16 10.255.0.2
route add 10.255.0.100/32 -interface wg0" ] && [ -x "$checkRoot/etc/tinc/fx/tinc-up" ] && [ -x "$checkRoot/etc/tinc/fx/tinc-down" ]'
check "the other tinc network of the host is kept beside this one" 'grep -q -x "tincd_cfg=tap-l6 fx" "$checkRoot/rc.conf" && grep -q -x "tincd_enable=YES" "$checkRoot/rc.conf"'
check "the node forwards" 'grep -q -x "gateway_enable=YES" "$checkRoot/rc.conf" && grep -q -x "ipv6_gateway_enable=YES" "$checkRoot/rc.conf"'
check "a key is made and this mesh alone is started, and it says so" 'grep -q -x "tincd -n fx -K" "$checkRoot/calls.log" && grep -q -x "tincd -n fx" "$checkRoot/calls.log" && ! grep -q "^service tincd" "$checkRoot/calls.log" && grep -q "tinc of the mesh fx restarted" "$checkRoot/run.out"'
check "tinc is watched by monit" 'grep -q "pidfile $checkRoot/run/tinc.fx.pid" "$checkRoot/etc/monitrc-mvpn-mesh-fx.conf"'
check "the client is a WireGuard peer beside the ones the host had" '[ "$( < "$checkRoot/etc/wireguard/wg0.conf" )" = "[Interface]
PrivateKey = kept
#account-one
[Peer]
PublicKey = person
# mvpn-mesh fx begin
[Peer]
PublicKey = clientPub=
AllowedIPs = 10.255.0.100/32, fc10:ffff::100/128
# mvpn-mesh fx end" ] && grep -q "^wg syncconf wg0" "$checkRoot/calls.log"'
check "a host with no manager gets none" '[ ! -e "$checkRoot/etc/vpnmanager" ] && ! grep -q vpnmanager "$checkRoot/calls.log"'

check "the other node routes the client through the mesh address of its node" 'cp -R "$checkRoot/etc" "$checkRoot/etc.a" && rm -rf "$checkRoot/etc" && mkdir "$checkRoot/etc" && runApply b-2.fx.test apply fx <<< "$listFull" && grep -q -x "route add 10.255.0.100/32 10.255.0.1" "$checkRoot/etc/tinc/fx/tinc-up" ; routeStatus=$? ; rm -rf "$checkRoot/etc" && mv "$checkRoot/etc.a" "$checkRoot/etc" && [ "$routeStatus" = 0 ]'
check "the rule file admits the tinc port" '( fwcmd="echo ipfw" ; eval "$( sed "s|/usr/local/etc/|$checkRoot/etc/|g" "$featureRoot/data/ipfw.d/ipfw-mvpn-mesh.sh" )" ) > "$checkRoot/rules.out" && [ "$( < "$checkRoot/rules.out" )" = "ipfw add 508 allow tcp from any to me 656 keep-state
ipfw add 508 allow udp from any to me 656 keep-state" ]'
check "with no mesh the rule file adds no rule" '[ -z "$( fwcmd="echo ipfw" ; eval "$( sed "s|/usr/local/etc/|$checkRoot/none/|g" "$featureRoot/data/ipfw.d/ipfw-mvpn-mesh.sh" )" )" ]'

meshBytes() {
	( cd "$checkRoot" && cksum etc/tinc/fx/tinc.conf etc/tinc/fx/tinc-up etc/tinc/fx/tinc-down etc/tinc/fx/hosts/* etc/wireguard/wg0.conf etc/mvpn/mesh/fx.json etc/mvpn/mesh-fx.conf etc/monitrc-mvpn-mesh-fx.conf rc.conf )
}
bytesFirst="$( meshBytes || : )"
check "a second run writes the same bytes and restarts nothing" 'runApply a.fx.test apply fx <<< "$listFull" && [ "$( meshBytes )" = "$bytesFirst" ] && ! grep -q -e "^tincd" -e "^wg syncconf" "$checkRoot/calls.log" && ! grep -q restarted "$checkRoot/run.out"'
check "a member that left loses its host file, and tinc is restarted and says so" 'runApply a.fx.test apply fx <<< "$listTwo" && [ "$( ls "$checkRoot/etc/tinc/fx/hosts" )" = a_fx_test ] && ! grep -q ConnectTo "$checkRoot/etc/tinc/fx/tinc.conf" && grep -q -x "tincd -n fx -k" "$checkRoot/calls.log" && grep -q "tinc of the mesh fx restarted" "$checkRoot/run.out"'

freshHost
mkdir -p "$checkRoot/etc/vpnmanager" "$checkRoot/etc/wireguard"
printf '%s\n' '[Interface]' > "$checkRoot/etc/wireguard/wg0.conf"
printf '%s\n' '{"tinc":{}}' > "$checkRoot/etc/vpnmanager/swan-cluster.conf"
check "where a manager runs, it takes the list and is restarted to regenerate" 'runApply a.fx.test apply fx <<< "$listFull" && [ "$( < "$checkRoot/etc/vpnmanager/swan-cluster.conf" )" = "$listFull" ] && grep -q -x "service vpnmanager restart" "$checkRoot/calls.log"'
check "and not restarted for the same list" 'runApply a.fx.test apply fx <<< "$listFull" && ! grep -q "vpnmanager restart" "$checkRoot/calls.log"'
bytesFirst="$( cksum "$checkRoot/etc/vpnmanager/swan-cluster.conf" )"
echo stale >> "$checkRoot/etc/vpnmanager/swan-cluster.conf"
check "a later run writes a changed swan-cluster.conf whole, the same bytes" 'runApply a.fx.test apply fx <<< "$listFull" && [ "$( cksum "$checkRoot/etc/vpnmanager/swan-cluster.conf" )" = "$bytesFirst" ]'

freshHost
check "a client applies its list" 'runApply c.fx.test apply fx <<< "$listFull"'
check "its interface connects to its node, routes the mesh only, and keeps one address" '[ "$( < "$checkRoot/etc/wireguard/fx.conf" )" = "# mvpn-mesh fx
[Interface]
PrivateKey = made-key
Address = 10.255.0.100/32, fc10:ffff::100/128
MTU = 1420

[Peer]
PublicKey = wgA=
Endpoint = a.fx.test:40999
AllowedIPs = 10.255.0.0/24, fc10:ffff::/64, 10.1.0.0/16, fd00:1::/64, 10.2.0.0/16, fd00:2::/64
PersistentKeepalive = 25" ]'
check "its conf and key are closed to others" '[ "$( ls -l "$checkRoot/etc/wireguard/fx.conf" "$checkRoot/etc/wireguard/fx.key" | cut -c1-10 | tr "\n" " " )" = "-rw------- -rw------- " ]'
check "it comes up at boot beside the other interfaces and is watched" 'grep -q -x "wireguard_interfaces=wg9 fx" "$checkRoot/rc.conf" && grep -q -x "service wireguard enable" "$checkRoot/calls.log" && grep -q "check network mvpn-mesh-fx with interface fx" "$checkRoot/etc/monitrc-mvpn-mesh-fx.conf"'
check "a client runs no tinc and forwards nothing" '[ ! -e "$checkRoot/etc/tinc" ] && ! grep -q -e gateway -e tincd_enable "$checkRoot/rc.conf" && ! grep -q "^tincd" "$checkRoot/calls.log" && [ ! -e "$checkRoot/etc/mvpn/mesh-fx.conf" ]'
check "a second run keeps the key and leaves the interface up" 'runApply c.fx.test apply fx <<< "$listFull" && ! grep -q -e "^wg genkey" -e "^wg-quick" "$checkRoot/calls.log"'
clientBytes() {
	( cd "$checkRoot" && cksum etc/wireguard/fx.conf etc/wireguard/fx.key etc/mvpn/mesh/fx.json etc/monitrc-mvpn-mesh-fx.conf rc.conf )
}
# a stale line in each written file stays in the bytes of a run that does not write the file whole
bytesFirst="$( clientBytes || : )"
chmod u+w "$checkRoot/etc/monitrc-mvpn-mesh-fx.conf"
for staleFile in wireguard/fx.conf mvpn/mesh/fx.json monitrc-mvpn-mesh-fx.conf ; do echo stale >> "$checkRoot/etc/$staleFile" ; done
check "a later run of a client writes its files whole, the same bytes" 'runApply c.fx.test apply fx <<< "$listFull" && [ "$( clientBytes )" = "$bytesFirst" ]'
printf '%s\n' '[Interface]' 'PrivateKey = someone' > "$checkRoot/etc/wireguard/fx.conf"
check "an interface of that name that is not of the mesh is left alone" '! runApply c.fx.test apply fx <<< "$listFull" && grep -q "ERROR: mvpn-mesh: .*fx.conf is not of this mesh" "$checkRoot/run.out" && grep -q -x "PrivateKey = someone" "$checkRoot/etc/wireguard/fx.conf"'

nodeHost() {
	freshHost
	mkdir -p "$checkRoot/etc/wireguard"
	printf '%s\n' '[Interface]' 'PrivateKey = kept' > "$checkRoot/etc/wireguard/wg0.conf"
	chmod 600 "$checkRoot/etc/wireguard/wg0.conf"
}

nodeHost
check "a run that fails leaves no list, so status does not say current" '! STUB_FAIL=tincd runApply a.fx.test apply fx <<< "$listFull" && [ ! -e "$checkRoot/etc/mvpn/mesh/fx.json" ]'
check "and the next run starts tinc and installs the list" 'runApply a.fx.test apply fx <<< "$listFull" && grep -q -x "tincd -n fx" "$checkRoot/calls.log" && [ "$( < "$checkRoot/etc/mvpn/mesh/fx.json" )" = "$listFull" ]'
check "a change that fails after the files are written is restarted by the next run" '! STUB_FAIL=sysrc runApply a.fx.test apply fx <<< "$listTwo" && runApply a.fx.test apply fx <<< "$listTwo" && grep -q -x "tincd -n fx" "$checkRoot/calls.log"'
check "tinc is started only after the former one has gone" 'runApply a.fx.test apply fx <<< "$listFull" && grep -q -x "tincd -n fx -k" "$checkRoot/calls.log" && ! grep -q "over a running one" "$checkRoot/calls.log"'
hostsBefore="$( cksum "$checkRoot/etc/tinc/fx/hosts/"* )"
check "a host file that cannot be made leaves the former host files whole" '! STUB_FAIL=openssl runApply a.fx.test apply fx <<< "$listTwo" && [ "$( cksum "$checkRoot/etc/tinc/fx/hosts/"* )" = "$hostsBefore" ]'
check "a peer change that did not reach the interface is synced by the next run" '! STUB_FAIL=syncconf runApply a.fx.test apply fx <<< "${listFull/clientPub=/otherPub=}" && runApply a.fx.test apply fx <<< "${listFull/clientPub=/otherPub=}" && grep -q "^wg syncconf wg0" "$checkRoot/calls.log"'
# a second name of each file keeps the former bytes only where the file is replaced, not written over
runApply a.fx.test apply fx <<< "$listFull" || :
ln "$checkRoot/etc/wireguard/wg0.conf" "$checkRoot/etc/wg0.held" || :
ln "$checkRoot/etc/mvpn/mesh-fx.conf" "$checkRoot/etc/port.held" || :
check "wg0.conf and the settings are written beside and moved over, the mode kept" 'runApply a.fx.test apply fx <<< "${listTwo//656/657}" && grep -q clientPub "$checkRoot/etc/wg0.held" && grep -q -x mvpnMeshPort=656 "$checkRoot/etc/port.held" && [ "$( ls -l "$checkRoot/etc/wireguard/wg0.conf" | cut -c1-10 )" = -rw------- ]'

nodeHost
printf '%s\n' '# mvpn-mesh fx begin' '[Peer]' 'PublicKey = old' '[Peer]' 'PublicKey = person' >> "$checkRoot/etc/wireguard/wg0.conf"
check "a block with no end line is refused and no peer is lost" '! runApply a.fx.test apply fx <<< "$listFull" && grep -q "ERROR: mvpn-mesh: .*no end line" "$checkRoot/run.out" && grep -q -x "PublicKey = person" "$checkRoot/etc/wireguard/wg0.conf"'

nodeHost
mkdir -p "$checkRoot/etc/tinc/fx/hosts"
echo 'Name = router' > "$checkRoot/etc/tinc/fx/tinc.conf"
echo other > "$checkRoot/etc/tinc/fx/hosts/peer"
check "a tinc network of that name that is not of the mesh is left alone" '! runApply a.fx.test apply fx <<< "$listFull" && grep -q "ERROR: mvpn-mesh: .*is not of this mesh" "$checkRoot/run.out" && [ "$( cat "$checkRoot/etc/tinc/fx/tinc.conf" "$checkRoot/etc/tinc/fx/hosts/peer" )" = "Name = router
other" ]'

nodeHost
mkdir -p "$checkRoot/etc/tinc/fx"
echo partial > "$checkRoot/etc/tinc/fx/rsa_key.priv"
check "a key file that holds no key is made again" 'runApply a.fx.test apply fx <<< "$listFull" && grep -q -x "tincd -n fx -K" "$checkRoot/calls.log" && grep -q private "$checkRoot/etc/tinc/fx/rsa_key.priv"'

freshHost
check "a port and an mtu that are no numbers are refused" '! runApply a.fx.test apply fx <<< "${listFull/\"656\"/\"ssh\"}" && ! runApply a.fx.test apply fx <<< "${listFull/\"1420\"/\"14x\"}" && ! runApply c.fx.test apply fx <<< "${listFull/\"40999\"/\"any\"}" && [ -z "$( ls -A "$checkRoot/etc" )" ]'
check "it sets its own PATH" 'env -i PATH=/nonexistent STUB_HOST=c.fx.test /bin/sh "$checkRoot/mvpn-mesh" apply fx <<< "$listFull" > "$checkRoot/run.out" 2>&1'

mkdir -p "$checkRoot/etc/vpnmanager"
printf '%s\n' '{}' > "$checkRoot/etc/vpnmanager/swan-cluster.conf"
# from here the stub refuses a restart alone, so the manager still says that it runs
printf '%s\n' '#!/bin/sh' "echo \"service \$*\" >> \"$checkRoot/calls.log\"" '[ "${STUB_FAIL:-}" != restart ] || [ "$2" != restart ]' > "$checkRoot/bin/service"
check "a manager restart that fails is done by the next run" '! STUB_FAIL=restart runApply c.fx.test apply fx <<< "$listFull" && runApply c.fx.test apply fx <<< "$listFull" && grep -q -x "service vpnmanager restart" "$checkRoot/calls.log"'

# lockf of the host, as a stub that says what it holds and runs the rest
printf '%s\n' '#!/bin/sh' "echo \"lockf \$*\" >> \"$checkRoot/calls.log\"" 'shift 4' 'exec "$@"' > "$checkRoot/bin/lockf"
chmod +x "$checkRoot/bin/lockf"
nodeHost
mkdir -p "$checkRoot/etc/vpnmanager"
check "wg0.conf is changed under the lock of the manager, which the manager can still open" 'runApply a.fx.test apply fx <<< "$listFull" && grep -q "^lockf -k -t 60 $checkRoot/etc/vpnmanager/vpnmanager.lock " "$checkRoot/calls.log" && [ "$( ls -l "$checkRoot/etc/vpnmanager/vpnmanager.lock" | cut -c1-10 )" = -rw-rw---- ] && grep -q clientPub "$checkRoot/etc/wireguard/wg0.conf"'
check "a strip that fails syncs nothing, and the next run syncs" '! STUB_FAIL=wg-quick runApply a.fx.test apply fx <<< "${listFull/clientPub=/otherPub=}" && ! grep -q "^wg syncconf" "$checkRoot/calls.log" && runApply a.fx.test apply fx <<< "${listFull/clientPub=/otherPub=}" && grep -q "^wg syncconf wg0" "$checkRoot/calls.log"'
check "a lock that is a link stops the run, and nothing is made behind it" 'rm -f "$checkRoot/etc/vpnmanager/vpnmanager.lock" && ln -s "$checkRoot/behind" "$checkRoot/etc/vpnmanager/vpnmanager.lock" && ! runApply a.fx.test apply fx <<< "$listFull" && [ ! -e "$checkRoot/behind" ]'
freshHost
check "a port of two numbers is refused" '! runApply a.fx.test apply fx <<< "${listFull/\"656\"/\"6:5\"}" && grep -q "are no numbers" "$checkRoot/run.out"'

# the install fragment, run the way the deploy runs it
runFragment() {
	: > "$checkRoot/calls.log"
	{
		echo "( set -e ; eval \"\$( cat << 'BLK_CHECK'"
		sed "s|/usr/local/sbin/|$checkRoot/bin/|g" "$featureRoot/host/install/feature-mvpn.2.mesh.txt"
		echo
		echo 'BLK_CHECK'
		echo ')" )'
	} | env -i PATH="$checkRoot/bin:$PATH" MDCI_FILES_PATH="$checkRoot/files" bash > "$checkRoot/run.out" 2>&1
}
printf '%s\n' '#!/bin/sh' "echo \"mvpn-mesh \$* \$( cat )\" >> \"$checkRoot/calls.log\"" > "$checkRoot/bin/mvpn-mesh"
chmod +x "$checkRoot/bin/mvpn-mesh"
check "a host in no mesh: the fragment applies nothing and ends well" 'runFragment && [ ! -s "$checkRoot/calls.log" ]'
mkdir -p "$checkRoot/files/mvpn-mesh"
echo listOne > "$checkRoot/files/mvpn-mesh/fx.json"
echo listTwo > "$checkRoot/files/mvpn-mesh/gx.json"
check "the fragment applies each list the deploy brought" 'runFragment && [ "$( < "$checkRoot/calls.log" )" = "mvpn-mesh apply fx listOne
mvpn-mesh apply gx listTwo" ]'
check "the feature requires monit" 'grep -q "^	standard/setup.feature-monit " "$featureRoot/project.inf"'
# a machine makes the folder of its manager in the first stage, after the fragments of what it requires
check "the mesh fragment runs in the stage after, where the folder of a manager already stands" 'grep -q "^	image-install:exec-update-after:host/install/feature-mvpn.2.mesh.txt " "$featureRoot/project.inf"'
# the NAT rules of a node on a router name the subnets of the lists, so apply renews them
natHost() {
	nodeHost
	mkdir -p "$checkRoot/etc/ipfw.d"
	sed -e "s|/usr/local/etc/|$checkRoot/etc/|g" -e "s|/usr/local/bin/jq|jq|g" "$featureRoot/data/ipfw.d/ipfw-router-mvpn-nat.sh" > "$checkRoot/etc/ipfw.d/ipfw-router-mvpn-nat.sh"
}
# from here the stub firewall holds its rules, and refuses an add of rule 710 alone when told to
cat > "$checkRoot/bin/ipfw" <<-EOF
	#!/bin/sh
	echo "ipfw \$*" >> "$checkRoot/calls.log"
	[ "\${STUB_FAIL:-}" != ipfw ] || exit 1
	[ "\$1" != -q ] || shift
	touch "$checkRoot/fw.rules"
	case "\$1" in
		list) [ -z "\${2:-}" ] || grep "^\$2 " "$checkRoot/fw.rules" ;;
		add) shift ; [ "\${STUB_FAIL:-}" != add ] || [ "\$1" != 710 ] || exit 1 ; echo "\$*" >> "$checkRoot/fw.rules" ;;
		delete) grep -v "^\$2 " "$checkRoot/fw.rules" > "$checkRoot/fw.new" || : ; mv "$checkRoot/fw.new" "$checkRoot/fw.rules" ;;
	esac
EOF
# a router node, its firewall running and holding no rule of 700 or 710
routerHost() {
	natHost
	echo '#!/bin/sh' > "$checkRoot/etc/ipfw-beaver.sh"
	rm -f "$checkRoot/fw.rules"
}
natCalls() { grep -E "^ipfw -q (delete|add 7)" "$checkRoot/calls.log" || : ; }
natHeld() { grep -E "^7(00|10) " "$checkRoot/fw.rules" || : ; }
listNext="${listFull//10.2.0.0/10.3.0.0}"
rulesFull="700 allow ip from any to 10.2.0.0/16,10.255.0.0/24 out
710 nat 2 ip from 10.2.0.0/16 to any out xmit wan"
rulesNext="${rulesFull//10.2.0.0/10.3.0.0}"

routerHost
check "a running router firewall gets the NAT rules of the list, and no restart" 'runApply a.fx.test apply fx <<< "$listFull" && [ "$( natHeld )" = "$rulesFull" ] && ! grep -q "^ipfw -q delete" "$checkRoot/calls.log" && ! grep -q "service ipfw" "$checkRoot/calls.log"'
check "a second run with the same rules in place touches none" 'runApply a.fx.test apply fx <<< "$listFull" && [ -z "$( natCalls )" ] && [ "$( natHeld )" = "$rulesFull" ]'
check "a changed list replaces the rules this node loaded" 'runApply a.fx.test apply fx <<< "$listNext" && [ "$( natCalls )" = "ipfw -q delete 700
ipfw -q delete 710
ipfw -q add 700 allow ip from any to 10.3.0.0/16,10.255.0.0/24 out
ipfw -q add 710 nat 2 ip from 10.3.0.0/16 to any out xmit wan" ] && [ "$( natHeld )" = "$rulesNext" ]'
check "a refused add fails the run and leaves the former list as the applied one" '! STUB_FAIL=add runApply a.fx.test apply fx <<< "$listFull" && [ "$( < "$checkRoot/etc/mvpn/mesh/fx.json" )" = "$listNext" ]'
check "and the next run loads the rules and records the list" 'runApply a.fx.test apply fx <<< "$listFull" && [ "$( natHeld )" = "$rulesFull" ] && [ "$( < "$checkRoot/etc/mvpn/mesh/fx.json" )" = "$listFull" ]'
mv "$checkRoot/etc/ipfw.d/ipfw-router-mvpn-nat.sh" "$checkRoot/nat.held"
check "with no rule file the run fails and the rules stay" '! runApply a.fx.test apply fx <<< "$listNext" && grep -q "^ERROR: mvpn-mesh: .*ipfw-router-mvpn-nat.sh" "$checkRoot/run.out" && [ -z "$( natCalls )" ] && [ "$( natHeld )" = "$rulesFull" ] && [ "$( < "$checkRoot/etc/mvpn/mesh/fx.json" )" = "$listFull" ]'
mv "$checkRoot/nat.held" "$checkRoot/etc/ipfw.d/ipfw-router-mvpn-nat.sh"
echo '700 allow tcp from any to any' >> "$checkRoot/fw.rules"
check "a rule 700 of the router beside the node's own is left, and nothing is changed" '! runApply a.fx.test apply fx <<< "$listNext" && grep -q "^ERROR: mvpn-mesh: rule 700 " "$checkRoot/run.out" && [ -z "$( natCalls )" ] && grep -q -x "700 allow tcp from any to any" "$checkRoot/fw.rules"'
routerHost
echo '700 allow tcp from any to any' > "$checkRoot/fw.rules"
check "a rule 700 where this node loaded none is left, and the run fails" '! runApply a.fx.test apply fx <<< "$listFull" && grep -q "^ERROR: mvpn-mesh: rule 700 " "$checkRoot/run.out" && [ -z "$( natCalls )" ] && [ "$( natHeld )" = "700 allow tcp from any to any" ] && [ ! -e "$checkRoot/etc/mvpn/mesh/fx.json" ]'
routerHost
check "a stopped firewall gets none" 'STUB_FAIL=ipfw runApply a.fx.test apply fx <<< "$listFull" && ! grep -q -E "^ipfw -q (delete|add)" "$checkRoot/calls.log"'
natHost
check "a host with no beaver firewall script, such as a machine, keeps its rules 700 and 710" 'runApply a.fx.test apply fx <<< "$listFull" && ! grep -q -E "^ipfw -q (delete|add) 7" "$checkRoot/calls.log"'

listMoved="${listFull/\"via\":\"a.fx.test\"/\"via\":\"b-2.fx.test\"}"
nodeHost
runApply a.fx.test apply fx <<< "$listFull" || :
check "a client that stays keeps its route into wg0" 'runApply a.fx.test apply fx <<< "$listFull" && ! grep -q "^route -q delete" "$checkRoot/calls.log"'
check "a client moved to another node loses its route into wg0, before tinc adds the new one" 'runApply a.fx.test apply fx <<< "$listMoved" && [ "$( grep -e "^route -q delete" -e "^tincd -n fx" "$checkRoot/calls.log" )" = "route -q delete 10.255.0.100/32 -interface wg0
tincd -n fx -k
tincd -n fx" ] && grep -q -x "route add 10.255.0.100/32 10.255.0.2" "$checkRoot/etc/tinc/fx/tinc-up"'
runApply a.fx.test apply fx <<< "$listFull" || :
check "a client that left the mesh loses its route into wg0" 'runApply a.fx.test apply fx <<< "$meshHead$nodeA,$nodeB},\"clients\":{}}" && [ "$( grep "^route -q delete" "$checkRoot/calls.log" )" = "route -q delete 10.255.0.100/32 -interface wg0" ]'

check "the packages apply reads with are installed by the deploy" 'grep -q "OS_PACKAGES:insert:jq " "$featureRoot/project.inf" && grep -q "OS_PACKAGES:insert:tinc " "$featureRoot/project.inf"'

check "the command parses under sh" 'sh -n "$meshCommand" && sh -n "$meshCommand"-wg0'
check "mdci may run apply, by one sudoers line" '[ "$( grep -v "^#" "$featureRoot/data/sudoers.d/mvpn-mesh" )" = "Defaults:mdci secure_path=\"/sbin:/bin:/usr/sbin:/usr/bin:/usr/local/sbin:/usr/local/bin\"
mdci ALL=(root) NOPASSWD: /usr/local/sbin/mvpn-mesh apply *" ]'

echo "$failCount failed"
[ "$failCount" = 0 ]
