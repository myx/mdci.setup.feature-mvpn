#!/usr/bin/awk -f
#
# Reads the mvpn-mesh declarations of a workspace and writes, for every mesh member, its list.
# Takes: -v sourceRoot= , and the merged provides index "<project> <declaring project> <value>",
# where a row with both names equal is the project's own.
# Gives: "<project> <mesh> <json>" rows. Writes nothing and exits 1 when anything is refused.
# With -v serverMesh=<mesh> it gives the server list of a portal for that mesh instead, as one JSON line.
# With -v loginMesh=<mesh> and -v loginExit=<host or nothing> it gives "<project> <host>" rows of the nodes a login is for,
# or with -v loginNamed=" <host>  <host> " of those hosts alone.
# Contract: MAGIC.md.

function meshFault(faultText) {
	print "⛔ ERROR: MvpnMeshRead: " faultText > "/dev/stderr"
	faultCount++
}

# an address as hex digits, 8 for IPv4 and 32 for IPv6, or nothing where it is no address
function addrHex(addrText,    partList, partCount, partNo, headCount, tailList, tailCount, gapAt, hexText) {
	if (addrText !~ /:/) {
		if (split(addrText, partList, ".") != 4) return ""
		for (partNo = 1 ; partNo <= 4 ; partNo++) {
			if (partList[partNo] !~ /^[0-9]+$/ || partList[partNo] + 0 > 255) return ""
			hexText = hexText sprintf("%02x", partList[partNo])
		}
		return hexText
	}
	addrText = tolower(addrText)
	gapAt = index(addrText, "::")
	headCount = split(gapAt ? substr(addrText, 1, gapAt - 1) : addrText, partList, ":")
	if (gapAt) {
		if (index(substr(addrText, gapAt + 1), "::")) return ""
		tailCount = split(substr(addrText, gapAt + 2), tailList, ":")
		if (headCount + tailCount > 7) return ""
		for (partNo = headCount + 1 ; partNo <= 8 - tailCount ; partNo++) partList[partNo] = "0"
		for (partNo = 1 ; partNo <= tailCount ; partNo++) partList[8 - tailCount + partNo] = tailList[partNo]
	} else if (headCount != 8) return ""
	for (partNo = 1 ; partNo <= 8 ; partNo++) {
		if (partList[partNo] == "" || length(partList[partNo]) > 4 || partList[partNo] ~ /[^0-9a-f]/) return ""
		hexText = hexText substr("000" partList[partNo], length(partList[partNo]))
	}
	return hexText
}

# 1 where <address>/<length> lies inside <network>/<length>; a bare address is its own full length
function insideNet(innerText, netText,    innerPart, netPart, innerHex, netHex, innerLen, netLen, fullCount, restBits) {
	split(innerText, innerPart, "/")
	split(netText, netPart, "/")
	innerHex = addrHex(innerPart[1])
	netHex = addrHex(netPart[1])
	if (innerHex == "" || length(innerHex) != length(netHex)) return 0
	innerLen = innerText ~ /\// ? innerPart[2] + 0 : length(innerHex) * 4
	netLen = netPart[2] + 0
	if (innerLen < netLen) return 0
	fullCount = int(netLen / 4)
	if (substr(innerHex, 1, fullCount) != substr(netHex, 1, fullCount)) return 0
	restBits = netLen % 4
	if (!restBits) return 1
	return int((index("0123456789abcdef", substr(innerHex, fullCount + 1, 1)) - 1) / 2 ^ (4 - restBits)) == int((index("0123456789abcdef", substr(netHex, fullCount + 1, 1)) - 1) / 2 ^ (4 - restBits))
}

# 1 where the value can stand in the row of this name
function rowReads(rowName, rowValue,    netPart) {
	if (rowName == "member" || rowName == "external" || rowName == "via") return rowValue ~ /^[A-Za-z0-9][A-Za-z0-9.-]*$/
	if (rowName == "name") return rowValue ~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/
	if (rowName == "keyword") return rowValue ~ /^[A-Za-z0-9][A-Za-z0-9:._-]*$/
	# an underscore stands for a space, which a Provides value cannot hold
	if (rowName == "country") return rowValue ~ /^[A-Za-z][A-Za-z_-]*$/
	if (rowName == "group") return rowValue ~ /^[A-Za-z0-9._-]+$/
	if (rowName == "role") return rowValue == "client" || rowValue == "node"
	if (rowName == "port" || rowName == "mtu") return rowValue ~ /^[1-9][0-9]*$/ && rowValue + 0 <= 65535
	if (rowName == "ip4") return rowValue !~ /:/ && addrHex(rowValue) != ""
	if (rowName == "ip6") return rowValue ~ /:/ && addrHex(rowValue) != ""
	if (split(rowValue, netPart, "/") != 2 || netPart[2] !~ /^[0-9]+$/ || addrHex(netPart[1]) == "") return 0
	if (rowName ~ /4$/) return netPart[1] !~ /:/ && netPart[2] + 0 <= 32
	return netPart[1] ~ /:/ && netPart[2] + 0 <= 128
}

# the first line of a key file of a member, or nothing
function keyText(projectName, fileName,    keyFile, keyLine) {
	keyFile = sourceRoot "/" projectName "/keys/mvpn-mesh/" fileName
	if ((getline keyLine < keyFile) <= 0) keyLine = ""
	close(keyFile)
	sub(/\r$/, "", keyLine)
	return keyLine ~ /^[A-Za-z0-9+\/=]+$/ ? keyLine : ""
}

BEGIN {
	split("0000 0001 0010 0011 0100 0101 0110 0111 1000 1001 1010 1011 1100 1101 1110 1111", nibbleList, " ")
	for (nibbleNo = 1 ; nibbleNo <= 16 ; nibbleNo++) hexBits[substr("0123456789abcdef", nibbleNo, 1)] = nibbleList[nibbleNo]
	protoCount = split("IKEV2 WIREGUARD AMNEZIAWG SSTP OPENVPN", protoList, " ")
	poolCount = split("IKE WIREGUARD AMNEZIAWG OPENVPN_UDP OPENVPN_TCP", poolList, " ")
}

$1 == $2 && index($3, "mvpn-mesh:") == 1 {
	declText = substr($3, length("mvpn-mesh:") + 1)
	meshName = substr(declText, 1, index(declText, ":") - 1)
	declText = substr(declText, length(meshName) + 2)
	rowName = substr(declText, 1, index(declText, ":") - 1)
	rowValue = substr(declText, length(rowName) + 2)
	# the mesh name names a tinc network and a WireGuard interface
	if (meshName !~ /^[a-z][a-z0-9-]*$/ || length(meshName) > 14) meshFault($1 ": no mesh name: " $3)
	else if (index(" network4 network6 port mtu ", " " rowName " ")) {
		if (!rowReads(rowName, rowValue)) meshFault($1 ": " rowName " is not readable: " rowValue)
		# a router runs a tinc network of its own on 655
		else if (rowName == "port" && rowValue + 0 == 655) meshFault($1 ": port 655 is taken by the tinc network of a router: take another")
		else if ((meshName, rowName) in factText) meshFault("more than one " rowName " of the mesh " meshName ": " factOwner[meshName, rowName] " and " $1)
		factText[meshName, rowName] = rowValue
		factOwner[meshName, rowName] = $1
	} else if (index(" member role group ip4 ip6 subnet4 subnet6 external via name keyword country ", " " rowName " ")) {
		memberKey = $1 " " meshName
		if (!(memberKey in memberSeen)) { memberSeen[memberKey] = 1 ; memberList[++memberCount] = memberKey ; }
		if (!rowReads(rowName, rowValue)) meshFault($1 ": " rowName " is not readable: " rowValue)
		else if ((memberKey, rowName) in memberRow) meshFault($1 ": more than one " rowName " row of the mesh " meshName)
		else memberRow[memberKey, rowName] = rowValue
	} else meshFault($1 ": unknown row: " $3)
	next
}

# the merged rows come dependencies first, so the value of the project itself stands last
index($3, "image-install:context-variable:MVPN_") == 1 && (defineAt = index($3, ":define:")) {
	contextValue[$1, substr($3, 37, defineAt - 37)] = substr($3, defineAt + 8)
}

END {
	for (memberNo = 1 ; memberNo <= memberCount ; memberNo++) {
		memberKey = memberList[memberNo]
		split(memberKey, keyPart, " ")
		projectName = keyPart[1]
		meshName = keyPart[2]
		if (!((meshName, "network4") in factText)) { meshFault(projectName ": no project declares the mesh " meshName) ; continue ; }
		lackText = ""
		for (nameNo = split("member role ip4 ip6", nameList, " ") ; nameNo ; nameNo--) if (!((memberKey, nameList[nameNo]) in memberRow)) lackText = nameList[nameNo] " " lackText
		for (nameNo = split("network6 port mtu", nameList, " ") ; nameNo ; nameNo--) if (!((meshName, nameList[nameNo]) in factText)) lackText = nameList[nameNo] " " lackText
		if (lackText != "") { meshFault(projectName ": no readable " lackText "row of the mesh " meshName) ; continue ; }

		hostName = memberRow[memberKey, "member"]
		roleName = memberRow[memberKey, "role"]
		groupName = (memberKey, "group") in memberRow ? memberRow[memberKey, "group"] : "default"
		isExternal = (memberKey, "external") in memberRow
		if (isExternal && memberRow[memberKey, "external"] != hostName) meshFault(projectName ": external and member name two hosts")
		if (roleName == "client") for (nameNo = split("name keyword country", nameList, " ") ; nameNo ; nameNo--) if ((memberKey, nameList[nameNo]) in memberRow) meshFault(projectName ": a client serves nobody, and has a " nameList[nameNo] " row")
		if ((meshName, hostName) in hostKey) meshFault("the member " hostName " of the mesh " meshName " is declared by " hostKey[meshName, hostName] " and " projectName)
		hostKey[meshName, hostName] = projectName
		memberGroup[memberKey] = groupName
		groupHosts[meshName " " groupName] = groupHosts[meshName " " groupName] " " hostName

		for (nameNo = split("ip4 ip6", nameList, " ") ; nameNo ; nameNo--) {
			addrText = memberRow[memberKey, nameList[nameNo]]
			netText = factText[meshName, nameList[nameNo] == "ip4" ? "network4" : "network6"]
			if (!insideNet(addrText, netText)) meshFault(projectName ": " addrText " is outside the mesh network " netText)
			hexText = addrHex(addrText)
			if ((meshName, hexText) in addrOwner) meshFault(addrText " is held by " addrOwner[meshName, hexText] " and " projectName)
			addrOwner[meshName, hexText] = projectName
		}
		# two subnets overlap where the network bits of one begin the bits of the other: netExact holds
		# each subnet by its bits, netUnder every shorter beginning of one, so nothing is compared twice
		for (familyNo = 4 ; familyNo <= 6 ; familyNo += 2) {
			if (!((memberKey, "subnet" familyNo) in memberRow)) continue
			netText = memberRow[memberKey, "subnet" familyNo]
			split(netText, netPart, "/")
			hexText = addrHex(netPart[1])
			bitText = ""
			for (nibbleNo = 1 ; nibbleNo <= length(hexText) ; nibbleNo++) bitText = bitText hexBits[substr(hexText, nibbleNo, 1)]
			bitText = substr(bitText, 1, netPart[2])
			netKey = meshName " " familyNo " "
			otherNet = (netKey bitText) in netUnder ? netUnder[netKey bitText] : ""
			for (cutLen = 0 ; cutLen <= length(bitText) ; cutLen++) if ((netKey substr(bitText, 1, cutLen)) in netExact) otherNet = netExact[netKey substr(bitText, 1, cutLen)]
			if (otherNet != "") meshFault("subnets overlap: " otherNet " and " netText " of " projectName)
			netExact[netKey bitText] = netText " of " projectName
			for (cutLen = 0 ; cutLen < length(bitText) ; cutLen++) netUnder[netKey substr(bitText, 1, cutLen)] = netText " of " projectName
		}

		nodeKey[memberKey] = keyText(projectName, meshName ".pub")
		if (nodeKey[memberKey] == "") meshFault(projectName ": no key file keys/mvpn-mesh/" meshName ".pub")

		protoText = ""
		if (!isExternal) for (nameNo = 1 ; nameNo <= protoCount ; nameNo++) {
			if (contextValue[projectName, protoList[nameNo]] != "yes") continue
			if (roleName == "client") meshFault(projectName ": a client serves nobody, and MVPN_" protoList[nameNo] " is yes")
			protoText = protoText (protoText == "" ? "" : ",") "\"" tolower(protoList[nameNo]) "\""
		}
		memberProto[memberKey] = protoText
		if (roleName != "node") continue

		for (nameNo = 1 ; nameNo <= poolCount ; nameNo++) {
			protoName = tolower(poolList[nameNo]) ; sub(/_.*/, "", protoName)
			if (protoName == "ike" ? protoText !~ /"ikev/ : !index(protoText, "\"" protoName "\"")) continue
			for (familyNo = 4 ; familyNo <= 6 ; familyNo += 2) {
				poolName = "POOL_IPV" familyNo "_" poolList[nameNo]
				if (!((projectName, poolName) in contextValue)) continue
				if (!((memberKey, "subnet" familyNo) in memberRow) || !insideNet(contextValue[projectName, poolName], memberRow[memberKey, "subnet" familyNo])) {
					meshFault(projectName ": the pool MVPN_" poolName " " contextValue[projectName, poolName] " is in no subnet" familyNo)
				}
			}
		}
		if (!isExternal && index(protoText, "\"wireguard\"")) {
			wgKey[memberKey] = keyText(projectName, meshName ".wg.pub")
			wireCount[meshName " " groupName]++
			wireLast[meshName " " groupName] = hostName
			wireHost[meshName " " groupName " " hostName] = 1
		}
	}

	# one list for each mesh and group: hosts in index order, so the same declarations give the same bytes;
	# every node of the group is known here, so a client’s node is chosen as its row is written
	for (listName in groupHosts) {
		split(listName, keyPart, " ")
		meshName = keyPart[1]
		groupName = substr(listName, length(meshName) + 2)
		hostCount = split(groupHosts[listName], hostList, " ")
		tincText = clientText = ""
		for (hostNo = 1 ; hostNo <= hostCount ; hostNo++) {
			memberKey = hostKey[meshName, hostList[hostNo]] " " meshName
			headText = "\"" hostList[hostNo] "\":{\"ip\":\"" memberRow[memberKey, "ip4"] "\",\"ip6\":\"" memberRow[memberKey, "ip6"] "\","
			if (memberRow[memberKey, "role"] == "client") {
				split(memberKey, keyPart, " ")
				projectName = keyPart[1]
				viaName = ""
				if ((memberKey, "via") in memberRow) {
					viaName = memberRow[memberKey, "via"]
					if (!((listName " " viaName) in wireHost)) { meshFault(projectName ": via " viaName " is no WireGuard node of group " groupName) ; continue ; }
				} else if (wireCount[listName] == 1) viaName = wireLast[listName]
				else {
					meshFault(projectName ": " (wireCount[listName] ? "name one node with mvpn-mesh:" meshName ":via:<host>" : "no node of group " groupName " serves WireGuard"))
					continue
				}
				viaProject = hostKey[meshName, viaName]
				if (wgKey[viaProject " " meshName] == "") meshFault(viaProject ": no key file keys/mvpn-mesh/" meshName ".wg.pub")
				clientText = clientText (clientText == "" ? "" : ",") headText "\"via\":\"" viaName "\",\"key\":\"" nodeKey[memberKey] "\"}"
				continue
			}
			tincText = tincText (tincText == "" ? "" : ",") headText "\"subnet\":\"" memberRow[memberKey, "subnet4"] "\",\"subnet6\":\"" memberRow[memberKey, "subnet6"] "\",\"key\":\"" nodeKey[memberKey] "\",\"wgKey\":\"" wgKey[memberKey] "\",\"wgPort\":\"" (wgKey[memberKey] == "" ? "" : contextValue[hostKey[meshName, hostList[hostNo]], "WIREGUARD_PORT"]) "\",\"protocols\":[" memberProto[memberKey] "]}"
		}
		listText[listName] = "{\"mesh\":{\"name\":\"" meshName "\",\"group\":\"" groupName "\",\"network4\":\"" factText[meshName, "network4"] "\",\"network6\":\"" factText[meshName, "network6"] "\",\"port\":\"" factText[meshName, "port"] "\",\"mtu\":\"" factText[meshName, "mtu"] "\"},\"tinc\":{" tincText "},\"clients\":{" clientText "}}"
	}
	if (faultCount) exit 1
	# a login is for the deployed nodes of one group that serve a protocol, or for the serving nodes that are named;
	# the exit node, of their group, may be external
	if (loginMesh != "") {
		for (memberNo = 1 ; memberNo <= memberCount ; memberNo++) {
			memberKey = memberList[memberNo]
			split(memberKey, keyPart, " ")
			if (keyPart[2] != loginMesh || memberRow[memberKey, "role"] != "node") continue
			hostGroup[memberRow[memberKey, "member"]] = memberGroup[memberKey]
			if (memberProto[memberKey] == "") continue
			loginKey[++loginCount] = memberKey
			servingHost[memberRow[memberKey, "member"]] = 1
			if (!(memberGroup[memberKey] in groupServes)) { groupServes[memberGroup[memberKey]] = 1 ; servingGroups++ ; loginGroup = memberGroup[memberKey] ; }
		}
		if (loginExit != "") {
			if (!(loginExit in hostGroup)) { meshFault("no node " loginExit " in the mesh " loginMesh) ; exit 1 ; }
			loginGroup = hostGroup[loginExit]
		} else if (loginNamed == "" && servingGroups > 1) { meshFault("the serving nodes of the mesh " loginMesh " are in several groups: name an exit node") ; exit 1 ; }
		for (namedNo = split(loginNamed, namedList, " ") ; namedNo ; namedNo--) {
			if (!(namedList[namedNo] in servingHost)) meshFault("no serving node " namedList[namedNo] " in the mesh " loginMesh)
			else if (loginExit != "" && hostGroup[namedList[namedNo]] != loginGroup) meshFault(namedList[namedNo] " is not in the group of the exit node " loginExit)
		}
		if (faultCount) exit 1
		for (loginNo = 1 ; loginNo <= loginCount ; loginNo++) {
			split(loginKey[loginNo], keyPart, " ")
			hostName = memberRow[loginKey[loginNo], "member"]
			if (loginNamed != "" ? index(loginNamed, " " hostName " ") : memberGroup[loginKey[loginNo]] == loginGroup) print keyPart[1] " " hostName
		}
		exit 0
	}
	# a server is a node with a protocol; an external one has no switch here, and its country row says it serves
	if (serverMesh != "") {
		if (!((serverMesh, "network4") in factText)) { print "⛔ ERROR: MvpnMeshRead: no project declares the mesh " serverMesh > "/dev/stderr" ; exit 1 ; }
		for (memberNo = 1 ; memberNo <= memberCount ; memberNo++) {
			memberKey = memberList[memberNo]
			split(memberKey, keyPart, " ")
			if (keyPart[2] != serverMesh || memberRow[memberKey, "role"] != "node") continue
			if (memberProto[memberKey] == "" && !(((memberKey, "external") in memberRow) && ((memberKey, "country") in memberRow))) continue
			hostName = memberRow[memberKey, "member"]
			countryName = memberRow[memberKey, "country"]
			gsub(/_/, " ", countryName)
			serverText = serverText (serverText == "" ? "" : ",") "{\"name\":\"" ((memberKey, "name") in memberRow ? memberRow[memberKey, "name"] : hostName) "\",\"host\":\"" hostName "\",\"keyword\":\"" memberRow[memberKey, "keyword"] "\",\"country\":\"" countryName "\"}"
		}
		print "{\"servers\":[" serverText "]}"
		exit 0
	}
	for (memberNo = 1 ; memberNo <= memberCount ; memberNo++) {
		memberKey = memberList[memberNo]
		if ((memberKey, "external") in memberRow) continue
		split(memberKey, keyPart, " ")
		print keyPart[1] " " keyPart[2] " " listText[keyPart[2] " " memberGroup[memberKey]]
	}
}
