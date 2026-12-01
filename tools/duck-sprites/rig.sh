#!/bin/zsh
set -e
blend=${1:?usage: rig.sh <utyan_bot6.blend>}
here=${0:A:h}
blender=${BLENDER:-/Applications/Blender.app/Contents/MacOS/Blender}
mkdir -p $here/../agent-harness/App/Duck
$blender -b $blend --python $here/rig.py -- $here/../agent-harness/App/Duck/duck.rig.xz
