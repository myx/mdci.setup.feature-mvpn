#!/usr/bin/env bash
#
# Every MVPN_ name a fragment reads is in a loud guard, has a default in
# project.inf, or is listed here as may-be-empty. A loud guard is a for list at a
# line start, [ -n "${NAME:-}" ] || { echo "ERROR, or a case over "${NAME:-}".

[ -z "${LC_ALL:-}" ] || { LANG="$LC_ALL" ; export LANG ; unset LC_ALL ; } ; LC_COLLATE=C ; export LC_COLLATE
set -eu

featureRoot="$( cd "$( dirname "$0" )/.." && pwd )"
ls "$featureRoot"/host/install/feature-mvpn.*.txt > /dev/null 2>&1 || { echo 'FAIL no fragment to check' ; exit 1 ; }
failCount=0

check() {
	if eval "$2" ; then
		echo "ok   $1"
	else
		echo "FAIL $1"
		failCount=$(( failCount + 1 ))
	fi
}

# a server key the instance project does not hold is kept from the host or made there
mayBeEmpty="MVPN_WIREGUARD_PKEY MVPN_AMNEZIAWG_PKEY"

guardedNames=" $( {
	sed -n 's/^for [A-Za-z]* in \(.*\) ; do$/\1/p' "$featureRoot"/host/install/feature-mvpn.*.txt | tr ' ' '\n' | sed 's/:.*$//'
	sed -n 's/^.*\[ -n "\${\(MVPN_[A-Z0-9_]*\):-}" \] || { echo "ERROR.*$/\1/p' "$featureRoot"/host/install/feature-mvpn.*.txt
	sed -n 's/^case "\${\(MVPN_[A-Z0-9_]*\):-}" in$/\1/p' "$featureRoot"/host/install/feature-mvpn.*.txt
} | tr '\n' ' ' )"
definedNames=" $( sed -n 's/^.*context-variable:\(MVPN_[A-Z0-9_]*\):define:.*$/\1/p' "$featureRoot/project.inf" | tr '\n' ' ' )"
readNames="$( grep -h -o 'MVPN_[A-Z0-9_]*' "$featureRoot"/host/install/feature-mvpn.*.txt | sort -u )"

check "the fragments read some names, and some are guarded and some defined" '[ -n "$readNames" ] && [ "$guardedNames" != " " ] && [ "$definedNames" != " " ]'
for inputName in $readNames ; do
	check "$inputName is guarded, defined or may be empty" 'case "$guardedNames$definedNames $mayBeEmpty " in (*" $inputName "*) true ;; (*) false ;; esac'
done
for inputName in $definedNames ; do
	check "$inputName, which has a default, is read by a fragment" 'case " $( echo $readNames ) " in (*" $inputName "*) true ;; (*) false ;; esac'
done

# whether a host is in a mesh is said by its mvpn-mesh rows alone
check "no file of the feature holds the old mesh switch" '! grep -r -q -w "MVPN_MESH" "$featureRoot/project.inf" "$featureRoot/host" "$featureRoot/data" "$featureRoot/sh-scripts" "$featureRoot/sh-lib" "$featureRoot/builders"'

echo "$failCount failed"
[ "$failCount" = 0 ]
