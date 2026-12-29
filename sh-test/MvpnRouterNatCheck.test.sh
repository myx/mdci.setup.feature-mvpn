#!/usr/bin/env bash
#
# The NAT rule file of a node on a router, sourced by sh the way the host firewall
# script does, with /usr/local/etc moved into the check folder, ipfw and hostname
# stubbed. jq is the host's own.

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
ruleFile="$featureRoot/data/ipfw.d/ipfw-router-mvpn-nat.sh"
[ -f "$ruleFile" ] || { echo 'FAIL no router NAT rule file to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnRouterNatCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir -p "$checkRoot/bin" "$checkRoot/etc/mvpn/mesh"
printf '%s\n' '#!/bin/sh' 'echo "ipfw $*"' > "$checkRoot/bin/ipfw"
printf '%s\n' '#!/bin/sh' 'echo a.fx.test' > "$checkRoot/bin/hostname"
chmod +x "$checkRoot/bin"/*
sed -e "s|/usr/local/etc/|$checkRoot/etc/|g" -e "s|/usr/local/bin/jq|jq|g" "$ruleFile" > "$checkRoot/rules.sh"
failCount=0

check() {
	if eval "$2" ; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failCount=$(( failCount + 1 ))
	fi
}

runRules() {
	PATH="$checkRoot/bin:$PATH" sh -c 'fwcmd=ipfw ; . "$1"' sh "$checkRoot/rules.sh" > "$checkRoot/rules.out" 2>&1
}

# $1 mesh, $2 its network4, $3 the tinc object
writeList() {
	printf '{"mesh":{"name":"%s","network4":"%s"},"tinc":{%s},"clients":{}}\n' "$1" "$2" "$3" > "$checkRoot/etc/mvpn/mesh/$1.json"
}

printf '%s\n' 'mvpnIkePoolIpv4=10.1.128.0/17' 'mvpnIkePoolIpv6=fd00:1:0:0:1::/80' > "$checkRoot/etc/mvpn/ike.conf"
printf '%s\n' 'mvpnWireguardPoolIpv4=10.1.0.0/18' > "$checkRoot/etc/mvpn/wireguard.conf"
printf '%s\n' 'mvpnAmneziawgPoolIpv4=10.1.64.0/18' > "$checkRoot/etc/mvpn/amneziawg.conf"
writeList fx 10.255.0.0/24 '"a.fx.test":{"subnet":"10.1.0.0/16"},"b.fx.test":{"subnet":"10.2.0.0/16"},"c.fx.test":{"subnet":""},"d.fx.test":{"subnet":"10.4.0.0/16"}'

check "on a host with no beaver firewall script the file adds no rule" 'runRules && [ ! -s "$checkRoot/rules.out" ]'
printf '%s\n' '#!/bin/sh' > "$checkRoot/etc/ipfw-beaver.sh"
check "a router node passes what goes to the VPN networks, and NATs what leaves them for wan" 'runRules && [ "$( cat "$checkRoot/rules.out" )" = "ipfw add 700 allow ip from any to 10.1.128.0/17,10.1.0.0/18,10.1.64.0/18,10.2.0.0/16,10.4.0.0/16,10.255.0.0/24 out
ipfw add 710 nat 2 ip from 10.1.128.0/17,10.1.0.0/18,10.1.64.0/18,10.2.0.0/16,10.4.0.0/16 to any out xmit wan" ]'
check "the file records what it loads, for mvpn-mesh apply" 'runRules && [ "$( sed "s|^|ipfw |" "$checkRoot/etc/mvpn/router-nat.rules" )" = "$( cat "$checkRoot/rules.out" )" ]'
check "with echo it gives the lines and records nothing" 'rm -f "$checkRoot/etc/mvpn/router-nat.rules" && PATH="$checkRoot/bin:$PATH" sh -c "fwcmd=echo ; . \"\$1\"" sh "$checkRoot/rules.sh" > "$checkRoot/rules.out" && grep -q "^add 700 " "$checkRoot/rules.out" && [ ! -e "$checkRoot/etc/mvpn/router-nat.rules" ]'
writeList gx 10.254.0.0/24 '"a.fx.test":{"subnet":"10.1.0.0/16"},"e.gx.test":{"subnet":"10.5.0.0/16"}'
check "a second mesh adds its network and its other nodes" 'runRules && [ "$( cat "$checkRoot/rules.out" )" = "ipfw add 700 allow ip from any to 10.1.128.0/17,10.1.0.0/18,10.1.64.0/18,10.2.0.0/16,10.4.0.0/16,10.5.0.0/16,10.255.0.0/24,10.254.0.0/24 out
ipfw add 710 nat 2 ip from 10.1.128.0/17,10.1.0.0/18,10.1.64.0/18,10.2.0.0/16,10.4.0.0/16,10.5.0.0/16 to any out xmit wan" ]'
rm "$checkRoot/etc/mvpn/mesh/"*.json
check "a node in no mesh covers its own pools alone" 'runRules && [ "$( cat "$checkRoot/rules.out" )" = "ipfw add 700 allow ip from any to 10.1.128.0/17,10.1.0.0/18,10.1.64.0/18 out
ipfw add 710 nat 2 ip from 10.1.128.0/17,10.1.0.0/18,10.1.64.0/18 to any out xmit wan" ]'
rm "$checkRoot/etc/mvpn/"*.conf
check "with no pool and no mesh the file adds no rule" 'runRules && [ ! -s "$checkRoot/rules.out" ]'

echo "$failCount failed"
[ "$failCount" = 0 ]
