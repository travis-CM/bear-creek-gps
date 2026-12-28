#!/bin/bash
APP="$PWD/dd/Build/Products/Debug-iphonesimulator/BearCreekGPS.app"; BID=com.travisgafford.bearcreekgps; OUT=/tmp/simshots; mkdir -p $OUT
RT=$(xcrun simctl list runtimes -j | python3 -c "import json,sys;r=[x for x in json.load(sys.stdin)['runtimes'] if x['platform']=='iOS' and x['isAvailable']];print(sorted(r,key=lambda x:[int(p) for p in x['version'].split('.')])[-1]['identifier'])")
for T in "iPhone 17" "iPhone 16"; do U=$(xcrun simctl create simphone "$T" "$RT") && break; done
echo "$T $RT $U"; echo $U > /tmp/phone.udid; xcrun simctl boot $U; xcrun simctl bootstatus $U -b | tail -2
xcrun simctl install $U "$APP"; xcrun simctl privacy $U grant location $BID; echo "privacy rc $?"
xcrun simctl location $U set 33.587344,-97.017648
go() { N=$1; W=$2; shift 2; xcrun simctl terminate $U $BID 2>/dev/null; env SIMCTL_CHILD_SIM_LOG=$OUT/phone-$N.txt "$@" $U $BID $ARGS; sleep $W; xcrun simctl io $U screenshot $OUT/phone-$N.png; cat $OUT/phone-$N.txt; }
go web 35 xcrun simctl launch
go preview 8 env SIMCTL_CHILD_SIM_PREVIEW=1 xcrun simctl launch
cp "$(xcrun simctl get_app_container $U $BID data)"/Documents/live-*.png $OUT/
ARGS="-gpsSource watch" go check-new 28 env SIMCTL_CHILD_SIM_CHECK=1 xcrun simctl launch
xcrun simctl install $U /tmp/old/BearCreekGPS.app
ARGS="-gpsSource watch" go check-old 28 env SIMCTL_CHILD_SIM_CHECK=1 xcrun simctl launch
xcrun simctl install $U "$APP"
