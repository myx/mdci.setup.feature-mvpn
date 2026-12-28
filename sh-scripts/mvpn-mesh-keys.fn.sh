#!/usr/bin/env bash
## Reads the public keys of a mesh member from its host into keys/mvpn-mesh/ of its project, for each mesh
## the project is a member of. The host half, mvpn-mesh-key, makes a key the host lacks. A key that differs
## from the file the project holds is refused, never written over it.
## Takes: <instance project path under source>

set -e
[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE

MvpnMeshKeys(){
	local MDSC_CMD="mvpn-mesh-keys"
	local instanceProject="${1:-}" meshPairs keyLine keyRest keyMesh keyKind keyFile keyHeld keyCount=0 keyMeshes="" keyFailed=""

	[ "$#" -eq 1 ] && [ -n "$instanceProject" ] || { echo "$MDSC_CMD: ⛔ ERROR: usage: mvpn-mesh-keys <instance project path under source>" >&2 ; return 1 ; }

	type DistroSystemContext > /dev/null 2>&1 || {
		. "${MDLT_ORIGIN:=$MMDAPP/.local}/myx/myx.distro-system/sh-lib/SystemContext.include"
		DistroSystemContext --distro-path-auto
	}
	# only words of these forms go into the script the host runs as root
	meshPairs="$( DistroSystemContext --index-provides awk -v projectName="$instanceProject" -f "${BASH_SOURCE[0]%/*}/../sh-lib/MvpnMeshPairs.awk" )"
	[ "$meshPairs" != external ] || { echo "$MDSC_CMD: ⛔ ERROR: $instanceProject is an external member: its key file is written by hand" >&2 ; return 1 ; }
	[ -n "$meshPairs" ] && [ -d "$MMDAPP/source/$instanceProject" ] || { echo "$MDSC_CMD: ⛔ ERROR: $instanceProject is a member of no mesh" >&2 ; return 1 ; }

	## a failed ssh prints no key line, and is caught by the count below
	while IFS= read -r keyLine ; do
		case "$keyLine" in
			(mvpn-mesh-key:*:pub:?*|mvpn-mesh-key:*:wg.pub:?*) ;;
			(*) continue ;;
		esac
		keyRest="${keyLine#mvpn-mesh-key:}"
		keyMesh="${keyRest%%:*}"
		keyRest="${keyRest#*:}"
		keyKind="${keyRest%%:*}"
		## the host is not trusted with a path: only a mesh asked for, one of two kinds and a base64 value pass
		if [[ $'\n'"$meshPairs" != *$'\n'"$keyMesh":* ]] || [[ "$keyKind" != pub && "$keyKind" != wg.pub ]] || [[ ! "${keyRest#*:}" =~ ^[A-Za-z0-9+/]+=*$ ]] ; then
			echo "$MDSC_CMD: ⛔ ERROR: $instanceProject: the host gave a line that is no key" >&2
			keyFailed=yes
			continue
		fi
		keyFile="$MMDAPP/source/$instanceProject/keys/mvpn-mesh/$keyMesh.$keyKind"
		## counted a mesh once: a line said twice stands for no second mesh
		if [ "$keyKind" = pub ] && [[ "$keyMeshes " != *" $keyMesh "* ]] ; then
			keyMeshes="$keyMeshes $keyMesh"
			keyCount=$(( keyCount + 1 ))
		fi
		if [ -f "$keyFile" ] ; then
			IFS= read -r keyHeld < "$keyFile" || :
			[ "$keyHeld" = "${keyRest#*:}" ] || { echo "$MDSC_CMD: ⛔ ERROR: $instanceProject: keys/mvpn-mesh/$keyMesh.$keyKind differs from the key of the host, and is left as it is" >&2 ; keyFailed=yes ; }
		else
			mkdir -p "$MMDAPP/source/$instanceProject/keys/mvpn-mesh"
			printf '%s\n' "${keyRest#*:}" > "$keyFile"
			echo "$MDSC_CMD: $instanceProject: written keys/mvpn-mesh/$keyMesh.$keyKind" >&2
		fi
	done < <( { echo "set --" $meshPairs ; cat "$( dirname "${BASH_SOURCE[0]}" )/../data/os-commands/mvpn-mesh-key" ; } | ShellTo.fn.sh --ssh-user root "$instanceProject" --execute-stdin )

	[ "$keyCount" -eq "$( awk 'END { print NR ; }' <<< "$meshPairs" )" ] || { echo "$MDSC_CMD: ⛔ ERROR: $instanceProject gave no key for some of its meshes" >&2 ; return 1 ; }
	[ -z "$keyFailed" ] || return 1
}

case "$0" in
	*/sh-scripts/mvpn-mesh-keys.fn.sh)
		MvpnMeshKeys "$@"
	;;
esac
