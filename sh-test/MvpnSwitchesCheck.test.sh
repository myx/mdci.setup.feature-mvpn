#!/usr/bin/env bash
#
# feature-mvpn.0.switches.txt stops the install on a protocol switch that is unset
# or neither yes nor no. It runs the way the deploy runs it: a quoted heredoc,
# evaluated in a subshell of a script piped to bash.

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
[ -f "$featureRoot/host/install/feature-mvpn.0.switches.txt" ] || { echo 'FAIL no switches fragment to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnSwitchesCheck.XXXXXX" )"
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

runSwitches() {
	{
		echo "( set -e ; eval \"\$( cat << 'BLK_CHECK'"
		cat "$featureRoot/host/install/feature-mvpn.0.switches.txt"
		echo
		echo 'BLK_CHECK'
		echo ')" )'
	} | env -i PATH="$PATH" "$@" bash > "$checkRoot/run.out" 2>&1
}

check "six switches, each yes or no, pass" 'runSwitches MVPN_IKEV2=yes MVPN_IKEV1=no MVPN_WIREGUARD=yes MVPN_AMNEZIAWG=no MVPN_SSTP=no MVPN_OPENVPN=no'
check "and print nothing" '[ ! -s "$checkRoot/run.out" ]'

for switchName in MVPN_IKEV2 MVPN_IKEV1 MVPN_WIREGUARD MVPN_AMNEZIAWG MVPN_SSTP MVPN_OPENVPN ; do
	switchWords=""
	for otherName in MVPN_IKEV2 MVPN_IKEV1 MVPN_WIREGUARD MVPN_AMNEZIAWG MVPN_SSTP MVPN_OPENVPN ; do
		[ "$otherName" = "$switchName" ] || switchWords="$switchWords $otherName=no"
	done
	check "$switchName unset stops the install and is named" '! runSwitches $switchWords && grep -q "ERROR: $switchName must be yes or no" "$checkRoot/run.out"'
	for badWord in YES true 1 "" ; do
		check "$switchName=$badWord stops the install and is named" '! runSwitches $switchWords "$switchName=$badWord" && grep -q "ERROR: $switchName must be yes or no" "$checkRoot/run.out"'
	done
	case "$switchName" in
		(MVPN_SSTP|MVPN_OPENVPN) check "$switchName=yes stops the install and says its server is not in the package" '! runSwitches $switchWords "$switchName=yes" && grep -q "ERROR: $switchName is yes" "$checkRoot/run.out"' ;;
		(*) check "$switchName=yes passes with the others no" 'runSwitches $switchWords "$switchName=yes"' ;;
	esac
done


mkdir -p "$checkRoot/files/mvpn-openvpn"
check "MVPN_OPENVPN=yes passes where the deploy brings the OpenVPN server, the machine package" 'runSwitches MVPN_IKEV2=no MVPN_IKEV1=no MVPN_WIREGUARD=no MVPN_AMNEZIAWG=no MVPN_SSTP=no MVPN_OPENVPN=yes MDCI_FILES_PATH="$checkRoot/files"'

check "the switches fragment is the first one the feature runs" '[ "$( sed -n "s/^.*image-install:exec-update-before:\([^ ]*\).*$/\1/p" "$featureRoot/project.inf" | sed -n 1p )" = host/install/feature-mvpn.0.switches.txt ]'
check "the feature gives no switch a value" '[ -f "$featureRoot/project.inf" ] && ! grep -q -E "context-variable:MVPN_(IKEV2|IKEV1|WIREGUARD|AMNEZIAWG|SSTP|OPENVPN):" "$featureRoot/project.inf"'

echo "$failCount failed"
[ "$failCount" = 0 ]
