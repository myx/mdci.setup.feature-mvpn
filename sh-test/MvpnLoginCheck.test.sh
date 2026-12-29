#!/usr/bin/env bash
#
# The login commands: mvpn-login on a stand-in host, which hands the call to the manager
# as the service user, and MvpnLogin.fn.sh of the rig against stub hosts, which makes one
# login on every node it is for, with one password that stands in no argument.

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
[ -f "$featureRoot/data/os-commands/mvpn-login" ] || { echo 'FAIL no mvpn-login host command to check' ; exit 1 ; }
[ -f "$featureRoot/sh-scripts/MvpnLogin.fn.sh" ] || { echo 'FAIL no MvpnLogin rig command to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnLoginCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir -p "$checkRoot/bin" "$checkRoot/ws/source"
failCount=0

check() {
	if eval "$2" ; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failCount=$(( failCount + 1 ))
	fi
}

# the host: sudo records its arguments and its input
printf '%s\n' '#!/bin/sh' "printf '%s\n' \"\$*\" > \"$checkRoot/sudo.args\"" "cat > \"$checkRoot/sudo.input\"" > "$checkRoot/bin/sudo"
sed -e "s|/usr/local/vpnmanager|$checkRoot/host/vpnmanager|g" -e "s|^PATH=|PATH=$checkRoot/bin:|" "$featureRoot/data/os-commands/mvpn-login" > "$checkRoot/mvpn-login"
chmod +x "$checkRoot/bin"/*
runHost() {
	rm -f "$checkRoot/sudo.args" "$checkRoot/sudo.input"
	printf 'secret-on-input\n' | sh "$checkRoot/mvpn-login" "$@" > "$checkRoot/run.out" 2>&1
}

check "on a host with no login store the host command stops and says so" '! runHost bob phone && grep -q "ERROR: mvpn-login: this host holds no login store" "$checkRoot/run.out" && [ ! -e "$checkRoot/sudo.args" ]'
mkdir -p "$checkRoot/host/vpnmanager/vpnmanager/cli"
: > "$checkRoot/host/vpnmanager/vpnmanager/cli/vpnmanager.py"
check "it runs the login command of the manager as the service user, with its words and its input" 'runHost bob phone --exit b.fx.test --password-stdin && grep -q "^-u mvpn /usr/bin/env PATH=[^ ]* $checkRoot/host/vpnmanager_venv/bin/python3 $checkRoot/host/vpnmanager/vpnmanager/cli/vpnmanager.py login bob phone --exit b.fx.test --password-stdin$" "$checkRoot/sudo.args" && [ "$( cat "$checkRoot/sudo.input" )" = secret-on-input ]'
check "with less than a user and a device it prints its syntax and runs nothing" '! runHost bob && grep -q "^syntax: mvpn-login" "$checkRoot/run.out" && [ ! -e "$checkRoot/sudo.args" ]'
check "mdci may run it as root, and the sudo rule names it alone" 'grep -q -x "mdci ALL=(root) NOPASSWD: /usr/local/sbin/mvpn-login \*" "$featureRoot/data/sudoers.d/mvpn-login" && [ "$( grep -c NOPASSWD "$featureRoot/data/sudoers.d/mvpn-login" )" = 1 ]'

# the rig: the real reader of the mesh rows, and ShellTo.fn.sh as the hosts
cat > "$checkRoot/bin/ShellTo.fn.sh" <<-EOF
	#!/bin/sh
	echo "ShellTo.fn.sh \$*" >> "$checkRoot/calls.log"
	IFS= read -r hostPassword
	echo "\$3 \$hostPassword" >> "$checkRoot/passwords"
	[ ! -e "$checkRoot/down-\${3##*/}" ] || exit 255
	echo "profiles of \$3"
EOF
printf '%s\n' '#!/bin/sh' '[ "$1 $2" = "rand -hex" ] || exit 1' "echo \"generated-\$( cat \"$checkRoot/round\" )\"" > "$checkRoot/bin/openssl"
chmod +x "$checkRoot/bin"/*

# rows of one member: <project> <host> <group> <role> <ip number> <protocol switch or -> [external]
meshRows() {
	local rowHead="$1 $1 mvpn-mesh:fx"
	printf '%s\n' "$rowHead:member:$2" "$rowHead:group:$3" "$rowHead:role:$4" "$rowHead:ip4:10.255.0.$5" "$rowHead:ip6:fc10::$5"
	[ "$6" = - ] || printf '%s\n' "$1 $1 image-install:context-variable:MVPN_$6:define:yes"
	[ "${7:-}" != external ] || printf '%s\n' "$rowHead:external:$2"
	mkdir -p "$checkRoot/ws/source/$1/keys/mvpn-mesh"
	echo a2V5 > "$checkRoot/ws/source/$1/keys/mvpn-mesh/fx.pub"
	echo a2V5 > "$checkRoot/ws/source/$1/keys/mvpn-mesh/fx.wg.pub"
}
{
	printf '%s\n' "ns/fx ns/fx mvpn-mesh:fx:network4:10.255.0.0/24" "ns/fx ns/fx mvpn-mesh:fx:network6:fc10::/64" "ns/fx ns/fx mvpn-mesh:fx:port:656" "ns/fx ns/fx mvpn-mesh:fx:mtu:1420"
	meshRows ns/node-a a.fx.test one node 1 WIREGUARD
	meshRows ns/node-b b.fx.test one node 2 IKEV2
	meshRows ns/quiet q.fx.test one node 3 -
	meshRows ns/outside out.other.test one node 4 - external
	meshRows ns/client c.fx.test one client 5 -
} > "$checkRoot/rows"

DistroSystemContext(){
	[ "$1" = --index-provides-merged ] || return 1
	shift
	"$@" "$STUB_ROWS"
	return 0
}

runRig() {
	: > "$checkRoot/calls.log"
	: > "$checkRoot/passwords"
	( export -f DistroSystemContext ; PATH="$checkRoot/bin:$PATH" MMDAPP="$checkRoot/ws" STUB_ROWS="$checkRoot/rows" bash "$featureRoot/sh-scripts/MvpnLogin.fn.sh" "$@" ) > "$checkRoot/run.out" 2>&1
}

echo 1 > "$checkRoot/round"
check "the rig command makes the login on each serving node of the group as mdci, and on no other member" 'runRig fx bob phone && [ "$( cat "$checkRoot/calls.log" )" = "ShellTo.fn.sh --ssh-user mdci ns/node-a --execute-command sudo -n /usr/local/sbin/mvpn-login bob phone --password-stdin
ShellTo.fn.sh --ssh-user mdci ns/node-b --execute-command sudo -n /usr/local/sbin/mvpn-login bob phone --password-stdin" ]'
check "every node gets one password on its input, and no argument holds it" '[ "$( cat "$checkRoot/passwords" )" = "ns/node-a generated-1
ns/node-b generated-1" ] && ! grep -q generated "$checkRoot/calls.log"'
check "it prints what each node gave, and the password once" 'grep -q -x "profiles of ns/node-a" "$checkRoot/run.out" && grep -q -x "profiles of ns/node-b" "$checkRoot/run.out" && [ "$( grep -c generated-1 "$checkRoot/run.out" )" = 1 ] && grep -q -x "password: generated-1" "$checkRoot/run.out"'
echo 2 > "$checkRoot/round"
check "an exit node is passed to every node, one outside the workspace too" 'runRig fx bob phone --exit out.other.test && [ "$( grep -c -- "mvpn-login bob phone --exit out.other.test --password-stdin$" "$checkRoot/calls.log" )" = 2 ] && grep -q -x "password: generated-2" "$checkRoot/run.out"'
check "an exit node that is no node of the mesh is refused, and no host is reached" '! runRig fx bob phone --exit c.fx.test && grep -q "no node c.fx.test in the mesh fx" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
: > "$checkRoot/down-node-a"
check "a node that does not answer is named, the others are still served, and the command fails" '! runRig fx bob phone && grep -q "ERROR: ns/node-a a.fx.test: no login made" "$checkRoot/run.out" && [ "$( grep -c . "$checkRoot/calls.log" )" = 2 ] && grep -q -x "password: generated-2" "$checkRoot/run.out"'
: > "$checkRoot/down-node-b"
check "where no node answers no password is printed" '! runRig fx bob phone && ! grep -q generated "$checkRoot/run.out"'
rm -f "$checkRoot/down-node-a" "$checkRoot/down-node-b"
check "with a node named the login is made on that node alone" 'runRig fx bob phone --node b.fx.test && [ "$( cat "$checkRoot/calls.log" )" = "ShellTo.fn.sh --ssh-user mdci ns/node-b --execute-command sudo -n /usr/local/sbin/mvpn-login bob phone --password-stdin" ] && grep -q -x "password: generated-2" "$checkRoot/run.out"'
check "every named node is served, with the exit node" 'runRig fx bob phone --node a.fx.test --exit out.other.test --node b.fx.test && [ "$( grep -c -- "mvpn-login bob phone --exit out.other.test --password-stdin$" "$checkRoot/calls.log" )" = 2 ]'
for badNode in q.fx.test c.fx.test out.other.test none.fx.test ; do
	check "a named node that takes no login is refused, and no host is reached: $badNode" '! runRig fx bob phone --node a.fx.test --node $badNode && grep -q "no serving node $badNode in the mesh fx" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
done
for badWords in "fx bob" "fx bob phone extra" "fx bob;id phone" "fx bob ../phone" "fx bob phone --exit" "fx bob phone --exit a;id" "fx bob phone --node" "fx bob phone --node a;id" "fx bob phone --other a.fx.test" "fx bob phone --exit a.fx.test --exit b.fx.test" ; do
	check "these words are refused before any host is reached: $badWords" '! runRig $badWords && grep -q ERROR "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
done

meshRows ns/far f.fx.test two node 6 WIREGUARD >> "$checkRoot/rows"
check "where the serving nodes are in several groups and no exit node is named, it stops and says so" '! runRig fx bob phone && grep -q "several groups" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
check "the exit node then says which group the login is for" 'runRig fx bob phone --exit f.fx.test && [ "$( grep -c . "$checkRoot/calls.log" )" = 1 ] && grep -q " ns/far " "$checkRoot/calls.log"'
check "named nodes need no exit node where there are several groups" 'runRig fx bob phone --node f.fx.test && [ "$( grep -c . "$checkRoot/calls.log" )" = 1 ] && grep -q " ns/far " "$checkRoot/calls.log"'
check "a named node outside the group of the exit node is refused, and no host is reached" '! runRig fx bob phone --node a.fx.test --exit f.fx.test && grep -q "a.fx.test is not in the group of the exit node f.fx.test" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'

echo "$failCount failed"
[ "$failCount" = 0 ]
