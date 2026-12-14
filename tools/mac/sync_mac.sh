#!/bin/bash
# Copies the repository to the Mac mini (~/Github/GMAirPlay), without build output and Google's libraries.
set -e
cd "$(dirname "$0")/../../.."
tar --exclude=.git --exclude=out -cf - GMAirPlay | ssh macmini "cd ~/Github && rm -rf GMAirPlay/source/GMAirPlay_gml/objects GMAirPlay/source/GMAirPlay_gml/rooms && tar xf -" 2>&1 | grep -v "post-quantum\|store now\|server may need" || true
