# mvpn-mesh-block.awk - takes a conf and -v blockMark="# mvpn-mesh <mesh>". Prints the conf
# without the block of that mesh, and exits 1 where its begin line has no end line after it.
$0 == blockMark " begin" { openBlock = 1 ; }
!openBlock { print ; }
$0 == blockMark " end" { openBlock = 0 ; }
END { exit openBlock ; }
