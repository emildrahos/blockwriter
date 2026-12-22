#!/bin/sh
# Starts the helper inside the installed Blockwriter, so updating the app updates it too.
for app in "/Applications/Blockwriter.app" "$HOME/Applications/Blockwriter.app" \
           "$(/usr/bin/mdfind 'kMDItemCFBundleIdentifier == "com.emildrahos.blockwriter"' | /usr/bin/head -n 1)"; do
    helper="$app/Contents/Helpers/blockwriter-mcp"
    [ -x "$helper" ] && exec "$helper"
done
echo "Blockwriter (with Claude access) was not found. Put Blockwriter in the Applications folder." >&2
exit 1
