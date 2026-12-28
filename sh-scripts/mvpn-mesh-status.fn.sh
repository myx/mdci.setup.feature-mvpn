#!/usr/bin/env bash
## Says, a member of a mesh a line, whether the list on its host is the one the last build made:
## "<project> <host>: current|behind|unreachable|no built list". It changes nothing, and fails unless
## every member is current. Members come from the declarations; an external member is not asked.
## Takes: <mesh name>

set -e
[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE

MvpnMeshStatus(){
	local MDSC_CMD="mvpn-mesh-status"
	local meshName="${1:-}" meshMembers memberProject memberHost listFile hostList memberState statusFailed=""

	[ "$#" -eq 1 ] && [[ "$meshName" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "$MDSC_CMD: ⛔ ERROR: usage: mvpn-mesh-status <mesh name>" >&2 ; return 1 ; }

	type DistroSystemContext > /dev/null 2>&1 || {
		. "${MDLT_ORIGIN:=$MMDAPP/.local}/myx/myx.distro-system/sh-lib/SystemContext.include"
		DistroSystemContext --distro-path-auto
	}
	meshMembers="$( DistroSystemContext --index-provides awk -v rowHead="mvpn-mesh:$meshName:" -f "${BASH_SOURCE[0]%/*}/../sh-lib/MvpnMeshMembers.awk" | sort )"
	[ -n "$meshMembers" ] || { echo "$MDSC_CMD: ⛔ ERROR: no project is a member of the mesh $meshName" >&2 ; return 1 ; }

	while read -r memberProject memberHost ; do
		listFile="$MMDAPP/export/$memberProject/mvpn-mesh/$meshName.json"
		if [ ! -s "$listFile" ] ; then
			memberState="no built list"
		elif ! hostList="$( ShellTo.fn.sh --ssh-user mdci "$memberProject" --execute-command "cat /usr/local/etc/mvpn/mesh/$meshName.json" < /dev/null )" ; then
			memberState="unreachable"
		elif [ "$hostList" = "$( < "$listFile" )" ] ; then
			memberState="current"
		else
			memberState="behind"
		fi
		echo "$memberProject $memberHost: $memberState"
		[ "$memberState" = current ] || statusFailed=yes
	done <<< "$meshMembers"

	[ -z "$statusFailed" ] || return 1
}

case "$0" in
	*/sh-scripts/mvpn-mesh-status.fn.sh)
		MvpnMeshStatus "$@"
	;;
esac
