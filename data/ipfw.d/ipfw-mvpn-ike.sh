#!/bin/sh
# sourced by the host firewall script, which sets fwcmd. Rules stand only where the install wrote the protocol settings.
if [ -s /usr/local/etc/mvpn/ike.conf ] ; then
	. /usr/local/etc/mvpn/ike.conf
	${fwcmd} add 310 allow ip6 from any to "$mvpnIkePoolIpv6"
	# the text after // is kept in the rule: the traffic reports find the counter by it
	${fwcmd} add 504 allow udp from any to me 500,4500 keep-state // swan-ipsec-total-traffic
	${fwcmd} add 505 allow esp from any to me keep-state
fi
