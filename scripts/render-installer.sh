#!/bin/sh
set -eu
digest=$1
team=$2
sed -e "s/@TAG@/$RELEASE_TAG/g" -e "s/@SHA256@/$digest/g" -e "s/@TEAM@/$team/g" \
    -e '/# Include install-app.sh/r scripts/install-app.sh' scripts/install.sh.in > "$3"
/bin/sh -n "$3"
