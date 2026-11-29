#!/bin/sh
# Runs the unit tests on a simulator: the one whose UDID is in $LUN_SIM, or
# an iPhone 17. `./test.sh AddressTests` runs one class.
set -e
cd "$(dirname "$0")"

if [ -n "$LUN_SIM" ]; then
    destination="platform=iOS Simulator,id=$LUN_SIM"
else
    destination="platform=iOS Simulator,name=iPhone 17"
fi

exec xcodebuild test -project Search.xcodeproj -scheme Search \
    -destination "$destination" -derivedDataPath .build -jobs 4 \
    ${1:+"-only-testing:LunTests/$1"} CODE_SIGNING_ALLOWED=NO
