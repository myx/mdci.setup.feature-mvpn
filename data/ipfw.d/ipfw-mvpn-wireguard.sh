#!/bin/sh
# sourced by the host firewall script, which sets fwcmd. Rules stand only where the install wrote the protocol settings.
if [ -s /usr/local/etc/mvpn/wireguard.conf ] ; then
	. /usr/local/etc/mvpn/wireguard.conf
	${fwcmd} add 311 allow ip6 from any to "$mvpnWireguardPoolIpv6"
	${fwcmd} add 506 allow udp from any to me "$mvpnWireguardPort" keep-state
fi
