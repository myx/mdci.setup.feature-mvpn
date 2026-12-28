#!/usr/bin/env bash
#
# The three rig commands of a mesh, against stub hosts: mvpn-mesh-keys reads the
# public keys of a member into its project, mvpn-mesh-spread brings each member
# its built list and applies it as mdci, mvpn-mesh-status says which member holds
# the list the build made. A stub of ShellTo.fn.sh is the hosts: one folder a
# member, with /usr/local/etc moved into it.

set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
for commandName in mvpn-mesh-keys mvpn-mesh-spread mvpn-mesh-status ; do
	[ -f "$featureRoot/sh-scripts/$commandName.fn.sh" ] || { echo "FAIL no $commandName command to check" ; exit 1 ; }
done
[ -f "$featureRoot/data/os-commands/mvpn-mesh-key" ] || { echo 'FAIL no host half of mvpn-mesh-keys to check' ; exit 1 ; }
checkRoot="$( mktemp -d "$featureRoot/sh-test/MvpnMeshRigCheck.XXXXXX" )"
trap 'rm -rf -- "$checkRoot"' EXIT
mkdir -p "$checkRoot/bin" "$checkRoot/hosts/ns/node-a/etc/wireguard" "$checkRoot/hosts/ns/node-b/etc" "$checkRoot/hosts/ns/client/etc" "$checkRoot/ws/source/ns/node-a" "$checkRoot/ws/source/ns/node-b" "$checkRoot/ws/source/ns/client"
# ShellTo.fn.sh --ssh-user <user> <project> --execute-stdin | --execute-command <command>
cat > "$checkRoot/bin/ShellTo.fn.sh" <<-EOF
	#!/bin/sh
	echo "ShellTo.fn.sh \$*" >> "$checkRoot/calls.log"
	hostRoot="$checkRoot/hosts/\$3"
	[ ! -e "\$hostRoot/down" ] || exit 255
	# a host that answers with what it likes
	[ ! -f "\$hostRoot/says" ] || { cat > /dev/null ; cat "\$hostRoot/says" ; exit 0 ; }
	case "\$4" in
		--execute-stdin) sed "s|/usr/local/etc/|\$hostRoot/etc/|g" | PATH="$checkRoot/bin:\$PATH" sh ;;
		--execute-command)
			case "\$5" in
				"sudo -n /usr/local/sbin/mvpn-mesh apply fx") cat > "\$hostRoot/etc/applied.json" ;;
				"cat /usr/local/etc/mvpn/mesh/fx.json") cat "\$hostRoot/etc/applied.json" ;;
				*) echo "unexpected command: \$5" >&2 ; exit 1 ;;
			esac
		;;
	esac
EOF
printf '%s\n' '#!/bin/sh' 'case "$*" in *-check*) grep -q private "$3" ;; *) echo "der-of-$( cat "$3" )" ;; esac' > "$checkRoot/bin/openssl"
printf '%s\n' '#!/bin/sh' 'case "$1" in genkey) echo client-private ;; pubkey) echo "pubof$( tr -d "\n-" )=" ;; esac' > "$checkRoot/bin/wg"
printf '%s\n' '#!/bin/sh' 'for confDir in "'"$checkRoot"'"/hosts/ns/*/etc/tinc/"$2" ; do [ -f "$confDir/rsa_key.priv" ] || { [ ! -f "$confDir/tinc.conf" ] || echo node-private > "$confDir/rsa_key.priv" ; } ; done' > "$checkRoot/bin/tincd"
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

meshRow=mvpn-mesh:fx
printf '%s\n' \
	"ns/node-a $meshRow:member:a.fx.test" "ns/node-a $meshRow:role:node" \
	"ns/node-b $meshRow:member:b.fx.test" "ns/node-b $meshRow:role:node" \
	"ns/client $meshRow:member:c.fx.test" "ns/client $meshRow:role:client" \
	"ns/outside $meshRow:member:out.other.test" "ns/outside $meshRow:external:out.other.test" "ns/outside $meshRow:role:node" \
	"ns/other mvpn-mesh:gx:member:g.fx.test" > "$checkRoot/rows"
# as the real one does: the command takes the index file as its last argument, and its status is dropped
DistroSystemContext(){
	[ "$1" = --index-provides ] || return 1
	shift
	echo "$1" >> "${STUB_ROWS%/*}/index-reads"
	"$@" "$STUB_ROWS"
	return 0
}

runCommand() {
	local commandName="$1" ; shift
	: > "$checkRoot/calls.log"
	( export -f DistroSystemContext ; PATH="$checkRoot/bin:$PATH" MMDAPP="$checkRoot/ws" STUB_ROWS="$checkRoot/rows" bash "$featureRoot/sh-scripts/$commandName.fn.sh" "$@" ) > "$checkRoot/run.out" 2>&1
}
keyFile() { cat "$checkRoot/ws/source/ns/$1/keys/mvpn-mesh/$2" ; }

printf '%s\n' '[Interface]' 'PrivateKey = wg-private' > "$checkRoot/hosts/ns/node-a/etc/wireguard/wg0.conf"

check "the key command makes the node key on the host and writes the public halves into the project" 'runCommand mvpn-mesh-keys ns/node-a && [ "$( keyFile node-a fx.pub )" = "$( echo der-of-node-private | base64 | tr -d "\n" )" ] && [ "$( keyFile node-a fx.wg.pub )" = pubofwgprivate= ]'
check "it reaches the host as root and prints no private key" 'grep -q -x "ShellTo.fn.sh --ssh-user root ns/node-a --execute-stdin" "$checkRoot/calls.log" && ! grep -q -e node-private -e wg-private "$checkRoot/run.out"'
check "a second run keeps the files and ends well" 'runCommand mvpn-mesh-keys ns/node-a'
check "a client gets a WireGuard key, made and kept on the host" 'runCommand mvpn-mesh-keys ns/client && [ "$( keyFile client fx.pub )" = pubofclientprivate= ] && [ -s "$checkRoot/hosts/ns/client/etc/wireguard/fx.key" ] && [ ! -e "$checkRoot/ws/source/ns/client/keys/mvpn-mesh/fx.wg.pub" ]'
echo other > "$checkRoot/ws/source/ns/client/keys/mvpn-mesh/fx.pub"
check "a key that differs from the file of the project is refused and not written over it" '! runCommand mvpn-mesh-keys ns/client && grep -q "ERROR: ns/client: keys/mvpn-mesh/fx.pub differs" "$checkRoot/run.out" && [ "$( keyFile client fx.pub )" = other ]'
check "an external member has no host to read" '! runCommand mvpn-mesh-keys ns/outside && grep -q "ERROR: ns/outside is an external member" "$checkRoot/run.out" && [ ! -s "$checkRoot/calls.log" ]'
check "a project in no mesh is refused" '! runCommand mvpn-mesh-keys ns/none && [ ! -s "$checkRoot/calls.log" ]'

mkdir -p "$checkRoot/hosts/ns/node-b/etc/tinc/fx"
echo partial > "$checkRoot/hosts/ns/node-b/etc/tinc/fx/rsa_key.priv"
check "a node key file that holds no key is made again" 'runCommand mvpn-mesh-keys ns/node-b && grep -q private "$checkRoot/hosts/ns/node-b/etc/tinc/fx/rsa_key.priv" && [ "$( keyFile node-b fx.pub )" = "$( echo der-of-node-private | base64 | tr -d "\n" )" ]'

rm -rf -- "$checkRoot/ws/source/ns/node-b/keys"
printf '%s\n' 'mvpn-mesh-key:../../../x:pub:aGk=' 'mvpn-mesh-key:other:pub:aGk=' 'mvpn-mesh-key:fx:evil:pub:aGk=' 'mvpn-mesh-key:fx:pub:$(id)' 'mvpn-mesh-key:fx:pub:a b' > "$checkRoot/hosts/ns/node-b/says"
check "what a host says sets no path and no value of its own" '! runCommand mvpn-mesh-keys ns/node-b && grep -q "ERROR: ns/node-b: the host gave a line that is no key" "$checkRoot/run.out" && [ -z "$( find "$checkRoot/ws" -type f -path "*node-b*" -o -type f -name "x.pub" )" ] && [ ! -e "$checkRoot/x.pub" ]'
rm -f "$checkRoot/hosts/ns/node-b/says"

mkdir -p "$checkRoot/ws/source/ns/two" "$checkRoot/hosts/ns/two"
printf '%s\n' "ns/two $meshRow:role:client" "ns/two mvpn-mesh:gx:role:client" >> "$checkRoot/rows"
printf '%s\n' 'mvpn-mesh-key:fx:pub:aGk=' 'mvpn-mesh-key:fx:pub:aGk=' > "$checkRoot/hosts/ns/two/says"
check "one key line twice does not stand for the key of a second mesh" '! runCommand mvpn-mesh-keys ns/two && grep -q "ERROR: ns/two gave no key for some of its meshes" "$checkRoot/run.out"'

for memberName in node-a node-b client ; do
	mkdir -p "$checkRoot/ws/export/ns/$memberName/mvpn-mesh"
	echo built-list > "$checkRoot/ws/export/ns/$memberName/mvpn-mesh/fx.json"
done
check "spread brings each member of the mesh its list and applies it, as mdci" 'runCommand mvpn-mesh-spread fx && [ "$( cat "$checkRoot/calls.log" )" = "ShellTo.fn.sh --ssh-user mdci ns/client --execute-command sudo -n /usr/local/sbin/mvpn-mesh apply fx
ShellTo.fn.sh --ssh-user mdci ns/node-a --execute-command sudo -n /usr/local/sbin/mvpn-mesh apply fx
ShellTo.fn.sh --ssh-user mdci ns/node-b --execute-command sudo -n /usr/local/sbin/mvpn-mesh apply fx" ] && [ "$( cat "$checkRoot/hosts/ns/node-b/etc/applied.json" )" = built-list ]'
check "status says every member is current" 'runCommand mvpn-mesh-status fx && [ "$( grep -c ": current$" "$checkRoot/run.out" )" = 3 ]'
echo old-list > "$checkRoot/hosts/ns/node-b/etc/applied.json"
check "status with one member behind says which, and fails" '! runCommand mvpn-mesh-status fx && grep -q -x "ns/node-b b.fx.test: behind" "$checkRoot/run.out" && [ "$( grep -c ": current$" "$checkRoot/run.out" )" = 2 ]'
: > "$checkRoot/hosts/ns/client/down"
check "a member that does not answer is named, and the others are still served" '! runCommand mvpn-mesh-spread fx && grep -q "ERROR: ns/client c.fx.test: not applied" "$checkRoot/run.out" && [ "$( cat "$checkRoot/hosts/ns/node-b/etc/applied.json" )" = built-list ]'
rm "$checkRoot/ws/export/ns/node-a/mvpn-mesh/fx.json"
check "a member with no built list is named and not reached" '! runCommand mvpn-mesh-spread fx && grep -q "ERROR: ns/node-a a.fx.test: no built list" "$checkRoot/run.out" && ! grep -q "ns/node-a" "$checkRoot/calls.log"'
check "a mesh no project names is refused" '! runCommand mvpn-mesh-spread nomesh && [ ! -s "$checkRoot/calls.log" ]'
check "every index read goes straight into awk" '[ "$( sort -u "$checkRoot/index-reads" )" = awk ]'

echo "$failCount failed"
[ "$failCount" = 0 ]
