#!/bin/bash
# usage: watch.sh <label> <device type regex...>   screenshots into /tmp/simshots
APP="$PWD/dd/Build/Products/Debug-watchsimulator/BearCreekGPSWatch.app"; BID=com.travisgafford.bearcreekgps.watchkitapp
OUT=/tmp/simshots; mkdir -p $OUT; L=$1; TYPE=$2
RT=$(xcrun simctl list runtimes -j | python3 -c "import json,sys;r=[x for x in json.load(sys.stdin)['runtimes'] if x['platform']=='watchOS' and x['isAvailable']];print(sorted(r,key=lambda x:[int(p) for p in x['version'].split('.')])[-1]['identifier'])")
U=$(xcrun simctl create "sim-$L" "$TYPE" "$RT") || exit 1
echo "$L $TYPE $RT $U"; xcrun simctl boot $U; xcrun simctl bootstatus $U -b | tail -2
xcrun simctl install $U "$APP"; xcrun simctl privacy $U grant location $BID; echo "privacy rc $?"
B='"wx":{"t":55,"rh":50,"p":990,"ws":10,"wd":180},"streamGPS":false'
K6='"course":"Kiowa","club":"lk","hole":6,"pin":[33.588591,-97.017633]'
shot() { # name lat,lon state [ENV=..]
  N=$1; LOC=$2; S=$3; shift 3
  xcrun simctl location $U set $LOC
  xcrun simctl terminate $U $BID 2>/dev/null
  env SIMCTL_CHILD_SIM_STATE="{$S,$B}" "$@" xcrun simctl launch --stdout=$OUT/$L-$N.txt --stderr=$OUT/$L-$N.err $U $BID
  sleep 9; xcrun simctl io $U screenshot $OUT/$L-$N.png; cat $OUT/$L-$N.txt
}
shot 00-warmup 33.587344,-97.017648 "$K6,\"pinSet\":true,\"shots\":3,\"cur\":6"
shot 01-round-150 33.587344,-97.017648 "$K6,\"pinSet\":true,\"shots\":3,\"cur\":6"
shot 02-round-tee 33.583785,-97.017423 "$K6,\"pinSet\":false,\"shots\":12,\"cur\":6"
shot 03-noround 33.587344,-97.017648 "$K6,\"pinSet\":false,\"shots\":-1,\"cur\":0"
shot 04-hazards-k6 33.587344,-97.017648 "$K6,\"pinSet\":true,\"shots\":3,\"cur\":6" SIMCTL_CHILD_SIM_PAGE=1
shot 05-hazards-k7 33.587845,-97.019978 '"course":"Kiowa","club":"lk","hole":7,"pin":[33.586189,-97.020031],"pinSet":true,"shots":1,"cur":7' SIMCTL_CHILD_SIM_PAGE=1
shot 06-scrolled 33.587344,-97.017648 "$K6,\"pinSet\":true,\"shots\":3,\"cur\":6" SIMCTL_CHILD_SIM_SCROLL=1
shot 07-dim 33.587344,-97.017648 "$K6,\"pinSet\":true,\"shots\":3,\"cur\":6" SIMCTL_CHILD_SIM_DIM=1
shot 08-longlabel 33.004758,-97.183128 '"course":"Whitworth","club":"tcc","hole":18,"pin":[33.001282,-97.184996],"pinSet":true,"shots":12,"cur":18'
check() { xcrun simctl terminate $U $BID 2>/dev/null; SIMCTL_CHILD_SIM_CHECK=1 xcrun simctl launch --stdout=$OUT/$L-$1.txt --stderr=$OUT/$L-$1.err $U $BID; sleep 25; echo "== $1"; cat $OUT/$L-$1.txt; }
check checks-new
if [ -n "$3" ]; then xcrun simctl install $U "$3"; check checks-old; fi
xcrun simctl shutdown $U
