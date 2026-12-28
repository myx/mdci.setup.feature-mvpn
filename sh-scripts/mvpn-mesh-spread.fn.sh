#!/usr/bin/env bash
## Brings every member of a mesh the list the last build made for it, and applies it there as mdci by
## mvpn-mesh apply. Members come from the declarations; an external member is not reached. A member that
## fails is named, the others are still served, and the command then fails.
## Takes: <mesh name>

set -e
[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE

MvpnMeshSpread(){
	local MDSC_CMD="mvpn-mesh-spread"
	local meshName="${1:-}" meshMembers memberProject memberHost listFile spreadFailed=""

	[ "$#" -eq 1 ] && [[ "$meshName" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "$MDSC_CMD: ⛔ ERROR: usage: mvpn-mesh-spread <mesh name>" >&2 ; return 1 ; }

	type DistroSystemContext > /dev/null 2>&1 || {
		. "${MDLT_ORIGIN:=$MMDAPP/.local}/myx/myx.distro-system/sh-lib/SystemContext.include"
		DistroSystemContext --distro-path-auto
	}
	meshMembers="$( DistroSystemContext --index-provides awk -v rowHead="mvpn-mesh:$meshName:" -f "${BASH_SOURCE[0]%/*}/../sh-lib/MvpnMeshMembers.awk" | sort )"
	[ -n "$meshMembers" ] || { echo "$MDSC_CMD: ⛔ ERROR: no project is a member of the mesh $meshName" >&2 ; return 1 ; }

	while read -r memberProject memberHost ; do
		listFile="$MMDAPP/export/$memberProject/mvpn-mesh/$meshName.json"
		if [ ! -s "$listFile" ] ; then
			echo "$MDSC_CMD: ⛔ ERROR: $memberProject $memberHost: no built list, build the workspace first" >&2
			spreadFailed=yes
		elif ! ShellTo.fn.sh --ssh-user mdci "$memberProject" --execute-command "sudo -n /usr/local/sbin/mvpn-mesh apply $meshName" < "$listFile" ; then
			echo "$MDSC_CMD: ⛔ ERROR: $memberProject $memberHost: not applied" >&2
			spreadFailed=yes
		fi
	done <<< "$meshMembers"

	[ -z "$spreadFailed" ] || return 1
}

case "$0" in
	*/sh-scripts/mvpn-mesh-spread.fn.sh)
		MvpnMeshSpread "$@"
	;;
esac
