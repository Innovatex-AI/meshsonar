#!/bin/bash
# start.sh NAME DISPLAY SET : starts the made-up app in its own window. SET is iphone, ipad, phone or tablet.
# Needs WORK (a folder outside the repo) with bundle/ (the built app) and fonts/inter.conf + fonts/roboto.conf. See README.md.
set -u; : "${WORK:?set WORK}"
case $3 in
  iphone) V="ios 440 956 3 59,34 inter" ;;
  ipad)   V="ios 1032 1376 2 24,20 inter" ;;
  phone)  V="android 412 824 3 24,24 roboto" ;;
  tablet) V="android 1280 800 2 24,24 roboto" ;;
  *) echo "iphone, ipad, phone or tablet"; exit 1 ;;
esac
read -r LOOK W H SCALE SAFE FONT <<<"$V"
O=$WORK/app/$1; rm -rf "$O"; mkdir -p "$O"/home/{data,cfg,cache} "$O/shots"; : > "$O/cmd"
( Xvfb ":$2" -screen 0 $((W*SCALE))x$((H*SCALE))x24 & X=$!; sleep 1
  export FONTCONFIG_FILE=$WORK/fonts/$FONT.conf DISPLAY=:$2 GDK_SCALE=$SCALE MS_W=$W MS_H=$H MS_SAFE=$SAFE CRAWL_LOOK=$LOOK CRAWL_DARK=1 CRAWL_REPL=$O/cmd \
    LIBGL_ALWAYS_SOFTWARE=1 TZ=EST5EDT HOME=$O/home XDG_DATA_HOME=$O/home/data XDG_CONFIG_HOME=$O/home/cfg XDG_CACHE_HOME=$O/home/cache
  dbus-run-session -- bash -c 'echo -n x | gnome-keyring-daemon --unlock --components=secrets >/dev/null 2>&1; exec "$@"' _ "$WORK/bundle/meshsonar" > "$O/log.txt" 2>&1
  kill $X ) >/dev/null 2>&1 &
sleep 30; grep -c . "$O/log.txt"
