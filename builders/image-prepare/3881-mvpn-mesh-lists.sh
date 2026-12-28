#!/usr/bin/env bash
# ^^^ for syntax checking in the editor only

# Writes the mesh list of every member project into its export folder, from the mvpn-mesh rows of
# all projects. The runner sources this file inside an `if`, so every failure returns by itself.

# the list rows of one project stand together: its folder is cleared once, then written whole
DistroSystemContext --index-provides-merged awk -v sourceRoot="$MDSC_SOURCE" -f "$MDSC_SOURCE/myx/mdci-packages-myx/setup.feature-mvpn/sh-lib/MvpnMeshRead.awk" \
| while read -r meshProject meshName meshList ; do
	echo "mvpn-mesh-lists: $meshProject $meshName" >&2
	[ "$meshProject" = "${meshCleared:-}" ] || rm -rf -- "$EXPORT_PATH/$meshProject/mvpn-mesh" || return 1
	meshCleared="$meshProject"
	mkdir -p "$EXPORT_PATH/$meshProject/mvpn-mesh" || return 1
	printf '%s\n' "$meshList" > "$EXPORT_PATH/$meshProject/mvpn-mesh/$meshName.json" || return 1
done
meshStatus=( "${PIPESTATUS[@]}" )
[ "${meshStatus[0]}" = 0 ] && [ "${meshStatus[1]}" = 0 ] || return 1
