#!/usr/bin/env bash
## Brings the server keys an mvpn instance holds on its host into its instance project: the package's mvpn-keys prints them there
## over the project's ssh target, and each becomes a file under secrets/ of the project, closed to others. It prints no key, and
## names the project.inf lines the project lacks. A key that differs from the file the project holds is refused, never written over it.
## Takes: <instance project path under source>

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -e

MvpnKeys(){
	local MDSC_CMD="mvpn-keys"
	local instanceProject="${1:-}" keyLine keyProtocol keyName keyFile keyHeld keyCount=0 keyFailed=""

	[ "$#" -eq 1 ] && [ -f "$MMDAPP/source/$instanceProject/project.inf" ] || { echo "$MDSC_CMD: ⛔ ERROR: usage: mvpn-keys <instance project path under source>" >&2 ; return 1 ; }

	## a failed ssh prints no key line, and is caught by the count below
	while IFS= read -r keyLine ; do
		case "$keyLine" in
			(mvpn-server-key:wireguard:?*) keyProtocol=wireguard ; keyName=MVPN_WIREGUARD_PKEY ;;
			(mvpn-server-key:amneziawg:?*) keyProtocol=amneziawg ; keyName=MVPN_AMNEZIAWG_PKEY ;;
			(*) continue ;;
		esac
		keyCount=$(( keyCount + 1 ))
		keyFile="$MMDAPP/source/$instanceProject/secrets/mvpn.${keyName#MVPN_}.txt"
		if [ -f "$keyFile" ] ; then
			IFS= read -r keyHeld < "$keyFile" || :
			if [ "$keyHeld" = "${keyLine#mvpn-server-key:*:}" ] ; then
				echo "$MDSC_CMD: $keyProtocol: the project already holds the key of the host" >&2
			else
				echo "$MDSC_CMD: ⛔ ERROR: $keyProtocol: the key of the host differs from secrets/mvpn.${keyName#MVPN_}.txt of the project, which is left as it is" >&2
				keyFailed=yes
			fi
		else
			mkdir -p "$MMDAPP/source/$instanceProject/secrets"
			( umask 077 && printf '%s\n' "${keyLine#mvpn-server-key:*:}" > "$keyFile" )
			echo "$MDSC_CMD: $keyProtocol: key written to secrets/mvpn.${keyName#MVPN_}.txt of the project" >&2
		fi
		grep -q -F "image-install:context-variable:$keyName:import:${instanceProject##*/}:secrets/mvpn.${keyName#MVPN_}.txt" "$MMDAPP/source/$instanceProject/project.inf" \
			|| echo "$MDSC_CMD: $keyProtocol: add to Provides of the project.inf: image-install:context-variable:$keyName:import:${instanceProject##*/}:secrets/mvpn.${keyName#MVPN_}.txt" >&2
	done < <( ShellTo.fn.sh --ssh-user root "$instanceProject" --execute-stdin < "$( dirname "${BASH_SOURCE[0]}" )/../data/os-commands/mvpn-keys" )

	[ "$keyCount" -gt 0 ] || { echo "$MDSC_CMD: ⛔ ERROR: $instanceProject gave no server key" >&2 ; return 1 ; }
	[ -z "$keyFailed" ] || return 1
}

case "$0" in
	*/sh-scripts/mvpn-keys.fn.sh)
		MvpnKeys "$@"
	;;
esac
