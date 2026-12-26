#!/bin/sh
# sourced by the host firewall script, which sets fwcmd. Rules stand only where the install wrote the protocol settings.
if [ -s /usr/local/etc/mvpn/amneziawg.conf ] ; then
	. /usr/local/etc/mvpn/amneziawg.conf
	${fwcmd} add 312 allow ip6 from any to "$mvpnAmneziawgPoolIpv6"
	# the text after // is kept in the rule: the traffic reports find the counter by it
	${fwcmd} add 348 count ip from "$mvpnAmneziawgPoolIpv4" to any out // swan-awg-total-traffic
	${fwcmd} add 507 allow udp from any to me "$mvpnAmneziawgPort" keep-state
fi
