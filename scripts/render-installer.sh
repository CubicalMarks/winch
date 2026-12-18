#!/bin/sh
set -eu
digest=$1
team=$2
sed -e "s/@TAG@/$RELEASE_TAG/g" -e "s/@SHA256@/$digest/g" -e "s/@TEAM@/$team/g" \
    scripts/install.sh.in > "$3"
/bin/sh -n "$3"
