#!/bin/sh
# sourced by the host firewall script, which sets fwcmd. Rules stand only where mvpn-mesh wrote the port of a mesh.
for meshConf in /usr/local/etc/mvpn/mesh-*.conf ; do
	if [ -s "$meshConf" ] ; then
		. "$meshConf"
		${fwcmd} add 508 allow tcp from any to me "$mvpnMeshPort" keep-state
		${fwcmd} add 508 allow udp from any to me "$mvpnMeshPort" keep-state
	fi
done
