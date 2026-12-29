#!/usr/bin/env bash
#
# The host command mvpn-cert, run with /usr/local/etc moved into the check folder
# and the host commands as stubs.

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
[ -f "$featureRoot/data/os-commands/mvpn-cert" ] || { echo 'FAIL no mvpn-cert host command to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnCertCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir -p "$checkRoot/bin" "$checkRoot/etc/nginx/cert" "$checkRoot/etc/swanctl/private" "$checkRoot/etc/swanctl/x509"
for stubName in service swanctl ; do
	printf '%s\n' '#!/bin/sh' "echo \"$stubName \$*\" >> \"$checkRoot/calls.log\"" "[ \"$stubName \$2\" != \"service status\" ] || [ ! -e \"$checkRoot/stopped\" ]" > "$checkRoot/bin/$stubName"
done
sed -e "s|/usr/local/etc/|$checkRoot/etc/|g" -e "s|^PATH=|PATH=$checkRoot/bin:|" "$featureRoot/data/os-commands/mvpn-cert" > "$checkRoot/bin/mvpn-cert"
cp "$featureRoot/data/os-commands/mvpn-cert.awk" "$checkRoot/bin/"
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

keyFile="$checkRoot/etc/nginx/cert/vpn.key"
chainFile="$checkRoot/etc/nginx/cert/vpn.crt"
swanConf="$checkRoot/etc/swanctl/swanctl.conf"

runCert() {
	: > "$checkRoot/calls.log"
	"$checkRoot/bin/mvpn-cert" "$@" > "$checkRoot/run.out" 2>&1
}

printf '%s\n' 'stale' > "$checkRoot/etc/swanctl/x509/cert-99"
sed -e "s|@MVPN_NAME@|vpn.example.test|g" -e "s|@MVPN_IPV4@|192.0.2.1|g" -e "s|@MVPN_IPV6@|2001:db8::1|g" "$featureRoot/data/mvpn-swanctl/swanctl.head.conf" "$featureRoot/data/mvpn-swanctl/swanctl.ikev2.conf" "$featureRoot/data/mvpn-swanctl/swanctl.tail.conf" > "$swanConf"

check "with other than a key and a chain it prints its syntax" '! runCert "$keyFile" && grep -q "^syntax: mvpn-cert <key file> <chain file>$" "$checkRoot/run.out"'
check "with no key file it stops and names it" '! runCert "$keyFile" "$chainFile" && grep -q -x "ERROR: mvpn-cert: no key in $keyFile" "$checkRoot/run.out"'
printf '%s\n' 'key' > "$keyFile"
check "with no chain file it stops and names it" '! runCert "$keyFile" "$chainFile" && grep -q -x "ERROR: mvpn-cert: no certificate in $chainFile" "$checkRoot/run.out"'
printf '%s\n' 'no certificate here' > "$chainFile"
check "a chain file with no certificate leaves strongSwan as it is" '! runCert "$keyFile" "$chainFile" && [ -f "$checkRoot/etc/swanctl/x509/cert-99" ] && [ ! -e "$checkRoot/etc/swanctl/private/privkey.pem" ] && [ ! -s "$checkRoot/calls.log" ]'

printf '%s\n' '-----BEGIN CERTIFICATE-----' 'leaf' '-----END CERTIFICATE-----' '-----BEGIN CERTIFICATE-----' 'issuer' '-----END CERTIFICATE-----' > "$chainFile"
check "with a key and a chain it ends well" 'runCert "$keyFile" "$chainFile"'
check "the chain is split into one file a certificate, and the stale one is gone" '[ "$( ls "$checkRoot/etc/swanctl/x509" | tr "\n" " " )" = "cert-01 cert-02 " ] && [ "$( sed -n 2p "$checkRoot/etc/swanctl/x509/cert-01" )" = leaf ] && [ "$( sed -n 2p "$checkRoot/etc/swanctl/x509/cert-02" )" = issuer ]'
check "every certs line names both files, and none keeps the placeholder" '[ "$( grep -c "^            certs = cert-01,cert-02$" "$swanConf" )" = 4 ] && ! grep -q "cert-placeholder" "$swanConf"'
check "the key is linked for strongSwan and no scratch file is left" '[ "$( readlink "$checkRoot/etc/swanctl/private/privkey.pem" )" = "$keyFile" ] && [ "$( ls "$checkRoot/etc/swanctl" | tr "\n" " " )" = "private swanctl.conf x509 " ]'
check "a running strongSwan is reloaded" 'grep -q -x "swanctl --flush-certs" "$checkRoot/calls.log" && grep -q -x "service strongswan reload" "$checkRoot/calls.log"'
check "a second run changes nothing in swanctl.conf" 'cp "$swanConf" "$checkRoot/first.conf" && runCert "$keyFile" "$chainFile" && cmp -s "$checkRoot/first.conf" "$swanConf"'
for relativeArg in 1 2 ; do
	check "a path that does not start with / is refused and links nothing: argument $relativeArg" 'rm -f "$checkRoot/etc/swanctl/private/privkey.pem" && ( cd "$checkRoot/etc/nginx/cert" && case $relativeArg in (1) ! runCert vpn.key "$chainFile" ;; (2) ! runCert "$keyFile" vpn.crt ;; esac ) && grep -q "^ERROR: mvpn-cert: not a full path: vpn\." "$checkRoot/run.out" && [ ! -L "$checkRoot/etc/swanctl/private/privkey.pem" ] && [ ! -s "$checkRoot/calls.log" ]'
done
: > "$checkRoot/stopped"
check "a strongSwan that does not run is not reloaded" 'runCert "$keyFile" "$chainFile" && [ "$( cat "$checkRoot/calls.log" )" = "service strongswan status" ]'
rm -f "$swanConf" "$checkRoot/etc/swanctl/private/privkey.pem"
check "on a host with no swanctl.conf it ends well and touches nothing" 'runCert "$keyFile" "$chainFile" && [ ! -s "$checkRoot/calls.log" ] && [ ! -e "$checkRoot/etc/swanctl/private/privkey.pem" ]'

echo "$failCount failed"
[ "$failCount" = 0 ]
