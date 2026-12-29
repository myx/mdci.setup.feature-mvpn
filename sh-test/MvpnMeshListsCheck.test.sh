#!/usr/bin/env bash
#
# Fixture mesh and member projects in, one list a member out, compared byte for
# byte, and one refusing row a fault. The fixtures are indexed by myx.distro's
# own BuildSingleIndex.awk, and the builder runs over that index.

set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
indexProgram="${MDLT_ORIGIN:?}/myx/myx.distro-system/sh-lib/system-context/BuildSingleIndex.awk"
meshBuilder="$featureRoot/builders/image-prepare/3881-mvpn-mesh-lists.sh"
[ -f "$meshBuilder" ] || { echo 'FAIL no mesh list builder to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnMeshListsCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
failCount=0

check() {
	if eval "$2" ; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failCount=$(( failCount + 1 ))
	fi
}

# $1 project, the rest its Provides values; a value "requires:<name>" is a Requires line
fixProject(){
	local projectName="$1" lineText ; shift
	mkdir -p "$checkRoot/source/$projectName"
	{
		echo "Name: ${projectName##*/}"
		echo 'Requires: \'
		for lineText ; do case "$lineText" in (requires:*) printf '\t%s \\\n' "${lineText#requires:}" ;; esac ; done
		echo
		echo 'Provides: \'
		for lineText ; do case "$lineText" in (requires:*) ;; (*) printf '\t%s \\\n' "$lineText" ;; esac ; done
		echo
	} > "$checkRoot/source/$projectName/project.inf"
}

# $1 project, $2 key file name, $3 its text
fixKey(){
	mkdir -p "$checkRoot/source/$1/keys/mvpn-mesh"
	printf '%s\n' "$3" > "$checkRoot/source/$1/keys/mvpn-mesh/$2"
}

meshRow=mvpn-mesh:fx
contextSet="image-install:context-variable"

# the whole fixture, afresh
fixAll(){
	rm -rf -- "$checkRoot/source" "$checkRoot/export"
	mkdir -p "$checkRoot/source/myx/mdci-packages-myx/setup.feature-mvpn"
	cp -R "$featureRoot/sh-lib" "$checkRoot/source/myx/mdci-packages-myx/setup.feature-mvpn/sh-lib"
	fixProject fx/mesh $meshRow:network4:10.255.0.0/24 $meshRow:network6:fc10:ffff::/64 $meshRow:port:656 $meshRow:mtu:1420
	fixProject fx/package fx/package $contextSet:MVPN_WIREGUARD_PORT:define:40127
	fixProject fx/node-a requires:fx/package $meshRow:member:a.fx.test $meshRow:role:node $meshRow:ip4:10.255.0.1 $meshRow:ip6:fc10:ffff::1 $meshRow:subnet4:10.1.0.0/16 $meshRow:subnet6:fd00:1::/64 \
		$contextSet:MVPN_WIREGUARD:define:yes $contextSet:MVPN_IKEV2:define:yes $contextSet:MVPN_IKEV1:define:yes $contextSet:MVPN_AMNEZIAWG:define:no $contextSet:MVPN_WIREGUARD_PORT:define:40999 \
		$contextSet:MVPN_POOL_IPV4_WIREGUARD:define:10.1.0.0/17 $contextSet:MVPN_POOL_IPV6_WIREGUARD:define:fd00:1::/80 $contextSet:MVPN_POOL_IPV4_IKE:define:10.1.128.0/17 $contextSet:MVPN_POOL_IPV6_IKE:define:fd00:1:0:0:1::/80
	fixKey fx/node-a fx.pub TUlJQm5vZGVB
	fixKey fx/node-a fx.wg.pub d2dBa2V5QWFhYQ=
	fixProject fx/node-b requires:fx/package $meshRow:member:b.fx.test $meshRow:role:node $meshRow:ip4:10.255.0.2 $meshRow:ip6:fc10:ffff::2 $meshRow:subnet4:10.2.0.0/16 $meshRow:subnet6:fd00:2::/64
	fixKey fx/node-b fx.pub TUlJQm5vZGVC
	fixProject fx/outside $meshRow:member:out.other.test $meshRow:external:out.other.test $meshRow:role:node $meshRow:ip4:10.255.0.3 $meshRow:ip6:fc10:ffff::3 $meshRow:subnet4:10.3.0.0/16 $meshRow:subnet6:fd00:3::/64
	fixKey fx/outside fx.pub TUlJQm91dHNpZGU=
	fixProject fx/client $meshRow:member:c.fx.test $meshRow:role:client $meshRow:ip4:10.255.0.100 $meshRow:ip6:fc10:ffff::100 $contextSet:MVPN_WIREGUARD:define:no
	fixKey fx/client fx.pub Y2xpZW50a2V5=
	fixProject fx/lone $meshRow:member:lone.fx.test $meshRow:role:node $meshRow:group:apart $meshRow:ip4:10.255.0.4 $meshRow:ip6:fc10:ffff::4
	fixKey fx/lone fx.pub TUlJQmxvbmU=
	fixProject fx/bystander fx/bystander
}

# the index rows the way the system context cuts them, and as it does: the command takes the
# index file as its last argument, and its status is returned
DistroSystemContext(){
	local wantIndex="$1" ; shift
	echo "$wantIndex $*" >> "$checkRoot/index-reads"
	( cd "$checkRoot/source" && find . -name project.inf | sed -e 's|^\./||' -e 's|/project.inf$||' | LC_ALL=C sort ) \
	| awk -v source="$checkRoot/source" -f "$indexProgram" 2> /dev/null \
	| awk -v wantIndex="$wantIndex" '
		index($0, "PRJ-PRV-") == 1 {
			line = substr($0, 9) ; sub(/=/, " ", line) ; gsub(/\\:/, ":", line)
			partCount = split(line, parts)
			for (partNo = 2 ; partNo <= partCount ; partNo++) ownRows[parts[1]] = ownRows[parts[1]] parts[partNo] "\n"
			projects[++projectCount] = parts[1]
		}
		index($0, "PRJ-SEQ-") == 1 { line = substr($0, 9) ; eqAt = index(line, "=") ; sequence[substr(line, 1, eqAt - 1)] = substr(line, eqAt + 1) }
		END {
			for (projectNo = 1 ; projectNo <= projectCount ; projectNo++) {
				projectName = projects[projectNo]
				depCount = wantIndex == "--index-provides" ? split(projectName, deps) : split(sequence[projectName], deps)
				for (depNo = 1 ; depNo <= depCount ; depNo++) {
					rowCount = split(ownRows[deps[depNo]], rows, "\n")
					for (rowNo = 1 ; rowNo < rowCount ; rowNo++) print projectName (wantIndex == "--index-provides" ? "" : " " deps[depNo]) " " rows[rowNo]
				}
			}
		}
	' > "$checkRoot/index.txt"
	"$@" "$checkRoot/index.txt"
}

runBuilder(){
	( MDSC_SOURCE="$checkRoot/source" ; EXPORT_PATH="$checkRoot/export" ; . "$meshBuilder" ) > "$checkRoot/builder.log" 2>&1
}

fixAll
nodeKeys='"key":"TUlJQm5vZGVB","wgKey":"d2dBa2V5QWFhYQ=","wgPort":"40999"'
expected='{"mesh":{"name":"fx","group":"default","network4":"10.255.0.0/24","network6":"fc10:ffff::/64","port":"656","mtu":"1420"},"tinc":{"a.fx.test":{"ip":"10.255.0.1","ip6":"fc10:ffff::1","subnet":"10.1.0.0/16","subnet6":"fd00:1::/64",'"$nodeKeys"',"protocols":["ikev2","wireguard"]},"b.fx.test":{"ip":"10.255.0.2","ip6":"fc10:ffff::2","subnet":"10.2.0.0/16","subnet6":"fd00:2::/64","key":"TUlJQm5vZGVC","wgKey":"","wgPort":"","protocols":[]},"out.other.test":{"ip":"10.255.0.3","ip6":"fc10:ffff::3","subnet":"10.3.0.0/16","subnet6":"fd00:3::/64","key":"TUlJQm91dHNpZGU=","wgKey":"","wgPort":"","protocols":[]}},"clients":{"c.fx.test":{"ip":"10.255.0.100","ip6":"fc10:ffff::100","via":"a.fx.test","key":"Y2xpZW50a2V5="}}}'

check "the builder runs over a clean mesh" 'runBuilder'
check "it reads one index, straight into awk" '[ "$( wc -l < "$checkRoot/index-reads" )" -eq 1 ] && grep -q "^--index-provides-merged awk " "$checkRoot/index-reads"'
check "awk’s own status ends the builder, and no row is held in the shell" '! grep -q -e "meshRows=" "$meshBuilder" && grep -q PIPESTATUS "$meshBuilder"'
check "the list of a node is byte for byte the one expected" '[ "$( cat "$checkRoot/export/fx/node-a/mvpn-mesh/fx.json" )" = "$expected" ]'
check "it is JSON, and the manager reads its tinc object" '[ "$( jq -r ".tinc | keys | join(\",\")" "$checkRoot/export/fx/node-a/mvpn-mesh/fx.json" )" = "a.fx.test,b.fx.test,out.other.test" ]'
check "every member of the group gets the same bytes, the client too" 'cmp -s "$checkRoot/export/fx/node-a/mvpn-mesh/fx.json" "$checkRoot/export/fx/node-b/mvpn-mesh/fx.json" && cmp -s "$checkRoot/export/fx/node-a/mvpn-mesh/fx.json" "$checkRoot/export/fx/client/mvpn-mesh/fx.json"'
check "a member of another group gets its own list" '[ "$( jq -r "[.mesh.group, (.tinc | keys[])] | join(\",\")" "$checkRoot/export/fx/lone/mvpn-mesh/fx.json" )" = "apart,lone.fx.test" ]'
check "an external member, the mesh project and a project in no mesh get no list" '[ ! -e "$checkRoot/export/fx/outside" ] && [ ! -e "$checkRoot/export/fx/mesh" ] && [ ! -e "$checkRoot/export/fx/bystander" ]'
check "a second run gives the same bytes" 'cp "$checkRoot/export/fx/node-a/mvpn-mesh/fx.json" "$checkRoot/first.json" && runBuilder && cmp -s "$checkRoot/first.json" "$checkRoot/export/fx/node-a/mvpn-mesh/fx.json"'
listBytes() {
	( cd "$checkRoot/export" && cksum fx/node-a/mvpn-mesh/fx.json fx/node-b/mvpn-mesh/fx.json fx/client/mvpn-mesh/fx.json fx/lone/mvpn-mesh/fx.json )
}
# a stale line in each list stays in the bytes of a run that does not write the list whole
bytesFirst="$( listBytes || : )"
for memberName in node-a node-b client lone ; do echo stale >> "$checkRoot/export/fx/$memberName/mvpn-mesh/fx.json" ; done
check "a second run writes every list whole, the same bytes" 'runBuilder && [ "$( listBytes )" = "$bytesFirst" ]'

# $1 the row name, $2 the text the fault must say, the rest: commands that break the fixture
refuses(){
	local rowName="$1" faultText="$2" ; shift 2
	fixAll
	eval "$*"
	check "$rowName" '! runBuilder && grep -q -F -- "$faultText" "$checkRoot/builder.log" && [ ! -e "$checkRoot/export" ]'
}
breakRow(){ sed -i.bak "s|$2|$3|" "$checkRoot/source/$1/project.inf" ; rm "$checkRoot/source/$1/project.inf.bak" ; }
addRow(){ printf 'Provides: \\\n\t%s \\\n\n' "$2" >> "$checkRoot/source/$1/project.inf" ; }

refuses "two members with one address are refused and named" "10.255.0.1 is held by fx/node-a and fx/node-b" 'breakRow fx/node-b ip4:10.255.0.2 ip4:10.255.0.1'
refuses "one IPv6 address written two ways is one address" "held by fx/node-a and fx/node-b" 'breakRow fx/node-b ip6:fc10:ffff::2 ip6:FC10:FFFF:0:0:0:0:0:0001'
refuses "two subnets that overlap are refused and named" "subnets overlap: 10.1.0.0/16 of fx/node-a and 10.1.7.0/24 of fx/node-b" 'breakRow fx/node-b subnet4:10.2.0.0/16 subnet4:10.1.7.0/24'
refuses "a subnet that holds an earlier one is refused too" "subnets overlap: 10.1.0.0/16 of fx/node-a and 10.0.0.0/8 of fx/node-b" 'breakRow fx/node-b subnet4:10.2.0.0/16 subnet4:10.0.0.0/8'
refuses "an address outside the mesh network is refused" "fx/node-b: 10.254.0.2 is outside the mesh network 10.255.0.0/24" 'breakRow fx/node-b ip4:10.255.0.2 ip4:10.254.0.2'
refuses "a subnet that does not hold a pool is refused" "fx/node-a: the pool MVPN_POOL_IPV4_WIREGUARD 10.9.0.0/17 is in no subnet4" 'breakRow fx/node-a WIREGUARD:define:10.1.0.0/17 WIREGUARD:define:10.9.0.0/17'
refuses "an OpenVPN pool outside every subnet is refused" "fx/node-a: the pool MVPN_POOL_IPV4_OPENVPN_TCP 10.9.0.0/17 is in no subnet4" 'addRow fx/node-a image-install:context-variable:MVPN_OPENVPN:define:yes ; addRow fx/node-a image-install:context-variable:MVPN_POOL_IPV4_OPENVPN_TCP:define:10.9.0.0/17'
refuses "an IPv6 pool wider than the subnet is refused" "fx/node-a: the pool MVPN_POOL_IPV6_IKE fd00::/16 is in no subnet6" 'breakRow fx/node-a IKE:define:fd00:1:0:0:1::/80 IKE:define:fd00::/16'
refuses "a member with no key file is refused" "fx/node-b: no key file keys/mvpn-mesh/fx.pub" 'rm "$checkRoot/source/fx/node-b/keys/mvpn-mesh/fx.pub"'
refuses "a client that serves a protocol is refused" "fx/client: a client serves nobody, and MVPN_WIREGUARD is yes" 'breakRow fx/client WIREGUARD:define:no WIREGUARD:define:yes'
refuses "a client with no WireGuard node in its group is refused" "fx/client: no node of group default serves WireGuard" 'breakRow fx/node-a WIREGUARD:define:yes WIREGUARD:define:no'
refuses "a client of a node with no WireGuard key file is refused" "fx/node-a: no key file keys/mvpn-mesh/fx.wg.pub" 'rm "$checkRoot/source/fx/node-a/keys/mvpn-mesh/fx.wg.pub"'
refuses "two WireGuard nodes and no via row are refused" "fx/client: name one node with mvpn-mesh:fx:via:<host>" 'addRow fx/node-b $contextSet:MVPN_WIREGUARD:define:yes'
refuses "a member of a mesh no project declares is refused" "fx/node-b: no project declares the mesh nomesh" 'addRow fx/node-b mvpn-mesh:nomesh:member:b.fx.test'
refuses "a mesh port of 655 is refused, which the tinc network of a router holds" "fx/mesh: port 655 is taken by the tinc network of a router: take another" 'breakRow fx/mesh port:656 port:655'
refuses "a value the shell would read is refused" "fx/node-b: ip4 is not readable" 'addRow fx/node-b "$meshRow:ip4:\$(id)"'

fixAll
addRow fx/node-b $contextSet:MVPN_WIREGUARD:define:yes
addRow fx/client $meshRow:via:a.fx.test
check "with two WireGuard nodes the via row chooses one" 'runBuilder && [ "$( jq -r ".clients[\"c.fx.test\"].via" "$checkRoot/export/fx/client/mvpn-mesh/fx.json" )" = a.fx.test ]'

# the server list of a portal, from the same fixtures
runServerList(){
	( export -f DistroSystemContext ; export checkRoot indexProgram ; MMDAPP="$checkRoot" bash "$featureRoot/sh-scripts/MvpnServerList.fn.sh" "$@" ) > "$checkRoot/servers.json" 2> "$checkRoot/builder.log"
}

fixAll
addRow fx/node-a "$meshRow:name:ams $meshRow:country:United_Kingdom $meshRow:keyword:x:vpn-host:ams"
addRow fx/outside "$meshRow:country:Germany"
check "the server list holds each node that serves, and an external one that names its country" 'runServerList fx && [ "$( cat "$checkRoot/servers.json" )" = "{\"servers\":[{\"name\":\"ams\",\"host\":\"a.fx.test\",\"keyword\":\"x:vpn-host:ams\",\"country\":\"United Kingdom\"},{\"name\":\"out.other.test\",\"host\":\"out.other.test\",\"keyword\":\"\",\"country\":\"Germany\"}]}" ]'
check "the server rows leave the mesh list of a member as it was" 'runBuilder && [ "$( cat "$checkRoot/export/fx/node-a/mvpn-mesh/fx.json" )" = "$expected" ]'
check "the server list of a mesh no project declares is refused" '! runServerList nomesh && [ ! -s "$checkRoot/servers.json" ]'
refuses "a server row of a client is refused" "fx/client: a client serves nobody, and has a country row" 'addRow fx/client "$meshRow:country:Germany"'
fixAll
breakRow fx/node-b ip4:10.255.0.2 ip4:10.255.0.1
check "a fault of the mesh gives no server list" '! runServerList fx && grep -q "is held by" "$checkRoot/builder.log" && [ ! -s "$checkRoot/servers.json" ]'

fixAll
rm -rf "$checkRoot/source/fx/node-a" "$checkRoot/source/fx/node-b" "$checkRoot/source/fx/outside" "$checkRoot/source/fx/client" "$checkRoot/source/fx/lone" "$checkRoot/source/fx/mesh"
check "a workspace with no mesh row builds nothing and ends well" 'runBuilder && [ ! -e "$checkRoot/export" ]'

echo "$failCount failed"
[ "$failCount" = 0 ]
