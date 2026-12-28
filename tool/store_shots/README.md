# Store pictures

Makes the App Store and Google Play pictures from the app's own code, on Linux, with made-up people, radios and repeaters.
No Mac, simulator or radio is needed. When to do it: at every app release that changes a screen, see `docs/keep-current.md` in meshsonar-infra.

| Set | Size | Where |
|---|---|---|
| iPhone 6.9 inch | 1320 x 2868, 7 pictures | `store/ios/iphone-6.9/` |
| iPad 13 inch | 2064 x 2752, 6 pictures | `store/ios/ipad-13/` |
| Android phone | 1236 x 2472, 7 pictures | `store/play/phone/` |
| Android tablet | 2560 x 1600, 5 pictures | `store/play/tablet-10/` |

The file names are the upload order.

## Steps

1. Check out the commit that is being released on a branch you never push, and put the made-up data on top:
   `git apply -3 tool/store_shots/made-up-data.patch`. **Never commit that patch into `lib/`.** When it no longer applies, fix it and save it here again.
2. `flutter build linux --debug -t integration_test/crawl_test.dart`, then copy `build/linux/x64/debug/bundle` to `$WORK/bundle`.
   Packages: GTK 3 headers, xvfb, dbus, gnome-keyring, libsecret, ImageMagick.
3. `$WORK/fonts/inter.conf` and `roboto.conf`: fontconfig files that make Inter (iPhone, iPad) or Roboto (Android) the default, plus Noto Color Emoji.
   Without them the text is boxes.
4. `./start.sh iphone 51 iphone`, then `./screens.sh iphone 51`. Same with `ipad`, `phone` and `tablet`. One app takes about 4 GB of memory: at most three at once.
5. Look at every screen. Then put the good ones in `$WORK/screens/<iphone|ipad|phone|tablet>/` under the names in `sets.json`.
6. `FONT=<Inter Display Bold .otf> node frame.js $WORK/screens $WORK/sets` adds the titles (Playwright). Save as JPEG:
   `convert in.png -sampling-factor 4:4:4 -quality 93 out.jpg`. Neither store takes a picture with transparency.

## Look for

- A real name. The app reads the live map, so a repeater's name can be real where the patch does not replace it. Seen so far:
  "Farthest" at the top of a drive report, and the last of the repeater maps. Scroll past them.
- "Not on this device" or any other text that only Linux shows.
- Roads drawn thick and white: the map was still loading. Wait and take it again.
- A name cut by a panel, a button or the edge. On Dec 28 2026 the iPad live picture showed one, and it was a fault in the app.
