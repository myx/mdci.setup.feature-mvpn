#!/bin/sh
# sourced by the host firewall script, which sets fwcmd. The NAT of an mvpn node on a router, known by its beaver firewall script.
# The name stands outside ipfw-mvpn-*, which an mvpn machine sources beside a NAT of its own.
if [ -s /usr/local/etc/ipfw-beaver.sh ] ; then
	mvpnIkePoolIpv4="" mvpnWireguardPoolIpv4="" mvpnAmneziawgPoolIpv4=""
	for mvpnNatConf in /usr/local/etc/mvpn/ike.conf /usr/local/etc/mvpn/wireguard.conf /usr/local/etc/mvpn/amneziawg.conf ; do
		[ ! -s "$mvpnNatConf" ] || . "$mvpnNatConf"
	done
	mvpnNatSources="${mvpnIkePoolIpv4:+$mvpnIkePoolIpv4,}${mvpnWireguardPoolIpv4:+$mvpnWireguardPoolIpv4,}${mvpnAmneziawgPoolIpv4:+$mvpnAmneziawgPoolIpv4,}"
	mvpnNatMeshes=""
	# the lists mvpn-mesh applied: the other nodes of a mesh are sources too, the mesh network is a destination alone.
	# The firewall may start with no /usr/local/bin in its PATH
	# mvpn-mesh apply names the lists itself, with the one it is about to install
	for mvpnNatList in ${mvpnNatLists:-/usr/local/etc/mvpn/mesh/*.json} ; do
		if [ -s "$mvpnNatList" ] ; then
			mvpnNatSources="$mvpnNatSources$( /usr/local/bin/jq -j --arg ownHost "$( hostname )" '.tinc | to_entries[] | select(.key != $ownHost and (.value.subnet // "") != "") | .value.subnet + ","' "$mvpnNatList" )"
			mvpnNatMeshes="$mvpnNatMeshes$( /usr/local/bin/jq -j '.mesh.network4 + ","' "$mvpnNatList" )"
		fi
	done
	mvpnNatTargets="$mvpnNatSources$mvpnNatMeshes"
	mvpnNatLines="${mvpnNatTargets:+add 700 allow ip from any to ${mvpnNatTargets%,} out}"
	[ -z "$mvpnNatSources" ] || mvpnNatLines="$mvpnNatLines
add 710 nat 2 ip from ${mvpnNatSources%,} to any out xmit wan"
	# what this node loads, which apply deletes by. With echo the lines are only built, and nothing is recorded
	if [ "$fwcmd" != echo ] ; then
		if [ -n "$mvpnNatLines" ] ; then
			printf '%s\n' "$mvpnNatLines" > /usr/local/etc/mvpn/router-nat.rules
		else
			rm -f /usr/local/etc/mvpn/router-nat.rules
		fi
	fi
	while read -r mvpnNatLine ; do
		[ -z "$mvpnNatLine" ] || ${fwcmd} $mvpnNatLine
	done <<EOF
$mvpnNatLines
EOF
fi
