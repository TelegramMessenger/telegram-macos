#!/bin/zsh
set -e
blend=${1:?usage: rig.sh <utyan_bot6.blend>}
here=${0:A:h}
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
[[ -d $here/../agent-harness/App/Duck ]] || { print -u2 "tools/agent-harness is the Dictator submodule: run git submodule update --init --recursive -- tools/agent-harness"; exit 1 }
$blender -b $blend --python $here/rig.py -- $here/../agent-harness/App/Duck/duck.rig.xz
