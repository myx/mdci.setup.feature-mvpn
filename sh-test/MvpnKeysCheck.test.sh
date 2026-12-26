#!/usr/bin/env bash
#
# mvpn-keys.fn.sh brings the server keys an instance holds on its host into the
# secrets folder of its instance project, closed to others, and names the
# project.inf lines that are missing. It never prints a key, never writes over
# a different key, and fails where the host gives none. The host half runs
# here through a stub of ShellTo.fn.sh, with /usr/local/etc moved into the
# check folder.
# The stub folder stands before the PATH of the caller: a command the two
# halves call that no stub names runs as the host has it.

set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
[ -f "$featureRoot/sh-scripts/mvpn-keys.fn.sh" ] || { echo 'FAIL no mvpn-keys command to check' ; exit 1 ; }
[ -f "$featureRoot/data/os-commands/mvpn-keys" ] || { echo 'FAIL no host half of mvpn-keys to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnKeysCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir -p "$checkRoot/bin" "$checkRoot/etc/wireguard" "$checkRoot/etc/amnezia" "$checkRoot/ws/source/ns/setup.instance-vpn.example.test"
printf '%s\n' '#!/bin/sh' "echo \"ShellTo.fn.sh \$*\" >> \"$checkRoot/calls.log\"" "sed 's|/usr/local/etc/|$checkRoot/etc/|g' | sh" > "$checkRoot/bin/ShellTo.fn.sh"
chmod +x "$checkRoot/bin/ShellTo.fn.sh"
printf '%s\n' 'Name: setup.instance-vpn.example.test' 'Provides: \' '	image-install:context-variable:MVPN_WIREGUARD:define:yes \' > "$checkRoot/ws/source/ns/setup.instance-vpn.example.test/project.inf"
projectRoot="$checkRoot/ws/source/ns/setup.instance-vpn.example.test"
failCount=0

check() {
	if eval "$2" ; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failCount=$(( failCount + 1 ))
	fi
}

runKeys() {
	: > "$checkRoot/calls.log"
	env -i PATH="$checkRoot/bin:$PATH" MMDAPP="$checkRoot/ws" bash "$featureRoot/sh-scripts/mvpn-keys.fn.sh" "$@" > "$checkRoot/run.out" 2>&1
}

check "with no project the command fails and says how it is called" '! runKeys && grep -q "ERROR: usage: mvpn-keys <instance project path under source>" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
check "with a path that holds no project it fails the same way and reaches no host" '! runKeys ns/setup.instance-none && grep -q "ERROR: usage: mvpn-keys" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
check "a host that holds no tunnel conf gives no key, and the command fails and says so" '! runKeys ns/setup.instance-vpn.example.test && grep -q "ERROR: ns/setup.instance-vpn.example.test gave no server key" "$checkRoot/run.out" && [ ! -e "$projectRoot/secrets" ]'

printf '%s\n' '[Interface]' 'Address = 10.1.255.254/16, fd00:1::/80' 'PrivateKey = host-wg-key=' 'ListenPort = 40127' '' '[Peer]' 'PublicKey = peer-key' > "$checkRoot/etc/wireguard/wg0.conf"
printf '%s\n' '[Interface]' 'PrivateKey = host-awg-key=' 'ListenPort = 40128' > "$checkRoot/etc/amnezia/awg0.conf"
check "a host that holds both confs gives both keys" 'runKeys ns/setup.instance-vpn.example.test'
check "the host is reached as root over the target of the project" 'grep -q -x "ShellTo.fn.sh --ssh-user root ns/setup.instance-vpn.example.test --execute-stdin" "$checkRoot/calls.log"'
check "each key is a file of the project, closed to others" '[ "$( cat "$projectRoot/secrets/mvpn.WIREGUARD_PKEY.txt" )" = "host-wg-key=" ] && [ "$( cat "$projectRoot/secrets/mvpn.AMNEZIAWG_PKEY.txt" )" = "host-awg-key=" ] && [ "$( ls -l "$projectRoot/secrets"/mvpn.*.txt | cut -c1-10 | tr "\n" " " )" = "-rw------- -rw------- " ]'
check "the output holds no key" '! grep -q -e "host-wg-key" -e "host-awg-key" -e "peer-key" "$checkRoot/run.out"'
check "it names both project.inf lines, which the project lacks" 'grep -q -F "image-install:context-variable:MVPN_WIREGUARD_PKEY:import:setup.instance-vpn.example.test:secrets/mvpn.WIREGUARD_PKEY.txt" "$checkRoot/run.out" && grep -q -F "image-install:context-variable:MVPN_AMNEZIAWG_PKEY:import:setup.instance-vpn.example.test:secrets/mvpn.AMNEZIAWG_PKEY.txt" "$checkRoot/run.out"'

printf '%s\n' '	image-install:context-variable:MVPN_WIREGUARD_PKEY:import:setup.instance-vpn.example.test:secrets/mvpn.WIREGUARD_PKEY.txt \' >> "$projectRoot/project.inf"
check "a second run keeps the files and ends well" 'runKeys ns/setup.instance-vpn.example.test && [ "$( cat "$projectRoot/secrets/mvpn.WIREGUARD_PKEY.txt" )" = "host-wg-key=" ] && [ "$( grep -c "already holds" "$checkRoot/run.out" )" = 2 ]'
check "and names only the line the project still lacks" '! grep -q "MVPN_WIREGUARD_PKEY:import" "$checkRoot/run.out" && grep -q "MVPN_AMNEZIAWG_PKEY:import" "$checkRoot/run.out"'

printf '%s\n' '[Interface]' 'PrivateKey = other-wg-key=' > "$checkRoot/etc/wireguard/wg0.conf"
check "a host key that differs from the file of the project fails, says which, and is not written over it" '! runKeys ns/setup.instance-vpn.example.test && grep -q "ERROR: wireguard: the key of the host differs from secrets/mvpn.WIREGUARD_PKEY.txt" "$checkRoot/run.out" && [ "$( cat "$projectRoot/secrets/mvpn.WIREGUARD_PKEY.txt" )" = "host-wg-key=" ] && ! grep -q "other-wg-key" "$checkRoot/run.out"'

check "the host half parses under sh" 'sh -n "$featureRoot/data/os-commands/mvpn-keys"'
check "the feature declares its commands folder" 'grep -q "^	custom-commands-path:sh-scripts " "$featureRoot/project.inf"'

echo "$failCount failed"
[ "$failCount" = 0 ]
