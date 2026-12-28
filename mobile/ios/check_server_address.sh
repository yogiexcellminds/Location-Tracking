#!/bin/sh
# iOS refuses http addresses. Test builds (debug and profile) may use one; release builds may not.
set -e
case "$API_BASE_URL" in https://*) exit 0 ;; esac
if [ "$CONFIGURATION" = Release ]; then
  echo "error: Release builds need an https API_BASE_URL, not $API_BASE_URL"
  exit 1
fi
PLIST="$TARGET_BUILD_DIR/$INFOPLIST_PATH"
/usr/libexec/PlistBuddy -c "Delete :NSAppTransportSecurity" "$PLIST" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity:NSAllowsArbitraryLoads bool true" "$PLIST"
