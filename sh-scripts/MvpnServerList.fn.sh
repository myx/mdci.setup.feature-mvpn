#!/usr/bin/env bash
## Prints the server list a portal shows for a mesh, as one JSON line: {"servers":[{name,host,keyword,country}]}.
## It is built from the mvpn-mesh rows of the serving nodes. It reaches no host and writes no file.
## Takes: <mesh name>

set -e
[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE

MvpnServerList(){
	local MDSC_CMD="MvpnServerList"
	local meshName="${1:-}" serverList

	[ "$#" -eq 1 ] && [[ "$meshName" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "$MDSC_CMD: ⛔ ERROR: usage: MvpnServerList <mesh name>" >&2 ; return 1 ; }

	type DistroSystemContext > /dev/null 2>&1 || {
		. "${MDLT_ORIGIN:=$MMDAPP/.local}/myx/myx.distro-system/sh-lib/SystemContext.include"
		DistroSystemContext --distro-path-auto
	}
	serverList="$( DistroSystemContext --index-provides-merged awk -v sourceRoot="$MMDAPP/source" -v serverMesh="$meshName" -f "${BASH_SOURCE[0]%/*}/../sh-lib/MvpnMeshRead.awk" )"
	[ -n "$serverList" ] || { echo "$MDSC_CMD: ⛔ ERROR: no server list of the mesh $meshName" >&2 ; return 1 ; }
	printf '%s\n' "$serverList"
}

case "$0" in
	*/sh-scripts/MvpnServerList.fn.sh)
		MvpnServerList "$@"
	;;
esac
