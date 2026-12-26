#!/usr/bin/env bash
#
# The WireGuard and AmneziaWG fragments work only on yes, stop loudly on a
# missing input, and write the same interface files the server always had.
# A server key comes from the instance project where it holds one, else from
# the conf the host holds, else it is made on the host.
# Each fragment runs the way the deploy runs it, with /usr/local/etc moved into
# the check folder and the host commands replaced by stubs that log their call.
# The stub folder stands before the PATH of the caller: a command of a
# fragment that no stub names runs as the host has it.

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
check "wg0.conf is the interface file the server always had" '[ "$( cat "$checkRoot/etc/wireguard/wg0.conf" )" = "[Interface]
Address = 10.1.255.254/16, fd00:1::/80
PrivateKey = wg-key
ListenPort = 40127
Table = off" ]'
check "the new conf and its folder are closed to others" '[ "$( ls -ld "$checkRoot/etc/wireguard" "$checkRoot/etc/wireguard/wg0.conf" | cut -c1-10 | tr "\n" " " )" = "drwx------ -rw------- " ]'
check "a key the instance project holds is used, and none is made" '! grep -q "^wg genkey" "$checkRoot/calls.log"'
check "the packages, the interface and the service are set" 'grep -q -x "pkg install -y wireguard-tools gnu-ipcalc" "$checkRoot/calls.log" && grep -q -x "sysrc wireguard_interfaces=wg0" "$checkRoot/calls.log" && grep -q -x "service wireguard enable" "$checkRoot/calls.log"'
check "the WireGuard rule file opens the port and the IPv6 pool" 'runRules wireguard && [ "$( cat "$checkRoot/rules.out" )" = "ipfw add 311 allow ip6 from any to fd00:1::/80
ipfw add 506 allow udp from any to me 40127 keep-state" ]'

printf '%s\n' '[Interface]' 'PrivateKey = kept-key' 'ListenPort = 40127' 'Address = 10.9.9.9/16, fd00:9::/80' 'Table = off' '' '#account-one' '[Peer]' 'PublicKey = peer-key' 'AllowedIPs = 10.1.0.2/32' > "$checkRoot/etc/wireguard/wg0.conf"
chmod 660 "$checkRoot/etc/wireguard/wg0.conf"
check "WireGuard on a host that holds a conf needs no key" 'runFragment wireguard $wireguardWords'
check "the key and the peers are kept, and the address line is renewed" '[ "$( cat "$checkRoot/etc/wireguard/wg0.conf" )" = "[Interface]
Address = 10.1.255.254/16, fd00:1::/80
PrivateKey = kept-key
ListenPort = 40127
Table = off

#account-one
[Peer]
PublicKey = peer-key
AllowedIPs = 10.1.0.2/32" ]'
check "the mode of the conf is kept, and no scratch file is left" '[ "$( ls -l "$checkRoot/etc/wireguard/wg0.conf" | cut -c1-10 )" = "-rw-rw----" ] && [ "$( ls -A "$checkRoot/etc/wireguard" )" = wg0.conf ]'

rm -f "$checkRoot/etc/wireguard/wg0.conf"
check "WireGuard on a new host with no key in the instance project installs" 'runFragment wireguard $wireguardWords'
check "and makes its key on the host, after the tools are installed" '[ "$( sed -n 3p "$checkRoot/etc/wireguard/wg0.conf" )" = "PrivateKey = made-by-wg" ] && [ "$( grep -n -x -e "pkg install -y wireguard-tools gnu-ipcalc" -e "wg genkey" "$checkRoot/calls.log" | cut -d: -f2 | tr "\n" ";" )" = "pkg install -y wireguard-tools gnu-ipcalc;wg genkey;" ] && [ "$( ls -l "$checkRoot/etc/wireguard/wg0.conf" | cut -c1-10 )" = "-rw-------" ]'
check "a second deploy keeps the made key and makes no other" 'runFragment wireguard $wireguardWords && [ "$( sed -n "s/^PrivateKey = //p" "$checkRoot/etc/wireguard/wg0.conf" )" = made-by-wg ] && ! grep -q "^wg genkey" "$checkRoot/calls.log"'
rm -f "$checkRoot/etc/wireguard/wg0.conf"
for inputName in MVPN_WIREGUARD_PORT MVPN_POOL_IPV4_WIREGUARD MVPN_POOL_IPV6_WIREGUARD ; do
	check "WireGuard without $inputName stops and names it" '! runFragment wireguard $( printf "%s\n" $wireguardWords | grep -v "^$inputName=" ) MVPN_WIREGUARD_PKEY=wg-key && grep -q "ERROR: MVPN_WIREGUARD is yes and $inputName is not set" "$checkRoot/run.out" && ! grep -q "^pkg " "$checkRoot/calls.log"'
done

check "AmneziaWG set to no ends well and installs nothing" 'runFragment amneziawg MVPN_AMNEZIAWG=no && [ ! -s "$checkRoot/calls.log" ] && [ ! -e "$checkRoot/etc/amnezia" ]'
check "with no settings file the AmneziaWG rule file adds no rule" 'runRules amneziawg && [ ! -s "$checkRoot/rules.out" ]'
check "AmneziaWG with its inputs installs" 'runFragment amneziawg $amneziawgWords'
check "awg0.conf is the interface file the server always had" '[ "$( cat "$checkRoot/etc/amnezia/awg0.conf" )" = "[Interface]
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
check "the AmneziaWG rule file opens the port, the IPv6 pool and counts the pool" 'runRules amneziawg && [ "$( cat "$checkRoot/rules.out" )" = "ipfw add 312 allow ip6 from any to fd00:2::/80
ipfw add 348 count ip from 10.2.0.0/16 to any out // swan-awg-total-traffic
ipfw add 507 allow udp from any to me 40128 keep-state" ]'
chmod 660 "$checkRoot/etc/amnezia/awg0.conf"
check "a second deploy keeps the mode of the conf" 'runFragment amneziawg $amneziawgWords && [ "$( ls -l "$checkRoot/etc/amnezia/awg0.conf" | cut -c1-10 )" = "-rw-rw----" ]'
check "AmneziaWG with no key in the instance project keeps the key of the conf the host holds" 'runFragment amneziawg $( printf "%s\n" $amneziawgWords | grep -v "^MVPN_AMNEZIAWG_PKEY=" ) && [ "$( sed -n 2p "$checkRoot/etc/amnezia/awg0.conf" )" = "PrivateKey = awg-key" ] && ! grep -q "^awg genkey" "$checkRoot/calls.log"'
rm -f "$checkRoot/etc/amnezia/awg0.conf"
check "AmneziaWG on a new host with no key in the instance project makes its key on the host" 'runFragment amneziawg $( printf "%s\n" $amneziawgWords | grep -v "^MVPN_AMNEZIAWG_PKEY=" ) && [ "$( sed -n 2p "$checkRoot/etc/amnezia/awg0.conf" )" = "PrivateKey = made-by-awg" ] && [ "$( ls -l "$checkRoot/etc/amnezia/awg0.conf" | cut -c1-10 )" = "-rw-------" ]'
for inputName in $( printf '%s\n' $amneziawgWords | sed -e 's/=.*$//' -e '/^MVPN_AMNEZIAWG$/d' -e '/^MVPN_AMNEZIAWG_PKEY$/d' ) ; do
	check "AmneziaWG without $inputName stops and names it" '! runFragment amneziawg $( printf "%s\n" $amneziawgWords | grep -v "^$inputName=" ) && grep -q "ERROR: MVPN_AMNEZIAWG is yes and $inputName is not set" "$checkRoot/run.out" && ! grep -q "^pkg " "$checkRoot/calls.log"'
done

for fragmentName in wireguard amneziawg ; do
	check "the feature runs the $fragmentName fragment" 'grep -q -F "image-install:exec-update-before:host/install/feature-mvpn.1.$fragmentName.txt" "$featureRoot/project.inf"'
done
for inputName in $( sed -n 's/^.*\${\{0,1\}\(MVPN_[A-Z0-9_]*\).*$/\1/p' "$featureRoot/host/install/feature-mvpn.1.amneziawg.txt" | sort -u | grep -E '_(JC|JMIN|JMAX|S[0-9]|H[0-9])$' ) MVPN_WIREGUARD_PORT ; do
	check "the feature gives $inputName a default" 'grep -q "image-install:context-variable:$inputName:define:[0-9][0-9]*" "$featureRoot/project.inf"'
done

echo "$failCount failed"
[ "$failCount" = 0 ]
