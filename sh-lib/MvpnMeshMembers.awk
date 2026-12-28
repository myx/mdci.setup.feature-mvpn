#!/usr/bin/awk -f
#
# Takes: -v rowHead=mvpn-mesh:<mesh>: and the provides index "<project> <value>".
# Gives: "<project> <host>" for each member of the mesh that is not external, in no set order.

index($2, rowHead) == 1 {
	split(substr($2, length(rowHead) + 1), rowPart, ":")
	if (rowPart[1] == "member") memberHost[$1] = rowPart[2]
	if (rowPart[1] == "external") isExternal[$1] = 1
}
END {
	for (projectName in memberHost) if (!(projectName in isExternal)) print projectName " " memberHost[projectName]
}
