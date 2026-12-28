# mvpn-mesh-rows.jq - the rows mvpn-mesh reads from a mesh list: the mesh, each node with its
# tinc name as the last word, each client with the mesh address of its node. Empty is "-".
def dash: if . == "" then "-" else . end ;
.tinc as $nodes |
(.mesh | "mesh \(.name) \(.network4) \(.network6) \(.port) \(.mtu)"),
(.tinc | to_entries[] | "node \(.key) \(.value.ip) \(.value.ip6) \(.value.subnet|dash) \(.value.subnet6|dash) \(.value.key) \(.value.wgKey|dash) \(.value.wgPort|dash) \(.key | gsub("[.-]"; "_"))"),
(.clients | to_entries[] | "client \(.key) \(.value.ip) \(.value.ip6) \(.value.via) \(.value.key) \($nodes[.value.via].ip // "-")")
