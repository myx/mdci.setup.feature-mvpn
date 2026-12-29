#!/usr/bin/env bash
#
# The WireGuard and AmneziaWG fragments and rule files, run the way the deploy
# runs them, with /usr/local/etc moved into the check folder and commands stubbed.
# The stub folder stands before the PATH of the caller: a command that no stub
# names runs as the host has it.

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
for fragmentName in wireguard amneziawg ; do
	[ -f "$featureRoot/host/install/feature-mvpn.1.$fragmentName.txt" ] || { echo "FAIL no $fragmentName fragment to check" ; exit 1 ; }
	[ -f "$featureRoot/data/ipfw.d/ipfw-mvpn-$fragmentName.sh" ] || { echo "FAIL no $fragmentName firewall rule file to check" ; exit 1 ; }
done
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnTunnelsCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir "$checkRoot/bin" "$checkRoot/etc"
for stubName in pkg sysrc service ; do
	printf '%s\n' '#!/bin/sh' "echo \"$stubName \$*\" >> \"$checkRoot/calls.log\"" > "$checkRoot/bin/$stubName"
done
printf '%s\n' '#!/bin/sh' 'case "$3" in (10.1.0.0/16) echo 10.1.255.254 ;; (10.2.0.0/16) echo 10.2.255.254 ;; (*) exit 1 ;; esac' > "$checkRoot/bin/ipcalc"
# the two key tools answer genkey with a key that names its tool
for stubName in wg awg ; do
	printf '%s\n' '#!/bin/sh' "echo \"$stubName \$*\" >> \"$checkRoot/calls.log\"" "[ \"\$1\" != genkey ] || echo made-by-$stubName" > "$checkRoot/bin/$stubName"
done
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

runFragment() {
	local fragmentName="$1" ; shift
	: > "$checkRoot/calls.log"
	{
		echo "( set -e ; eval \"\$( cat << 'BLK_CHECK'"
		sed "s|/usr/local/etc/|$checkRoot/etc/|g" "$featureRoot/host/install/feature-mvpn.1.$fragmentName.txt"
		echo
		echo 'BLK_CHECK'
		echo ')" )'
	} | env -i PATH="$checkRoot/bin:$PATH" "$@" bash > "$checkRoot/run.out" 2>&1
}

runRules() {
	sed "s|/usr/local/etc/|$checkRoot/etc/|g" "$featureRoot/data/ipfw.d/ipfw-mvpn-$1.sh" > "$checkRoot/rules.sh"
	( fwcmd="echo ipfw" ; . "$checkRoot/rules.sh" ) > "$checkRoot/rules.out" 2>&1
}

wireguardWords="MVPN_WIREGUARD=yes MVPN_WIREGUARD_PORT=40127 MVPN_POOL_IPV4_WIREGUARD=10.1.0.0/16 MVPN_POOL_IPV6_WIREGUARD=fd00:1::/80"
amneziawgWords="MVPN_AMNEZIAWG=yes MVPN_AMNEZIAWG_PKEY=awg-key MVPN_AMNEZIAWG_PORT=40128 MVPN_POOL_IPV4_AMNEZIAWG=10.2.0.0/16 MVPN_POOL_IPV6_AMNEZIAWG=fd00:2::/80 MVPN_AMNEZIAWG_JC=7 MVPN_AMNEZIAWG_JMIN=50 MVPN_AMNEZIAWG_JMAX=1000 MVPN_AMNEZIAWG_S1=86 MVPN_AMNEZIAWG_S2=574 MVPN_AMNEZIAWG_H1=11 MVPN_AMNEZIAWG_H2=22 MVPN_AMNEZIAWG_H3=33 MVPN_AMNEZIAWG_H4=44"

check "WireGuard set to no ends well" 'runFragment wireguard MVPN_WIREGUARD=no'
check "and installs and writes nothing" '[ ! -s "$checkRoot/calls.log" ] && [ -z "$( ls -A "$checkRoot/etc" )" ]'
check "with no settings file the WireGuard rule file adds no rule" 'runRules wireguard && [ ! -s "$checkRoot/rules.out" ]'

check "WireGuard on a new host with its key installs" 'runFragment wireguard $wireguardWords MVPN_WIREGUARD_PKEY=wg-key'
check "wg0.conf is the interface file the server always had" '[ "$( < "$checkRoot/etc/wireguard/wg0.conf" )" = "[Interface]
Address = 10.1.255.254/16, fd00:1::/80
PrivateKey = wg-key
ListenPort = 40127
Table = off" ]'
check "the new conf and its folder are closed to others" '[ "$( ls -ld "$checkRoot/etc/wireguard" "$checkRoot/etc/wireguard/wg0.conf" | cut -c1-10 | tr "\n" " " )" = "drwx------ -rw------- " ]'
check "a key the instance project holds is used, and none is made" '! grep -q "^wg genkey" "$checkRoot/calls.log"'
check "the packages, the interface and the service are set" 'grep -q -x "pkg install -y wireguard-tools gnu-ipcalc" "$checkRoot/calls.log" && grep -q -x "sysrc wireguard_interfaces=wg0" "$checkRoot/calls.log" && grep -q -x "service wireguard enable" "$checkRoot/calls.log"'
check "the WireGuard rule file opens the port and the IPv6 pool" 'runRules wireguard && [ "$( < "$checkRoot/rules.out" )" = "ipfw add 311 allow ip6 from any to fd00:1::/80
ipfw add 506 allow udp from any to me 40127 keep-state" ]'

printf '%s\n' '[Interface]' 'PrivateKey = kept-key' 'ListenPort = 40127' 'Address = 10.9.9.9/16, fd00:9::/80' 'Table = off' '' '#account-one' '[Peer]' 'PublicKey = peer-key' 'AllowedIPs = 10.1.0.2/32' > "$checkRoot/etc/wireguard/wg0.conf"
chmod 660 "$checkRoot/etc/wireguard/wg0.conf"
check "WireGuard on a host that holds a conf needs no key" 'runFragment wireguard $wireguardWords'
check "the key and the peers are kept, and the address line is renewed" '[ "$( < "$checkRoot/etc/wireguard/wg0.conf" )" = "[Interface]
Address = 10.1.255.254/16, fd00:1::/80
PrivateKey = kept-key
ListenPort = 40127
Table = off

#account-one
[Peer]
PublicKey = peer-key
AllowedIPs = 10.1.0.2/32" ]'
check "the mode of the conf is kept, and no scratch file is left" '[ "$( ls -l "$checkRoot/etc/wireguard/wg0.conf" | cut -c1-10 )" = "-rw-rw----" ] && [ "$( ls -A "$checkRoot/etc/wireguard" )" = wg0.conf ]'

# the settings file takes a stale line: it stays in the bytes where a deploy does not write the file whole. wg0.conf holds the peers, and takes none
bytesFirst="$( cksum "$checkRoot/etc/wireguard/wg0.conf" "$checkRoot/etc/mvpn/wireguard.conf" )"
echo stale >> "$checkRoot/etc/mvpn/wireguard.conf"
check "a second deploy of that conf leaves the same bytes, and writes the WireGuard settings file whole" 'runFragment wireguard $wireguardWords && [ "$( cksum "$checkRoot/etc/wireguard/wg0.conf" "$checkRoot/etc/mvpn/wireguard.conf" )" = "$bytesFirst" ]'

rm -f "$checkRoot/etc/wireguard/wg0.conf"
check "WireGuard on a new host with no key in the instance project installs" 'runFragment wireguard $wireguardWords'
check "and makes its key on the host, after the tools are installed" '[ "$( sed -n 3p "$checkRoot/etc/wireguard/wg0.conf" )" = "PrivateKey = made-by-wg" ] && [ "$( grep -n -x -e "pkg install -y wireguard-tools gnu-ipcalc" -e "wg genkey" "$checkRoot/calls.log" | cut -d: -f2 | tr "\n" ";" )" = "pkg install -y wireguard-tools gnu-ipcalc;wg genkey;" ] && [ "$( ls -l "$checkRoot/etc/wireguard/wg0.conf" | cut -c1-10 )" = "-rw-------" ]'
bytesFirst="$( cksum "$checkRoot/etc/wireguard/wg0.conf" "$checkRoot/etc/mvpn/wireguard.conf" )"
check "a second deploy keeps the made key and makes no other" 'runFragment wireguard $wireguardWords && [ "$( sed -n "s/^PrivateKey = //p" "$checkRoot/etc/wireguard/wg0.conf" )" = made-by-wg ] && ! grep -q "^wg genkey" "$checkRoot/calls.log"'
check "and leaves the bytes the new host got" '[ "$( cksum "$checkRoot/etc/wireguard/wg0.conf" "$checkRoot/etc/mvpn/wireguard.conf" )" = "$bytesFirst" ]'
rm -f "$checkRoot/etc/wireguard/wg0.conf"
for inputName in MVPN_WIREGUARD_PORT MVPN_POOL_IPV4_WIREGUARD MVPN_POOL_IPV6_WIREGUARD ; do
	check "WireGuard without $inputName stops and names it" '! runFragment wireguard $( printf "%s\n" $wireguardWords | grep -v "^$inputName=" ) MVPN_WIREGUARD_PKEY=wg-key && grep -q "ERROR: MVPN_WIREGUARD is yes and $inputName is not set" "$checkRoot/run.out" && ! grep -q "^pkg " "$checkRoot/calls.log"'
done

check "AmneziaWG set to no ends well and installs nothing" 'runFragment amneziawg MVPN_AMNEZIAWG=no && [ ! -s "$checkRoot/calls.log" ] && [ ! -e "$checkRoot/etc/amnezia" ]'
check "with no settings file the AmneziaWG rule file adds no rule" 'runRules amneziawg && [ ! -s "$checkRoot/rules.out" ]'
check "AmneziaWG with its inputs installs" 'runFragment amneziawg $amneziawgWords'
check "awg0.conf is the interface file the server always had" '[ "$( < "$checkRoot/etc/amnezia/awg0.conf" )" = "[Interface]
PrivateKey = awg-key
ListenPort = 40128
Address = 10.2.255.254/16, fd00:2::/80
Table = off
Jc = 7
Jmin = 50
Jmax = 1000
S1 = 86
S2 = 574
H1 = 11
H2 = 22
H3 = 33
H4 = 44" ]'
check "the new conf and its folder are closed to others" '[ "$( ls -ld "$checkRoot/etc/amnezia" "$checkRoot/etc/amnezia/awg0.conf" | cut -c1-10 | tr "\n" " " )" = "drwx------ -rw------- " ]'
check "a key the instance project holds is used, and none is made" '! grep -q "^awg genkey" "$checkRoot/calls.log"'
check "the packages, the service and the interface are set" 'grep -q -x "pkg install -y amnezia-kmod amnezia-tools gnu-ipcalc" "$checkRoot/calls.log" && grep -q -x "service amnezia enable" "$checkRoot/calls.log" && grep -q -x "sysrc amnezia_interfaces=awg0" "$checkRoot/calls.log"'
check "the AmneziaWG rule file opens the port, the IPv6 pool and counts the pool" 'runRules amneziawg && [ "$( < "$checkRoot/rules.out" )" = "ipfw add 312 allow ip6 from any to fd00:2::/80
ipfw add 348 count ip from 10.2.0.0/16 to any out // swan-awg-total-traffic
ipfw add 507 allow udp from any to me 40128 keep-state" ]'
bytesFirst="$( cksum "$checkRoot/etc/amnezia/awg0.conf" "$checkRoot/etc/mvpn/amneziawg.conf" )"
echo stale >> "$checkRoot/etc/amnezia/awg0.conf"
echo stale >> "$checkRoot/etc/mvpn/amneziawg.conf"
check "a second deploy writes awg0.conf and the AmneziaWG settings file whole, the same bytes" 'runFragment amneziawg $amneziawgWords && [ "$( cksum "$checkRoot/etc/amnezia/awg0.conf" "$checkRoot/etc/mvpn/amneziawg.conf" )" = "$bytesFirst" ]'
chmod 660 "$checkRoot/etc/amnezia/awg0.conf"
check "a second deploy keeps the mode of the conf" 'runFragment amneziawg $amneziawgWords && [ "$( ls -l "$checkRoot/etc/amnezia/awg0.conf" | cut -c1-10 )" = "-rw-rw----" ]'
check "AmneziaWG with no key in the instance project keeps the key of the conf the host holds" 'runFragment amneziawg $( printf "%s\n" $amneziawgWords | grep -v "^MVPN_AMNEZIAWG_PKEY=" ) && [ "$( sed -n 2p "$checkRoot/etc/amnezia/awg0.conf" )" = "PrivateKey = awg-key" ] && ! grep -q "^awg genkey" "$checkRoot/calls.log"'
rm -f "$checkRoot/etc/amnezia/awg0.conf"
check "AmneziaWG on a new host with no key in the instance project makes its key on the host" 'runFragment amneziawg $( printf "%s\n" $amneziawgWords | grep -v "^MVPN_AMNEZIAWG_PKEY=" ) && [ "$( sed -n 2p "$checkRoot/etc/amnezia/awg0.conf" )" = "PrivateKey = made-by-awg" ] && [ "$( ls -l "$checkRoot/etc/amnezia/awg0.conf" | cut -c1-10 )" = "-rw-------" ]'
bytesFirst="$( cksum "$checkRoot/etc/amnezia/awg0.conf" "$checkRoot/etc/mvpn/amneziawg.conf" )"
check "and a second deploy of that host leaves the same bytes and makes no other key" 'runFragment amneziawg $( printf "%s\n" $amneziawgWords | grep -v "^MVPN_AMNEZIAWG_PKEY=" ) && [ "$( cksum "$checkRoot/etc/amnezia/awg0.conf" "$checkRoot/etc/mvpn/amneziawg.conf" )" = "$bytesFirst" ] && ! grep -q "^awg genkey" "$checkRoot/calls.log"'
for inputName in $( printf '%s\n' $amneziawgWords | sed -e 's/=.*$//' -e '/^MVPN_AMNEZIAWG$/d' -e '/^MVPN_AMNEZIAWG_PKEY$/d' ) ; do
	check "AmneziaWG without $inputName stops and names it" '! runFragment amneziawg $( printf "%s\n" $amneziawgWords | grep -v "^$inputName=" ) && grep -q "ERROR: MVPN_AMNEZIAWG is yes and $inputName is not set" "$checkRoot/run.out" && ! grep -q "^pkg " "$checkRoot/calls.log"'
done

for protocolName in wireguard amneziawg ; do
	case "$protocolName" in
		(wireguard) poolName=MVPN_POOL_IPV6_WIREGUARD ; protocolWords="$wireguardWords" ;;
		(amneziawg) poolName=MVPN_POOL_IPV6_AMNEZIAWG ; protocolWords="$amneziawgWords" ;;
	esac
	for badPool in fd00:3::/96 fd00:3::/128 fd00:3:: ; do
		check "$protocolName: an IPv6 pool narrower than /95 is refused before anything is installed: $badPool" '! runFragment $protocolName $protocolWords $poolName=$badPool && grep -q -x "ERROR: $poolName is not an IPv6 pool of /95 or wider" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
	done
	check "$protocolName: an IPv6 pool of /95 is taken" 'runFragment $protocolName $protocolWords $poolName=fd00:3::/95'
done

# a host may run WireGuard interfaces of its own, which stay in the list
printf '%s\n' '#!/bin/sh' "echo \"sysrc \$*\" >> \"$checkRoot/calls.log\"" '[ "$1" != -n ] || echo "$STUB_HELD"' > "$checkRoot/bin/sysrc"
check "the interfaces the host already runs stay, and wg0 is added after them" 'runFragment wireguard $wireguardWords "STUB_HELD=wg9 tun-b" && grep -q -x "sysrc wireguard_interfaces=wg9 tun-b wg0" "$checkRoot/calls.log"'
check "a list that already holds wg0 is not written again" 'runFragment wireguard $wireguardWords "STUB_HELD=wg9 wg0" && ! grep -q "^sysrc wireguard_interfaces=" "$checkRoot/calls.log"'

check "the AmneziaWG interfaces the host already runs stay, and awg0 is added after them" 'runFragment amneziawg $amneziawgWords "STUB_HELD=awg9 tun-b" && grep -q -x "sysrc amnezia_interfaces=awg9 tun-b awg0" "$checkRoot/calls.log"'
check "a list that already holds awg0 is not written again" 'runFragment amneziawg $amneziawgWords "STUB_HELD=awg9 awg0" && ! grep -q "^sysrc amnezia_interfaces=" "$checkRoot/calls.log"'

# a node starts the tunnel it installed, and a machine, known by the files it brings, starts it in its own restart step
mkdir -p "$checkRoot/files/mvpn-machine"
for protocolName in wireguard amneziawg ; do
	case "$protocolName" in
		(wireguard) serviceName=wireguard ; protocolWords="$wireguardWords" ;;
		(amneziawg) serviceName=amnezia ; protocolWords="$amneziawgWords" ;;
	esac
	check "$protocolName: a node starts its service, once, after everything else" 'runFragment $protocolName $protocolWords && [ "$( tail -1 "$checkRoot/calls.log" )" = "service $serviceName restart" ] && [ "$( grep -c -x "service $serviceName restart" "$checkRoot/calls.log" )" = 1 ]'
	check "$protocolName: on a machine the fragment does not start it" 'runFragment $protocolName $protocolWords MDCI_FILES_PATH="$checkRoot/files" && ! grep -q -x "service $serviceName restart" "$checkRoot/calls.log"'
done

# a second name of a file keeps the old bytes only where the new file is renamed over the first
otherGroup="$( id -G | tr ' ' '\n' | grep -v -x "$( id -g )" | sed -n 1p )"
for protocolName in wireguard amneziawg ; do
	case "$protocolName" in
		(wireguard) confPath="wireguard/wg0.conf" ; protocolWords="$wireguardWords" ;;
		(amneziawg) confPath="amnezia/awg0.conf" ; protocolWords="$amneziawgWords" ;;
	esac
	printf '%s\n' '[Interface]' 'PrivateKey = kept-key' 'Address = 10.9.9.9/16' > "$checkRoot/etc/$confPath"
	echo stale >> "$checkRoot/etc/mvpn/$protocolName.conf"
	chmod 660 "$checkRoot/etc/$confPath"
	chmod 640 "$checkRoot/etc/mvpn/$protocolName.conf"
	chgrp "${otherGroup:-$( id -g )}" "$checkRoot/etc/$confPath"
	groupBefore="$( ls -ln "$checkRoot/etc/$confPath" | awk '{ print $4 ; }' )"
	rm -f "$checkRoot/conf.held" "$checkRoot/settings.held"
	ln "$checkRoot/etc/$confPath" "$checkRoot/conf.held"
	ln "$checkRoot/etc/mvpn/$protocolName.conf" "$checkRoot/settings.held"
	check "$protocolName: the conf and the settings file are written beside and renamed over" 'runFragment $protocolName $protocolWords && grep -q -x "Address = 10.9.9.9/16" "$checkRoot/conf.held" && ! grep -q -x "Address = 10.9.9.9/16" "$checkRoot/etc/$confPath" && grep -q -x stale "$checkRoot/settings.held" && ! grep -q -x stale "$checkRoot/etc/mvpn/$protocolName.conf"'
	check "$protocolName: the modes and the group are kept, and no scratch file is left" '[ "$( ls -l "$checkRoot/etc/$confPath" | cut -c1-10 ) $( ls -l "$checkRoot/etc/mvpn/$protocolName.conf" | cut -c1-10 )" = "-rw-rw---- -rw-r-----" ] && [ "$( ls -ln "$checkRoot/etc/$confPath" | awk "{ print \$4 ; }" )" = "$groupBefore" ] && [ "$( ls -A "$checkRoot/etc/${confPath%/*}" )" = "${confPath#*/}" ] && ! ls -A "$checkRoot/etc/mvpn" | grep -q -v "\.conf$"'
	rm -f "$checkRoot/etc/mvpn/$protocolName.conf"
	check "$protocolName: a new settings file takes the mode the umask of the deploy gives" '( umask 027 && runFragment $protocolName $protocolWords ) && [ "$( ls -l "$checkRoot/etc/mvpn/$protocolName.conf" | cut -c1-10 )" = "-rw-r-----" ]'
done
printf '%s\n' '#!/bin/sh' '[ -z "${CUT_MOVE:-}" ] || exit 1' 'exec /bin/mv "$@"' > "$checkRoot/bin/mv"
chmod +x "$checkRoot/bin/mv"
rm -f "$checkRoot/etc/wireguard/wg0.conf" "$checkRoot/etc/amnezia/awg0.conf"
check "a WireGuard deploy cut off before the new conf is in place leaves no part of it" '! runFragment wireguard $wireguardWords CUT_MOVE=1 && [ -z "$( ls -A "$checkRoot/etc/wireguard" )" ]'
check "an AmneziaWG deploy cut off the same way leaves no part of its conf" '! runFragment amneziawg $amneziawgWords CUT_MOVE=1 && [ -z "$( ls -A "$checkRoot/etc/amnezia" )" ]'
rm -f "$checkRoot/bin/mv"

for fragmentName in wireguard amneziawg ; do
	check "the feature runs the $fragmentName fragment" 'grep -q -F "image-install:exec-update-before:host/install/feature-mvpn.1.$fragmentName.txt" "$featureRoot/project.inf"'
done
for inputName in $( sed -n 's/^.*\${\{0,1\}\(MVPN_[A-Z0-9_]*\).*$/\1/p' "$featureRoot/host/install/feature-mvpn.1.amneziawg.txt" | sort -u | grep -E '_(JC|JMIN|JMAX|S[0-9]|H[0-9])$' ) MVPN_WIREGUARD_PORT ; do
	check "the feature gives $inputName a default" 'grep -q "image-install:context-variable:$inputName:define:[0-9][0-9]*" "$featureRoot/project.inf"'
done

echo "$failCount failed"
[ "$failCount" = 0 ]
