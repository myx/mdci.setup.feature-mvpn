#!/usr/bin/awk -f
#
# Takes: -v projectName= and the provides index "<project> <value>".
# Gives: "<mesh>:<role>" for each mesh of the project, or "external" for an external member.

$1 == projectName && index($2, "mvpn-mesh:") == 1 {
	split($2, rowPart, ":")
	if (rowPart[3] == "external") isExternal = 1
	if (rowPart[3] == "role" && rowPart[2] ~ /^[a-z][a-z0-9-]*$/ && (rowPart[4] == "node" || rowPart[4] == "client")) meshPair[rowPart[2] ":" rowPart[4]] = 1
}
END {
	if (isExternal) print "external"
	else for (pairText in meshPair) print pairText
}
