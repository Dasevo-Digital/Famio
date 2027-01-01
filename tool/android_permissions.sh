#!/usr/bin/env bash
# Checks what an Android package asks for:
#   android_permissions.sh <aapt2> <apk>
# A plugin brings its own permissions along without a word (#734: access to
# all photos and videos through the one that opens files). One that is not
# listed here stops the release: either Famio needs it, then it belongs here
# and into docs/datenschutz.md, or it is taken out in AndroidManifest.xml
# with tools:node="remove".
set -euo pipefail

ALLOWED="
ACCESS_BACKGROUND_LOCATION
ACCESS_COARSE_LOCATION
ACCESS_FINE_LOCATION
ACCESS_NETWORK_STATE
ACCESS_NOTIFICATION_POLICY
CALL_PHONE
CAMERA
FOREGROUND_SERVICE
FOREGROUND_SERVICE_LOCATION
FOREGROUND_SERVICE_REMOTE_MESSAGING
INTERNET
POST_NOTIFICATIONS
POST_PROMOTED_NOTIFICATIONS
READ_CALENDAR
RECEIVE_BOOT_COMPLETED
REQUEST_IGNORE_BATTERY_OPTIMIZATIONS
REQUEST_INSTALL_PACKAGES
SCHEDULE_EXACT_ALARM
SEND_SMS
USE_BIOMETRIC
USE_EXACT_ALARM
USE_FINGERPRINT
USE_FULL_SCREEN_INTENT
VIBRATE
WAKE_LOCK
"

found=$("$1" dump permissions "$2" | sed -n "s/^uses-permission[^:]*: name='\([^']*\)'.*/\1/p")
# No list at all is an error of this check, not a package without any.
[ -n "$found" ] || { echo "Keine Berechtigungen gelesen: $2" >&2; exit 2; }

unknown=0
while read -r name; do
  case "$name" in
    android.permission.*) [[ "$ALLOWED" == *$'\n'"${name#android.permission.}"$'\n'* ]] && continue ;;
    # Android's own guard for receivers, named after the app.
    *.DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION) continue ;;
  esac
  echo "Unerwartete Berechtigung: $name" >&2
  unknown=1
done <<< "$found"
exit $unknown
