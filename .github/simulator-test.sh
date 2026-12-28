#!/bin/bash
# Runs the watch app in a simulator against a local server, saving pictures to out/.
set -uo pipefail
mkdir -p out/live
export SERVER=http://localhost:8080
(cd server && DATA_DIR="$(mktemp -d)" node server.js) > out/server.log 2>&1 &
server=$!
curl -s --retry 10 --retry-connrefused "$SERVER" && echo

post() { curl -sS -X POST -H "Authorization: Bearer $1" "$SERVER/$2" "${@:3}"; }
ann=$(post "" register -d '{"name":"Ann"}'); bo=$(post "" register -d '{"name":"Bo"}')
ANN=$(jq -r .token <<< "$ann"); BO=$(jq -r .token <<< "$bo")
code=$(curl -sS -H "Authorization: Bearer $BO" "$SERVER/me" | jq -r .code)
post "$ANN" friends -d "{\"code\":\"$code\"}"; echo
# A message from Bo is waiting, so the app should play it when it opens.
say -o out/hello.aiff "Hello Ann, this is Bo" && afconvert -f m4af -d aac out/hello.aiff out/hello.m4a
post "$BO" "messages/$(jq -r .id <<< "$ann")" --data-binary @out/hello.m4a; echo

watch=$(xcrun simctl list devices available -j | jq -r '[.devices | to_entries[] | select(.key | contains("watchOS")) | .value[]] | last | .udid')
xcrun simctl list devices available | grep "$watch"
xcrun simctl bootstatus "$watch" -b
(i=100; while sleep 2; do i=$((i+1)); xcrun simctl io "$watch" screenshot "out/live/$i.png"; done) > /dev/null 2>&1 &
camera=$!

TEST_RUNNER_SERVER=$SERVER TEST_RUNNER_ANN=$ANN xcodebuild test \
  -project app/WristTalk.xcodeproj -scheme SimulatorTest -destination "id=$watch" \
  -resultBundlePath out/result.xcresult CODE_SIGNING_ALLOWED=NO > out/xcodebuild.log 2>&1
result=$?
kill $camera
grep -E "error:|Test Case|\*\* TEST" out/xcodebuild.log
xcrun xcresulttool export attachments --path out/result.xcresult --output-path out/shots

# Small copies in the log, so the pictures can be seen without downloading the artifact.
jq -r '.[].attachments[] | select(.exportedFileName | test("png$|jpe?g$|heic$")) | [.exportedFileName, .suggestedHumanReadableName] | @tsv' out/shots/manifest.json |
while IFS=$'\t' read -r file name; do
  sips -s format jpeg -s formatOptions 70 "out/shots/$file" --out out/small.jpg > /dev/null &&
    echo "PICTURE $name $(base64 -i out/small.jpg | tr -d '\n')"
done

echo "Waiting for Ann (should be empty, because the app played it):"
curl -sS -H "Authorization: Bearer $ANN" "$SERVER/messages"; echo
echo "Waiting for Bo (should be one, recorded by the app):"
sent=$(curl -sS -H "Authorization: Bearer $BO" "$SERVER/messages"); echo "$sent"
id=$(jq -r '.[0].id // empty' <<< "$sent")
if [ -n "$id" ]; then
  curl -sS -H "Authorization: Bearer $BO" "$SERVER/messages/$id" -o out/recorded.m4a
  afinfo out/recorded.m4a | grep -E "duration|format"
fi
kill $server
exit $result
