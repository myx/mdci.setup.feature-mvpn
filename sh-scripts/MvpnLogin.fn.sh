#!/usr/bin/env bash
## Makes a VPN login, or resets its password, by mvpn-login as mdci on each node of a mesh that serves a
## protocol. Every node gets one new password, on the input of the connection, and it is printed once, with
## the profiles each node gave. A node that fails is named, the others are still served, and the command
## then fails. Where the serving nodes are in several groups, the exit node says which group.
## Takes: <mesh name> <user> <device> [--exit <node host>]

set -e
[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE

MvpnLogin(){
	local MDSC_CMD="MvpnLogin"
	local meshName="${1:-}" userName="${2:-}" deviceName="${3:-}" exitNode="${5:-}" loginNodes loginPassword nodeProject nodeHost loginMade="" loginFailed=""

	# the words go into a command a host runs: each is checked before any host is reached
	{ [ "$#" -eq 3 ] || { [ "$#" -eq 5 ] && [ "$4" = --exit ] && [[ "$exitNode" =~ ^[A-Za-z0-9][A-Za-z0-9.-]*$ ]] ; } ; } &&
		[[ "$meshName" =~ ^[a-z][a-z0-9-]*$ && "$userName" =~ ^[A-Za-z0-9][A-Za-z0-9._@-]*$ && "$deviceName" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] ||
		{ echo "$MDSC_CMD: ⛔ ERROR: usage: MvpnLogin <mesh name> <user> <device> [--exit <node host>]" >&2 ; return 1 ; }

	type DistroSystemContext > /dev/null 2>&1 || {
		. "${MDLT_ORIGIN:=$MMDAPP/.local}/myx/myx.distro-system/sh-lib/SystemContext.include"
		DistroSystemContext --distro-path-auto
	}
	loginNodes="$( DistroSystemContext --index-provides-merged awk -v sourceRoot="$MMDAPP/source" -v loginMesh="$meshName" -v loginExit="$exitNode" -f "${BASH_SOURCE[0]%/*}/../sh-lib/MvpnMeshRead.awk" | sort )"
	[ -n "$loginNodes" ] || { echo "$MDSC_CMD: ⛔ ERROR: no node of the mesh $meshName to make the login on" >&2 ; return 1 ; }

	loginPassword="$( openssl rand -hex 16 )"
	[ -n "$loginPassword" ] || { echo "$MDSC_CMD: ⛔ ERROR: openssl gave no password" >&2 ; return 1 ; }

	while read -r nodeProject nodeHost ; do
		echo "== $nodeHost"
		if printf '%s\n' "$loginPassword" | ShellTo.fn.sh --ssh-user mdci "$nodeProject" --execute-command "sudo -n /usr/local/sbin/mvpn-login $userName $deviceName${exitNode:+ --exit $exitNode} --password-stdin" ; then
			loginMade=yes
		else
			echo "$MDSC_CMD: ⛔ ERROR: $nodeProject $nodeHost: no login made" >&2
			loginFailed=yes
		fi
	done <<< "$loginNodes"

	[ -z "$loginMade" ] || printf '%s\n' "password: $loginPassword"
	[ -z "$loginFailed" ] || return 1
}

case "$0" in
	*/sh-scripts/MvpnLogin.fn.sh)
		MvpnLogin "$@"
	;;
esac
