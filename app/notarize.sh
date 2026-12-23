#!/bin/sh
# Signs the app with your Developer ID and has Apple check it, so Macs open it without the block.
# Needs, once: an Apple Developer Program membership, a "Developer ID Application" certificate,
# and a saved login:  xcrun notarytool store-credentials refreshable
set -e
cd "$(dirname "$0")"
id=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
[ -n "$id" ] || { echo "No Developer ID Application certificate on this Mac."; exit 1; }
sh build.sh
cd ..
codesign --force --options runtime --timestamp --sign "$id" Refreshable.app
ditto -c -k --norsrc --keepParent Refreshable.app Refreshable.zip
xcrun notarytool submit Refreshable.zip --keychain-profile refreshable --wait
# Fails here if Apple did not accept it.
xcrun stapler staple Refreshable.app
ditto -c -k --norsrc --keepParent Refreshable.app Refreshable.zip
spctl --assess --type execute -v Refreshable.app
echo "Approved. Now run: python3 publish.py"
