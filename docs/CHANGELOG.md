# Changelog

All notable changes to MeshSonar. Dates are local (US Eastern). This changelog was reconstructed from the commit
history (`.git/logs/HEAD`) and the source. Known gaps are tracked in [ROADMAP.md](ROADMAP.md).

## [1.0.41+181] — not released — Repeater stats push

- Repeater admin, "Stats push": set up what a repeater with MeshSonar firmware sends about itself (which figures, how often, neighbors, alerts, path) and send once now. The same nine commands are in the command line. Not run on a real repeater yet.
- Map: after the backup street map was used, the app checks once a minute and goes back to MeshSonar's own map by itself.

## [1.0.40+180] — 2027-01-02 — Contacts, nicknames and the Heard list

- Channels: tap a message or the name over it for Message, Add contact, Mention, Reply, Copy, Show on map, Message info and Block. A channel message carries only a name, so the app looks the person up among your contacts, the adverts your radio heard, the radio's own heard list and meshsonar.com. Several with that name: you pick. Nobody: it says so and writes "please send an advert" in the message box for you to send.
- The first direct message to somebody you added goes out behind your own advert, because their radio needs your key to read it. The chat says so.
- Contacts is two lists: Contacts, the list your radio keeps ("48 of 350 on your radio"), and Heard, everybody else your radio heard, with the new ones counted. Chips for favorites, people, repeaters, rooms and sensors; sort by last heard, name, distance or hops. The People and Nodes pages are gone.
- A nickname for anybody, repeaters too: it shows in chats, notifications, the map and the lists, with the real name under it in Contacts. Nicknames, notes and blocks are kept by a radio with MeshSonar Firmware that supports it, else on this phone. A nickname never goes on the air.
- Select several contacts to favorite, export or delete. Deleted contacts leave your radio after ten seconds; Undo until then. The radio is the master: a contact deleted there moves under "Only on this phone" here, and your messages stay.
- Clean up lists who was not heard for 30, 60 or 90 days before it deletes anybody, never a favorite. Who gets added: everyone, chosen kinds, or ask me. A notice shows when the radio's list is 90 % full.
- Blocked people are hidden in channels, direct messages, the chat list and search. Contacts, menu, Blocked shows and changes the list.
- Map: No reply is a lighter gray, so a road you drove without an answer can be seen on the dark map.
- Packets: the longest window is 30 days, which is how long the server keeps a packet. It offered 90. Links that ask for more open the 30 days.
- Adding or favoriting somebody no longer shows them as heard just now, and the keyboard goes away when you scroll Contacts or Heard. (The build on the test phone on January 2 was made before these two.)

## [1.0.39+179] — 2026-12-28 — CarPlay: your own area and Connect

- CarPlay, Map: "Repeaters near you" shows the repeaters within 150 km (93 miles) of the car, in every region. It used the list of the server's own region before, so away from there the nearest one could be hundreds of miles off. "My repeaters" finds yours in every region too, and Siri names the repeaters that heard a ping.
- CarPlay, Radio: Connect works after you disconnected the radio in the app, and tries at once in place of waiting for the next automatic try. When it does not connect, the car says why: Bluetooth is off, the pairing failed, no answer, or still looking.
- CarPlay, Drive here: the region follows the car while the phone stays in a pocket. When you chose another region in the app, the list says so; it said "Nothing left to drive nearby" before.
- The Reconnect button works after a disconnect on purpose too.
- Map, in every region: "Where this repeater was heard" and the repeaters of a tapped hexagon are read from the region they are in. Both were asked of meshsonar.com, which only knows Columbus there, so everywhere else they came back empty.
- The repeater list is read for the region you view and changes with it. It was always the one of Columbus.
- Leaderboard before a region is known: every region's, not that of Columbus.
- A drive's own map shows the repeaters of the region you are in. Outside the server's own region it had none.
- CarPlay, Map: just opened, it says "Loading" and asks again after 10 seconds. It could say "No repeaters nearby" for up to two minutes.
- Claim a repeater, one or several: the search finds the repeaters of every region, also without a location or a chosen region.

## [1.0.38+178] — 2026-12-28 — Ready for Google Play

- Android: MeshSonar no longer shows in Android Auto. Google Play refused the app because of it. Message notifications on the phone stay as they were, with Reply and Mark as read.
- Nodes and Observers: when the server still works out a new list, the page says how old the times on it are and brings the new list in by itself. It printed a raw server time before.
- Map, Neighbors too: zoomed far out, a region too small to see no longer puts its name over the ones around it.

## [1.0.37+177] — 2026-12-28 — New and quiet repeaters on the map

- Map, Layers: "New and quiet repeaters" shows the repeaters of your region first heard in the last 24 hours, 72 hours or 7 days in green, and the ones that went quiet in that time as red rings, each with its name and ID. The switch lists them all by name; a row opens the repeater's page. A chip on the map turns it off again.
- Map, Neighbors too: a region's name stands beside the numbered repeater groups, not on top of them.
- Map: no name stands under the phone's clock or camera any more.
- Every map with a panel over it (Live on a tablet, the legend, a repeater's card): a name is never half under the panel, and a repeater hidden by it leaves no name beside it.
- Map, zoomed far out: the whole screen shows the map. A wide tablet had blank strips at the edges, and other parts of the world were blank.
- Drive report: a height that no road could reach (a phone reported 0 ft inside a garage) is left out of the elevation chart and the climb.
- Drive: "ping not saved yet" shows only when the phone could not write a ping, not while it is being written.

## [1.0.36+176] — 2026-12-27 — The user guide in Help

- Settings, Help: "User guide" opens meshsonar.com/guide in the browser, and "Fix a problem" beside "Report a problem" opens its step by step page. Searching Settings for "guide" or "manual" finds Help.

## [1.0.35+175] — 2026-12-27 — The fonts of the PDF carry all their names

- Drive report as a PDF: its three fonts have their full names again, as the App Store asks. The App Store refused 174 for them. Nothing looks different.
- Every upload to Apple now runs Apple's own font check on the app first.

## [1.0.35+174] — 2026-12-27 — Names keep clear of the card on a tablet

- Map, on a tablet or a phone on its side: a region's or repeater's name no longer runs under the card at the bottom left.

## [1.0.34+173] — 2026-12-27 — Neighbors too: the names are back

- Map, Neighbors too: the names of the regions around yours are drawn again. 1.0.33 drew none on a phone: an empty box above the panel counted as if it covered the whole map.

## [1.0.33+172] — 2026-12-27 — Drives of the whole account on every device

- Drives: Your progress counts the week of the whole account, the same on every device, and one line opens the drives that are not stored on this one. A tablet showed its own single drive as if there were no others.
- An observer you own: My radios offers its position exactly, to about 0.6 mi or not at all, as soon as the server says how it shows now. 1.0.32 had the three choices but still showed the old on and off.
- A repeater you took down: it returns when its advert is heard. The app said when it is heard, but a packet that only names its short ID does not count.
- Map: Offline goes away by itself. After one slow answer the label stayed until the app was started again.
- Map, Neighbors too: a region's name stands whole on the map or not at all. Names at the edge were cut off.
- Sharing details name the real size of the area your phone shares: about 2.4 km (1.5 mi) across. They said about 5 km. What is sent did not change.
- When the server is slow, a page without a window or a filter says so in plain words. It asked to narrow a window that is not there.

## [1.0.32+171] — 2026-12-27 — Small faults found on the real devices

- Drive report: a repeater close by reads in feet or meters under Farthest and Distance. It read "0.0 mi".
- Drive report, a repeater's page: "Not kept with its checks" where the drive holds no reading of how well the repeater heard you. It read "No check answered" for one that had answered.
- Analytics, My repeaters' traffic: Longest silent first sorts by when each repeater was last heard. Repeaters of one status stood by name.
- My repeaters: the battery line has the same scale as on the website, at least 0.2 V, so a change of a few hundredths no longer looks like a drop.
- A quiet repeater: When it was heard and Traffic run to now. They ended at the last hour with a packet, so a repeater not heard today had no row for today.
- Tablets: every sheet ends above Android's taskbar. The last button of Manage, Take down, stood under it.
- Linking a device: the last step names the button the website shows, Add this phone.
- A T-Deck or a ThinkNode M9 with MeshSonar Firmware gets its own firmware updates and maps over Bluetooth.

## [1.0.31+170] — 2026-12-27 — Manage your repeater, see across region lines, refresh when you want

- Manage a repeater you claimed, from My radios or from the bar of its page: show it on the map where the repeater says it is, or hide its position.
- A repeater that is gone: Take down leaves maps, lists and search. It returns if it is heard again, or with Put back.
- See across region lines: with **Neighbors too** in the map's layers, the regions around yours are drawn with their borders, their names and all of their repeaters. It was called Everywhere, though inside a region it never showed more than the surroundings.
- Network, Analytics, **Across regions**: the links that join a region to its neighbors, the repeaters that carry them, and two regions side by side.
- Analytics, My repeaters' traffic: no second share of traffic. It was counted on another base than the one on the repeater's page (4.7% against 6.3%).
- Repeater pages: a neighbor or an observer in a bordering region shows that region's name, and opens there.
- Network, Analytics: Repeaters compared is described by what it shows. The line promised "what to fix first", which the page no longer does.
- Every page with live figures shows when it was updated, a refresh button, and how often it reads by itself: 1, 2, 5, 10, 15 or 30 minutes, or 1 hour. The choice is the same on all your devices and on the website. Nothing is read while the app is in the background or the page is covered.
- A repeater's "When it was heard": a day on which nobody in the region listened stays blank. It read "None", as if the repeater had been silent.

## [1.0.30+169] — 2026-12-27 — A new drive report, search across regions, phones by model

- Drive report, new from the ground up: answered pings, signal, distance, noise, speed and elevation as charts on one timeline, with the map colored by the one you pick.
- Every repeater you heard has its own map and page: lines to each hexagon where you heard it, colored by signal, and how well it heard you.
- Ping types side by side: floods, nearby checks and overheard packets.
- Routes: how far your floods got, which observers received them, and every route by repeater name.
- Customize picks the sections, the drives to compare with and the part of the drive to show.
- Share as a picture for texts, a full PDF or a spreadsheet. The start and end of the drive are hidden unless you turn that off, and privacy zones always are.
- Find a node in any region: a search inside one region, and the Nodes list, now also show matches in the other regions, each with its region's name.
- Phones on this account shows each phone's model, and you can unlink a phone or tablet from your account in Settings, Account.
- Claiming a repeater is more reliable: it waits its turn on the radio and tries a second time through all repeaters. Signed in to your repeater already? Claiming it needs no second login.
- Units, clock and stars changed on one device show on the others within a minute, whichever page is open. A new callsign follows when the app is opened.
- New device? The first pages now offer to link your account, so your radios come with you.
- Repeater page, map card and My repeaters: figures the server could not give in time are asked for again by themselves. They stayed empty until the page was opened again.
- My repeaters draws each repeater: its battery over time, packets passed on per day, the hours of the last week it was heard, neighbors with the strongest one, and its share of the region's traffic.
- A repeater that only outside maps hear says so. Its counts read "Not counted" instead of 0.

## [1.0.29+168] — 2026-12-26 — One account on all your devices, links that open in the right place, Android tablets

- Android: a Bluetooth connect that Android drops in the first moment is tried again by itself, up to three times. It showed "Couldn't connect" and wanted a second tap.
- Tablets: the "Android may drop your radio" line and its buttons stand above the taskbar. They lay under it.
- Chat: a message that fails stays in full above the text box. Its retry button made it taller and pushed it half under.
- Tablets: after a change of radio the open chat of the other radio closes. It stayed beside the new radio's list, and writing there said "This channel was deleted".
- Tablets and phones with a button bar: the last button of a sheet, such as "Ping again", no longer stands under the bar.
- Contacts: a repeater's neighbor count is the one of its own page. It also counted the ones not seen for 2 days.
- "What changed": a repeater that went quiet and is back says "Heard again" with the time. It said "Ended".
- My repeaters: neighbors not seen for 2 days read "2 more not seen in 2 days", as on the repeater's page.
- Map: a repeater's card says "Last ping heard" for the newest ping a driver got from it. "Last heard" stood beside a newer time on its own page.
- A repeater not heard for 2 days shows "None now" for its neighbors, and how many it had before.
- Map: a repeater's card shows its battery, packets passed on, share of the region and neighbors, the same figures as its page.
- Clocks: "Not set, over 1 year off" for clocks nobody set. It said "No clock seen".
- Drives: "1 ping" for one ping in the week's line.
- Repeater page: "All seen in the last 2 days" stands only when every neighbor has a time.
- Ping: a repeater that does not answer a wider search says that it answers only people who are logged in. It said what is true for a person's radio.
- Links open where they belong: in the browser on a Mac, in the app on a phone, and always on the thing they name. A link clicked in the phone's browser stays in that browser.
- Account: your radios, stars, muted repeaters, units and clock are the same on all your devices. Removing or claiming a radio on one shows on the others at once.

## [1.0.28+167] — 2026-12-26 — Repeater pages show facts

- A repeater's page opens with five facts: battery, last heard and by which observer, packets passed on in 24 hours, neighbors, and its share of the region's traffic. Below them:
  neighbors on the map, the hours it was heard, its traffic hour by hour, what it carries, and its share by day. The rest is one closed row each.
- My repeaters: each repeater shows battery, last heard, neighbors, packets passed on, share of the region and the last 7 days.
- The check-up, its verdicts and its advice are gone, and so are the grades on the map card, the node list and the repeater's page. Findings, "What changed", Clocks, Help and
  Method say counts, names and times.
- A value nobody knows says so. It is never shown as 0.

## [1.0.27+166] — 2026-12-26 — Messages written on the radio come into view

- Chat: with a chat open at its newest message, a message written on the radio itself landed half under the text box. It now comes into view like any other.
- QR scanner: "Paste a link instead" can be read over a bright camera picture.

## [1.0.26+165] — 2026-12-26 — Your quiet repeaters keep their name

- My repeaters: a repeater of yours that the network has not heard yet opens with its name and "No observer has heard this node yet." It opened as "Node f5" with "not in this region".
- A repeater's page, Battery without a reading: the owner reads "Read it in My repeaters, with Check all."; "Its owner can read it" stays for everybody else.
- Radios: "Radio settings" is as high as "Advert" beside it.
- Maps of paths: numbers on very short links no longer cover each other, and the repeaters of a picked path are named before the observers.

## [1.0.26+164] — 2026-12-26 — First start without internet

- The region list loads by itself once the phone is online: every 30 seconds while the app has none, and at once when "Choose a region" is opened. It was asked for only at
  launch and on coming back to the app, so a phone set up without signal showed an empty map until it was left and opened again.
- Live map: opened without internet, its repeaters, observers, latest packets and the region's status come once the phone is online. Only the feed came back.
- Map: a region first shown without internet (a drive through a dead spot, or picked offline) gets its repeaters and observers by itself once the connection is back. Only
  its coverage came back; the repeaters waited at least ten minutes, or for a tap on Retry. A failed list is now asked for again after 30 seconds, then 60, up to 30 minutes.
- Tools and Analyze: the summary line and "What changed" come once online, too.
- Feet from 1,000 up have their comma everywhere ("1,600 ft" on Minimum distance, heights in the Planner), as on the website.
- Settings, Radio: "Connect your radio to compare." has the same text size as the rows around it, and "62.5 kHz" stays on one line.
- Drive saved, on a phone that is not set up yet: "Uploads once this phone is set up." is shown in full. It was cut.

## [1.0.26+163] — 2026-12-26 — Map labels above the panel

- Map, an opened repeater, cell or ping: names and signals end above its panel. One at the lower edge was half covered by the panel's header.
- Map, a tapped cell: the folded panel shows its signal in full ("Good, +6.0 dB"); it was cut at "Good, average …". A predicted cell says "Predicted good"; its estimate in dB is on the card. With one reply the card leaves out the lowest to highest and how much it varies.
- Settings, Radio: the Region preset line has the same text size as the rows around it.

## [1.0.26+162] — 2026-12-26 — Planner: every answer in view

- **Coverage, Find sites and Line of sight** scroll to their answer after the press, as My spot does since 161. It started under the edge of the sheet.
- **Line of sight** on an empty plan has its own question, "Will two places connect?", as the main button; the main button there asked for coverage. With one spot placed,
  "Add a spot" and "Add from the network" are in view; a large picture pushed them below the edge.
  With the answer the map shows both ends; an end picked from the network was often off the map.
- Find sites: numbers have commas ("1,385 places checked"), and "Best 3 to build together" names the sites #1, #4 as their pins and the list do. It said Spot 1, Spot 4.
- Map, a tapped area seen from far away: the folded panel says "This area", how much is driven and the average signal. It read "Coverage sum…" and "Summary of …". Opened, its text keeps clear of the screen edge.
- **Trace path** scrolls to its answer too, and to the result when a saved trace is opened. "Add a hop" no longer offers the repeater the path already stands at, first in the
  list at 0 ft.
- Packet page: the note on a packet with no hops stands clear of the line above it.

## [1.0.26+161] — 2026-12-26 — Signals on the map's links, Planner answers in view, pages without a connection

- **Planner, My spot:** the answer scrolls into view. It came under the edge of the sheet, so picking a spot or a height seemed to do nothing.
- **Planner, Find sites** without a connection says so. It said "Find sites is not on this region's server yet".
- **Map, links of a tapped repeater, cell or ping:** the signals along the lines are placed together with the names. They lay under names and group numbers. A signal
  keeps off names, group numbers, repeaters and observers, and opening links takes no name off the map.
- The Propagation Lab without a connection, or without a place, looks like the other pages: a picture, the reason, one button.
- **Trace viewer map:** a line to a hop that several repeaters fit is dashed ("Likely"). It was solid ("Certain").
- **Packet page of a trace** that was heard before any repeater passed it on says so, without an empty "Trace hops", a button to a path that is not there and
  a key for lines nobody drew.
- Node list check says "Short IDs" throughout; two of its lines said "Hop codes".
- Full pages and notes say "Try again", as most of the app and the website do. Tight places on a map keep "Retry".

## [1.0.26+160] — 2026-12-26 — Coverage after a dead spot, signals written one way

- **Coverage comes back after a dead spot.** After three failed reads every map drew only the saved cells and asked for nothing more, so the colors stayed
  away until the app was restarted, and "Retry" beside "Couldn't load coverage" did nothing. Now the map asks as soon as the phone is back online, tries
  one small read every 20 seconds until then, and Retry works on every map. Offline it no longer repeats the same failing reads.
- **A packet with no repeater on its path** says so in one line, without an empty map note, "0 hops" and a button to a path that is not there. A direct
  packet drops each repeater as it passes, so its empty path says "no repeater left ahead", no longer "straight from the sender".
- The Live map without a connection says "Reconnecting…". The longer sentence was cut off after "Live needs a connec".
- Network explorer: the sheet behind the green check is as tall as its two lines, not half the page. (159 changed it only where a link opens it.)
- Packet lists and the packet page round a signal as the website does: 11.8 dB on both. The app said 11.75 dB for the same packet.
- **Trace viewer:** a hop that several repeaters fit is "one of 3 repeaters" on the map. It carried the name of the nearest one while the list below named all.
- "1 packet", "1 repeater", "1 cell" where the app wrote "1 packets", "1 repeaters", "1 cells" (Overview, Live map, records, leaderboard, My repeaters).
- Node list check: its days read "Nov 27", not "2026-11-27".

## [1.0.26+159] — 2026-12-26 — Channels by name, kept messages, trace maps

- **Chats, filter menu: Sort channels by name.** Public first, then A to Z; the phone remembers it. Off, the newest message comes first as before.
- The filter menu ticks what is on now. It never did. On Android its words start at the left, as in every other menu.
- **Deleting a channel can keep its messages**, as in the official app: "Delete channel, keep messages" takes it off the radio and leaves the chat readable. Joining
  it again continues the same chat. A removed contact's chat already stayed; a test now holds that.
- **Map, "Show all links on the map"** with the drive panel open: the links end above the panel. They ran on behind it.
- **A route that goes out and back over the same repeaters** (Trace, Trace viewer, Path inspector) names each repeater once, with its numbers together
  ("2, 10 · Name"), and no name covers another. These maps now draw a route the way every packet path is drawn.
- The folded panel of a tapped repeater shows more of its name beside "19 cells"; it was cut to "OH.DEL.…". Open, the panel gives the name in full.
- "New messages" in a chat stays on one line; its line of a third of the width broke it in two.

## [1.0.26+158] — 2026-12-26 — Path numbers, contact rules

- **Path numbers read clearly on every color:** white or near black, whichever is at least 4.5 to 1. A stop's number is in the text color inside its
  colored ring. The path numbers also come with the website's map definition, so 156 and 157 show them once the site has it; the ring numbers need this build.
- Contacts no longer says your radio saves everyone it hears after you switched that off in Radio settings. The offer stayed until the next connect.
- Contacts > Nodes says when a repeater's last advert came, as its own page does. It said "Not heard yet" for one your radio had heard while the phone was away.
- **Node list check** (Analytics > Findings) shows today's result. It always said "Out of date": the app took the oldest day for the newest, and drew the
  days backward.
- "Hops per packet" says "16+ hops" for its last bar, as the website does.
- **Trace viewer** names a hop in its list as on its map: "Likely OH.FRA.HAM.62" when one repeater here fits, "A or B" when several do. It said "Unclear which
  repeater" beside a map that named it, and drew that hop as certain.
- Repeaters heard on a drive's page and in its report: every bar has the same full length, so 14× and 4× compare truly.
- The button of the picked path stands clear of the row's faded edge, and the key no longer speaks of lines on a map that has none.
- **Map, a tapped repeater:** "Show all links on the map" folds the panel, so the links are in view; the panel stayed open over them. "Heard in N cells" is
  the number of measured cells at every zoom; it fell from 231 to 27 on zooming out. Signal labels no longer lie on each other. The panel's
  numbers have their thousands comma, and an open panel no longer says "tap to expand".

## [1.0.26+157] — 2026-12-26 — One count of pings, planner, drive page

- **A ping is one this phone sent, everywhere.** A drive with 12 pings said 30 in its ping list, in the report's temperature table and in the map's
  filter line, and CarPlay and Siri said it too: packets the radio only overheard were counted along. The numbers come from
  `AppState.txPingCount` and `lib/ui/drive/drive_counts.dart`; `AlertsRuntime.driveStatus` gives them to CarPlay and Siri.
- CarPlay's "Last ping" is the last ping, not the last packet heard.
- **A ping on a drive's map names the repeater that answered**, first, above the position and speed. It said "Heard 1 repeater" three times.
- A ping's row on the drive page says the repeater's name when one answered. It said "1 repeater".
- The color key of a saved drive stands under its map. It covered part of the drive.
- Ping timing gives its reasons in words, not codes like "discover_gap", and says why it counts more than the pings.
- Planner: "Saving…" goes when the plan is saved. Coverage goes to the spot you just added, and no longer offers a second button for the same spot.
- Live map: with one path of a packet picked, the whole path stands above the panel. The panel grew and covered the sender (seen on an iPhone).
- "Keep messages: Forever" says that every message stays. It said older ones are deleted.

## [1.0.26+156] — 2026-12-26 — Every path on its own, slow repeaters, words

### Paths

- **Every path a packet took can be seen alone or together with the others, each in its own color with its number on the line.** The old map drew all
  of them in one orange over each other. The same on a packet, a repeater (Paths through), a message (who relayed it, how it reached you) and a packet
  picked on the Live map (`lib/core/path_model.dart`, `lib/ui/map/still/paths_layer.dart`, `paths_view.dart`).
- "All paths" and one button per path stand over the map. A path alone shows its repeaters numbered in order, by name. A tap on a number or a dot on
  the map picks that path or says which repeater it is and which paths use it.
- Six paths have a color at once; the others are thin and gray until picked. Where two or three share a link they run side by side; from four on it is
  one gray line that says "8 paths". A dashed line is a likely route.
- Straight to the repeater the page is about is a path like the others: its number stands beside the repeater, and as the most used one it is first.
- A filled number is a path; a number in a ring is a stop on the one path shown. The row of path buttons fades where there is more of it.
- A line stops where a repeater's place is not known, and runs on thinly to each observer that heard the packet and shows its place.
- **Filter paths:** who heard it, number of hops, through which repeater, order. Facts under the map: most used, on most paths, longest, weakest.
- "Likely" is said once for a path, and short IDs that match several repeaters in one plain line, last in the list.
- The bundled map definition is the website's newest one (`symbols.path.multi`).

### Repeaters, sheets and settings

- **An answer that comes late still counts.** A repeater that needed more than about 10 seconds was asked up to three times for what it had
  already sent. The page takes the first answer now, whichever try it belongs to (`_tries` in `lib/radio/repeater_admin.dart`).
- A repeater that was slow once gets more time at the next request, so it is not sent a login to find a new path each time (`_slowest`).
- Manage regions shows the regions after the first answer. It asked for three, one of them never shown, and lost the regions when the last one failed.
- Adding, changing or removing a user no longer loads the list again first.
- Saving a position or the TX power takes half the time or less: it no longer reads values it does not need first (six and seven requests, now four and three).
- A password save whose answer got lost says to save again. It said to refresh, and a password cannot be read.
- A wait of more than five seconds shows under the title with its seconds and the try. A save on a slow link was a bare spinner for up to a minute.
- A region change whose answer got lost reads the list again and shows what the repeater has. The page kept the old state, although the change had worked.
- The same when a neighbor is removed. Remove all neighbors also stopped at the first lost answer; it goes on now.
- A new identity key whose answer got lost: the page keeps the keys and says to save again. The message left after five seconds, and with it the only hint to keep them.
- Version keeps the answer on its row. The message left after five seconds.
- **When your radio drops, the repeater page says so at once, with a button that opens Saved radios.** It went on saying "You are logged in as an admin"
  until the next request failed, and then had no way to reconnect. When the radio is back the page goes on where it was (`RepeaterAdminController.radioDown`).
- The contact page of a room no longer calls it a repeater, and its More settings no longer promises a duty cycle.
- Shorter sentences on Owner info, Position, Access control, More settings, the login and the reboot question.
- Manage regions and Default region scope say so when a repeater's firmware is too old for them. A region named "Unknown command" stood in the list.
- The pages of a room server call it a room, not a repeater, also when a login or a save fails.
- A list to pick from has the name of its setting, not "Setting", and a screen reader says it too.
- Command line: a pull closes the keyboard before the first command too. An empty page had nothing to scroll, so only a tap closed it.
- **A sheet follows the finger when its bar is pulled down**, also one that covers only half the screen. The bar of a half-height sheet did nothing,
  and a sheet pulled away by its text left the page behind it dimmed until the next tap (`lib/ui/design/app_surfaces.dart`).
- Settings, Radio: Saved radios no longer names an auto-connect radio after Auto-connect is switched off.

### Words, drives and the channel log

- **Every uploaded drive leads to Hide from maps, Show on maps and Delete from the server**, also one that is still on the phone. On that page a repeater
  without a name reads "Unknown repeater", not its 64-character key, and the phone's own delete says "Delete from this phone".
- **Ping log: "Pings" counts pings.** It added every packet heard on the way, so 15 pings read as 43 (`lib/ui/ping_log_screen.dart`). "Heard nothing" is
  readable in the dark look; it was dark blue on black.
- A drive's summary says "signal mostly weak"; "Good: ... mostly weak" sounded like a contradiction. A tapped ping without an answer says "Heard nothing".
- **Channel log: a reaction stands under the message it belongs to**, and a mention reads as a name, as on the website (`readableText`, `foldHeardReactions`
  in `lib/chat/reactions.dart`). Under All regions the region codes are in capitals.
- Chats, Contacts and Nodes: swiping a row closes the one that was open, and so does a tap beside it (`SlidableAutoCloseBehavior`).
- Planner: with no region and no location it offers "Choose a region" and shows the whole country. Its notes and the Signal page follow your units.
- Analytics: figures keep the name of the window they belong to while another window loads.
- Map: Layers has no Names switch on a map that cannot draw names; the legend names each thing once; a short panel title ("Ping at 01:57") is never cut.
- Filters says "4 of your 44 pings". The Pings row of a drive says "Check 30 s · flood 30 s · 50 ft apart".
- Radio settings: the antenna's "Height" label is no longer cut off. Drive data: a switch says in one line where its data goes.

## [1.0.26+155] — 2026-12-26 — Repeater page after a dropped radio, planner words, small fixes

- **A repeater's page works again after your radio drops and comes back.** It kept saying "Your radio is not connected." until the page was left
  and opened again, because it held on to the old link (`RepeaterAdminSession.radio`, `lib/ui/radios/admin_launcher.dart`).
- Why a login failed stays on the login page until the next try. It faded after seven seconds, after a wait of up to a minute.
- **A setting that could not be saved says so under the setting** until it is read or saved again. The reason faded and the typed value stayed, so it
  looked saved. Most of all when the radio dropped before the repeater answered. The same on Position, the passwords and Default region.
- A slow answer no longer makes a repeater's clock look behind: the time the answer took is taken off (`ClockCheck.waitSecs`).
- **More settings: a value stays with its own setting.** On firmware before 1.15 a refresh of Duty cycle added Airtime factor above it, and each value
  moved up one setting, so the check mark could have saved it to the wrong one. Position in adverts no longer vanishes when its firmware lacks it.
- **Paths through a repeater lists each path once.** The server counts a path once per ID size (2 or 3 bytes), so the same names stood there twice.
- Command line: a tap or a pull beside the text closes the keyboard. It hid the tabs, and with only a few lines nothing closed it.
- After a new identity key and a reboot the page goes back to the login and says to use the new contact; the old one no longer answers.
- The reboot question no longer says that you need to log in again: a repeater keeps its admins through a reboot.
- The map of the repeaters that relayed a sent message no longer explains numbers and lines it does not draw.
- Export backup: "Copy as text" says "Copied" on the button; a message at the bottom would have been hidden by the page.
- A path you set by hand said "Learned just now". The path page says "Updated" now, which is true for both.
- The switches on the backup sheets line up with the rows above them.
- The bundled map definition is the website's newest one (c79142f0): weak spots are red, not pink. The app does not draw that mark today.
- Planner: when the server can't work something out, the reason is said in plain words, and a failed coverage estimate shows it right above the button.
- Planner: changing the job on top starts at its question again, not halfway down.
- Region report: a failed load says one reason, not two.
- My radios: whether a radio's position shows is one switch, as on the website. "Default" was refused by the server.
- Planner: "On the network" is no longer cut off when you edit a spot.
- Map: an observer's pin no longer covers the number on a group. Groups are drawn over every single pin, as on the website, and a tap goes to the group.
- The observer card shows the pin that was tapped, not an old triangle.
- **Tall sheets on iPhone show the small bar at the top** that says they can be pulled down (Export and Import backup and others). It was drawn in its
  light color on dark pages, so nobody could see it, and those sheets have no Cancel (`_Grabber`, `lib/ui/design/app_surfaces.dart`).
- Map: the whole pin of an observer or a moving phone answers a tap. Only its point did, so a tap on the head opened the coverage under it.

## [1.0.26+154] — 2026-12-25 — Backups in MeshCore's file layout

- **Emoji reactions from every MeshCore app show as emoji.** Those of one app came in as text such as "r:eb83:02". They stand under the message they
  belong to now, or read "Reacted 😂" when that message is not on the phone (`lib/chat/reactions.dart`). Chats and alerts say the same.
- **Export backup makes a MeshCore config file**, the layout of the plain JSON file MeshCore's own app exports: name, radio settings, position,
  contact settings, channels and contacts. Not yet opened in that app, so the page does not promise it. The identity key goes in only when "Include the identity key" is on, with a warning. "Locked with a
  passphrase" is the encrypted file as before, and now holds the settings too (`lib/chat/meshcore_config_file.dart`, docs/DATA_MODEL.md).
- **Import backup opens both.** Choose a file or paste it; a locked one asks for its passphrase. It shows what is inside first, and changing this
  radio's settings or identity are two separate switches. The page shows the restored values without being opened again.
- A backup whose channels could not be read said "0 channels" and was saved. It fails now. Undo after a restore no longer puts back an older change.
- **Contacts map: every name stands beside its own pin.** Names were placed at the foot of the pins, so a name could look like the next pin's,
  and some were left out with room beside them. It uses the same names as the other repeater maps now.
- **The letter bars on Contacts follow a theme change.** They stayed white after a switch to Dark (and dark after a switch to Light) until the
  list was built again.
- **Message details names the repeaters** of a channel message, and offers Path on map, also when the radio gave only the number of hops but a
  copy with that path was heard. It said "2 repeaters" above the list that named them.
- The store build on a simulator or emulator no longer signs up on meshsonar.com by itself. Every run of ours left a test install there.
- The Android main-function run no longer calls a running drive ended when the first reading of the screen after waking comes back empty
  (`scripts/core_flows/android.py`).
- **A repeater's page, small faults**: the name is filled in at once; empty owner info says "None"; the preset list shows that it is loading; the
  reason for a wrong value stays under the field; minutes and hours in words; a new private key and seed are hidden until you tap the eye; menu
  words stand at the left; More settings names each setting once.

## [1.0.26+153] — 2026-12-25 — The same buttons on every map, repeater temperature near freezing

- **A repeater no longer shows 32 °F when its board cannot measure the cold.** Some boards answer 0 °C for anything below freezing. That
  answer is left out: the battery shows, the temperature does not, and it is not sent to the repeater's page.
- **Every map you can move has the main map's two buttons**, bottom right: Layers, and Show my location under it. New on neighbors, paths,
  My repeaters, contacts, the trace picker, a message's path, the position map and privacy zones. Coverage is off there until you switch it
  on, and one choice counts for all of them; the main map keeps its own (`lib/ui/map/page_map_controls.dart`, page id `maps`).
- The position map's globe is now Layers > Style. Plus and minus stay, above Layers.
- **Trace path on the map draws the repeater symbol** with the hop number on it (it drew plain circles), and names a repeater that has
  another one close by. Two contacts with the same name in the same place share one name.
- **A tap on the head of a pin opens it** on neighbors, My repeaters, contacts and the trace picker (`LookTapTarget`). Only its point answered.
- Trace path on the map fits a phone on its side.
- **A repeater's Command line empties when the command goes out**, so the next one can be typed while the first waits for its answer. It was
  lost before. A command that could not be sent comes back in the line.

## [1.0.26+152] — 2026-12-25 — Command line keyboard, map without internet

- **Check all reads the temperature too.** Each row in My repeaters says it ("3.90 V, 20 °F, up 5 days"), and it goes to the repeater's page with the battery.
- **A repeater's page shows its temperature history** next to the battery's, and says "No reading yet" when nobody has read it.
- **A repeater's Command line keeps the keyboard open** after a command, so the next one can be typed at once. It closed every time.
- **Repeater login in the dark look**: no black box behind the password while it logs in.
- An answer on the repeater page stays 5 seconds. A command still waiting when you leave says "No answer yet when you left the page."
- The key rows on the repeater page show a key on an iPhone. It was a lock.
- My repeaters: uptime is one short figure ("up 1 h", not "up 0 days 1h 0m 0s").
- **Map with no internet behind the Wi-Fi, or bars and no data**: the map says "No connection. Only places you have already seen are
  drawn." and asks for one tile every 20 s, so it clears by itself. It only knew the phone's own word, and stayed blank without saying why
  (`TileFetchGate.unreachable`, `MeshTileProvider.probe`).

## [1.0.26+151] — 2026-12-25 — Repeater pages like the official MeshCore app

- **The repeater page works like the official MeshCore app's.** Administer opens the login, then Status, Command line and Settings, with
  the same tools in the same order. Each setting has its own refresh and its own check mark.
- **New repeater tools**: owner info, advert intervals, access control with roles, a new identity key with a chosen prefix, regions you can add and
  delete, the default region, repeat mode, radio presets, neighbors on a full-page map with the signal of each link, remove all neighbors.
- **Guest login works without a password.** The app sent "hello", which only room servers know, so repeaters never answered.
- **A map that opens far out and moves in** no longer shows a state's name as tall as the screen while the right tiles load. A tile
  drawn more than 4 times its size is hidden (`packages/vector_map_tiles`, `hideOverstretchedTile`).
- **Estimated positions are drawn under the repeaters**, so they no longer cover the number on a group. The website does the same.

## [1.0.26+150] — 2026-12-25 — Start drive finds you, upright map symbols, commands in the Console

- **A map that turns with your drive keeps its symbols upright**: repeater pins, cluster counts, link labels, observers,
  estimated positions and plan spots. Pins lay on their side, and a tap on the head missed.
- **Phones on this account** says "Each phone has its own key." It also said that no account is needed.
- **Planner, My spot, in meters**: the answer names the height on the chip ("From 5 m"). It said 4.6 m under a chip of 5 m.
- **Map layers**: the line under This region and Everywhere says which of the two loads the whole country.
- **Delete my data** says when there was nothing to delete, in the same words for the phone and the server.
- **Start drive brings the map to you** and follows, wherever the map was looking. It stayed on the last place you had
  looked at, and you drove off the map.
- **Drive report**: the top speed is never below the average speed (it said 50 km/h average, 47 km/h top).
- **Radio settings, Firmware** on a MeshSonar radio opens the radio's own Firmware page. It opened the MeshCore flasher,
  which would have replaced our firmware.
- **Switches** on the MeshSonar radio pages, in the first setup, the MeshTrack bar and Land cover are orange on an iPhone, as
  everywhere else. They were green.
- **Console of your own radio**: suggestions while you type, the values of a command, and the whole MeshCore list with a search, as on a
  repeater's Commands tab. A tap fills the line and never sends it.
- **Propagation Lab without a location** has a button to choose a region. It only had Try again, which could not help, or showed the
  weather in the middle of the whole network as "your region".
- **A neighbor known from a repeater's report or a drive**, not from packets, no longer says "Packets 0".

## [1.0.26+149] — 2026-12-25 — Repeater maps on every repeater page, no login

- **Repeater maps where you look for them** (`lib/ui/repeaters/network_maps.dart`): a repeater opened from Contacts shows the map of
  its neighbors and the map of the paths through it, with no login. Administer has both before any Pull. On its network page they
  come first. In build 148 they were only on the network page. With no data yet: the repeater on a map and one sentence.
- **A guest login without a reply** no longer blames a password, and "Try again" and "Try with flood" stay a guest login.
  They sent an empty password login instead.


## [1.0.26+148] — 2026-12-25 — The repeater section rebuilt, fixes from tests on real radios

- **Maps for repeaters** (`lib/ui/repeaters/`): a repeater's page shows its neighbors on a map, each line in the color of its signal, and the paths that go through it, with one path at a time on a tap. Paths of another repeater with the same short ID are no longer counted. Neighbors and Reach were the same links twice and are one list. Set a repeater's place on a map (pin, typed coordinates, satellite). My repeaters shows yours on one map.
- **A repeater that does not answer**: the app finds a new path by itself and tries up to three times. Before, a repeater whose own path back had gone stale stayed silent until you logged in again. The page says which try is running and Cancel stops it.
- **Commands** in place of Command line on a repeater's page: suggestions while you type, the values of a command, and the whole MeshCore command list with a search. Neighbors come back by name.
- **Commands to a repeater are never in Chats**, nor in its badge, search or alerts. Old ones show under Commands on the repeater's page; nothing is deleted.
- **A room server's page speaks of a room**: "Room password" lets someone read and post, as in MeshCore. The sheet said "Guest
  password" and "read this repeater". Questions on that page no longer call a room a repeater.
- **Neighbors of a repeater** are on a map; a tap opens one's page or removes it from the list.
- **iPad**: VoiceOver has the tabs on Tools and Settings too. The page inside them hid the rail from it.
- **Largest text sizes**: a planner row keeps the repeater's name whole and puts the verdict under it; a radio setting's
  value goes under its title ("Li-ion / LiPo" was cut); Nodes, a node's page and What's here show whole names, broken after
  a dot, with the Short ID or distance under them; the figures on My repeaters stand under each other; map names on Trace path fit; long field names (import a plan, paste a public key) wrap.
  The packet buttons, the choice rows and the drive bar under Layers and Legend no longer cut their words.
- **A restart from the app comes back by itself**: after Restart on a MeshSonar radio's page the app connects again, also
  with Auto-connect off. It stayed disconnected while the page still said Bluetooth.
- **The antenna question is asked once per radio.** Closed without an answer, it came back after every reconnect.
- **Largest text, Settings and Claim a repeater**: Upload's three choices and the search field's words stay inside their boxes.
- **Planner, antenna mount**: a picked chip keeps its icon. The checkmark was drawn over it.
- **Errors say what happened.** My radios, phones, observers, privacy zones and Packets showed the network library's own
  text ("network error: Failed host lookup…", "server sent an unreadable answer").
- **Overview**: "Repeaters, 14 days", as the website has it. It said "Repeaters known", and Nodes lists more of them.
- **iPad**: node, observer, packet, Packet decoder and Status pages keep a readable width, like the other pages.
- A channel has the same symbol on its info page as in Chats. The Contacts map says once how many contacts share a position.
- Help calls the setup page by its own name, Set up. "Nodes heard in 24 h" fits on one line on an observer's page.

## [1.0.26+147] — 2026-12-25 — Every screen, setting and word looked at one by one

- **A MeshSonar radio's settings over Bluetooth**: sharing, screen and sounds, PIN, owner link, overview and update check no longer need Wi-Fi or a pairing (radio firmware 2.4.6 or newer; an older one keeps the Wi-Fi way). Any other MeshCore companion is not asked anything new. docs/PROTOCOL.md section 17.1.
- **The MeshSonar radio page carries on after a drop**: it kept asking the old Bluetooth link until you left the page. Right after a connect it waits for the radio instead of saying "Not on Wi-Fi".
- **Drive report**: one 5% step of the iPhone's battery is no longer called a 5% drop; "1 cell", "1 repeater".
- **A chat keeps its name** when its contact is removed. It turned into part of a key.
- **Large text**: button words stay centered when they wrap, the Now / New frequency table is a list, and short fields that sat side by side stack.
- **Found on a real iPhone, iPad, V4 and a standard MeshCore 1.19.0 radio, over Bluetooth**:
  - A radio picked by hand comes back itself after a drop. The app went for the starred radio.
  - A board without a battery meter says "No meter on this board". It said "0.00 V, about 0%" and warned of a low battery.
  - Connect asks the radio once more when it has just started and is still busy.
  - A saved radio with a weak signal says "Weak signal, move closer", not "In range".
  - A name that begins with a flag or another combined character shows it whole in its avatar.
  - Auto-connect's text says that it also acts when the link drops.
- **iPad**: sheets, menus and pages of forms, lists and text keep a readable width. They stretched across the whole screen.
- **Alerts** name a contact or channel link. A channel link in an alert showed the channel's key on the locked screen.
- **MeshCore's own words.** The app says advert, zero-hop advert, flood advert and path, as MeshCore's app and firmware do. It said announce and route. (Packet kinds Flood and Direct keep the name Route: that is MeshCore's own field.)
- **Repeater settings** say what MeshCore's documentation says they do: TX delays, RX delay base, interference threshold (dB above the noise floor), CAD, loop detection, the three flood hop limits. Direct message acks are "1 ack" or "2 acks", not 0 or 1. The duty cycle is on the page once: the airtime factor, its old name, shows only on firmware before 1.15. The warning above 10% is gone, it is a European limit.
- **Repeater position**: "Use my phone's location" sets latitude and longitude in one go when you stand at it.
- **One signal scale**: the map legend and the layer keys use the words of the coverage map (Excellent, Good, Fair, Weak, Edge). They also said Strong and Middling. The legend has one name, Map legend; it was also Map guide.
- **Drive**: "0 heard" and "Heard nothing" in place of "No echo". A packet that was only overheard says "Heard from", not "Repeaters that answered". An unknown repeater's 64-character key is under Public key, not under Short ID.
- **A node's actions**: what you do with the node first (Ping or Trace path, its page, Administer), the planner's last. "Ping" that opened Trace path is called Trace path, and the second button for the same page is gone.
- **The map comes back to your region**: Show my location and Start drive go back to the region you are in when you had picked another one. The map showed your streets without your repeaters.
- **Contacts map**: a tap on a repeater opens it. It asked with a list of one.
- **Radio, automatic contacts**: "Max hops" on the row and in the sheet, "Types still added" for what the switch leaves on.
- **The same words as the website**: noise floor (it also said background noise), Common paths, and Short ID always written that way.
- **Trace path, Telemetry and Discover** offer the contacts this phone saved last time at once. They waited about 5 seconds for the radio's list. "Just now" on these pages moves on by itself.
- **Trace path** asks a second time by itself when nobody answers. One lost packet used to end it.
- **Chats**: a contact or channel link reads "Contact: Ann" or "Channel: Hikers" in the message, the chat list and to a screen reader. It was the raw meshcore:// text.
- **Contacts search** no longer says "Nothing new nearby right now" when the new nodes only do not match the search.
- **Findings** name their repeaters where the name is known.
- **A repeater's admin page** opens with "Administer" from its contact page too. It was called Dashboard there.
- **Login page**: a new repeater has no guest password. The page said "hello", which is a room's.
- **My repeaters** says "heard 98% of the last 7 days", not "98% up over 7 days".
- **Ping** counts the seconds and no longer promises "up to 45 s", then gives up after 8.
- **Less to read**: subtitles that repeat their title, "Off by default" next to a switch that is off, the second "free and open source" and, in a release, the second simulator are gone. iPhone-only hints no longer show on Android.

## [1.0.26+146] — 2026-12-25 — Alerts for messages already read on the radio

- **Message alerts on a locked phone**: a message that arrives in a chat left open on the radio's own screen counts as read there at once. The phone then showed no alert, or took it away within seconds. It now alerts, and the alert stays until you open the app. A message read on the radio later still clears its alert.
- **Drives in a privacy zone**: the first upload of a drive now says how many pings the zone kept on the phone. It said none, which looked like lost pings. A drive that is entirely inside a zone is no longer announced to the server when its only pings are repeater checks nobody answered.

## [1.0.26+145] — 2026-12-25 — What the tests on a real iPhone and a V4 found

- **GPS while standing still**: a phone that lies still is no longer called "GPS lost". iOS sends no new positions then. A moving phone without GPS still says so after 8 seconds.
- **Repeater login**: the keyboard no longer covers Log in.
- **Repeater admin**: the last try of every read goes by flood and learns a new route, so a stale route no longer ends in "No answer". Telemetry asks twice. A command that was sent and got no reply says "No answer", not "Not sent". The header shows the short firmware version.
- **Check all** in My repeaters: a late answer counts, and the name and number shown belong together.
- **Chat**: the newest message stays in view when the keyboard opens. The button to the newest message shows only when there is something below. A message sent on a MeshSonar radio shows how many repeaters heard it. Pings on a wardrive channel have day lines.
- **Map**: choosing another region moves the map there. An open map gets a fresh position by itself. Repeater names are shown whole.
- **Trace**: choosing a hop has a search and lists the nearest first.
- **My radios** is one page. A repeater's page has one admin button. Settings has one search.
- **Messages that cover things**: "Uploaded" no longer lies over the headline of a drive report.
- **Plain words**: "Temperature inside the radio" for a chip's heat; auto-connect texts follow the switch; the leaderboard no longer says you are not on it; My repeaters says that observers heard it; 0 relays are left out; the drive panel and the report count pings the same way.
- **Planner, Radio and trees**: the US / Canada or EU / UK radio is left out when the region already uses it. It was listed twice and the second could not be picked.
- **Planner maps** no longer have the "…" button of the Map tab. It said "What's here" but dropped a spot in the middle of the map, or did nothing. "Add a spot" and "Use the middle of the map" do that in words.
- **Repeater admin, Duty cycle** reads "50%", not "50.0% %", and can be changed. Save was refused until you removed the decimals the page itself had filled in.
- **Repeater admin, Test a password** asks for one when the field is empty. It closed without a word.
- **Find a free ID**: Check with an empty box asks for an ID. It did nothing. **Trace viewer**: a wrong trace ID is called a trace ID, as the box is, not a packet hash.
- **Where to drive**: a place has one distance. The list said 168 m, its sheet 170 m. **Findings**: "Started 2 h ago" in place of "Since 2 h ago".
- **Live**: a region heard only through outside feeds no longer says "0 observers online", and the line fits. **Region report, radio log, radio file transfer**: a failure is said in plain words; the raw error goes to the diagnostic log.
- **Repeater admin, Sync clock** on a clock that is already right says so. It offered to restart the repeater. When the clock is ahead, the question says by how much.
- **Repeater admin, Radio**: "Fill in the region preset" shows only when the values differ from it.
- **Repeater admin, Loop detection**: Off, Minimal, Moderate and Strict start with a capital, like every other choice.

## [1.0.26+144] — 2026-12-25 — A Pull button for every part of a repeater, and remove a radio or repeater

- **A repeater's Dashboard and a room's Administer page open at once.** They first read the whole contact list from the radio, which takes seconds over Bluetooth, and nothing on screen said so. They now use the contacts the phone keeps and ask the radio only for that one.
- **Ping log**: when a ping could be from two repeaters, both names fit in the row. They ran past the edge.
- **Import a plan**: "Continue" shows once there is text to continue with. With an empty box it did nothing.
- **Repeater admin, laid out again.** Three tabs, as in the official MeshCore app: Status, Settings and Command line. Every section has its own Pull button and says when it was pulled. Nothing is read until you tap one. Tap several and they run one after another.
- **Settings are in small sections** (Name, Radio, Position, Announce intervals, Repeating, Firmware), so one Pull is two or three requests. The rarely needed ones are under Advanced, each with its own Pull.
- **Changing a repeater setting is one step:** type it, tap Save, done when the repeater confirms it. Only a change that can cut the repeater off, or has a warning, asks first, once. No more words to type.
- **A guest on a repeater** can read its name, firmware and owner note.
- Repeater admin: the route (find, set, reset) is in the page's menu. The four figures shown twice, the closed setting groups and the second Reboot button are gone.
- **Remove a radio or repeater.** Every radio on My radios has a Remove button on its card, and every repeater on My repeaters has one at the end of its row (a swipe to the left does the same). A starred repeater goes at once, with Undo. A claimed one asks first: the claim ends and it leaves both lists. Its data stays. Before this it was called "Give up", inside Manage, and My repeaters had nothing.
- A removed repeater no longer sends alerts, also when it was the last one on the list.

## [1.0.26+143] — 2026-12-25 — What pressing every control on the iPhone found

- **Map layers**: a layer with nothing to show here (Repeaters, Measured coverage, Observers) can be switched on again. Once off, its switch was dead until the map had something to draw.
- **Privacy zones**: "Move to where I am" says that the zone moved. Nothing was to be seen when you were near its middle.
- **My spot** in the planner: a tap on a repeater on the map opens its row in the list and brings it into view. The row opened out of sight.
- **My reports** on a phone that is not set up has the button that sets it up. "Try again" could only fail there.
- **Repeater check-up**: "Not known yet" where the answer is not known, as on the website. It said "Not heard yet", also when the whole region sent no data.
- **Channels are read in full when a radio connects.** Two parts of the app could store the same channel at the same moment. The second store failed, and with it the rest of that connect: the other channels were left out and the messages waiting on the radio were not taken until the next connect. A read that fails is now tried again, and the messages come either way.
- **Network pages stay on the full data after a server restart.** One bad answer during a restart made the app use the older, thinner reads for 30 minutes, and a packet then said "Nobody on this server heard this packet" although it was on record. A server that has answered properly is now always asked again; the wait for any other server is 2 minutes.
- **Reload on an Analytics page** no longer adds a step to Back. After a reload, Back first showed the same page again.
- **Analytics › Overview** has one "Other" row for the kinds of packets without a name. With "30 days" there could be two, and the page could stop drawing right. The network search has the same fix for two repeaters with one name.

## [1.0.26+142] — 2026-12-24 — Real ages on every list, and names instead of IDs

- **Observer and node lists say their real age.** The server hands out a stored list of up to 15 minutes old while it makes a new one. The app said "Updated just now" over it. It now shows the real age and fetches the new list once, 4 seconds later.
- **Coming back to a page that is over 5 minutes old loads it again**: nodes, observers, analytics, Status and My repeaters. They used to keep the old list until you pulled it down. Nothing is polled while a page stays in front. A failed refresh of My repeaters keeps the list instead of replacing it with an error.
- **"Show on the live map" of an observer** opens the map on that observer with only what it hears. It used to open the plain Live map.
- **Packet filters find observers and nodes by name.** Type a part of the name and pick it. The filter's chip says the name, not the ID.
- **Clocks** give how far a clock is off now, as the website does. A repeater whose clock went wrong this week read "0 s slow · Clock not set".
- Trace path: "Pick on the map" shows the hops the path already has and numbers the next ones after them.
- Trace path: a hop shows only the moves it can make, so long repeater names fit.
- **A repeater whose clock is ahead** can be set right: Sync clock offers a restart that clears the clock and then sets it. MeshCore never sets a clock backwards, so before this the page only said no.
- An observer's tables name their columns and units (Sending and Receiving were one column called "Value").
- Sheets use the full width: the Rx log filter's Done is at the right edge, short packet details are no longer indented. The value of a planner fact and Refresh on the key card are at the right edge too.
- A Log in button that waits for a password can be read (it was white on pale grey, near black on dark). Average signals have one decimal.
- Packets heard without a repeater say "0 hops". They said "heard direct · Direct", one word with two meanings.
- Search in messages and in the channel log: the field sits on the bar. Its box ran into the top and right edge of the screen.
- Status names the last full hour; free IDs are counted in bytes like the rest of that page.
- **A phone that is not set up is set up where you need it**: on both claim pages, My radios, Run an observer, the public profile and Phones on this account. They used to send you to Settings.
- **A form with a mistake goes to the field that has it.** On a feed, Test and Save did nothing you could see when the field was further up.
- Send a test notification says at once that it is coming, or that notifications are not allowed. It was silent for 3 seconds.
- **Frequency settings**: the community presets load when you pick them, with the USA and Canada first. They needed one more button and began with Australia. A region preset that has not loaded says so.
- Report a message says in two lines who gets the report and what they can do.
- Map filters: the line says how many coverage cells are shown. The total beside it changed with the time filter and is gone.
- Map style and filters: buttons that wrap to a second line no longer touch the line above.

## [1.0.26+141] — 2026-12-24 — Shorter screens, and what pressing every control found

Nothing was taken away: rare rows and long explanations moved behind a closed line on the same page.

- **Shorter pages** for the map's Layers sheet, Map guide, Drive report, Radio settings, the MeshSonar radio pages, My radios, claiming, planner, packet filter, packet page, Advanced ping and battery settings, How it works and Method.
- **What MeshSonar shares** opens as one line for each kind of data. Tap a line for the full text, which is unchanged.
- A test holds each of these pages to its new size (`countPage` in `test/support/page_count.dart`), so they do not grow back.
- For developers: the walk that taps every control now also presses delete, reset and disconnect, on made-up accounts and radios only, and `scripts/walk_phone.sh` runs it on a simulator or an emulator.
- **Saved plans** has one way to import. A radio that is not paired has no "Forget this radio".
- **Android: a GPS setting that changed while the app was behind** applies the moment you open the app again.
- Announce says the same thing on every page that offers it.
- **The Drives list counted nearby checks nobody answered as pings sent**, so "Heard" read lower there than in the drive's own report. Both now say the same.
- **One count of repeaters heard** in the drive report, the drive's page and Your progress. A repeater heard under a short and a long ID was counted twice on the drive's page.
- **Unusual right now** names the observer and, on All regions, the region.
- Battery: putting a changed setting back returns to the mode you had instead of staying Custom.
- Switching off a kind of drive data now offers **Keep** as the main button; Delete is the red one under it.
- The QR scanner's title can be read in the light theme (it was dark on black).
- My radios says why when setting up the phone does not work.
- **What's here and Nearby repeaters** name the repeaters you see on the map. On most phones both said there were none, because they read a list that is only filled when the launch sync has failed.
- Radio settings, auto-add: the distance reads "Any distance" or "Up to 2 repeaters (max hops 3)".
- Map style: "Color repeaters by" offers **Nothing**, the website's word, instead of "Nothing (neutral)".

## [1.0.26+140] — 2026-12-24 — Drives keep recording with the screen off

- **A drive keeps recording with the screen off after the car stood still.** After three minutes parked the app changed how it asks the phone for its position. With location on "While Using" and the screen off the phone refused that, and the drive recorded nothing more until the app was opened. Location now stays on for the whole drive, on iPhone and Android.
- **A MeshSonar radio keeps sharing what it hears during a drive with the phone locked** or another app open. The app used to stop until you opened it again; the radio kept the packets until then. In Saver they still wait for the end of the drive.

## [1.0.26+139] — 2026-12-24 — Location can be allowed again

- **iPhone: the app asks for location again when the phone has dropped its answer.** An iPhone can forget that you allowed location. The app then said "Location is off" and opened Settings, where there is no Location switch, and Start drive stayed gray. It now asks again when you open it.
- **Start drive asks for location itself** when it still can, instead of staying gray.

## [1.0.26+138] — 2026-12-24 — Your phone and your radio have the same messages

- **Messages only your phone has are copied to the radio** when you connect (MeshSonar Firmware 2.4.3 or newer): in their place in the chat, with their time, and read if you read them. The radio keeps the newest 300.
- **Messages stored on the radio always reach your phone.** The app asked only for messages after the last one it had seen, and never checked that the radio still counted the same way. After a radio update or a restored radio it could ask for messages that do not exist yet, and got nothing. It now checks first, and reads everything again when the two do not fit. After this update it does that once.
- A channel list that could not be read on connect no longer stops the sync. Direct messages arrive at once, channel messages as soon as the list is read.
- Messages of a channel your phone did not know yet arrive once it does.

## [1.0.26+137] — 2026-12-24 — The same words, colors and maps as the website

- **One name for each thing, the same as on the website:** packet types (Channel message, Direct message, Announce), ages ("3 d ago"), menu paths (Settings › Account), and the Analytics pages and their order (Signal, Links, Repeaters, Shared IDs, Find a free ID).
- **One signal scale everywhere:** Edge, Weak, Fair, Good, Excellent, the same bands as the coverage map for your region's spreading factor. Drives, messages, packets, neighbors and traces used to have cut-offs of their own.
- **The map starts with today's colors and names**, also with no internet. Place names are readable over satellite pictures.
- **Announces and Trace name the repeaters on a path.** They showed short IDs.
- **Read its battery** on a repeater that is not on your radio offers to add it. The page had nothing to pick and a button that did nothing.
- Claiming a radio on a phone that is not set up yet says to set it up first. The button did nothing.
- **Navigate opens the maps app on Android.** It opened a web page.
- **Android's Back button closes the legend, the layers or a tapped repeater** before it leaves the map.
- Telemetry: a long contact list folds to the one you picked, so the Ask button is on screen. Trace says when your contacts were read again.
- **My reports** opens on a phone that is not set up yet (it was blank). Alerts per conversation lists every channel.
- Connecting a radio for the first time: the antenna question stays up while the connect page closes, and is asked once.
- A long chart on a repeater, node or observer page opens as a table again (the page broke).
- "Open the map" on a repeater's, node's or observer's page opens the map (it did nothing), and "Nodes it hears" moves to the list.
- Every Paste button says so when the clipboard is empty.
- Analytics uses the website's names (Noise and airtime); Roles is part of Node counts, as on the website.
- "What changed" says what happened in plain words and on your own clock. Antenna height choices are round numbers in meters too.
- Small maps inside a page no longer stop the page from scrolling, and the trace map names its repeaters.
- While you place a privacy zone, the map key no longer covers the circle.
- **Every map works the same way, in the app and on the website.** Repeaters show their names. Layers, filters, marker states and tool names use the same words in both. Filters have one Clear filters button, and the map says so when nothing matches.
- **Layers stay usable:** Backup coverage, Who hears whom and Estimated positions can be turned on at any time, and a layer that is off no longer says it is loading.
- **Live and Plan maps** have a button that shows where you are. The Contacts map shows each name once.

## [1.0.26+136] — 2026-12-24 — Channels load over Wi-Fi, and your repeaters by name

- **Android: alerts for My repeaters.** Your phone tells you when a repeater of yours goes quiet, comes back, or has a low battery, also with the app closed. It checks about every 15 minutes; a sleeping phone can take longer.
- **Android: MeshSonar links open the app**: a shared plan, a repeater, a packet, and the other pages the app has a screen for. On iPhone, links to Live, Pulse, Analytics, Tools, Regions, Status and the repeater list now open the app too.
- **Android:** the fingerprint or face lock on saved repeater passwords works. Find sites looks up an address or postal code. Notifications show MeshSonar's own icon instead of a white square.
- **Repeaters on MeshCore 1.19:** set, change or turn off the read-only password, and choose which position the repeater announces.
- **"Start drive" from Siri or the widget works when the app was closed.** It waits up to a minute for your radio.
- iPhone widget, Lock Screen drive and launch screens are orange on graphite, like the rest of the app.
- **Trace and Ping work for repeaters behind other repeaters.** Discover regions follows MeshCore's rules and says why a repeater did not answer.
- **The app no longer assumes you are in Columbus.** Pick a region, or let GPS find it. Until then the map shows every region. The region list starts with the United States and Canada.
- **Map filters filter the coverage too** and a chip on the map clears them. Coverage growth shows how the map filled in.
- **Your radio stays as you left it:** ending a drive takes its region off the radio, a repeater check leaves your contacts alone, and a change on the Radio page never undoes what another app set.
- **Connecting a radio** says why it failed, and a tap on a radio beats auto-connect. New alert when your radio's battery is low.
- **Android:** a notice when the phone's battery settings may drop your radio, with a button to the right page. The app follows Battery Saver. The drive notification shows pings, repeaters heard and distance. Long-press the icon for Start drive and Chats. Android Auto reads out new messages with message text hidden too.
- **CarPlay** follows the car, shows one sheet at a time, and says to open MeshSonar on the iPhone when the app is closed. Siri waits for a ping's answer and says what happened.
- **Repeater admin:** testing a wrong password no longer signs you out, and a new admin password is remembered.
- **Contacts:** a full radio can be cleared even when everyone on it is a favorite, removing several people has Undo, and QR codes that hold only a key work.
- **Planner:** My spot uses the antenna and power saved for your radio, and answers come first with rare settings folded away.
- **Network:** pages keep what is on screen when a refresh fails, My nodes finds every node you starred, and analytics pages have plain names.
- **Tools** is grouped: Network, Coverage, Radio tools, Community.
- **Settings and setup are shorter.** A removed or unknown phone has one button to set it up again; your drives stay on the phone. Help has a "What's wrong?" page.
- **Links from other apps** (contacts, channels, announces) ask before they do anything.
- Screens hold together at the largest text sizes, and the wording is plain American English throughout.
- **Propagation Lab** shows the next 12 hours first, with a button for the rest. Big numbers have commas on every page, and Contacts says how many of your contacts are on the radio.
- Average SNR has one name on every page, the same as on the website.
- Removed: 13 source files no screen used, among them the old region Analysis and Reports pages.
- **Routes show repeater names, not IDs.** Messages, packets, pings, traces, drives and the path tools all name each repeater on the way. When two could fit you see both ("Scooter or Ridge"). The short ID stays only where nobody knows the name, in the ID tools, and in Copy route.
- **Set route:** pick the repeaters by name, nearest first. The app writes only the route to your radio, the same way the official app does, and shows what the radio kept.
- **Find route** for a repeater: the app looks for repeaters near you and suggests a route by name. With no suggestion it can ask everyone nearby once, and your radio learns the way. If nobody answers, the route you had is put back.
- **Check your repeaters from one page.** My repeaters has **Check all**: your radio asks each repeater you claimed for its battery and uptime, one at a time, and every row shows the answer and when. **Check once a day** does it for you while the app is open and your radio is connected, using the route your radio has saved, at any distance. It is off until you turn it on, and it never floods. A repeater with no saved route is asked only when you tap.
- My repeaters says in one line how your repeaters are doing ("2 of 3 repeaters are active"), and no label is cut off.
- **My repeaters uses the same words as the website:** Active (heard in the last 48 hours), Quiet (2 to 14 days) and Not heard lately. The car's list too.
- **Over Wi-Fi, channels and their messages load again on a MeshSonar radio.** The radio's answer to another command was taken for its channel list, so the app showed no channels from the radio. If the channels cannot be read, the app tries again, and the radio's history waits until they are there.
- **The map's Layers panel has three tabs: Layers, Filters, Style**, in the same order as the website. Layers is what is drawn, Filters is which of it, Style is how it looks (map style, icons, names, colors).

## [1.0.26+135] — 2026-12-23 — Your messages, in the right order

- **A MeshSonar radio's packets from a trip reach the right region.** The phone now also takes what the radio logged in other regions and files each packet where it was heard. Before, those waited for the radio to join Wi-Fi and were lost after about 7 days. Needs the V4 firmware after 2.4.0.
- The Discord link in About and Help uses an invite that never expires (discord.gg/bqwxT2pNJg). The old one stops working on 2027-01-13.
- **Messages from while your phone was away show at the right time and in the right order**, with any MeshCore radio. A message from a sender whose clock is wrong now goes right after the one that reached the radio before it, instead of at the reconnect time. An open chat puts them in their place instead of at the bottom.
- **With MeshSonar Firmware 2.4.0 or later, the phone and the radio keep the same chats.** The app uses the time each message reached the radio, adds messages you typed on the radio and messages another app already took, shows when a message typed on the radio is delivered, and passes on what you have read, both ways. On a new phone the chats still on the radio come back.
- **Reconnecting after a while makes one sound**, not one for every waiting message.
- **iPhone: the app keeps waiting for your radio in the background**, so it can reconnect when the radio is back in range without being opened.
- After reinstalling the app, #wardriving pings waiting on the radio no longer show up as a chat.
- The "waiting-message queue was full" warning only shows when the count matches a full queue.
- **Your radio stays as you left it for other apps.** A waiting message only goes out through the radio, and to the channel, it was written for. Restoring a backup never replaces a channel that is on the radio. Renaming or deleting a channel checks that it is still in its place. A favourite set in another app stays.
- **A drive cleans up after itself.** If the drive added #wardriving to your radio, it is taken off when the drive ends, or at the next connect if the app was closed. If you joined the channel yourself, it stays.
- A region set for one channel no longer sticks to your other messages after a reconnect, or in another app.
- Region names keep their capital letters, so they match what the repeaters use.
- A channel message is not sent again when only the radio's answer was lost.
- **With two radios, a person's chat shows in the list and the badge on both.**
- A stored message from someone whose radio clock is days slow no longer hides far up in the chat.
- Deleting an old message keeps your place in the chat.
- Reactions show as words in banners, and when the message they belong to is not loaded.
- **iPhone:** a reply typed on a notification while the app was closed is kept as a draft, and a notification says it was not sent.
- **Android:** quiet hours, Sound and Vibrate do what they say. The standing notification says when the radio is not connected, and goes away with the app.
- MeshSonar radios: the PIN choice 000000 is called Default PIN.
- The Apple Watch app is gone, so the iPhone download is smaller. Alerts still reach your watch the way any iPhone notification does.
- Simulators, Google's test-lab phones and development builds say so when they sign up, so they are left out of the install counts. A real phone sends nothing new.

## [1.0.25+134] — 2026-12-22 — No drive ping is ever left behind

- **A drive's "no answer" pings always reach the server.** When the app could not read the server's settings (no signal, a slow answer), it used to mark them done without sending them, so a drive could lose its last pings. They now wait on the phone and go with the next upload.
- **Every upload says how many pings the drive recorded** (and how many your privacy zones keep on the phone), so meshsonar.com can spot a drive that is missing pings and the app can send them again.

## [1.0.25+133] — 2026-12-22 — Repeater battery on My repeaters

- **My repeaters shows each repeater's battery** ("battery 3.91 V") when an observer reads it over the radio and sends it to MeshSonar. The reading comes from the repeater's check-up; repeaters nobody reads show no battery, as before. Setting it up: meshsonar.com/observers/setup, "Show your repeater's battery".
- **Repeater alerts include a low battery.** With alerts on, you also hear when a watched repeater's battery drops under 3.5 V (once, until it is back above 3.6 V). The alerts card says so.

## [1.0.24+132] — 2026-12-21 — Link to your account with any sign-in

- **Link to my account is one tap.** The app opens My phones on meshsonar.com with a one-time code from this phone. Sign in there any way you like: email and password, an emailed link, or **Apple, Google, Discord or GitHub** (new on the website). New here? Signing in makes your account. The phone links by itself, whatever email your Apple, Google, Discord or GitHub account uses; back in the app the card says Linked. No email to type in the app any more.
- **First-use setup:** "Email for the website" is now a **Link to my account** switch; with it on, Done opens the website the same way.
- Before a brand-new phone has set itself up, the Link screen says so instead of showing a grey button with no reason.
- On meshsonar.com, **Account › Sign-in methods** shows which sign-ins open your account and lets you connect or disconnect Apple, Google, Discord and GitHub.

## [1.0.24+131] — 2026-12-20 — Checks and floods take turns every 15 seconds

- **Checks and floods take turns.** Once you have moved the minimum distance, the app sends a zero-hop check, waits 15 s, sends a #wardriving flood, waits 15 s, and checks again. On unmapped roads that is twice the points of 1.0.24+127 for about the same flood airtime (floods are still one every 30 s at most, the server's limit). On roads already mapped the flood turn stays quiet unless the check just before it got no answer.
- **Settings › Driving: Check every and Flood every** (30 s, 1, 1.5 or 2 min; both 30 s by default) replace "Automatic ping" and "Floods a minute". The Floods switch still turns floods off. A saved "one flood a minute" becomes Flood every 1 min.
- **Mapped means the last 3 days** (was 14): repeaters and coverage change. The region's admins can still set their own window.

## [1.0.24+130] — 2026-12-20 — Messages your radio stored are pulled when it is back

- **Auto-connect no longer gives up.** After a dropped link the app tried for about two minutes and then stopped, so when your radio came back into range later (or was switched back on) nothing reconnected and the messages it stored meanwhile stayed on it until you opened the app. With Auto-connect on Always it now keeps trying once a minute until the radio answers, then pulls everything the radio stored. "Could not reach" still shows after the first two minutes; Disconnect, Auto-connect Off or connecting another radio stop the tries.
- **Stored messages show at the time they were sent, in order.** A message your radio kept while the phone was away was filed at the moment the app took it off the radio, so an hour of messages landed in one lump at the reconnect time, below what you sent meanwhile, and the Chats list showed the reconnect time. They are now filed at the sender's time (unless the sender's clock is clearly wrong, as before), as the official MeshCore app does.

## [1.0.24+129] — 2026-12-20 — Account and radio setup made simple

- **Settings › Account opens with one card, "This phone".** The phone sets itself up to upload drives (no key to make, copy or paste), and the card says where it stands in plain words: setting up, ready ("drives upload as KE4BFI"), waiting for the server, or removed.
- **Link to my account in one step.** Type your email; the app puts it on this phone and opens My phones on meshsonar.com. Sign in there with the same email and the website links the phone by itself; back in the app the card says Linked. "My phones on meshsonar.com" opens the list once linked.
- **The key moved out of the way:** show, copy, scan a QR, use a different key, or remove it under Account › Advanced › Key for this phone, with the server. "Driver key" is gone from everyday wording ("this phone").
- **Connecting a radio the first time:** the Connect screen says the PIN before the phone asks for it (a radio with a screen shows it there; one without uses 123456 unless you set your own, as MeshCore companion firmware does).
- **Switching and claiming from the radio card:** the connected radio card says how to switch to another radio and has **Claim this radio** (or "On your account" once claimed). The page is titled Radios while connected.
- **One name for your claimed radios: My radios**, as on meshsonar.com/me/radios (it was "Claimed radios" in the app).
- The website is named by the server you use (meshsonar.com, or a test server's own address), not a fixed name.
- **Drive panel:** a radio with no antenna set reads "Set your antenna" (tap it to set it) instead of "Antenna not set · tap to set", which was cut off as "tap to...".

## [1.0.24+128] — 2026-12-20 — Fixes found in the 127 check

- Region preset notes no longer show a double bracket ("USA/Canada (Recommended))"): repeater admin Settings, Settings > Radio, and first-use setup.
- **Drive map:** the "Last known location" note under the radio pill wraps onto two lines instead of being cut off ("Last known loca...").
- **Settings > Driving help:** the automatic ping sentence read "On roads the map shows a 'result for in the region's window" and said floods are "never 15 s apart". It now says "On roads where the map has a result from the region's window" and "at least 30 s apart", which is what the app does.
- **Repeater names on every app map are never left cut off at the map edge.** After a small pan (under 24 pt) a name could be carried past the edge and stay there until the next big move. Names are now placed again as soon as one leaves the map, and none is drawn across the edge (the website has the same rule).
- **Map colours offline follow the site:** the map definition and node symbols bundled for first launch without a connection no longer carry the old teal and purple; signal orange on graphite as on the live map.

## [1.0.24+127] — 2026-12-20 — More wardrive data, your own flood settings, radio battery on the map

- **Two floods a minute** (was one). Where the map has no result from the last 14 days, every automatic ping is a #wardriving flood, at most two a minute and never closer than about 30 s. On mapped roads the automatic ping stays a zero-hop check. Regions default to 120 floods an hour per driver; a region's admins can set fewer.
- **A check nobody answered is followed by a flood.** A repeater answers only 4 zero-hop checks every 2 minutes for everyone nearby (MeshCore simple_repeater discover_limiter), so with several drivers or other apps around, a miss is often the limiter, not a dead spot. The flood is not rate limited: it shows which, and the map gets a result either way.
- **Settings > Driving: Floods to #wardriving** on or off (off = zero-hop checks only; Ping now then sends a check), and **Floods a minute, at most**: 1 or 2 (default 2; one gives check, flood, check). Both apply at once, also during a drive. The Floods row on the Drive panel says when your setting turned them off.
- **The radio pill at the top of the map shows the companion's battery** (estimated percent from its voltage, with the cell type set under Radio; amber at 20% and below). Read when the radio connects and every 2 minutes while the map shows it, never during a ping.
- **Scan your driver key from the website.** Settings > Account > I already have a key now has "Scan the QR code from the website": point the camera at the QR beside your key on meshsonar.com (Devices and keys) and the key is checked and saved, no typing. Only a MeshSonar driver key is taken; anything else says so. (Discord request.)
- **A repeater's regions.** The Discover regions tool sends each answer to the server (only with a driver key, never from inside a privacy zone), so the repeater page, its check-up and the website's Repeater regions list show which MeshCore region scopes a repeater carries, and flag "No region set" when it answers with only the wildcard. (Discord request.)
- **Repeater admin works like the official MeshCore app and MeshCore One.** Nothing is asked of the repeater after you log in: the login answer already carries its clock, and Status, Telemetry, Neighbours and each Settings section are asked for only when you tap Request status or open that section (one `get` per setting in the section you open, not all 25 at once). Newest / Strongest only re-sorts the neighbour list on the phone. Editing a setting no longer reads it again first when its value is already on screen.
- **Route, as MeshCore apps show it:** the login sheet and the admin page show the radio's saved route ("Direct" or the hop hashes, "2 hops · 5a › c3"); a Flood switch at login and a Reset route row send the next request by flood and let the radio learn a new route. Reset route did nothing before (it was never connected to the radio).
- **Removed from repeater admin:** the made-up Health check, auto refresh, the sparkline cards and chart pages, and the request queue strip. The admin page is Status, the repeater's sections, Route and Actions, in signal orange on graphite.
- **Repeater page:** a path hop is named only when its hash matches one node for sure; other hops show their hash with "?" (no more "(likely)" guesses). The region scopes line shows on the repeater page and the map's repeater sheet.
- **Privacy fix:** the drive's automatic repeater checks (regions and clock) no longer ask or send anything from a ping inside a privacy zone, like every other upload.

## [1.0.23+126] — 2026-12-19 — Maps load fast

Build 125 (uploaded, never given to testers; Android release withdrawn) drew NO streets: the 512-point tiles asked for the vector tile at the map's own zoom instead of one below it (flutter_map applies zoomOffset only to URLs), so every tile loaded the wrong place. 126 maps the grid tile to the vector tile that covers it (`TileLoader.vectorTileFor`, tested with Columbus).


- **Every street map loads about four times less.** The map now draws 512-point tiles one zoom level down, the way MapLibre and the website do. Only the tiles in view are loaded, as MapLibre does. An iPhone screen at a city zoom is 6 tiles (about 0.5 MB) instead of 35 (about 2 MB: the 15 in view plus a ring around the screen). This covers the Drive map, the small maps, the Planner, reports, contacts, the zones editor and every other app map. CarPlay already uses Apple's map.
- **A tile shows as soon as it is drawn.** Before, every tile was saved to disk as a PNG (about 25 ms each) and the tile waited for that save. Now it is saved after it shows, one at a time, so a map opened again after a restart still comes straight back from disk; drawn tiles also stay in memory for every map.
- **The middle of the screen loads first.** The download queue served the newest request first, and the map asks for the middle first, so the edge of the screen went out first and the middle came last. Now the newest screen goes first, middle first.
- **More at once:** 12 downloads at a time on a phone (was 6) and 16 on an iPad (was 10). 16 tiles can be in progress at a time (was 8), because a tile holds its place while it downloads.
- **No error when a tile is cancelled.** A tile that left the screen while its data was still loading raised an uncaught error (CancellationException); it is now dropped quietly.
- vector_map_tiles 9.0.0-beta.13 is vendored in `packages/vector_map_tiles` (the package is discontinued) with these changes. See docs/MAP_SPEED.md.

## [1.0.22+124] — 2026-12-18 — Messaging: clearer delivery, one chat list, nothing sent hours later

- **One Chats list** of people, channels and rooms, newest first, "Pinned" on top when something is pinned. A filter (All, Unread, DMs, Channels, Rooms), one compose button with New Chat and New Channel, search in two groups. MeshTrack and the wardrive channel moved to Tools.
- **The row**: no delivery words; a red disc until you see a failed message, an "@" for an unread mention, the unread count; rooms say Logged in / Tap to log in. Mute is on or off; channels can be Mentions only (the badge then counts only mentions).
- **The thread**: bubbles with no tail and the time inside each one; the sender's time (with a clock icon when their clock is clearly wrong); status as icons (spinner, "2/8", tick, a red bubble with a retry arrow; a repeat count on channel messages). Opens at the "New messages" line, holds still while new messages arrive and a button counts them. A tap does nothing; a long-press opens one sheet (Reply, Send again, Cancel sending, Copy, Details, Block sender, Delete).
- **Messages you were not looking at stay unread**: a message is read only while the app is in front and that chat is on screen.
- **Nothing you type is cut**: 150 bytes for a person or room, 139 minus your radio name for a channel; a counter shows near the limit and Send stays off over it. The 4-try cap on long messages is gone.
- **No send while the radio is off**: the message is refused and stays in the box and the draft; nothing goes out hours later. Siri, CarPlay, the watch and notification replies say so too. Tries are 1 to 4 on the path, then, with Fall back to flood on, 1 to 4 by flood.
- **Rooms**: the thread shows Log in, the composer, or View only; logins end when the link drops and come back by themselves when it returns; a keep-alive while the room is on screen.
- **Link previews**, off by default (Settings > Messages > Chat options), with the privacy note.
- Removed: sending reactions (others' still show), sending photos (photo links are plain links), Select, the tap info strip, Send all again, tips, Mark all read, timed mute, Return sends, Auto focus, the long-press Send route choice, Share Channel and Share Location from Map in "+".

## [1.0.21+123] — 2026-12-18 — Drives map the dead spots again

- **Checks and floods take turns.** Where the map has no result from the last 14 days, dead spots included, the automatic pings alternate every 30 s: a zero-hop check, then a #wardriving flood. So one flood a minute at most per driver, never two in a row (Andy 2026-12-18: 1.0.19 cut "no answer" and gap pings from about 5 a mile to 0.2, so drives added almost no dead-spot data). Roads mapped in the last 14 days still get zero-hop checks only. Same idea as MeshMapper's Hybrid mode.
- **No back-off after misses.** A check nobody answers no longer doubles the wait for the next one (1.0.20 went 30 s, 1, 2, 4 minutes and nearly stopped in dead spots). Nobody heard the request, so it cost the mesh nothing.
- **A flood nobody repeats is a gap on the map again**, as in 1.0.18. A check nobody answers stays "no answer" until misses from two drives agree.
- **The flood limit is per driver, not shared.** The region's budget is floods an hour for each driver (default 60, one a minute; meshcore-insights). Other drivers nearby no longer stretch it, and no answer from the server no longer drops it to one every 6 minutes. Region admins can still lower it, turn floods off or ask for listen only.
- Radios too old for zero-hop checks flood once a minute on unmapped roads and listen on mapped ones (was once every 3 minutes).
- Expected: about 2 to 4 automatic pings a mile, about half of them floods (1.0.18: about 7 floods a mile; 1.0.19: 1.7 pings a mile).

## [1.0.20+122] — 2026-12-15 — Wardriving that respects the region

- **Three modes** in Settings > Driving > Wardriving mode: **Listen only** (nothing transmitted), **Standard** (the default: zero-hop checks, floods only on roads the map has no recent result for) and **Survey** (floods also on mapped roads, for a new area or one repeater on purpose). Every mode stays inside the region's rules.
- **The region's rules apply.** Each region's admins set a flood budget for the whole region (20 floods an hour unless they set another), the scope floods carry, how recent a map result must be, a forced quiet mode and the path hash size (meshcore-insights 0210). The app follows the region it is in: Settings > Driving shows "Rules in <region>", and a region scope is put on every flood.
- **The flood budget is shared.** During a drive the app checks in every 2 minutes; with several MeshSonar drivers in the region each one floods less often (one driver every 3 minutes, three drivers every 9 minutes each). Without phone signal it floods at most every 6 minutes. The Drive panel's Floods row shows the scope and the current interval.
- **Every drive listens.** The radio notes every repeater it hears repeating anyone's traffic (heard-only points), and the answers other drivers' zero-hop checks get. When another driver just checked here, the app listens instead of asking again.
- **Fewer zero-hop checks.** After an answer, the next check waits for new ground (250 m on); after misses the gap doubles (30 s, 1, 2, 4 minutes); with other drivers nearby checks spread out.
- **"No answer" goes to the server as its own result** (when the server supports it, meshcore-insights 0211): the map marks a spot as a gap only after misses on two or more drives with nothing heard there.
- **Repeater health without spamming.** After a zero-hop check, the app may ask an answering repeater which regions it carries and its clock, zero hop and without a login, only when the server says nobody asked it in 3 days (meshcore-insights 0212). The answers feed the website's Repeater regions page (which repeaters have no region set). A contact added only for the question is removed again.
- Tests: the settings, copy and limit tests that still expected the 1.0.18 behaviour are updated (30 of them failed after 1.0.19; the app itself was right).

## [1.0.19+121] — 2026-12-15 — Wardriving floods stay rare

- **A flood at most every 3 minutes, and only where the map has no recent result.** An automatic #wardriving flood now goes out only where neither the network map nor this drive has a ping a repeater heard in the last 14 days, and never more often than once every 3 minutes per driver (Ping now counts too). Every other automatic ping is a zero-hop check of the repeaters in direct range: nothing is repeated across the mesh.
- **No flood after a missed check.** When no repeater answers a zero-hop check, the spot is recorded as "no answer" on the phone. It is not uploaded as a dead spot and no flood follows. Repeaters answer only 4 checks every 2 minutes, shared by everyone nearby, so a miss often means the budget was spent, not that there is no coverage.
- **Pings carry only `MS:` and the tag.** The MeshSonar notes (and the setting), the note that waited for a heard repeater and the extra ping at the end of a drive are removed.
- **Which scope a flood carries** shows on the Drive panel (Floods) and in Settings > Driving > Ping details: the radio's default scope, or Unscoped.
- Radios too old for zero-hop checks flood on the same 3-minute cap and only listen in between.
- The automatic ping interval is 30 s to 2 min (it was 10 s to 2 min); an older setting below 30 s becomes 30 s. Smart pinging is no longer a switch: it is how every drive works. Settings > Driving explains the rule under "How automatic pings work".

## [1.0.18+120] — 2026-12-14 — Setup page fields line up

- Set up MeshSonar: the text fields (Radio name, Callsign, Name on the map, Email) start where the row titles start, like Antenna, instead of 12 px further right.

## [1.0.18+119] — 2026-12-14 — Regions everywhere, new Discord invite

- **Every part of the USA is in a region.** The server added 15 regions that mirror the IATA codes MeshCore observers already use (FDY Findlay, DFI Defiance, DHN Dothan, CYS Cheyenne, BFF Scottsbluff, COD Cody, GUC Aspen, EFW Ames, FAM Farmington, MUL Albany GA, HNL Honolulu, ANC Anchorage, ELI Bethel, GAL Utqiagvik, KKB Kodiak) and gave the rest of the uncovered land to the nearest region (meshcore-insights migration 0207). When the phone is outside every region it knows, the app now asks for the region list again every 10 minutes, so a new region shows while you drive instead of after a relaunch.
- About and Help link the new MeshSonar Discord invite, the same one as the website.

## [1.0.18+118] — 2026-12-14 — One phone, one account; Set up MeshSonar

- **One phone is one account, for good.** Some phones signed up twice on first launch and showed up as two people ("Driver 77" twice). The phone now makes its own sign-up key, keeps it in the Keychain/Keystore before asking, and the server answers the same account however many times it is asked. A phone woken in the background before its first unlock no longer mistakes locked storage for a new install, and an old copy of the settings can no longer swap or drop the key. Existing twin accounts were cleaned up on the server without touching any drive (meshcore-insights migration 0206).
- **Set up MeshSonar.** After you connect a radio the first time (and once on any phone still called "Driver N"), one page sets the radio name, switches to your region's preset, fills your callsign from the radio name, your name on the map and the antenna, and shows your account. Add your email there and the website's My devices offers "Link this phone" instead of asking you to paste a key. Also under More > Help.
- The intro screens are orange on graphite like the rest of the app.
- **Old radios come off the maps.** A repeater, room server or observer that a person took off the maps, or that has had no traffic or observation for 14 days (MeshSonar admins and region admins set the number), no longer shows on any map in the app: the main map, the network layer, region repeaters, live nodes, link lines, the Planner and estimates. The server withholds its position, so this works on every app version. Nothing is deleted: the node stays on lists, its own page and in the history, and its page says "Off the maps" and why.
- **Claimed radios: Remove from maps / Put back on maps.** The owner of a claimed repeater or observer can take it off every MeshSonar map from Claimed radios (asks first), and put it back the same way. A radio with no recent traffic stays off until it is heard again. Same words and rule as the website (meshcore-insights migration 0203).

## [1.0.17+117] — 2026-12-13 — The app overhaul: works like the official MeshCore app

- **One Radio settings page per radio**, in the official MeshCore app's order, with one Save (a check mark). It replaces Set up my radio, Device settings and Compare with region preset. The antenna (mount, gain, height) is edited right under TX power and the planner's My location uses it. New on the page: **Radio GPS** (radios with their own GPS), **Repeat mode** (only on 433.000, 869.495 or 918.000 MHz, as MeshCore allows), **Default region** for flood messages, a random Bluetooth PIN choice, the channel count and View telemetry under Device info.
- **Repeat mode is no longer switched off when you change the frequency.** The app sent the radio settings without the repeat byte, which turns repeat off on firmware 1.19 and newer.
- **Settings > Messages matches the official app**: Direct message attempts and Flood attempts (0 to 10), Direct message acks (1 or 2), and the official chat switches. "Send again" is the one name for resending, everywhere.
- **The composer's + menu like the official app**: My Contact Info, My Current Position (in DMs and channels), Share Channel, Share Contact, Share Location from Map, Photo and Quick Messages.
- **Alerts per type** like the official app: contact, channel and room messages, a new node nearby, radio disconnected, contact list full.
- **One Tools list with the official names**, plus **Trace path on the map** and **Discover regions** (asks the repeaters your radio hears directly which regions they serve).
- Channels are listed once (Chats); Network keeps the **Channel log**. Each channel can **Keep messages** for Forever, 1 year, 90, 30 or 7 days.
- **Units & display** has Clock and Theme, like the website. Battery is simple presets plus **Advanced battery settings**. The region border prompt is gone (a notice points to Region preset). Tester tools are hidden (7 taps on the version in About).
- Contact rules (Add new contacts automatically, by type, Max hops 0-63) live once, on the Radio page; Contacts > Manage contacts links there.
- Ping notes never pass MeshCore's 160-byte channel text limit. Channel avatars are orange (no purple).
- Fixed along the way: the coverage map could repaint every frame on a very tall screen (battery); map effect timers outlived the map; My repeaters alert settings could be lost if the app closed mid-save.

## [1.0.16+116] — 2026-12-13 — Units setting reaches every screen

- **Settings > Units now reaches every screen that still had fixed miles or kilometres.** The Planner's My spot answer ("From 4.6 m you should reach ...", "No repeater within 40 km"), the Find sites reasons and notes ("+4.6 sq mi of new coverage"), Coverage notes and repeater reasons, the wizard's "rounded to about 0.6 mi" lines, the plan's node list ("position about 0.6 mi"), the shared-plan warning and toast, plan exports (KML descriptions, the MeshCore setup notes: "antenna 33 ft above ground"), and the distance column when importing radios now follow Units. So do Conditions ("No long links (31 mi and up)", balloon distance), the drive report's weather captions and its text and PDF export ("a cell of about 3 mi"), the privacy and sharing texts ("your ~3 mi area", "Approximate (~3 mi)", observer position "rounded to about 0.6 mi"), the settings search results, and the map legend.
- Two new helpers in `lib/core/units.dart`: `Units.about` (round distances for prose, the same steps as the website's `fmtAbout`) and `Units.prose` (fixed wording such as "the ~5 km area" or "a 30 ft mast" in the person's units, the website's `unitsText`). The CSV export stays SI by design (column names carry the unit).
- Website at the same time (meshcore-insights PR #605): the Planner and about 40 other pages follow the site's Units setting.

## [1.0.15+115] — 2026-12-13 — GPS finds you every time, repeater admin works, path hashes like MeshCore

- **Path hashes are 1, 2 or 3 bytes, exactly as in MeshCore.** The Trace tool offered "4 bytes" and a 3-byte ping was quietly sent as a 4-byte trace; MeshCore has no 4-byte path hash. Trace now offers **1 or 2 bytes** like the official app, and a 3-byte route is traced with 2 bytes (official app 1.50.0). Ping's long-press options are Ping, Direct only and Direct only with 2-byte IDs. Repeater settings show **Path hash size** as 1 byte / 2 bytes / 3 bytes instead of the mode number 0-2. Everywhere a repeater, node, observer or radio has no name (drive report and PDF, Heard list, ping details, node and observer pages, claims, telemetry, radio lists), it is shown by its MeshCore ID, the first 1-3 bytes of its key, never an 8-character key fragment that read as a "4-byte ID" (Discord report, cdp1337). One helper, `meshId` in `lib/radio/path_tools.dart`, same rule as the website (meshcore-insights PR #601). Tests pin 1/2/3.
- **Logging in to a repeater no longer says "The radio is busy with another request".** The login counted itself as a request ahead of it, so every login showed "busy (waiting 1 of 2)" for its whole wait. The sheet now shows "Waiting for <repeater>" and says busy only when another request really is ahead.
- **After a login the page asks for the status only**, like the official MeshCore app. It used to send up to 24 requests in a row (status, telemetry, an anonymous clock, then the clock, version, board, name and role over the CLI, each retried twice), which held the radio for minutes so every tap waited. The repeater's clock now comes free in the login answer; the firmware version is one `ver`, once. Telemetry, neighbours and settings are read when their page opens. Reads retry once on silence, not twice.
- **Settings appear one by one as they are read**, only the ones on screen, and the read stops after three silent answers in a row ("The repeater stopped answering") instead of waiting out every setting. The Settings page also loads again after a health check (it used to show only the six values the check had read).
- **The page follows the official app's layout**: the full status list (airtime TX/RX, last signal, packets, flood and direct, duplicates, waiting to send, errors, repeater clock), then Telemetry, Neighbours, Command line, Settings, Passwords and access, Regions and Health check, then **Actions**: Announce nearby, Announce to the mesh, Sync clock, Reboot repeater. **Path hash size** (1, 2 or 3 bytes) is on the main Settings list, as on the official Network settings screen, not under Expert.
- The page uses the radio's one shared request queue, so the Tools' telemetry and repeater admin never overwrite each other's request on the radio.
- **The location button finds you, first tap, every time.** Between drives the button only moved the map to whatever position the app already held (often minutes old, or up to a kilometre off), and when the map was already following, a tap only switched heading-up, which does nothing without a drive. Now every tap shows where the phone is now: it asks iOS / Android for a precise fix, the map moves the moment one arrives, and a ring spins on the button while it waits. If location was never allowed, the tap shows the system question; if it is off or refused, the tap opens the right Settings page. The button is there even before the phone was ever located. Indoors with no fix after 20 s it says so in words. The precise GPS runs for at most 30 s and stops as soon as the fix is within 15 m.
- **The "you are here" dot no longer freezes between drives.** The background position stream asked for 1 km accuracy, moved only every 500 m, and let iOS pause it; iOS never resumes a paused stream while the app stays open, so the dot sat still until the app went to the background and back. It now asks for about 100 m accuracy every 100 m and is never paused (still foreground only).
- **Several features asking for a GPS fix at once no longer stall.** On iOS a second one-shot request while one was waiting silently cancelled the first, which then sat out its 15 s timeout (launch, the Planner's My spot, MeshTrack and pings could overlap). Requests at the same moment now share one. On Android a timed-out request is now cancelled instead of leaving the GPS on.

## [1.0.14+114] — 2026-12-12 — Planner My spot, Android Auto reads your messages

- **Android Auto reads your messages.** MeshSonar now tells Android Auto it has message notifications: in the car, new DMs and channel messages are read aloud and you can answer by voice (the reply goes out over your radio, as from the notification). Android Auto shows this for apps from Google Play; with the APK, turn on Unknown sources in Android Auto's developer settings.
- **My spot** is the Planner's new first mode: "Can I reach the mesh from here?". It checks the repeaters around the phone's position (or a spot you press and hold on the map) with the same model as Link, and shows one plain sentence, the counts, the repeaters best first (distance, direction, **Clear / Good day / Blocked** with the margin, "heard here N×" when drivers near the spot reached it), rays on the map in the verdict colours, and actions to see the terrain between (Link mode) or add both to the plan. Antenna height chips: 5, 15, 25, 35, 60 ft (default 15). Server: `POST /api/cmh/plan-reach` (meshcore-insights PR #571).
- **How high does the antenna need to be?** A chart of the link margin against antenna height (5-100 ft): a green band where the link is clear, an amber band where it works on a good day. Tap a height to try it. In My spot for the repeater picked, and in Link mode under the terrain profile when the server sends `heights`.
- **Find sites**: while a region is being prepared, the server's step ("Step 2 of 6: reading the terrain") shows with a bar, and the list is asked again every 20 s while the mode is open (was 30 s, 10 times).
- Contract: `PlanReachRequest` / `PlanReachResult`, `PlanSweep` (`heights` on plan-link, optional), `PlanSuggestProgress` (`progress` on plan-suggest, optional); older servers keep working.
- **Drive map:** the … button now sits beside Layers and shows in every panel state (#347), so it no longer overlaps on small iPhones.
- Settings and Method use MeshSonar's own words for Smart pinging and regions (#346).
- Analytics > Repeater Metrics reads "What to fix first, then each repeater: traffic, relays, signal" (#352), matching the site page's new Needs attention section.
- **My spot says when trees or buildings are in the way.** A repeater row no longer says "Nothing on the ground blocks the straight line" when land cover rises above it (the Line of sight profile already showed that); it says no hill is in the way, but trees or buildings rise above the line, and that the signal still gets through when the verdict is Clear. Server: `coverAbove` on plan-reach rows (meshcore-insights PR #590).
- **Repeaters that share a name** get the first two bytes of their key ("Digitaino Downtown · 3F2A"), as on the site.

## [1.0.13+113] — 2026-12-12 — Messaging round, one map look everywhere

- **"Not delivered" tells you, wherever you are.** When a message you sent fails after all its tries (4 by the route, then 4 by flood, as in the official MeshCore app), you get a "Not delivered to <name>" notice with **Try again**, like iMessage. In the app it is a banner unless that chat is open. Older failures (over 30 minutes) don't notify. Opening the chat clears it.
- **Reply and Mark as read from the notification** on iPhone and Android, without opening the app. On Android the reply goes out from the notification itself, and unread messages show as a conversation (the last 6 lines, with who wrote each in channels); Wear OS watches get the reply and mark-read actions too. If MeshSonar is not running, Android says the reply was not sent instead of losing it.
- **How a channel message travelled.** Incoming channel messages show "Direct" or "via 2 repeaters" next to the time (official app v1.51 shows the hop count).
- **Apple Watch:** a chat on the watch updates as messages arrive, failed messages say why and have **Try again**, and quick replies are the ones you set on the phone.
- **CarPlay, Siri and the watch say what went wrong:** "Connect your radio first", or "Too long for one radio message by 12 bytes. Say it shorter." instead of a general failure. "Read my messages" reads your newest incoming messages, not just the last page.
- **Repeater check-up** (#334): repeater and room pages open with a check-up card (heard lately, neighbours, paths), My repeaters shows a check-up line, and Analytics > Yours > **My Messages** answers "Did my message get out?" for what you sent.
- **Settings, one home per setting** (#337): Settings > Radio > Device settings; each radio setting has one place and one name ("Confirm delivery twice", "Share position in announces", "Compare with region preset"). Siri "Open radio settings" opens it. Site pages inside the app follow your units and clock.
- **What's here** (#341): long-press the Drive map for the 5 nearest repeaters with distance and direction, next to Meet here.
- **How it works and Method** (#343) describe today's tools in the site's words.
- **Every map follows your Map look** (#339): path, message info, live, tools, planner, drive report, Propagation Lab and the CarPlay gap rings use the icon set and names you chose. Layers > Links by SNR adds **Backbone only**.
- **One repeater, one row** (#340): a repeater heard under its short and long id shows once in the drive report and the Heard list (Discord bug report).
- **Passive pings count when heard** (#331), and an answered Smart pinging discover counts as heard.
- Propagation Lab heights and the radio horizon follow Settings > Units (feet or metres).

## [1.0.12+112] — 2026-12-11 — Propagation Lab like the site, Apple Watch drive controls

- **Propagation Lab matches meshsonar.com/propagation.** Four figures on top: radio horizon against the normal 11 miles, the best time in the next 48 hours, long links heard last night, and the longest. Tabs for Forecast, Long links, Balloon and How it works.
- **Balloon tab.** What the nearest weather balloon measured, and whether a duct was deep enough to trap 915 MHz (in feet). Says so when no balloon is launched within 310 miles.
- **Apple Watch.** Start or stop a drive, Ping now and Announce from the watch, My repeaters (OK, Weak, Quiet, No data, with last heard) and the Propagation outlook, with the CarPlay buttons.
- **CarPlay map pins use your Map look** (icon set and names), from the map icons work (#329).
- Node page: "Recent announcements".

## [1.0.11+111] — 2026-12-11 — Map icons and names, your way

- Three icon sets, the same as meshsonar.com: Beacon (map pins, the new default), Chart (hexagons and squares) and Pulse (bold discs that glow when heard today).
- Repeater names show the hash prefix, then the name, in a clear pill.
- Map > Layers > Appearance > Icons and names: icon set, icon size and text size (S, M, L, XL), what a name shows, name style (Pill, Outline, Caps), font (IBM Plex, bundled) and colour. Reset puts it all back.

## [1.0.10+110] — 2026-12-10 — Delete single messages, Select, messages stay deleted

- **Delete any one message.** Long-press a message: **Delete** is now on every message, including one still being sent (it stops trying, then goes, like the official MeshCore app since v1.44). It used to read "Delete from this phone" and was left off messages still being tried. The toast says "Message deleted from this phone." with Undo.
- **Select several messages.** Long-press > **Select**, or the conversation's ⋯ menu > **Select messages**: tick messages, Select all / Deselect all, then **Copy** or **Delete (N)** (asks first) from the bar that takes the composer's place. Undo brings all of them back. Back leaves select mode.
- **Deleted messages stay deleted.** A message can reach the phone more than once: the sender's next try carries the same time and text, the radio hands out again a message the app had not confirmed when the link dropped (MeshSonar firmware 2.1.2 inbox), a channel copy is heard late. A message deleted on the phone (or cleared with Clear messages) used to come straight back that way. The phone now remembers what was deleted for 30 days and ignores those copies. Undo and a backup restore still bring a message back on purpose.
- What the radio can do: MeshCore radios have no command to list or delete stored messages. A message waits on the radio only until the app collects it (stock firmware drops it when it hands it out; MeshSonar firmware 2.1.2 keeps it until the app asks for the next one), so after a sync it lives only on the phone, and deleting it there deletes the only copy you hold. Other people keep theirs.
- **No double sign-up on first launch** (#326): launch, resume, upload and alerts share one driver-key request.

## [1.0.9+109] — 2026-12-10 — GPS false alarms, report map buttons

- **No more "GPS weak" / "GPS lost - pings paused" at every stop.** The Balanced profile asked the phone for a new position only after the car moved 5 m, so at a red light or in slow traffic nothing arrived and the drive screen called the GPS weak after 2.5 s and lost after 8 s, while the phone itself showed a 16 ft fix. Balanced now takes every fix (the GPS chip runs either way). In Saver (15 m) and while parked (50 m), a quiet GPS on a stopped car is expected: the arrow stays solid and the strip follows the last fix's accuracy instead of saying "lost". A real loss while moving still shows as before.
- **Best spot / Dead spot "Show on map" works.** The buttons on the drive report did nothing on iPhone and Android (the report opens above the tab bar, where the button could not find it). They now close the report, open the Drive tab and centre the spot.

## [1.0.8+108] — 2026-12-09 — Fewer flood pings (Hybrid pinging)

- **Smart pinging now works like MeshMapper's Hybrid mode.** Where the network map already shows recent coverage (a repeater heard a ping there in the last 14 days) or this drive already covered the spot, an automatic ping sends a zero-hop discovery request instead of a #wardriving channel message. Only repeaters in direct range answer and nothing is re-sent across the mesh. The spot is recorded with the repeater that answered and its signal both ways. If no repeater answers, the spot is a gap after all and the usual flood ping goes out.
- Gaps and new areas flood as before, because that flood is how repeaters farther away show up. Manual pings always flood.
- Discovery pings are at least 30 s apart, because repeaters answer only 4 discovery requests every 2 minutes. Needs radio firmware 1.10 or newer; older radios keep the old Smart pinging (skip spots this drive already covered).
- Settings > Wardriving > Smart pinging explains the new behaviour.

## [1.0.7+107] — 2026-12-09 — Propagation Lab wording

- **"Duct possible" next to a short range now makes sense.** The Propagation Lab's top card says the hour in the site's own sentence: extra range is the average bend of the lowest 300 m, while "duct possible" comes from one thin, sharp layer, so an hour can read "3% shorter" and still have a duct possible. It also says how often weather balloons confirmed these calls over the last 30 days ("about 4 in 10"). Same words as meshsonar.com/propagation.
- CarPlay's Propagation tab adds a "Duct possible" row, and its Range row reads as the radio horizon, like the site. Siri's "What's the range tonight" explains a possible duct the same way.

## [1.0.6+106] — 2026-12-08 — Propagation Lab

- **LoRa conditions is now Propagation Lab**, matching meshsonar.com/propagation (the site's new name and address; /conditions still works). The Tools entry, the screen title and the "Open Propagation Lab" Siri screen use the new name.
- The wardriving ping note about tonight's radio outlook now links to /propagation.
- The CarPlay tab is called Propagation.

## [1.0.5+105] — 2026-12-08 — Name editor fix

- **Editing your callsign or display name** (Settings > How you appear): with the keyboard open the field was squashed to a sliver under the title, while Save and Cancel took the room (reported on Android). Short edit sheets now grow to the full height above the keyboard, so the field always shows whole, and the buttons no longer leave room for the home bar that the keyboard covers. On a very short window the title, field and buttons scroll together instead of overflowing.
- The callsign keyboard now starts in capitals.

## [1.0.4+104] — 2026-12-08 — CarPlay: Drive here, map layers, conditions

- **Drive here (new car tab):** the places near you worth driving, nearest first: "Silent spot" (pinged, no repeater answered) and "Not driven yet" (nobody has mapped it), with the distance and direction in your units. Tap one for why it matters, **Directions** (hands off to Apple Maps) and Start drive. The same rules as the site's Drive next.
- **Map layers:** a Layers button on the car's map switches between Repeaters near you, My repeaters and Spots to drive (orange rings for silent spots, dashed grey rings for places nobody drove). MeshSonar remembers your choice.
- **Conditions (new car tab):** the radio outlook where you are in meshsonar.com/conditions' words (Normal range, Some extra range, Good extra range, Ducting likely), the score, how much farther signals carry, until when, and the best hour ahead. Refreshes every 10 minutes.
- **Drive and Radio share one tab** (the radio is there to drive with); the car shows Map, Drive here, Drive, Conditions and My repeaters, dropping the last ones on cars that allow fewer tabs.
- Distances on the map follow the phone's units (miles in the US).
- **Map pins carry their labels** like MeshSonar's own drive map: the repeater's short name under its dot, and after a ping the repeaters that heard it get a bright green ring with the signal ("−7 dB"). (CarPlay driving task apps can't draw lines or their own map; that needs Apple's Navigation category.)
- **Siri, hands-free:** "How are my repeaters in MeshSonar" (all OK, or which one is quiet and since when), "What's the range tonight in MeshSonar" (the outlook where you are and the best hour ahead), "Take me to a spot that needs coverage in MeshSonar" (says the nearest gap and opens Apple Maps). "Send a ping" now waits for the answers and says who heard it ("Heard by 3 repeaters, best Ridge Top"); "Stop drive" says what the drive did (minutes, pings, percent heard).
- **CarPlay pings in words:** Send a ping on the car screen shows "Listening for repeaters…" (cars on iOS 26.4 or later), then who heard it, and the map's pins for those repeaters turn green. An optional "Say who heard each ping" switch on the Drive tab reads each ping's result aloud, softly over your audio (off by default).

## [1.0.3+103] — 2026-12-08 — CarPlay map of nearby repeaters

- **CarPlay now shows a map.** Apple approved MeshSonar as a CarPlay driving task app. The Map tab shows Apple's map with the 12 repeaters that matter near you as pins: your own first when they are close, then the nearest. Green means OK or it heard a ping of this drive, yellow Weak, red Quiet, grey not heard yet. Tap a pin for its status, when it was last heard and how far it is, with Send a ping and Start or Stop drive. The pins follow you, updating once a minute (Apple's limit).
- **Car tabs:** Map, Drive, Repeaters and Radio.
- **Chats on the car screen are gone**, because Apple lets an app hold one CarPlay category. Siri still reads and sends mesh messages ("Read my MeshSonar messages"), on the phone and in the car.
- Drive and Radio refresh every 10 seconds while shown (Apple's limit for driving task apps).

## [1.0.2+102] — 2026-12-07 — CarPlay polish

- **CarPlay Drive tab, first on the car screen:** how long you have been driving, pings sent and the share heard by a repeater, and the last ping (how many repeaters heard it and the best signal), with Start drive, Send a ping now and Stop drive. It refreshes every 5 seconds.
- **CarPlay Repeaters:** each repeater now has a green, yellow or red dot for OK, Weak or Quiet (it was a plain black circle).
- **CarPlay Radio:** with no radio connected, a "Connect my radio" button tries your saved radio from the car screen.

## [1.0.1+101] — 2026-12-07 — CarPlay

- **CarPlay**, approved by Apple for messaging. MeshSonar on the car screen has four tabs:
  - **Chats:** every chat, newest first, with unread dots. Tap one and Siri reads the new messages aloud, then takes your spoken reply.
  - **Contacts:** the people and rooms on your radio, including ones you have never messaged. Tap one to send a message by voice.
  - **Radio:** whether your radio is connected and how the drive is going, with buttons to announce yourself nearby or through repeaters, start or stop a drive, and send a ping.
  - **Repeaters:** My repeaters with OK, Weak or Quiet and when each was last heard, worst first.
  - As Apple requires, the car screen never shows message text: Siri reads it to you.

## [1.0.0+100] — 2026-12-07 — MeshSonar 1.0: My repeaters

- **My repeaters.** One page for the repeaters and rooms you claimed or starred, in every region: a word for each (OK, Weak or Quiet), worst first, with when it was last heard, what it relayed in the last day, its uptime over 7 days, how many listening stations hear it and its signal. Open it from Contacts (top row), Tools > Your network, or a repeater's page. Tap one for its page: health, neighbours, traffic, reach, and "Manage it over your radio" for battery, settings and restart.
- **Alerts when a repeater goes quiet (iPhone).** Turn them on once and MeshSonar watches your repeaters from every listening station, day and night, even with the app closed. You get one notification when a repeater has been silent for the time you pick (1 to 24 hours, 6 hours by default; a repeater usually heard less often gets a longer wait) and one when it is back on air. Turn it off for any one repeater on its page. Tapping the alert opens that repeater.
- **Siri everywhere.** Ask Siri to send a ping, check your drive, read or send messages, send an Announce, open any screen, or zoom the map.

## [0.67.0+99] — 2026-12-07 — MeshSonar notes in wardriving pings

- **A short MeshSonar note now and then on drive pings.** The first ping of a drive, about every 15 minutes (12 to 18), and the last ping carry one line after the ping's tag, such as "Out mapping Columbus coverage. Live map: cmh.meshsonar.com". The drive's region picks the city and the link; with no known region the note names no city and links meshsonar.com. Drives under 10 minutes get only the start note, no note repeats within a drive, and the airtime limit counts the real length, so a busy channel never gets more traffic. On by default; turn it off in Settings > Driving > "Add a MeshSonar note now and then".

## [0.66.0+98] — 2026-12-07 — Apple Watch app, and the radio one tap away on every tab

- **Apple Watch app (version 1, linked to the phone):** your chats with unread counts, a radio and drive line at the top, a thread view with Delivered / Not delivered, and replies by dictation, Scribble or a quick reply. The iPhone keeps the radio; the watch asks the phone. Install it from the Watch app on the iPhone (My Watch > Available Apps).
- **Radio button on every tab:** Chats, Contacts, Tools and Settings show the radio in the top bar (orange Connect, a spinner while connecting, the radio's name with a green dot when connected). One tap opens the radio page: saved radios, nearby radios, Wi-Fi, and for a connected radio its battery, Radio settings, Announce and Disconnect.
- **The "They need to add you as a contact" note is gone** (from 97).

## [0.65.0+97] — 2026-12-07 — Messaging like the official MeshCore app, and a Planner that matches the site

- **Messaging now works like the official MeshCore app:** same retry timing, Copy path and reverse path, keep screen on, unread count on Back.
- **Auto-connect at launch keeps working** even when notifications fail to start; the failure goes to the log instead of leaving you with no saved radios.
- **Planner: chance a packet gets through.** Each link check gives the chance from its margin with normal fading (heard links at least 90%), the same formula as meshsonar.com/plan.
- **Planner: line of sight in plain words.** "Clear" (60% or more of the Fresnel zone open), "N% open" or "Blocked N%", as on the site; never a negative percent.
- **Planner: land cover.** Radio and trees can show trees, buildings and water on the map (zoom in), the same land cover map the estimate reads.
- **LoRa conditions: "Duct possible".** Hours where the lab's balloon-checked signal says a duct may form show as "Duct possible", below "Ducting likely". The outlook words now match the site: Normal range, Some extra range, Good extra range, Ducting likely.

## [0.64.0+96] — 2026-12-06 — Siri phrases, and the site's map colours

- **Siri:** the app now ships example phrases for sending, reading and marking messages ("Send a message to Bob with MeshSonar", "Read my MeshSonar messages"), which Apple asked for after builds 94 and 95 (ITMS-90626).
- **Map colours match meshsonar.com:** the backup (redundancy) layer runs red for one repeater to green for four or more; packet lines use the site's colours (Group text green, Direct message gold, Path orange); the topo map uses the site's new neutral greys.
- **No teal left:** your own chat bubbles are orange; the packet inspector and plan markers lost their violet and cyan.

## [0.63.0+95] — 2026-12-06 — The new MeshSonar look, and the same words as the site and radio

- **New look.** The platform colours from meshsonar.com: one signal orange accent on graphite (dark) or a burnt orange on light grey (light), white or ink for your own position, square 4 pt corners, hairline borders and no shadows. Percent heard is now an orange ramp. Friend pins are cobalt blue. No purple or teal anywhere except the logo.
- **Same words everywhere.** "Advert" is now "Announce", as on the radio's own screen in firmware 2.1 ("Announce nearby", "Announce to the mesh"). Tools use the site's page names: Path inspector, Trace viewer, Packet decoder, Scope audit and LoRa conditions. Times follow the phone's 12 or 24-hour setting, and units follow the phone's region unless you pick them in Settings.
- **Discord.** About and Help link to the MeshSonar Discord, to talk with drivers and operators.
- **Map layers show the radio settings first** (for example "910.525 MHz / 62.5 kHz / SF7"), since radios on other settings cannot hear each other and the map shows this one.
- **Planner radio model matches the site.** The link budget, sensitivity, airtime and mesh analysis (groups, cut stations, bridges, routes) now run on the same formulas as meshsonar.com/plan, checked against the site's own results.
- **No more lost messages on a slow link.** A message the radio sends after the app stopped waiting is now kept, not dropped. With radio firmware 2.1.2 the radio also keeps every message until the app has it, across Bluetooth drops, app switches and restarts.
- Fixed a rare crash when the app closed while it was reconnecting to the radio.

## [0.62.0+94] — 2026-12-06 — Siri messaging, ready for CarPlay

- **Siri reads and sends mesh messages.** "Read my MeshSonar messages" reads the unread ones aloud, oldest first, with who sent them and in which channel or room; "Send a message to Bob with MeshSonar" (or to a channel or room by name) sends what you say over the radio, queued like a message typed in the app. Messages Siri read are marked read and their notifications cleared. iOS asks once for Siri access, at the moment you allow message notifications.
- **CarPlay (switches on when Apple grants MeshSonar the CarPlay messaging entitlement).** A Chats list on the car screen: each conversation with its unread dot, kind (direct, channel, room), unread count and time, pinned chats first. Tap one and Siri reads it and offers to reply. Message text never appears on the car screen, as Apple requires; message notifications are allowed in CarPlay, where iOS announces the sender only. With no radio connected the list says so.
- Notification replies, Siri and CarPlay now share one send path, so all three queue the message and mark the chat read the same way.

## [0.61.0+93] — 2026-12-06 — Conditions map, and the Planner learns from drives

- **Conditions map.** Tools > Conditions now has a map of the US and Canada with the lab's 915 MHz outlook for each hour (a slider runs from the last day's analysis into the forecast), last night's long links as lines, and your spot. The colours are the same as on meshsonar.com/conditions: blue 10-25% further, yellow 45%, red 80% and more, orange-red where a duct traps 915 MHz.
- **Planner: signal from drive data.** Link checks now show the expected signal from the LoRa Lab model fitted to real drive echoes ("Heard at about -115 dBm, give or take 13 dB, 15 dB above what the radio can decode"). When an end is a repeater we have driven, the estimate uses that repeater's real power, antenna and height. The wording matches meshsonar.com/plan. Shown whenever the server sends it; nothing changes on older servers.
- **Conditions shows the math.** At the bottom of the page, "How it is worked out" steps through this hour's numbers: the bending factor k, the radio horizon of a 10 m antenna in standard air and now (with a picture of both rays over the earth's curve), extra range = (√(k ÷ 1.33) − 1) × 100, the duct test (−157 N/km), and how those make the 0 to 10 outlook.
- **Largest text** (from the build 92 SE tour): the Contacts map filter labels shrink to fit instead of "Repeat…", the map line keeps the count and drops the hold hint (VoiceOver still announces it), and a Conditions hour is one line.
- **Find sites: build together, and weak spots.** The best few spots to build as a set, with the overlap taken out and which repeater each joins through. Below the list, repeaters whose loss would cut others off the mesh, each with "Find a backup", which looks for redundancy sites around it as meshsonar.com/plan does.
- **Planner offline.** The lab's model v1 now runs on the phone too (checked against the lab's 60 reference paths), so a link worked out without the server still shows the drive-data estimate. Saved answers keep the estimate and the mesh route.
- **Planner: the mesh route.** When two known nodes have not heard each other directly but the mesh already joins them, the link check says how: "Not heard directly, but packets get there in 3 hops: A → X → Y → B (weakest hop −8 dB SNR)."

## [0.60.0+92] — 2026-12-06 — Contacts map and radio Conditions

- **Contacts map.** A map button on the Contacts tab shows every contact that shares a position, with an All / People / Repeaters / Rooms switch. Tap a pin to message the person or room, or to open the profile. Press and hold anywhere on the map to set your radio's advertised position there, as the official app does. Contacts at 0,0 or blocked are left off.
- **Conditions** (Tools > Coverage). Will radio reach further than usual tonight? The tropospheric outlook for where you are, from NOAA HRRR weather through the MeshSonar LoRa Lab: now (outlook 0 to 10, k factor, extra range, whether a duct traps 915 MHz), the next hours, last night's long links, and how often the outlook matched what our observers heard. Needs the internet, not the radio. Until the site publishes the data for your area, the page says so.

## [0.59.0+91] — 2026-12-06 — Largest text on an iPhone SE

The build 90 simulator tour on an iPhone SE looked fine at normal text. At the largest accessibility sizes, words broke
mid-word and chrome filled the screen. Fixes:

- **List rows** (82 screens, through AppListTile / AppSwitchListTile in lib/ui/design/adaptive_tiles.dart): from AX2 up, a row drops its icon column and its chevron, so titles get the full width ("Leaderbo / ard", "Telemetr / y" and "Auto-connec / t" are whole words again). Status dots, number badges, avatars, values and switches stay. The screens the widget-ban lint still tracks keep plain ListTile until they move to Cupertino rows.
- **Tab bar**: on phones narrower than 400 pt the labels stay at their normal size, as iOS's own tab bar does ("Contact / s" and "Setting / s" wrapped on every screen).
- **Not-connected banner**: from AX2 it is one strip, at most 2x text, and the whole strip is the Connect action. It used to take about a third of the screen.
- **Leaderboard**: at the largest text the rank leads the name and the distance leads the line under it (rows read "S…"). The 30 days / All time and region switches now wrap instead of showing "30 d… / All ti…".
- **Planner**: the sheet's text stops at 2x (each big button took a whole screen) and the map chips stop at 1.3x (they ran into the status bar). The one-time map tip now sits under the top chips instead of over them, at every text size.
- **Map panel headers** (Network explorer's Live and others): one line of chrome, with text at 1.5x at most ("Li… 3 pac…").
- **Account**: the "No key" badge moves under "Driver key" when there is no room ("Driv / er / key").

## [0.58.0+90] — 2026-12-06 — Core companion basics: reconnects

Andy found that messages stored on the radio were lost on reconnect (fixed in build 89). This build checks the other things a
standard MeshCore companion does by itself when the link comes and goes.

- **Reconnects after a Bluetooth drop.** Walk out of range or reboot the radio and the app now reconnects to your starred radio by itself (the same 1 to 30 s retries as at launch, about two minutes, then "Could not reach…" with a Reconnect button). Before, it waited until you left the app and came back, unless a drive was running. Settings > Radio > Auto-connect Off turns it off. Pressing Disconnect never triggers it.
- **Rooms log in again by themselves.** Opening a room you logged in to before logs in again with the saved password ("Logging in with your saved password…"), so its posts come in without a tap. Not when the saved password is behind Face ID, so there is never a surprise prompt. If it fails, the bar offers Log in to post as before.
- Tests: a drop reconnects (Always), not when Off, not after Disconnect, not during a drive's own reconnect; the room bar joins with a saved password and falls back when the login fails.

## [0.57.0+89] — 2026-12-05 — App overhaul, pass 7: small phones first

TestFlight build 89 carries 0.54.0 to 0.57.0 (builds 86, 87 and 88 were not uploaded on their own).

- **Fixed: messages your radio stored while the phone was away were lost on reconnect** (Andy, 2026-12-06). The app asked the radio for its stored messages (SYNC_NEXT_MESSAGE, which removes each one from the radio as it hands it over) the moment the connect handshake ended. That was before the chat store was bound to the new connection, so the messages were taken off the radio with nowhere to save them. Now nothing leaves the radio until the chat store is ready. The drain asked for at connect waits for it, then pulls every stored message (channels and direct) into Chats. A test reconnects to a simulated radio holding two channel messages and a direct message and checks all three are saved and the radio's queue is empty.

- **Small phones first** (Andy: most people use phones; iPad room is a bonus). Checked on an iPhone SE (375 x 667, the smallest iPhone iOS 18 runs on) at normal, 2x and 3.1x text, light and dark:
  - Contacts: the select bar (press and hold a contact) ran off an iPhone SE even at normal text. It is two lines now: the count with Done, then Favourite and Remove.
  - Chats: the composer's "Radio not connected" note squeezed into a one-word column that filled the screen at the largest text. The Connect button now goes under the note when there is no room.
  - Reactions: the chips under a message keep their small look, but each is now a full 44 pt tap.
  - Connect: at the largest text sizes the rows drop their icon badge (a row was six letters wide and taller than the screen), and a sheet's title scrolls with its body so the title and the button can't fill a short sheet.
- New tests for the Wi-Fi address sheet, multi-select, reactions, People heard here and Battery type, each on a small phone at large text.

## [0.56.0+88] — 2026-12-05 — App overhaul, pass 6: native Analytics pages

- **Five Analytics pages are now drawn by the app** instead of website pages in a web view: **RF / Signal** (median SNR and RSSI, packets per hour, the SNR and RSSI spread, packets and signal per kind, noise floor per observer; 24 hours or 7 days), **RF Health** (each observer's noise now and over 24 h, airtime and battery, noisiest first), **Node counts** (by status and role, most active, best heard and most observed nodes, each opening its node page), **Roles** (nodes, heard in 24 h and wrong clocks per role) and **Clock Health** (how many clocks are right or wrong, the worst nodes with "7 min fast" style offsets). Built for small phones first: one column, figures that wrap, bars instead of wide charts; checked at 320 pt wide with 2x text in light and dark. They load when opened and on pull to refresh, and say plainly when offline or when a region has no such figures yet. `lib/core/v1/insights_pages_api.dart`, `lib/ui/network/analytics/insights_pages.dart`.

## [0.55.0+87] — 2026-12-05 — App overhaul, pass 5: telemetry history

- **Telemetry history.** Every battery and sensor answer from your radio or a contact is kept on the phone (up to 200 per node, 100 nodes, 90 days) and survives a restart. Tools > Telemetry shows a History card from the second answer: battery, temperature, humidity and pressure, each with the latest value, the range and a small chart, plus Clear history. Positions are never kept, and Delete my data clears it all. `lib/radio/tools/telemetry_history.dart`, `lib/ui/tools/telemetry_history_card.dart`.

## [0.54.0+86] — 2026-12-05 — App overhaul, pass 4: hide senders, battery type

- **Channel info > People heard here.** The people who wrote in a channel lately, most active first. Tap one to hide their messages: from then on their channel messages are dropped as they arrive, on every channel, with no unread count and no notification; what was already stored is hidden too. Tap again to show them. `lib/chat/blocked_senders.dart`.
- **Battery type.** My radio > Battery & storage > Battery type: Li-ion / LiPo (most boards) or LiFePO4, which has a much flatter curve. The charge estimate everywhere uses it.

## [0.53.0+85] — 2026-12-05 — App overhaul, pass 3: Live Activity, Siri, widget, reply from notifications

- **Drive Live Activity.** While driving, the Lock Screen and Dynamic Island show the drive time, pings heard of sent, repeaters heard, distance and the status line; it updates after every ping and ends with the drive. Tapping it opens the Map. `ios/MeshSonarWidgets`, `ios/Runner/DriveActivityChannel.swift`, `lib/platform/drive_live_activity.dart`.
- **Siri and Shortcuts.** "Start a drive in MeshSonar", "Stop the drive in MeshSonar", "Open MeshSonar chats" (App Shortcuts, no setup). They open the app on the Map or Chats; Start needs a connected radio and says so when there is none. `ios/Runner/DriveIntents.swift`.
- **Home-screen widget.** Start drive and Chats buttons (small, medium, and a Lock Screen circle).
- **Reply from a notification.** Message notifications have a Reply field (iOS and Android). The reply is queued like one typed in the app, the conversation is marked read and its notification removed.
- **Rx log shows text on your own channels.** A channel message on a channel you have joined reads "Public: Alice: hi"; other channels and direct messages stay sealed, and the export still carries headers only.
- `meshsonar://drive/start`, `meshsonar://drive/stop`, `meshsonar://drive` and `meshsonar://chats` links do the same as the Siri phrases.

## [0.52.0+84] — 2026-12-05 — App overhaul, pass 2: Wi-Fi radios, reactions, contacts tools, smart pinging

- **Wi-Fi radios.** Connect a radio running the MeshCore Wi-Fi companion firmware by its address (Connect a radio > Connect over Wi-Fi; port 5000 unless you type another). The same companion protocol as Bluetooth, framed as the USB serial companion frames it (`<` + 16-bit little-endian length to the radio, `>` from it). The radio is saved and reconnects like a Bluetooth one, including mid-drive. `lib/radio/tcp_transport.dart`.
- **Emoji reactions and Reply.** Long-press a message: React (a row of common emojis, or any emoji) and, in channels, Reply (puts `@[name]` in front of your text, as the official app does). Reactions use the MeshCore One wire format, so MeshCore One and meshcore-open users see them and theirs show here: one chip per emoji under the message with a count; tap a chip to add the same. Chats list previews and notifications read "Reacted 👍" instead of the raw code. Rooms are left as they are. `lib/chat/reactions.dart`, `lib/ui/chat/reaction_picker.dart`.
- **Contacts: pick several.** Long-press a contact to start picking; the bar at the top favourites, unfavourites or removes every picked contact at once. Search with `<` and the start of a key (`<a1b2`) to match keys only.
- **Smart pinging (Settings > Driving, on by default).** An automatic ping is skipped in any ~250 m cell where this drive already has two pings that two or more repeaters heard: no more pinging the same block in traffic or on a loop. The status line says "Well covered here: next ping in a new area". Manual pings always go. `lib/core/smart_ping.dart`.
- **First run:** "Look around without a radio" opens the Map; the connect page says where the Bluetooth PIN is (on the radio's screen, or 123456 on radios without one) and that Wi-Fi radios connect from the same page.

## [0.51.0+83] — 2026-12-05 — App overhaul, pass 1: new tabs, simpler Settings, GPL

- **Five tabs, laid out like a MeshCore companion app: Chats, Contacts, Map, Tools, Settings.** The app opens on Chats. Chats holds direct chats and channels. Contacts holds people and, under Nodes, the radio's repeaters, rooms and sensors (More > Radio until now). Map is the Drive tab. Tools gathers Drives, Planner, Network explorer, Trace path, Discover nearby, Adverts, Rx log, Noise floor, Telemetry, Observers and Leaderboard in one list; Planner and Network explorer open from it with a back button. Settings is the old More tab. `lib/ui/shell/shell_controller.dart`, `lib/ui/shell/tools_tab.dart`, `lib/ui/shell/chat_tab.dart`.
- **Settings is a short list of sections you tap into** (Radio, Messages, Driving, Map & display, Sharing & privacy, Account, Storage & diagnostics, About), each with a one-line summary, instead of one long page. Search still finds every row and opens it in place. Everything about the radio is now in Settings > Radio: Set up my radio, the MeshSonar radio, My radio's settings, auto-connect, saved radios and antennas. Help moved to Settings > About > Help.
- **No privacy disclosure sheet.** The first-run privacy page and the sheet that listed every data category are gone. The intro says in one line what is shared and where to turn it off; the switches in Settings > Sharing & privacy decide, as before (all opt-out). Privacy policy, terms, Delete my data and account deletion stay. The on-air ping position offset is unchanged.
- **Licence: GPL-3.0-or-later** with an added permission (GPL section 7) to ship through the App Store and Google Play. Versions up to 0.50.x stay MIT (`LICENSE-MIT-PRIOR`). Settings > About shows the notice and links to the full text.
- Text across the app that pointed to "More > Radio", "the Drive tab" or "the Network tab" now names the new places.

## [0.50.0+82] — 2026-12-04 — MeshSonar radio hand-off protocol v2

- **No packets lost while the app is behind (firmware 0.4+).** BK_INFO now carries version 2; a 0.4 radio answers a 22-byte BK_INFO_RESP and journals every packet, pushing each one as LIVE_REC (0xEE). The app publishes it at QoS 1 with the radio's time and acks it after the broker's PUBACK; anything not published (app behind, offline, rate) stays on the radio and comes through the backlog later. One copy per packet; LOG_RX is not published in a v2 session. Radios on 0.3 (21-byte reply) and 0.2 keep the old behaviour; stock MeshCore radios are unaffected. `lib/radio/radio_backlog.dart`, `lib/core/mqtt/radio_handoff.dart`; docs/PROTOCOL.md section 18.

## [0.49.0+81] — 2026-11-29 — MeshSonar radio: Bluetooth hand-off and Bluetooth file transfer

- **Re-pair MeshSonar Firmware 0.3.0 radios once.** Firmware 0.3.0 moved the radio to NimBLE Bluetooth, so a radio paired with an older firmware has to be forgotten and paired again once (iPhone/iPad: Settings > Bluetooth > the radio > Forget This Device; Android: Settings > Connected devices > the radio > Forget), then Connect radio in the app. Radios on stock MeshCore firmware are not affected.
- **MeshSonar radio hand-off (phone side).** A connected MeshSonar radio hands the packets it logged to flash to the app over Bluetooth (BK_INFO / BK_GET / BK_REC / BK_DONE / BK_ACK, `lib/radio/radio_backlog.dart`); the app publishes each one to `mqtt.meshsonar.com` as the radio (radio-signed JWT, `meshcore/{IATA}/{KEY}/packets`, the firmware's exact JSON with `"backlog":true` past 55 minutes) and acks it back only after the broker's PUBACK. 60 backlog messages a minute, foreground only. Live packets are published the same way when the radio's share mode says hand-off. `lib/core/mqtt/radio_handoff.dart`.
- **No double uploads.** While a MeshSonar radio that shares by itself is connected, the phone-key observer does not send its packets too (`observerSharing`); outside MQTT feeds are unchanged.
- **MeshSonar radio page:** "Hand-off: N waiting, last sent X ago" and an "Open Wi-Fi transfer" button (WEB_OPEN 10, shows the radio's address).
- **Bluetooth file transfer to a MeshSonar radio.** The radio page now offers "Over Bluetooth (uses this phone's internet)" next to "Over Wi-Fi". Over Bluetooth the phone downloads a map pack (the region nearest the phone by default, or any US region from the list) or the radio board's stable firmware from meshsonar.com, checks its SHA-256, and sends it over the BLE companion link with progress, cancel and resume (FX_BEGIN / FX_DATA / FX_END / FX_STATUS, at most 8 KB unacked); firmware ends with a restart. "Save radio log" downloads the radio's packet log over Bluetooth and shares the file. The backlog hand-off pauses while a transfer runs. `lib/radio/radio_fx.dart`, `lib/core/msradio/radio_file_transfer.dart`, `lib/core/msradio/radio_downloads.dart`, `lib/ui/msradio/ms_ble_transfer_screen.dart`; docs/PROTOCOL.md section 18.
- **No firmware downgrade over Bluetooth.** The Firmware section compares versions numerically: "Update to X over Bluetooth" only when the published stable X is newer than the radio, "Send X again over Bluetooth" only when they are equal, and "This radio runs a newer version than the published one" with no send button when the radio is newer (a 0.3.0 radio while the stable feed still says 0.2.0).
- **Transfer downloads in the core layer.** The Bluetooth transfer's downloads (map pack catalog and the board's firmware feed under `https://meshsonar.com/firmware`) make their HTTP client in `lib/core/msradio/radio_downloads.dart`, which is on the hosts allow-list (`test/integration/hosts_static_test.dart`); the screen no longer makes one. "Cancel the transfer first." is an app toast, not a SnackBar.
- **MeshSonar radio: Lua apps and RF tools retired** (removed from the radio firmware in 0.3, owner's decision 2026-11-28). The Lua apps screen (catalog, install, run, upload) and the RF tools screen (spectrum scan, signal probe, Probe now) and their rows on the MeshSonar radio page are gone, with their API calls (`/apps*`, `/probes`, `/probe/now`, `/spectrum*`, `/apps/upload`) and models. `status` is read without its old `apps` / `rf` objects; signal probe records that firmware 0.2 left in a radio's log read as unknown records and are not drawn on the log map, which now shows GPS points only. Use the Drive tab for coverage.

## [0.48.2+80] — 2026-11-28 — faster maps on Android, tablet layout

- **Tablet layout.** On a wide screen (side rail) the Network card and the Plan sheet no longer run under the Android gesture bar or taskbar; the first-run privacy page is sheet width on a tablet (#290).
- **Drive base map no longer stays blank at region zoom on Android.** Every Android network-capability event re-asked for every map tile, which stranded the tiles still being drawn; the map now does that only when the phone comes back online. Tile requests wait for a stalled answer, not for a slow one; the base map and its names pass share one request per tile.
- **Coverage tiles are kept on disk** (100 MB) and fetched again only when their layer's version token changes (`/api/coverage/meta` `tileVersions`; the global version when a server does not send them).
- **Lighter cell pictures on Android and tablets** (4 MP, repainted every 0.7 zoom levels); less work per frame in the base map and coverage layers. Map tile requests send `MeshSonar/<version> (com.meshsonar.app)`. Details: docs/MAP_PERFORMANCE.md.

## [0.48.1+79] — 2026-11-28 — Android test build; correct text on both platforms

- **Text that is right on every platform (copy audit, #287).** Android no longer shows iPhone-only words (iOS Settings paths, Keychain, Face ID, Low Power Mode, "this iPhone"); Android gets its own Settings paths. The Low Power Mode switch shows on iPhone and iPad only. Pairing with a MeshSonar radio names the app "MeshSonar Android" on Android ("MeshSonar iOS" on iPhone/iPad, unchanged). Listen window text says ten seconds (the default); stale menu paths fixed.
- **Android:** everything below (first build, permissions, GPS provider, system Back, upload-key signing).

- **First Android build.** Plugin subprojects compile against SDK 36 (`android/build.gradle.kts`); the debug APK builds and runs on an API 36 arm64 emulator (#280).
- **Bluetooth permission is asked for.** Android 12+ grants Nearby devices only at run time and neither BLE plugin asked, so Connect said "not allowed to use Bluetooth" with no prompt. Both scanners now ask first (`requestAndroidBlePermissions`).
- **No Google Location Accuracy loop.** Every Android location request uses Android's own GPS provider (`forceLocationManager`); Google's fused provider opened its Location Accuracy dialog on every request and declining it reopened it, so a drive could not start.
- **No stale "not allowed" after Allow.** Right after the person allowed Nearby devices, Connect still said Bluetooth was not allowed until Scan again (reactive_ble kept the status it read before the answer). A fresh grant now counts.
- **System Back works.** Back on a More page (Settings, Radio...) closed the whole app; it now closes the page. Back on Drive, Chat, Plan or More goes to Network first, and only Back on Network leaves the app.
- **Drive notification shows.** Starting a drive on Android 13+ asks for notifications, so "MeshSonar is recording a drive" is visible.

## [0.48.0+78] — 2026-11-28 — MeshSonar radio: control MeshSonar Firmware radios from the phone

- **MeshSonar radio page.** When the connected radio runs MeshSonar Firmware (firmware version `v1.18.0-ms<version>`), More > Radio shows a "MeshSonar radio" row with the version and a Paired / Not paired / Not on Wi-Fi chip. The page covers Pairing, Overview, Sharing and wardrive, Log and backlog (save the log to the phone, show GPS points and probes on a map), Map pack, Firmware updates, Lua apps, Radio screen and sounds (incl. PIN lock), Owner link (only while radio proof is offered), RF tools (spectrum scan, signal probe) and Apps paired with this radio. Contract: meshsonar-firmware `docs/APP-INTEGRATION.md`; PROTOCOL section 17.
- **Signed pairing over Wi-Fi.** The app checks the radio's Ed25519 signature with the Bluetooth key before anything is signed, builds the pairing text itself, and has the radio sign it over Bluetooth through a new guard that accepts only `meshsonar-app-pair:v1` texts with a fresh app nonce. Approval on the radio is the fallback. Tokens are kept in the Keychain per radio, never logged.
- **Stock radios unchanged.** Nothing new shows, runs or sends with a stock MeshCore radio; no local-network request is made.
- **Platform:** iOS local network usage text, Bonjour `_meshsonar._tcp`, `NSAllowsLocalNetworking`; Android cleartext for `*.local` only. New packages `bonsoir` and `file_picker` (MIT).
- **Simulator:** "Simulator with a MeshSonar radio" under Connect radio > No radio yet, with a fake local API that pairs for real.

## [0.47.0+77] — 2026-11-27 — Whole-app redesign; direct messages delivered the official MeshCore way

- **Direct messages follow the official MeshCore flow, item for item.** Each try passes its try number to the radio untouched, so try 5 is a new packet and is no longer dropped by the mesh as a copy of try 1. Up to 4 tries along the route the radio has, then one route reset, then up to 4 to everyone nearby (Settings > Messages > Message delivery: direct 1-4, flood 0-4, fallback on/off); with no route every try goes to everyone nearby. Each try waits the radio's own estimate x 1.2. A confirmation for ANY try turns the message Delivered, even after Not delivered. Each reply from the radio is matched to its command; a late or stray frame is thrown away. Confirmed Bluetooth writes. No more contact writes on connect (they could overwrite a route the radio learned). Try again sends a new message. A message still retrying shows "try n of m" with Cancel.
- **Removed, as Andy ordered:** route modes (Automatic / Keep this route / Always search) and "Choose repeaters yourself", reset-before-send, removing a contact from a full radio ("Your radio's contact list is full" instead), "Probably delivered (they replied)", and the "This route may be broken" card.
- **New in Chat:** "They need to add you as a contact before they can receive this" until a contact has confirmed a message; a message log per failed message (and Settings > Storage & diagnostics > Message log), exportable in UTC with no message text; message details list every try with the route the radio reported; an Unread filter and Mark all read with Undo; a thread opens at the first unread; Connect on the "Radio not connected" note; a people button in a MeshTrack group; route hops open their repeater; "Share my position" in a direct message (privacy zones and Exact/Approximate apply). Notifications say "Photo" or "Shared their position", never a raw address or key. Position updates in a channel that is not a MeshTrack group are one line and never unread. Signal in words; contact rows say "5 min ago". Long-press Send offers "By the known route" or "To everyone nearby".
- **Map:** the credit is a small "© OpenStreetMap (i)" pill at one fixed spot that never rides up with the panel; names keep clear of it. Basemaps Road (auto), Light, Dark, Topo and Satellite with real thumbnails; with coverage on, a cleaner data-first base and street names drawn above coverage. One colour per meaning: selected is teal, amber only warns, repeaters a neutral slate with a mast glyph, No reply a neutral slate (was red), the link line white, friends magenta, packet colours off the signal hues. Layers sheet regrouped in plain words; one Legend panel for Drive, Live and Plan, with the missing entries; a status pill ("Loading coverage", "Zoom in to see names"...); stale repeaters stay visible in dark theme; Reduce Motion honoured; thousands of ping dots in one paint pass. Small maps follow the chosen basemap and open the map of the tab you are in.
- **Drive:** Layers and Legend take the panel's place (the mini drive bar with Stop stays reachable). One status strip, 44 pt, two lines. "Where to drive next" and "Drives" rows in the idle panel. Start drive no longer waits for the antenna question: it records "Don't know" and the Antenna row stays to fix later. "Drive saved" row fits without shrinking text.
- **Network:** who heard a packet, grouped by observer, with every hop of every route and Replay on map; tool links next to the data they answer; observers list with All / Online / MeshSonar / Phone / Outside chips and a Stats block; "Private channel" everywhere; signal numbers like "11.8 dB"; the bell removed from node and observer pages; one native Overview, native My Repeaters and Status; admin-only website tools removed from the lists. Live opens with the latest 20 packets; Speed shows only in replay; Measured coverage is an opt-in layer on Live.
- **Website pages inside the app** take the app's dark or light look, its fonts and teal charts, the time setting, and plain words; double titles and the site's own sub-navigation are hidden; Hash Issues, Repeater Metrics and the Neighbor Graph are laid out for a phone.
- **Time:** one time format everywhere, following Settings > Map & display > Time zone ("My phone's time", default, or UTC). Server daily totals, diagnostic logs and exported reports stay UTC and say so.
- **Plan:** the mode comes first; one first-run card with three questions; Where to drive stands on its own; the tab remembers the last mode; "Add a spot"; Works / Marginal / Unlikely everywhere; figures under "The numbers"; the app's pickers; Saved plans in two taps from the plan-name chip; "spot" for a planned place, "repeater" for a real one.
- **More and Settings:** Notifications is now "Messages" (Message delivery, Quick replies, Return sends, Load photos); one Upload choice (while driving / when the drive ends / only when I tap Upload); Auto-connect is one switch; Sound and Quiet hours are left to iPhone Settings; "Upload" replaces "Sync" everywhere; duplicate rows and screens merged and renamed. The reconnect strip clears when a radio connects and has a Dismiss; Bluetooth-off and wrong-PIN advice point to the right place. The intro ends on "What MeshSonar collects" and lands on Drive after connecting.
- **Past drives:** one verdict line per drive (Good 80 %+, Patchy 40-79 %, Poor, Nothing answered, Listen-only); "12 of 40 uploaded"; a Report button on each card; one Share sheet (Report PDF, Summary, Spreadsheet, Drive file); one menu on card and detail; "Show on map" for best and worst spots; "Join the leaderboard"; radio charts folded into one-line readings; whole-step dB ticks.
- Server (site, deployed with this build): Map Definition v2 schemaMinor 10 (plain layer names and groups, legend detail, neutral No reply; v1 unchanged); observer figures passed to the app; the "operated by MeshSonar" observer flag (migration 0186); real "packets last hour" on Status; plain-word server sentences.

## [0.46.0+76] — 2026-11-25 — Simpler: offline maps and the moving-car lock removed; Drive panel and street map fixes

- **Offline maps are gone.** The downloadable region maps (Settings > Offline maps, the "Download on Wi-Fi only" switch, the Offline maps space row under Data & storage, the dashed pack outlines and the "Offline map: ..." line in Credits) are removed, with everything behind them: the pack list and downloads, the PMTiles reader, the pack map style and the coverage snapshots. Settings > "Map & offline maps" is now **Map**. The map works as before online: Road / Light / Dark / Topo / Satellite and coverage load over the network, and places you have already looked at are still kept in the ordinary on-device tile cache and drawn with a weak or no signal.
- **Maps already downloaded are deleted.** On the first launch of this build the folder older builds kept them in is removed, which gives the space back (about 50 MB for the Columbus map). Nothing else is touched.
- **Fix: the street map no longer goes away when a drive starts.** With iPhone Low Power Mode on (or the Saver battery mode), the Drive map dropped every basemap layer the moment a drive started and showed coverage on a plain grid: Saver included "Simple basemap while driving", and Low Power Mode switches the app to Saver by default. That switch, the preset behind it and the swap are removed; starting a drive never changes the map. The other battery settings are unchanged, and a saved battery profile from an older build still loads.
- **With no connection, every base map says so** ("No connection. The map shows only places you have looked at before."), not only Topo and Satellite; the "needs signal" note under Topo and Satellite in the base map picker is gone, since every base map now comes from the network.
- Under the hood: `NetworkKind` / `NetworkMonitor` moved to `lib/core/network_kind.dart`; the map health record no longer has `pack_covered_skipped`, `pack_hit`, `pack_miss`; the Map Definition's `offline` flag on a basemap is still accepted and no longer used.

- **The app no longer locks anything because the car is moving (the "someone else is typing" button in Chat and the keep-open switch on the Drive panel are gone everywhere).** Chat can always be typed and sent: the "Typing is off while the car is moving" notice, its button and the "Sending is off" refusal are removed. On the Drive tab the switch in the open panel and its caption are removed, the panel no longer closes itself after 15 s at speed, and the map inspector (the panel for a tapped cell, ping or repeater) no longer stays shut with "Open when stopped" and no longer closes itself after 12 s. A panel the person opened stays open until they close it. Removed code: the chat composer lock under `lib/chat/`, `lib/ui/drive/panel/auto_collapse.dart` (its ping debounce moved to `panel_dock.dart`), the drive-facts feed in `chat_wiring.dart`, the Drive tab's 1 s collapse timer.
- **iPhone: the Drive panel no longer floats above the bottom while the radio reconnects or is not connected.** After a launch with a saved radio, the strip "Reconnecting… <radio>" (and "Not connected … Reconnect" once it gave up) took room from the Drive tab while the Drive tab still left room for the tab bar: the panel hung a tab bar's height (128 pt on an iPhone SE, 162 pt on an iPhone with a home indicator) above the strip with the map showing under it, and the state was said twice. The Drive tab now shows the state once, in the Dock, sitting on the tab bar: "Reconnecting…" + the radio's name + Cancel, "Connecting…" + the radio's name + Cancel, "Not connected" + Connect radio (after the reconnect gave up: "Could not reach <radio>" under it). Other tabs keep the strip with its Reconnect button. The waiting-message warning still shows on the Drive tab and the panel now rests directly on it.
- **Drive Dock words that fit.** "Connect your radio to begin" (cut off on most iPhones) is removed: the button says it. "Looking for GPS - step outside if indoors" under "Connecting…" (wrong for a radio connect, and cut off) is replaced by the radio's name. "Connecting…" / "Reconnecting…" stay on one line at large text (two lines overflowed the row).
- **The panel no longer jumps while reconnecting with location off.** The "Location is off for MeshSonar" strip used to hide during each connect try and come back between tries, so the panel grew and shrank by 28 pt up to eight times in two minutes. It now stays.

- **Settings is half the size: 8 sections instead of 16, about 47 first-level rows instead of about 97.** Account, Radio, Driving, Map & display, Sharing & privacy, Notifications, Storage & diagnostics, About. Rare and expert rows sit one level down on named pages (Uploads, Battery details, Advanced, Units, Observer, What is shared, MeshTrack, Claimed radios, Server). "Share with MeshSonar" is one switch (it was under both Privacy and Observer). Nothing was removed: search still finds every row by its old words and old section name, and old links open the right page.
- **Every screen reviewed for iPhone: at least three improvements each** (fewer and plainer words that fit a 375 pt phone, 44 to 48 pt tap targets, one obvious next step in empty and error states, the things people look for first). Highlights: the Drive dock has bigger numbers and the largest Stop, the collapsed pill says why Start cannot run, a running drive shows about a third of the repeater names so the road reads (Layers > Labels > "All names while driving" brings them back), the stop sheet has "Stop and view report"; the Node page is about 3 screens instead of 19; Packets has a clearer filter sheet and says why 30d / 90d need a filter; Chat shows "Not delivered" in the list, Copy under a tapped bubble, a message button on every contact, and Pin / Delete in the conversation menu; onboarding reaches Connect on page 2; More is reordered; Device settings puts name and position first; the Planner says in one line what each mode is for.
- **Fixes found on the way:** one tap on "Reboot radio" rebooted at once, right above Factory reset (it now asks, in its own group); the in-app message banner covered the Network header and opened a chat on a tap meant for the strip (it is now 48 pt, ignores taps for its first 400 ms, and has an X); the Layers panel stacked on the Live panel; the collapsed Drive pill refused approximate location while the dock allowed it; "Bluetooth is off" on Connect had no way forward; packet filter text typed but not added was dropped; "Upload during the drive" read On while Saver held uploads; a plan could be saved with an empty name; several error states had no Try again.

## [0.42.0+72] — 2026-11-21 — Drive map tiles fixed; Network opens on Live

- **Drive map: the basemap changes when you pick one, and stays.** Every style (Chart, Light, Dark, Topo, Satellite) now has its own tile cache; before, they shared one, so tiles of the old style stayed on screen, two styles mixed, and after Satellite the other styles could show only street names. The old shared cache is deleted once at the first launch.
- **Drive map: tiles keep loading after Satellite.** Leaving Satellite used to close the map's connection, so every tile after that failed and the map went blank until the app was restarted. A few failed tiles no longer switch the map to "offline"; failed tiles are retried, and the map asks again by itself when the connection is back.
- **Drive map on an iPad:** tile requests beyond a small queue were dropped and stayed blank; the queue is now sized to the screen. Topo and Satellite also load inside an offline pack's area.
- **Coverage is steadier:** a zoom step keeps the previous picture until the new one is ready, so coverage no longer blinks out and back.

- **Network opens on Live; Home removed, its findings and overview are under Analytics.** The strip is now Live · Packets · Nodes · Channels · Observers · Analytics · Tools, and the Network tab opens on the live map. The Home section is gone. What it held: **Findings** ("What changed", "What needs attention") and **Region overview** are the first two rows of Analytics and open in place with a back arrow; the one-line summary is gone (the Live panel header already shows observers online and the packet count); the pulse chip in the header still opens the pulse sheet. Links to a region's home page (and `/pulse`) open Live.
- **All regions: Regions · Channels · Analytics · Tools.** It opens on Regions: the network summary, the search across every region, Back to your region, the busiest regions and Every region. There is still no world live map on the phone.

## [0.41.0+71] — 2026-11-21 — The app as a gateway to the site: Network first, one panel on every map

- **New tab order: Network | Drive | Chat | Plan | More.** A fresh install opens on Network. The tab you last used is still remembered, and a tab saved by an older build opens the same tab.
- **Network is the site in the app.** (It was the Analyze tab.) One header line: the region name (tap it to switch region), a pulse chip that says Normal, Unusual or No packet feed, a search button, and one menu with Share link and Export region report. Under it ONE strip you scroll sideways: **Home · Packets · Live · Nodes · Channels · Observers · Analytics · Tools**. The second bar at the bottom is gone, so the screen has room for the data. Home is the old Now, Live is the old Map, Observers is its own section, and Packets no longer has a separate Live list.
- **All regions.** The first entry in the region switcher shows the whole network: a summary, a search across every region, and the busiest regions of the last 10 minutes. Tap a region there to open its live map; it becomes your region. There is no world live map on the phone (battery and data).
- **Channels.** Read public channels of a region in the app: the channel list, a reader that shows new messages as they arrive while you look at it, message search, and Report a message. Private channels are listed but not opened.
- **Analytics and Tools.** The site's 17 Analytics tabs open inside the app, with no site menus around them, in dark, with a clear message and Try again when the phone is offline; they replace the seven old Insights screens. Tools has three native tools, **Path Inspector** (what route a list of hop prefixes most likely is), **Trace Viewer** (SNR at each hop and who heard a trace; a trace from your own radio opens here too) and **Prefix Tool** (is a hash prefix free for a new repeater), plus Decode a packet; the site's Scope Audit, Compare observers, Region definition and Status pages inside the app; and the radio tools, each listed once.
- **One look for a node, a packet and an observer.** Every "open repeater", "open packet" or "open observer" in the app now lands on the same new page, whichever screen you came from; the older duplicate screens are gone. A region with no packet feed says so instead of showing an empty list.
- **One kind of panel on every map (Live, Drive, Plan).** It sits at the bottom above the tab bar, its header is always visible, a tap or a drag opens and collapses it, it never dims the map, only one is open at a time, it starts collapsed on a phone and remembers how you left it. The Live map lost its three stacked bars: one header with status and packet count, one panel with the controls and the feed. On the Drive map, Layers, the legend and the inspector are panels now, so you can see the map while you switch layers; close them with their X or a tap on the map. The Plan sheet and the Drive panel use the same handle and the same words (Collapsed, Open, Full). The words and icon for the radio connection are the same on every surface.
- **More is shorter: nine rows.** Drives, Radio, Devices and keys, Leaderboard, Set up a repeater observer, Chat settings, Settings, Help, About. Rows that only jumped into Settings are gone (Claimed radios, Observer, Wardriving settings, Notifications, Privacy: all in Settings). **Help** holds How it works, Method, Colour legend, Report a problem, My reports and the Privacy policy.
- **Chat has three segments: Chats, Contacts, Channels.** Your radio's own lists (the radio card, nearby nodes, repeaters, rooms, sensors and the radio tools) moved from Chat > Radio to **More > Radio**, with Radio settings and region preset, Radio setup, Noise floor and Telemetry under them.
- **Links.** Every site address opens the matching screen in the app and Share link gives the site's address back: `/analytics/<tab>`, `/tools/...`, `/channels/<id>`, `/pulse`, `/scope-audit`, `/status`, `/live`, as well as packets, nodes and observers. Old Insights links open their Analytics tab.
- **Fix: TRACE packet hash.** The app now computes the hash of a TRACE packet the way the firmware does, so a trace you run on your radio matches the server's copy of it. Other packet types are unchanged.
- **Fix: the tab bar is no longer too tall.** On phones with a notch or Dynamic Island the bar at the bottom carried a blank band above its icons, as tall as the status bar (62 pt on an iPhone 17 Pro). It is gone, so every tab shows that much more.
- **Fixes on the way:** Try again on three lists no longer trips an error in debug builds; a cancelled page load or a closed connection is no longer reported as a problem.
- **Packets on the phone.** Network > Packets reads `/v1/packets`: one row per packet with its observer count and best SNR, tap the arrow to see who heard it, endless scrolling (no row cap), pull to refresh, Live / Paused, time-window chips, and a filter sheet with every filter (type, route, observer, node or hop code, hash, channel, scope, hops, SNR, our observers or outside feeds) plus the filter-language text box with suggestions, its mistakes shown with their position, and saved filters on the phone. The list state is a link (`/packets?type=...&filter=...&window=...`). A packet opens a detail with the decoded fields, the path with each hop's confidence said plainly (unique, likely with its score, ambiguous with the candidates, unknown), who heard it, share and copy hex, and a colour-coded byte inspector (tap a field to light its bytes, tap a byte to light its field). **My radio** (with a radio connected) lists what your radio heard, decoded on the phone into the same views, and says "Also heard by the network" / "Your radio heard this too". **Decode a packet** decodes pasted hex on the phone. Until the server's `/v1` is live the list and detail use today's packet reads, say which filters they cannot apply and that bytes are not sent yet; offline they show the saved copy with its time.
- Under the hood: one typed `/v1` client (`lib/core/v1/`: envelope, error codes, cursor paging, ETag) with `summary`, `pulse` and `regions`, falling back quietly to today's endpoints until `/v1` is live.

## [0.40.0+70] — 2026-11-17 — Battery: modes, settings and less waste; one Drive layout

- **Settings > Battery.** One mode picker (Max data, Balanced, Saver; Balanced is the default; changing any knob shows Custom) and every power knob under it: keep screen on (always / Drive tab only / never), map smoothness (120/60/30 Hz), drive GPS precision, pause GPS when parked, end a drive left open (parked or no radio; the drive is saved, with a notification), compass (always / auto / off), radio message check rate (front and locked), observer uploads when locked, upload during a drive, radio and phone stats rate, and a simple basemap while driving. "Use Saver when iPhone Low Power Mode is on" (default on). "What's running now" lists what is using power at the moment, each line linked to its setting. Diagnostics has a Power counters card.
- **Drive report: Battery line.** "Battery: 82% → 61% (−21% in 1 h 40 min, −12.6%/h), mode Balanced", from the phone battery samples already recorded; the mode in force at drive start is saved with the drive.
- **Less waste, same data:** the screen stays on only while the Drive tab is in front (Balanced); the compass runs only when needed and without a 100 ms timer; the map loop is capped and settles when parked; hidden tabs no longer rebuild on every GPS fix; drive clocks stop when not visible; the radio backup message check goes from every 5 s to 30 s in front and 2 min locked (the radio's push still delivers at once); the observer feedback poll pauses in the background and the heartbeat rides with the telemetry batch; the telemetry queue file is saved at most every 30 s; reconnect after a lost radio backs off to 60 s after 5 min; MQTT feeds connect 2 s apart; MeshTrack between drives uses its own cheaper GPS and its 15 s tick only runs while a group needs it; the Device settings battery read pauses in the background; the map health recorder runs only while its Diagnostics switch is on; speed zoom snaps to three steps.
- **Drive: one layout; the old footer layout and its Developer switch are gone.** No "No pings yet" box over the map; the map is always full screen with the panel sliding over it. A saved choice of the old layout from an earlier build is ignored. Two panel fixes found on the way: the state chips no longer overlap the status capsule, and the dock row no longer overflows for a frame after a text-size change.

## [0.39.2+69] — 2026-11-16 — MeshTrack in the Drive panel, Chat and Settings

- **MeshTrack is in the Drive panel, not a pill on the map.** The expanded panel has a MeshTrack row by the Antenna / Ping chips: what MeshTrack is doing ("Share your position with friends", "Sharing: Family, Club" with the accent dot, "Sharing paused: privacy zone", "Waiting for GPS", "2 friends nearby", "Connect your radio to share"); a tap opens your groups, and with one group a Share switch turns sharing on in one tap (the intro first, the group's last duration, Undo when you stop). The always-visible Dock has a MeshTrack button in every state (Ready, driving, Drive saved, connecting), tinted with the dot while you share so you always know your position is going out. A "New" tag marks the row from the first drive after this update until you open MeshTrack once. The MeshTrack toasts (asked where you are, radio disconnected, the hour is up) keep working with the panel collapsed or hidden.
- **MeshTrack is easier to find elsewhere:** a MeshTrack card at the top of Chat > Channels (and in the empty Chats list) opens your groups; the New chat sheet has New MeshTrack group; Settings > MeshTrack moved up, right after Wardriving, Radio and Claimed radios, with a one-line description, and search finds it for friends, share location, meshtrack or track.
- **Fixes:** the Drive panel's stat cells grow with large text instead of clipping; the Drive saved dock's buttons shrink their labels instead of overflowing on narrow phones.

## [0.39.1+68] — 2026-11-16 — MeshTrack: Ask for location, polish

- **Ask for location (MeshTrack MT-13).** On a person's contact screen, Ask for location asks their radio where it is with MeshCore's own telemetry request, so it works with people on any MeshCore app. You see the distance and direction, the person on the Drive map marked Asked, and Open on map; or "did not share a location" (with where they can allow it), or "No answer" with Try again; Cancel while asking. Once per 30 s per person, sent as a user message for airtime. The position stays on the phone in memory only (never uploaded or logged; gone after 2 h, and Delete my data forgets it everywhere); your own radio's telemetry settings are unchanged. Built from a reading of the MeshCore firmware source (`docs/protocol/telemetry-location-request.md`), not yet checked on hardware. The simulated radio's people answer all three ways (Bob with a position, Cara without, Ann not at all).

## [0.39.0+67] — 2026-11-16 — MeshTrack, MQTT feed safety, simulator tour fixes

- **MeshTrack: see your friends on the map.** Make a group (a private channel) and invite friends with a QR code or link, or join theirs; while you share, your position goes to the group over the radio and their positions show on your Drive map with name, last heard, distance and direction. Share for This drive, 1 hour (no drive needed) or Until I stop, to up to 3 groups at once; nothing is sent inside or near your privacy zones, and nothing goes to MeshSonar's server. Friends on the official MeshCore app join with the same link and read your position as a Plus Code; positions they type, and MeshCore-TEAM positions, show on your map. Start fresh gives a group a new link to cut someone off; groups come back on a new radio or after a reinstall. Credits for Open Location Code and MeshCore-TEAM in About. Start fresh now sends the old group's stop message before the key changes (it could be lost).
- **MeshTrack review fixes:** changing This drive / 1 hour / Until I stop while sharing sends nothing extra and keeps the stop message; Undo of a stop and drive restarts never beat the airtime floor; an airtime refusal backs off and is logged once; in Approximate the meet-up pin goes at 8 digits and the fix accuracy widens the zone buffer; Send my position, the "asked where you are" toast and Share on every drive show the intro first; position messages are never stored as chat (Show position messages lists them in channel detail instead); an unreadable Keychain group list is never written over; the ping window closes after a failed drive start; MeshTrack sends go at ping priority; Leave while the radio is gone still sends the stop on reconnect (within 10 min); no `s0` for a slow moving position.
- **MQTT:** a failed install-id read no longer replaces the stored id; the last will carries no timestamp.
- **MQTT feeds never get our own traffic:** echoes of this phone's own pings (public or not) and packets on the drive channel are dropped before the feed engine (observer-and-data-platform-plan WS-OUT 4). Property test over every packet type.
- **Offline status and last will:** a feed says `offline` when it stops and sets the same message as its last will, on the online status topic with the same retain flag (WS-OUT 7).
- **Per-install client id** instead of per launch (WS-OUT 8).
- **`mqtt.meshsonar.com` is refused as a feed** in Settings > Observer and by the engine; a saved one shows Not allowed (WS-OUT 9).
- **Link to… from a repeater contact** (Chat > Network > a repeater) puts it in the plan as an existing repeater, not as a handheld person (V-5).
- **Phones without a barometer** (or Motion & Fitness refused) now show Air pressure as unavailable after 15 s of silence; the plugin's UNAVAILABLE report is no longer treated as an error (V-5).
- **Simulator tour (V-5):** `verify_sim.sh` grants location by default (`GRANT_LOCATION=0` opts out); the antenna, drive-live, drive-report, drive-detail and new J2 contact > Link to… steps pass and print `STEP <name> ok` / `STEPFAIL`; J2 in `planner_visual_test.dart` is a required step.

## [0.38.0+66] — 2026-11-16 — Privacy zones on the phone, fewer warnings, universal links, CMH default

### Build 66 summary
- **Default region is Columbus (CMH)** when there is no GPS, manual pick or remembered region; first launch opens the map on Columbus.
- **Universal links:** the Associated Domains capability is on and `applinks:meshsonar.com` is in `Runner.entitlements`; tapping a MeshSonar plan link opens the Planner. `release_ios.sh` archives through xcodebuild with the API key so profiles refresh.
- **Warning cut:** MQTT cautions and operator badges removed; reversible confirms became silent actions or Undo toasts; "Careful" cards and the repeated claims card removed. Protective confirms and the data-collection disclosure stay.
- **Bluetooth permission text** no longer claims background message delivery; a drive keeps recording while the screen is locked.


### Privacy zones (A6, Z1-Z9)
- **Zones now work on the phone, not just at read time.** `PrivacyZones.hides(lat, lon)` (`lib/core/privacy_zones.dart`, same haversine as the editor and the website) is asked by every upload path. A ping inside a zone is never put in a drive-upload body: it is marked kept-on-this-phone (`zone_held.txt`, `ZoneHeldLedger`), stays in the drive log, stats and export, never counts as waiting or rejected, and is never retried. A drive entirely inside zones is not announced to the server at all.
- **Observer packets inside a zone carry no position at all** (no `pos`, no res-7 `cell`); the header still counts. The uploader re-checks the queue just before every batch, so a zone added after a packet was queued still applies.
- **Fail closed:** until the zones are read from disk, uploads wait (drives) and positions are stripped (packets). Zones are read at app start.
- **Drive badge:** "N kept on this phone (privacy zone)" on the drive list and detail.
- **Remove earlier uploads (capability `zonePurge`):** adding or enlarging a zone counts what the server holds inside it (dry run), then asks once, with a confirm sheet, before `POST driver-privacy/purge` (irreversible). Result: "N earlier pings inside this zone were removed from the server." Older servers: no offer, no call.
- Zone screen wording: pings stay on the phone, boundary-leak note, "Also on the website" button. The Privacy and sharing copy keeps its read-time wording until the next build.

### Account settings in the app (capability `driverSettings`)
- Settings > Privacy & data sharing > **How you appear**: callsign, display name, Stay anonymous, List me on the leaderboard (the website's `/me/privacy` fields). Edits are saved on the phone first, sent as only the fields changed, the phone's pending edit wins, the server value replaces the phone's when nothing is pending. A key with no website account gets the leaderboard switch disabled with the reason. Older servers: rows hidden, no call.
- Contract: meshsonar-infra `docs/planning/build-66-settings-contract.md`.

## [0.38.0+64] — 2026-11-15 — Master Planner, observer everywhere, MQTT feeds

The Plan tab is rebuilt as one planner, the Home observer is gone and the app is an observer whenever a radio is connected, and Settings gets an Observer section with MQTT feeds to other MeshCore sites. Server side: meshcore-insights `release/0.38` (planner endpoints, migration 0138); the app also works against the current server (Link mode falls back to the on-phone model, Coverage to the live painter, Find sites says the server does not have it yet).

### Plan tab: the Master Planner
- **One full-screen map with a bottom sheet** (Dock / Medium / Full) and four modes on one Plan: **Link**, **Coverage**, **Find sites**, **Where to drive**. The old Link and Painter screens are gone. A plan holds up to 30 nodes (planned, installed, existing; `mine` from your claimed radios), is saved on the phone as you edit, and reopens next time. Long-press the map to drop a pin; drag a node by long-pressing it (or Move on the map for VoiceOver).
- **Link:** pick ends from the plan or the network, three-state verdict (Works / Marginal / Unlikely, an Estimate) after a 10 dB fade margin, down / up / both directions, "Raise A by N m" with one-tap apply, blocking ridge, profile chart with a scrubbing crosshair, measured packets next to the prediction (and when they disagree), calibration confidence, relay finder, snap to the highest ground within 500 m, a plain-words glossary. The plan's own radio is used everywhere (no hard-coded 910.525 / SF7).
- **Coverage:** footprint per node on the map by signal or by "sites that reach it", opacity and minimum-SNR sliders (re-draw with no new request), stats card (area, new area, people where census exists, longest link, links to live repeaters, confidence, drives near it), union of footprints, "how many repeaters see this spot", link matrix for up to 10 nodes with node classes (critical, backbone, redundant, marginal), mount and receiver presets, and the verify loop (installed node vs measured cells, needs 5 cells).
- **Find sites:** goal chips (Coverage, Links, Redundancy, Best overall), ranked pins with a reason each, Verify the top 5 one after another, Add to plan, Navigate (Apple Maps) and Show on the Drive map; a **Guide me** wizard (Personal - Balanced - Mesh slider, ZIP or address looked up on the phone, or a touch-and-hold point rounded to about 1 km) with two lists, For your coverage and To extend the mesh. Hidden positions never appear.
- **Where to drive** now lives in the Planner and can open the Drive map with the targets drawn (the Drive map shows plan nodes and targets as a layer for the session only).
- **Save, share, export, import:** share a plan link (`https://meshsonar.com/share/plan#...`; `mine` and `installed` positions rounded to about 1 km unless Exact positions is on, with a warning), KML 2.2, GeoJSON and MeshCore setup commands (`set name / lat / lon / radio / tx / txdelay`, checked by the repeater-admin validators); import a plan link, a Plan JSON file, MeshCore contacts JSON, map.meshcore.io nodes or network repeaters. Saved plans: open, rename, duplicate, delete.
- **Opening a shared plan:** custom scheme `meshsonar://plan#<code>` and paste import work in this build. **Universal links are not in 0.38** (the signing gate failed: Associated Domains is not enabled for the App ID); they are planned for 0.39. The `/share/plan` web page's "Open in MeshSonar" button uses the custom scheme.
- **One node object, one action set:** every node surface (map repeater and observer sheets, drive repeater sheet, region repeater page, contact profile) offers the same actions where valid: Plan from here, Add to plan, Link to..., Ping (Trace), Open page, Claim, Admin. Hidden positions never become plan actions.
- **Cross-feature flows:** repeater anywhere to Plan from here / Link to...; contact to Link to...; a chat message containing coordinates gets "Open in Planner" and "Open on map" chips; Find sites and plan nodes to Navigate and the Drive map; your claimed radios mark plan nodes as yours; the Drive map's plan layer is off by default and never remembered.
- Map: `CoverageMap` gains additive hooks (long-press, plan overlay and layer, plan-node hits, `extraLayers`, node drag); the Drive map is unchanged by default. Map previews honour the layer choices of their page.
- Removed: the old Plan-tab Link and Painter screens (`plan_common.dart`, `PlanPage` family).

### Observer everywhere and MQTT feeds
- **Home observer and Drive observer mode removed.** The app is an observer whenever a radio is connected and the app is running (public packets only), **on by default with one opt-out** ("Share with MeshSonar"; turning it off clears the queue). The exact position is added only while driving. A dropped radio reconnects by itself outside a drive (Settings > Radio > Auto-connect). No background location, and no background promise beyond what iOS keeps running.
- **Disclosure rewritten** (version 3: every user sees it once) in the app's vocabulary: Radio, Observer, Share with MeshSonar, MQTT feed. The own-ping wording contradiction is fixed. Bluetooth and location strings in Info.plist updated.
- **Settings > Observer:** the master switch, observer status (packets the server got in 24 hours, last check-in), and **MQTT feeds (n of 10)**: a preset list (search, grouped; all OFF; turning a feed on is one tap) or Custom (host, port, TLS, sign-in Radio-signed / Password / None, token audience, username, airport code), per-feed status with words and icon, packets sent in 24 hours, last error, Test (sends one status message), Delete. Passwords live only in the Keychain. The preset list is bundled and refreshes from `GET /api/cmh/mqtt-presets` (cached, ETag).
- **MQTT engine** (`lib/core/mqtt/`): MQTT 3.1.1 over secure WebSocket; companion-signed Ed25519 JWT (the radio signs; re-signed before expiry); topics `meshcore/{IATA}/{KEY}/packets` and `/status`; firmware-style JSON; observer name `MeshSonar <first 8 hex of the key>`, never your radio's or your name; second privacy gate (only ADVERT, PATH, TRACE and proven public / `#name` group packets are published); per-feed cap 120 messages a minute (drop oldest), in-memory queue only, jittered backoff, auth-failed and cannot-sign retries. Position and name are never sent to a feed. Tested against an in-process broker and a real mosquitto.
- "Become an observer" is now "Set up a repeater observer"; the More tab no longer has a Home observer row.

### Notes
- The bundled Map Definition is minor 2 (`plan` layer, `plan.*` capabilities); an older cached definition keeps working.
- Android: the `meshsonar://plan` intent filter is not added (iOS-only v1).
- Docs updated: FEATURES, ARCHITECTURE, PROTOCOL, APP_STORE (observer wording, photos/camera, UGC), `protocol/observer-firmware-notes.md` ("app publisher" note), AGENTS.

## [0.37.0+63] — 2026-11-12 — Analyze tab on the engine, mean-SNR coverage check, Topo + Satellite basemaps, M3 layers

Parity with the website (meshcore-insights PR #256; contract "Map Definition M3"). No version bump (the build is cut separately).

- **Bundled Map Definition = the M3 fixture** (`assets/map/map-definition.json`, regenerated `map_definition_bundled.g.dart`): `schemaMinor` 1 and `capabilities`
  (`basemap.topo`, `basemap.satellite`, `layer.estimated`, `layer.redundancy`, `layer.snrlinks`). The app reads `capabilities` before it offers any of it:
  an older cached definition (none of these keys) keeps working and offers Chart / Light / Dark and the old layers only; a saved Topo / Satellite choice is
  drawn as Chart until the definition offers it (`BaseMapStyle.effective`).
- **Topo** is now our own Protomaps map in the definition's topographic palette (baked by `tool/basemap/make_basemap_styles.mjs` from the definition's `topo.overrides`).
  OpenTopoMap is gone. Decision: the terrarium **hillshade is not drawn in the app** (no raster-DEM renderer in flutter_map / vector_map_tiles; a server-side
  hillshade raster would be the way, not done in this chunk); the credit names only what is drawn.
- **Satellite** (`ui/map/satellite_layers.dart`): Esri World Imagery via MeshSonar's proxy URL from the definition (left out when `esriAvailable` is false), USGS NAIP over the US
  (z16 native, drawn to z17), our town and road names over it inside the extract. The Esri / USGS credits are always on the map and in the Credits sheet. No key or
  identifier is sent to an imagery host. With no connection Topo and Satellite show an honest pill (`map-needs-network`), never a blank map.
- **Base map picker and cycler** show Topo / Satellite only when the definition offers them (picker note: what the imagery covers).
- **Estimated positions** (`layer.estimated`, on by default): the server's estimates from `region-repeater-estimates`, drawn as given, the repeater symbol in its roster freshness,
  paler by confidence (the definition's .8 / .6 / .4), never clustered, never shown for a repeater the roster has a position for; tap = "Estimated position, approximate".
- **Redundancy** (`layer.redundancy`, off) and **Links by SNR** (`layer.snrlinks`, off): from `region-link-graph` (Redundancy alone asks `sources=measured&drive=1`, Links by SNR every
  source; one request serves both), same rules as the website (`core/m3_data.dart`); colours from `symbols.redundancy` / `symbols.snrLink` and the palette bands; legend entries and
  Layers sheet keys are the definition's own labels.
- Tests: `test/core/map_basemaps_test.dart`, `m3_data_test.dart`, `test/ui/map/m3_layers_test.dart`, topo / labels styles in `basemap_styles_test.dart`, offline pill in `map_tools_test.dart`;
  `test/support/huge_screen.dart` is 8000 pt tall (the sheet has three more rows).

- **AN-1 (app): the Analyze tab reads the analysis engine.** The Region tab opens on a new "Analyze" tab that shows the same four
  sections and numbers as the website's `/analysis?tab=analyze` (contract: meshcore-insights `docs/analyze-contract.md`): What needs
  attention (`region-insights`, E9), Network health (`region-repeater-health` E6 + `region-overview.recentEvents` E8), Traffic
  (`region-traffic?hours=24` E3, with the source chip "ours 38% · outside 60% · phones 2%") and Node list check
  (`region-node-gate?days=30` E4). Each section has its own state from the read's `status` and `region-status` (new in the app):
  loading, error with Try again, none ("Not available in {region} yet" with the engine's reason), stale (engine-stale, region-status
  stale, or built over 36 h ago, judged on the phone too: a banner and the older figures dimmed) and ready ("Updated {time}").
  Times use the region's own time zone with its abbreviation ("Nov 10, 2026, 10:50 PM EST"; UTC, said so, when the region has none),
  via the `timezone` package (already in the tree through flutter_local_notifications, now a direct dependency). Same formatters
  and rounding as the web; uptime is a 0-100 percent. The engine builds per region, so there is no union screen: the region
  switcher is the picker (the app has no group or hub region). The old Analysis tab and every other Region tab stay. Code:
  `lib/core/analyze_model.dart`, `analyze_api.dart`, `zone_time.dart`, `lib/ui/region/analyze_panel.dart`. Tests: fixtures in
  `test/fixtures/analyze/` (the contract's example payloads), `test/core/analyze_model_test.dart`, `test/ui/region/analyze_panel_test.dart`.
- **AN-2 / DEF-3: the coverage check uses the mean SNR band, not the heard share.** Plan > Coverage check now judges a place the way the
  map colours its cells (`coverageBandOf`, same rule as SQL `ms_coverage_band`): the mean SNR of every successful result within the
  chosen distance (pooled, weighted by n_ok), as a margin over the LoRa floor of the viewed region's spreading factor. Band 0 = "Driven,
  nothing heard"; Edge or Weak (mean under 5 dB over the floor) = "Weak"; Fair, Good, Excellent = "Covered"; heard with no SNR figure =
  "Covered", said as ungraded. The result shows the mean SNR, its margin and the band. An older server without `metric=mean` has no
  mean: its heard pings stand in for n_ok and the median SNR for the mean. `test/core/plan/coverage_check_test.dart` replaces the
  heard-share cases (a place with 2 of 10 pings answered at +9 dB is now Covered; 10 of 10 at 1.5 dB over the floor is Weak).

## [0.36.0+62] — 2026-11-12 — drive panel consistency, one unread rule, adverts, privacy manifest, Terms link

- **Terms of service link (LAUNCH-1):** Settings > Privacy has a "Terms of service" row that opens the website's new `/terms` page.

- **APP-6: drive mode keeps and uploads heard adverts.** Confirmed end to end (`test/radio/heard_adverts_test.dart`, real `0x88`
  LOG_RX_DATA frames through `MeshCoreCompanionLink.observerRxPackets` into the uploader in drive mode): the radio delivers every
  heard ADVERT (payload type 4) before any firmware filtering, the observer copy of the stream is never paused (not by a remote
  request, not by the Rx log screen), nothing in the parser or uploader drops it, and it goes up as `raw` bytes (signature
  included, so the server's `node_advert` sync can verify it and name the repeater). New: an ADVERT whose payload is shorter
  than 101 bytes (key 32 + timestamp 4 + signature 64 + flags 1, i.e. forged or cut) is dropped on the phone (`telemetryMinAdvertPayload`)
  instead of being sent for the server to count as unparseable. The radio's contact list is NOT uploaded: a contact record has no
  advert signature, so the server could not verify it (see PROTOCOL.md section 3.1).

Build 62 (0.36.0+62) work: drive panel consistency, one unread rule, no Messages in the Drive tab (APP-1..APP-4, APP-7).

- **The Drive panel stays put (APP-1).** Root cause of "the panel jumps to the middle on launch and I cannot see the map": the last
  detent was saved and restored, so a panel left at Medium reopened at Medium while the radio was still reconnecting. It now always
  opens at the Dock; a connect or reconnect never changes the detent. The Dock shows "Connecting…" / "Reconnecting…" with Cancel
  (Cancel also stops the automatic reconnect at once). Tests: `panel_connect_dock_test.dart`.
- **One radio-link look (APP-2).** New `RadioLinkStatus` (state to icon, words, colour) read by the Dock, the collapsed pill, the mini drive
  bar, the map capsule and the app-bar chip. The collapsed pill is a labelled capsule instead of a lone Bluetooth icon. Words:
  Connect radio, Connecting…, Reconnecting…, Start drive. The mini bar says "Reconnecting…" / "Not connected" (was "Radio reconnecting" /
  "Waiting for radio"). Table in docs/FEATURES.md.
- **One unread rule (APP-3).** The app-icon badge now counts unread messages like the Chat tab badge (it counted conversations); every badge
  caps at "99+" (the tab badge showed up to 999+). Agreement test `unread_agreement_test.dart`.
- **No Messages in the Drive tab (APP-4).** The Messages row in the Drive panel, the Messages button of the legacy action row and the
  Chat-in-Drive sheet are removed.

## [0.35.0+61] — 2026-11-12 — private (end-to-end encrypted) photos in DMs

- **Private (end-to-end encrypted) photo messages, app half.** A photo sent in a direct message, a room or a private channel is
  now encrypted on the phone and the server stores only ciphertext; the message carries `https://meshsonar.com/e/<id>#<key>`
  (55 bytes; the key is the URL fragment and is never sent to a server). Public and `#hashtag` channels keep the plain `/p/<id>`
  link; the rule is `lib/chat/photo_kind.dart` (no user toggle, a private conversation never falls back to a plain link: without
  `e2e: true` in `photo-config` its photo button is hidden). New: `lib/core/private_photo.dart` (AES-128-GCM, blob
  `0x01 || nonce || ct || tag`, AAD `ms-e2e-v1:thumb|full`, `u32be thumbLen || thumb || full` body; golden vector shared with the
  server in `test/fixtures/photos/photo-e2e-golden-vector.json`), `photo-upload-enc` upload over the same `PhotoWire` progress and
  stall logic, a 480 px q70 thumb, and an EXIF/GPS check of BOTH JPEGs before encryption (`jpegIsClean`). Receiving: a new
  `PartKind.photoPrivate` (a link without a valid 22-character key stays a url), the bubble fetches and decrypts `/e/<id>/thumb`
  and caches only the decrypted copy (`e_<id>_*.img`), the viewer fetches `/full`; 404/410 read "Photo expired"; a failed decrypt
  or offline is the quiet placeholder. Viewer: Save, Share link (the link text, not the picture), Report with "Let moderators see
  this photo?" (sends `key` only on yes), Delete for the owner. Notifications show "[Private photo]" instead of the link.

## [0.34.1+60] — 2026-11-11 — the Drive map stays where you put it; photo uploads on slow connections

- **Drive map stays where you put it.** Pan, zoom, pinch or rotate the Drive map and it stays exactly there: pings, ping
  results, GPS fixes, coverage redraws and Dock/Medium panel changes never move or zoom it again until you tap Recenter.
  Root cause: the follow camera re-centred by itself 10 s after the last touch (the "Re-centre by itself" setting, on by
  default) and then pinned the position to the lower third of the map, so every few seconds (it looked like every ping)
  the view snapped back. The auto re-centre and its setting are gone (an old saved value is ignored). Follow mode now keeps
  the position where it is on the screen (the middle of the visible map after Recenter, nudged back into view only if the
  panel would cover it) and never changes the zoom; Recenter keeps your zoom. The first ping no longer zooms the map to
  street level. `lib/core/camera_follow.dart`, `lib/ui/map/coverage_map.dart`.

- **Photo upload on a slow uplink.** On a ~14 KB/s phone uplink the composer said "Uploading photo 100%" at once and then
  "could not reach server" after 120 s: the whole body was pushed into package:http's sink in one go and a fixed total timeout
  fired while it drained. Now: (1) the upload goes over `lib/core/photo_wire.dart` (dart:io HttpClient, unbuffered, 8 KB writes
  each awaited until the socket takes them), so the bar shows real network progress, and "Processing…" once the body is out;
  Cancel aborts the socket. (2) It times out on progress, not a total: no byte out for 45 s, no answer 60 s after the last byte,
  hard cap 10 min (`PhotoUploadTimeouts`). (3) Size budget on the phone (`lib/core/photo_budget.dart`): after the shrink to
  `maxEdgePx` q80, a JPEG over 450 KB is encoded again from the original at q70, then q60, then at q60 with the long edge 20 %
  smaller per step, never below 800 px; the smallest is kept if none fits. The metadata strip and its GPS/EXIF check are
  unchanged and still run last. (4) New `PhotoErrorKind.stalled`: "Upload stalled — your connection is too slow right now. Try
  again or use Wi-Fi." (retryable); a real connect/DNS/TLS/drop failure keeps "Could not reach the MeshSonar server". Retry
  resends the already-prepared bytes. Tests on fake time (`FakePhotoWire`): progress follows writes, 45 s stall, 60 s answer,
  10 KB/s for 300 KB succeeds, 10 min cap, budget steps, error mapping; plus a loopback-socket test of the real wire.

## [0.34.0+59] — 2026-11-10 — photo messages, phone observers upload within seconds, antenna at home

- **Phone observer uploads within seconds, not ~95 s (P1).** A packet is held only while this phone has its own ping in
  flight: from the moment the ping goes out (the engine's new `onPingSent`) until 90 s after it, so its echoes are still
  sent as `own: true`. Every other packet goes at the normal cadence: a batch every 5 s with the app open, every 60 s (or
  50 packets) in the background. Home and background phones now show on Live almost in real time, and the server's phone
  `upload_lag_s` drops from ~95-110 s to the cadence. Drive positions sent sooner stay private: the server holds them
  pending until drive-end (contract section 8.7). `lib/core/telemetry_uploader.dart` `pingSent`.
- **Antenna at home (P2).** Settings > Home observer has a new "Antenna at home" choice: the drive antenna's mounts
  (Handheld, Inside car, Roof mag-mount, Fixed mast) plus "Don't know", the default. Home mode sends it in the observer
  block's `radio.antenna` (`unknown` when not set) on batches and heartbeats; drive and background mode keep sending the
  drive antenna. A phone sitting at home no longer reports `inside_car`. Kept when Home observer is turned off (settings key
  `home_antenna`, written only when set). The server stores the radio block as sent.

- **Photo messages (app half; the server half ships separately and the button stays hidden until its `photo-config` says
  enabled).** Composer camera button: Take Photo / Choose from Library, shrink to 2048 px JPEG q80 with all metadata (GPS
  included) removed and checked, upload with progress, Cancel and Retry, and the 32-byte `https://meshsonar.com/p/<id>` link
  added at the end of the text inside the byte budget (never trimmed: the composer says how many bytes to cut). Photo links
  in received messages draw as thumbnails (loading, "Photo, loads when online", "Photo removed", "Tap to load photo"); a
  full-screen viewer with pinch zoom, Save to Photos, Share, Report and Delete photo (own uploads); the same entries on
  long-press. More > Chat > Load photos automatically (default on). Chats list previews say "Photo". New packages:
  image_picker 1.2.4, flutter_image_compress 2.5.1, gal 2.3.3. iOS: photo library read/add strings; the camera string now
  names both uses.

## [0.33.0+58] — 2026-11-10 — the app renders its maps from the Map Definition (plan M2)

- **One definition, app and website alike** (unified map plan §2.2): every map now takes its layers, layer names, groups,
  defaults, drawing order, signal colours, legend and symbols from the server's Map Definition (`/api/map/definition`, the
  same one the website uses), for the region you are looking at. A bundled copy works with no network. No signal colour is
  written into the app any more; a test fails if one comes back.
- **Layers panel = the website's**: Basemap, Coverage (Measured coverage, Heard by phones, Predicted coverage, plus This drive
  and Ping dots while you drive), Network (Moving phones, Observers, Repeaters with Names, All MeshCore repeaters, Link lines),
  Context (Region borders, new), Filters (Measured in: All time / 30 days / 7 days / 24 h; Drives from: All drives /
  MeshSonar / MeshMapper) and Palette. Repeaters and All MeshCore repeaters are two switches again, as on the website.
  Observers and Moving phones are on by default.
- **Legend card on the map**: the band ramp and "Weak → strong signal"; tap it for every entry of the layers that are on,
  with the band names and dB ranges, and the palette chooser (Standard / Colour-blind safe).
- **Repeater symbol = the website's**: a neutral tower on a disc; a solid ring = heard in 24 h, a dashed ring = in 7 days, no
  ring and faded = older. Clusters are plain count bubbles. Observers and moving phones use the definition's colours.
- **One signal scale**: ping dots, link lines and the older network steps use the same five bands; a ping nobody answered is
  the No-reply colour and a reply without a reading is the "heard, no direct signal" grey.
- **Small maps are previews of the one map**: the repeater, reach, your drives, Where to drive, contact, message path, tools,
  drive report, live packets, privacy zones, home observer and Plan maps are one shared component with the same basemap,
  coverage colours and credit; previews have "Open the map", which opens the Drive map at that spot.
- Region borders: the viewed region's outline on the Drive map (definition border symbol).
- Offline maps: a region without a pack says so (packs cover North America; elsewhere the online map works).
- Region stats say "cells", not "squares" (E1 coverage cells, PR #200).

## [0.32.0+57] — 2026-11-09 — our own map tiles everywhere, offline packs with coverage (plan M2, basemap half)

- **Every map draws MeshSonar's own map** (unified map plan §2.3, M2): the Drive map and all the small maps (repeater,
  reach, your drives, Where to drive, contact, message path, plan tools, drive report, live packets, privacy zones, home
  observer) now draw our Protomaps vector tiles from api.meshsonar.com/basemap, in the website's own light and dark styles,
  with labels in SF Pro. OpenFreeMap takes over by itself when our tiles fail (health check once a minute, 4 tile errors) or
  outside North America. OpenStreetMap's community tile server is no longer used anywhere; a test fails if it comes back.
- **Credits on every map** name the map you are looking at: "Protomaps © OpenStreetMap contributors", or OpenFreeMap's credit
  on the fallback. Four small maps that showed only a fixed OSM line (or none in the map corner) now use the shared credit.
  The Credits sheet explains the base map and links protomaps.com and openfreemap.org.
- Base map styles: Chart (follows the app theme), **Light** (was "Street": always the light map, for bright sun), Dark, Topo.
  The tiles are no longer colour-graded on the phone: they are drawn in the right colours.
- **Offline packs** are being rebuilt from the same tiles plus the region's coverage (measured and predicted) and
  repeaters: the app reads the new pack list from api.meshsonar.com/basemap/packs/, installs the coverage snapshot with the
  pack (checksum-verified, never replacing a good copy with a bad one), refreshes it at most every 12 hours on Wi-Fi, and
  draws it when the network fails. Until the new packs are published the old ones keep working as before.
- **Map Definition cache** (plan §2.2 / §8b): the app ships the M1 Map Definition (bundled copy), keeps the last good copy
  from the server per region, refreshes it when it is more than an hour old (ETag, 304), and never replaces a good copy
  with one that fails to parse or has a newer schema. Nothing draws from it yet; that is the next step of M2.

## [0.31.1+56] — 2026-11-09 — drive positions kept only for the part your drive keeps (contract 8.7)

- **Privacy fix (fail closed):** the exact observer positions sent during a drive are now held by the server until the
  drive ends. At stop the app sends `POST /api/cmh/observer/drive-end` with the window the drive keeps after its start and
  end trim (`keep_from` / `keep_until`), the drive's id (`drive_ref`, null when the drive is not uploaded) and `hidden`;
  everything outside the window is dropped (the ~5 km cell stays), and unconfirmed positions are dropped after 12 hours.
  The confirmation is queued on the phone (survives the app being closed) and retried until the server takes it; it is sent
  ~3 minutes after the stop so the drive's last packets arrive first. A drive deleted on this phone, or hidden / deleted on
  the server from the app, before its confirmation went keeps nothing; hiding or deleting it later is handled by the server
  through `drive_ref`. Privacy zones are still applied on the phone before anything is sent.
  The confirmation of an uploaded drive waits until the drive itself is on the server (an unknown `drive_ref` would hide the
  whole window), at most 11 hours after the stop.
- **Fixed (build 55):** the end trim of exact positions still waiting on the phone ran only when a drive failed to start,
  never at a normal stop. It now runs at every stop.
- Disclosure text says how drive positions are held, trimmed and dropped.

## [0.31.0+55] — 2026-11-09 — the phone is always an observer (contract section 8)

Andy, Nov 9: "the phone is always the observer, even during the drive or app use, and our system treats it like an
observer." meshsonar-infra `docs/planning/phone-observer-contract-v2-2026-11-08.md` section 8.
- **Own echoes are observer packets (8.1):** repeats of your own pings are no longer dropped; they go as `own: true` after
  the same 90 s hold, with their raw bytes only when the ping itself is uploaded publicly (a drive with uploads on, outside
  your privacy zones and start trim), else header only. Your radio's own advert is still never sent. The wardrive channel
  counts as a provable # channel. A v1 batch still leaves own echoes out.
- **Drive mode (8.2):** while a drive records, batches say `mode: drive` and packets carry the exact `pos` (the drive GPS fix
  nearest the packet, within 10 s, 6 decimals, accuracy) instead of the ~5 km cell, after the drive privacy rules: inside a
  privacy zone or the start trim -> the cell; at the end of the drive, positions still waiting near the end are turned
  into cells (end trim); Region only -> no position at all; a drive whose uploads are off -> the cell.
- **Observing never pauses:** the observer now reads its own copy of every received packet, so a remote request (repeater
  login / status), a ping, chat or a map no longer drops packets from the observer stream (the Rx log screen still pauses).
- **Heartbeat for every connected phone (8.3):** once at connect and every 5 minutes while sharing is on, in every mode,
  with the mode and the radio settings.
- **Moving phones on the Observers layer (8.4):** online MeshSonar phones on the move are drawn at the centre of their
  ~5 km cell with their own marker (a circle with a phone), fading out over 10 minutes; legend entry added (website parity).
- **Heard (no ping) layer (8.5):** a new coverage layer and legend section for cells where a phone heard a repeater without
  pinging: the signal colours as a light fill under a solid outline, between Predicted and Measured, shown when the server
  offers it (`capabilities.coverageHeard`).
- Disclosure, data categories, Delete my data and Download my data say what is new: the exact drive position during a drive
  (after drive privacy), repeats of your own pings, the status every 5 minutes.

## [0.30.0+54] — 2026-11-08 — your phone becomes an observer (phone observer O2/O3)

- **"Share packet headers" is now "Share what my radio hears (observer)"** (on by default, as before). The phone now sends
  the new `meshsonar-telemetry/2` (contract meshsonar-infra `docs/planning/phone-observer-contract-v2-2026-11-08.md`):
  - **Public packets in full**: adverts, path and trace packets, and Public / # channel packets, only after the packet's
    MAC proves its channel (fail closed, as since 0.28.0). Direct messages and private channels are still never recorded.
  - **Location: Approximate (~5 km, the default) or Region only.** Approximate adds the H3 resolution-7 hexagon the phone
    was in; never coordinates.
  - **Observer block:** a random per-install observer number kept in the Keychain (new after an erase), the radio's board
    model, firmware, frequency, bandwidth, SF, CR and antenna mount. Never names or the radio's public key; the connected
    radio's own advert heard back is never shared.
  - **Faster:** a batch every 5 s while the app is open, every 60 s or 50 packets in the background; the 90 s hold-back
    that keeps your own pings and their echoes out is unchanged; at most 180 batches an hour.
  - **Works with any server:** a server that does not know v2 answers 400 about the format; the app then sends v1 headers
    for the rest of the run.
- **Home observer** (Settings > Privacy & data sharing, and More > Radios and tools): place the radio on a map, choose
  exact or ~1 km for the public map, turn it on. While on, the screen stays awake, the radio reconnects by itself, a
  heartbeat goes every 5 minutes while connected, and packets are shared from the home position (no moving cell). Shows
  packets heard in the last 24 h from the server. Turn off deletes the home position on the server. The website shows home
  observers on the Observers layer.
- Disclosure, data categories, "What MeshSonar shares", Delete my data, Download my data and Delete my account texts
  updated for every new field. Erase covers observer packets and the home observer.

## [0.29.4+53] — 2026-11-08 — the Chat badge counts only what you can see

- **Unread badge fixed** (Andy: "shows 17, I have no unread"). The Chats list shows the radio you're on; the badge counted unread messages from every radio this phone has ever been connected to, so they could never be found or cleared. The badge, the tab, the app icon and each row now count exactly the conversations the list shows: the radio on screen, never muted, system or blocked-contact conversations, counted from the messages themselves so an old stored counter cannot inflate it.
- **Mark all as read**: a button in the Chats header (shown when something is unread) clears every conversation of the radio on screen.

## [0.29.3+52] — 2026-11-08 — cleanup: dead and frozen tools removed, texts made true (map system plan, phase M0)

- **Removed:** Plan > Planner, Recommended build, Site explorer, Scenarios, Build tracker, Field data; the Airtime live-load half; Analyze > Routes (flood routes), Findings and the duplicate Hops tab; the High contrast palette (a saved High contrast becomes Colour-blind safe). These were frozen since mid-October, Columbus-only, or dead since the okimesh feed closed; the new Find a site and Analyze come in later phases.
- **Fixed:** Method and How it works describe the new coverage map; Where to drive texts; the Credits repeater key; map credits on every mini map; the Developer switch is hidden (long-press About); Leaderboard moved to Community and My reports to Help and about.

### M0 app cleanup (unified map plan, Nov 8 2026; ships in the coordinator's next TestFlight build)

- **Removed (screens, routes, API calls and tests, not hidden):** Plan > Planner, Recommended build, Site explorer (site
  detail, compare, site link), Scenarios and Build tracker (the frozen Oct 15 CMH planning bundle; its "Live on okimesh" texts
  go with it); Plan > Field data (it only pointed at the Drive tab and said untrue things); the Airtime tool's live channel
  load and load what-if (`airtime-load`, no region served it); Analyze > Region > Routes (flood routes: one packet, all floods,
  and the "Trace the flood route" / "Network flood routes" buttons), Findings (frozen) and the Hops tab. The hop chart now
  appears once, in Analysis > Hops and top repeaters.
- **Texts made true:** Method and How it works describe coverage v2 (one ~50 m hexagon cell at every zoom, the average SNR of
  the answered pings, five bands red to yellow to green, No reply, Predicted coverage); Where to drive next (No reply instead of
  "grey", no "pick a place on the Drive tab"); the repeater key in the map's Credits sheet now uses the same blue / amber / grey
  freshness badges as the markers; the map guide shows "The heard box" only on the old Drive layout; range-ring claims removed
  (the camera option is now `lookAhead`, the unused ring helpers are gone).
- **More:** the Developer section (New Drive screen) is hidden behind a long-press on About MeshSonar; Leaderboard moved to a new
  Community group (with Become an observer) and My reports to Help and about.
- **Map credits:** every mini map without one now shows "© OpenStreetMap contributors" (Where to drive, repeater position /
  reach / your drives, contact, radio tools, live packets); the Live mini map is graded to the theme like the others. A lint test
  keeps every `FlutterMap` credited.
- **Colour palettes:** High contrast removed (Standard and Colour-blind safe only); a saved `high_contrast` loads as
  Colour-blind safe.

## [0.29.2+51] — 2026-11-08 — no blue left in the standard signal colours

- **No blue anywhere in the standard palette's signal scale** (Andy, field report on build 50). The older four-step network colours still had blue for "good"; they are used before the server confirms the new coverage map (offline, right after launch), for the tapped cell's dot, the map key and the repeater "last advert" dots. They now use the same red -> yellow -> green as the coverage map. A test fails if blue ever comes back. The Colour-blind safe and High contrast palettes keep blue on purpose (it is the colour-blind-safe strong end).

## [0.29.1+50] — 2026-11-08 — coverage colours red to green, messages no longer show Not delivered when they arrived

- **Coverage colours: red (no reply / bad) through yellow to green (strong), no blue** in the standard palette (Andy's field feedback on build 49). The fine dot texture at street zoom is gone.
- **Direct messages:** a late confirmation now turns a message Delivered, a reply from the contact shows "Probably delivered (they replied)" instead of a red failure, waits are longer on flood routes, and Retry all no longer re-sends messages that arrived.

- **Direct-message delivery fix round (Andy's 0.29.0+49 field report: messages 511 answered showed Not delivered).** A late
  confirmation always upgrades to Delivered, including while a manual Retry is queued (it was ignored there, and the retry sent
  a duplicate) and while the next try is being handed to the radio (it was overwritten with "sent" and left waiting forever).
  New state **Probably delivered (they replied)**: a DM from the contact after ours went out stops the tries and replaces the
  red failure (Retry all skips it). Path-aware waits: a flood try waits at least 12 s (was ~5-7 s, three floods gave up in
  ~20 s while the ack was still crossing the mesh) and the last try at least 30 s; a wait that ends while the phone is not
  linked to the radio no longer counts as "no ack". Wording: Sending, then Waiting for confirmation. Details show which try was
  confirmed and the radio's own round trip.

## [0.29.0+49] — 2026-11-08 — new coverage map: average signal per cell, Measured and Predicted layers

- **New coverage map (dark mode: Predicted drawn quieter so the streets stay readable).** Every cell is one fixed size (about 50 m) at every zoom and shows the AVERAGE signal of the pings sent from it, in five bands from Edge to Excellent plus No reply; Predicted coverage fills in the undriven cells near drives; tap a cell for its average, replies, failures and the repeaters that heard it. Needs the server's coverage v2 (live on meshsonar.com); an older server keeps the earlier map.
- **Coverage redesign, app (WP5; plan meshsonar-infra `docs/planning/coverage-redesign-plan-2026-11-08.md`).** When the
  server advertises `coverageV2`: one cell size (H3 res 11) at every zoom, coloured by the MEAN SNR of the cell's ping
  results in five bands plus No reply and Heard-no-direct-signal (colours from `coverage-v2-colours.md`, every palette, light
  and dark); **Measured coverage** and **Predicted coverage** from the server's MVT tiles (decoded and drawn by the cell
  painter: zoomed-out dots, predicted hatch, under measured); **This drive** as res-11 mean cells built on the phone; a cell
  inspector from `/api/coverage/cell/{h3}` with repeater names and lines; the legend from `/api/coverage/meta` (saved for
  offline); the timeline / window / source use `public-coverage?metric=mean&res=11`. Layers sheet is now Coverage (Measured,
  Predicted, This drive + Ping dots) and Network (one Repeaters switch with a This region / All MeshCore scope and Names,
  Observers, Lines). Removed: the colour-by modes, the Detail (hexagon size) chips, range rings. An older server keeps the
  earlier path.

## [0.28.2+48] — 2026-11-08 — no yellow-underlined text anywhere

- **No yellow-underlined text anywhere (app-wide fix).** 0.28.1 fixed the conversation thread only; the long-press message card, Full details, Path on map, and text flashing during page transitions still showed Flutter's debug fallback style (yellow double underline). Cause: MaterialApp's own default text style is that fallback, and text drawn outside a Material/Scaffold got it (the context menu popup, CupertinoPageScaffold pages, nav-bar title/back-label flights between pages, overlays, Cupertino popups). Fix: `meshSonarAppBuilder` (`lib/ui/app.dart`) gives every MaterialApp the Material body text style under the Navigator and its Overlay. Test: `test/ui/no_debug_underline_test.dart` checks every text on every frame of those transitions (4 tests, all failing on the old code).

## [0.28.1+47] — 2026-11-08 — conversation screens cleaned up: no underline, bubbles fit their text, avatar beside the name

- **Conversation screens look like an iPhone app again.** Message text no longer shows a yellow double underline (the thread had no text style, so Flutter's debug fallback showed in every build); bubbles hug their text instead of stretching across the screen; a sender's avatar now sits beside their name, top-aligned, on the first message of their run; names are quiet grey with the colour kept in the avatar; the thread header uses the same avatar colour as the Chats list; the "new messages" divider is centred. The Route on map screen had the same underline and is fixed too.

## [0.28.0+46] — 2026-11-08 — Contacts and Channels apart, long-press any message for how it travelled, Resend, auto-connect setting, saved radios, private-channel privacy fix

- **Privacy fix: private channels are never shared (CR7).** "Share packet headers" promised that private-channel traffic was never recorded, but the headers of private-channel messages (route, signal, time; never their text) were recorded and sent. Now a channel packet is shared only when it provably belongs to the Public channel or a # channel on your phone, and anything queued under the old rule is dropped. The settings now say plainly that the routes of your Public and # channel messages are part of what is shared; direct-message routes stay on the phone.

- **Know when nobody heard you, and choose how to send (chat + radio round, CR2).** A channel message no repeater relayed within 30 seconds now says "No repeater heard it" with a Resend button. Long-press Send on a direct message to search for a new route. Status words that change with time ("Mesh is slow", "No repeater heard it") now appear on their own instead of waiting for something else to redraw the screen. Chat database v5.

- **Long-press any message for how it travelled (chat + radio round, CR4).** The bubble lifts with a card: the route with repeater names, hops, SNR/RSSI, "Relayed by" for your channel messages, the paths a received one came by, and the times with the round trip. Route on map shows the repeaters on a map. Repeater names now also come from the network roster, and a prefix two repeaters share is flagged with the candidates. A sent direct message shows the route it actually took. Full details lists every repeat. Menu actions now wait for the menu to close (opening Details from the menu could glitch).

- **Auto-connect setting (CR5).** Settings > Radio > Auto-connect: **Always** (default, as before: at launch and whenever you come back to the app), **At launch only** (coming back to the app does not reconnect) or **Off** (never by itself; tap a radio to connect). Switching to Off stops a running try and clears the "Could not reach" strip. While driving, a dropped radio is always reconnected, whatever the setting. Stored as `autoConnect` in `alert_prefs.json`.
- **Saved radios (CR6).** Every Bluetooth radio you connect to is saved (name, nickname, board model, last connected). The connect screen lists them above the scan: tap to connect without waiting for a scan, swipe left to forget (asks; chat history, contacts and antenna setup stay), hold or tap the info button for a nickname or to star the auto-connect radio. The star follows your most recent radio unless you star one yourself. Settings > Radio > Saved radios opens the same list. Disconnecting on purpose no longer forgets the radio; it only pauses auto-connect until your next connect. The one remembered radio of earlier versions (`last_radio.json`) becomes the first saved radio on the first launch (the old file stays). New file `saved_radios.json` (DATA_MODEL.md).
- **"My radios" is now "Claimed radios"** (More, Settings and the screen title), so it is not confused with Saved radios. Server claims work as before.
- **Contacts and Channels are separate (chat + radio round, CR1).** Chat is now Chats | Contacts | Channels | Network. The Chats inbox shows Direct messages, Channels and Rooms in their own labelled sections instead of one mixed list, and the new Channels tab lists every channel (Public first, sort by Recent or A–Z, search by name). Segment labels never wrap on small phones.
- **Repeats and paths are recorded (chat + radio round, CR3).** Every copy of a channel message the radio hears is now decrypted and kept with its message: for a message you sent, which repeater relayed it, by which path, with SNR, RSSI and time ("Heard by N" now really counts repeats; before this nothing fed it); for one you received, every path it arrived by. A direct message sent along a known route now keeps the route it actually used. Chat database v4.

## [0.27.3+45] — 2026-11-07 — the new Chat (Chats, Contacts, Network), repeater dashboard, Route screen and Ping; iOS 18 or later

- **iOS 18 or later.** The minimum is now iOS 18 (iPhone XS / XR and newer; was iOS 15). Phones that cannot run iOS 18 keep the build they have.
- **Route picker distance follows your units** (miles or km) instead of always km.

- **Chat redesign complete (Chat redesign WP0 to WP15; the new Chat is the only Chat).** The Chat tab is Chats | Contacts | Network with a New chat sheet, a rebuilt conversation, contact profiles with Route and Ping, user Stats, the repeater dashboard with one login sheet, device settings and a Network segment with your radio card (each piece is described in its own entry below). This entry removes the scaffolding: the `chatRedesign` switch (More > Developer > New Chat design) is gone and the new screens are unconditional; the old Contacts | Channels tab, the old channels list, the old repeater tab shell and login screen, the old room join header and the old card style are deleted, as are their tests. More > Developer keeps only the Drive switch. Docs updated: FEATURES, ARCHITECTURE, DATA_MODEL, PROTOCOL (new section 13 and the 14-step hardware checklist). The set-path radio write stays hidden behind `AppFlags.routeWriteVerified` until a real-radio test passes. No version bump yet (the release agent owns it).
- **Chat polish and accessibility pass (Chat redesign WP14).** Long-press the Ping tile (or use the VoiceOver action) for Direct only and 2 or 3 byte IDs; after three messages in a row fail over a saved route the conversation offers Find a route now and Reset route; the profile uses the connected radio's real firmware abilities; received messages record their time on air; More > Chat holds Quick replies, Return sends and Haptics; two one-time tips (swipe a conversation, tap a message) remembered across launches; Channel info is an inset-grouped page with the radio slot only under Details; plain words everywhere (Route, repeaters, Announce myself, No matches for); Increase Contrast edges on bubbles; larger tap targets on the Chat segments; layouts fixed at AX2 and AX5 on 375, 393, 744 and 1024 wide (locked composer, battery chip, New chat sheet).
- **Network segment and Your radio card (Chat redesign WP11).** Chat > Network now opens with a radio card (name, Connected, battery chip read every 60 s while the app is open, firmware, frequency; tap for Radio and device settings) with **Announce myself** (nearby only, or wider through repeaters after a confirm) and **Tools** (Trace, Discover, Rx log, Adverts). **Heard nearby** moved here from Contacts with Add / Ignore, See all and a Discover button (the repeaters' own limit of 4 per 2 minutes shows as a wait, never an error). Repeaters, Rooms and Sensors show five rows each (favourites, then most recently heard) with Show all N; repeaters and rooms swipe to Log in / Ping; claimed repeaters not yet on your radio are listed too. More no longer duplicates any of it: one row leads to Network, and the old Repeaters list is retired. Contacts' "See all" for new nodes now jumps to Network.
- **Repeater dashboard (Chat redesign WP10).** Opening a repeater now shows one scrolling page instead of the old tab bar: four glance cards (Battery, Uptime, Noise, Airtime) with 7-day sparklines (tap one for the full chart), "Updated N s ago", pull down to ask the repeater again, the status rows, and Neighbours, Telemetry, Regions, Health check, Settings, Access list and Console as normal drill-in rows. Guests see no admin rows and a footer that says why. Neighbours hide on old repeater firmware, and settings the repeater's firmware lacks are hidden. The ⋯ menu has Refresh, Auto-refresh (off by default, every 2 minutes, only while the app is open and the radio idle), Stay logged in, Reboot repeater (a confirm sheet, no typed word) and Log out; leaving the page logs out unless Stay logged in is on. A strip shows what the radio is asking a repeater and opens a "What the radio is doing" list you can cancel from. Each successful status read is saved (7 days, 2,000 readings per repeater) for the charts. The old tab shell stays for the Developer switch.
- **Repeater dashboard (Chat redesign WP10).** Opening a repeater now shows one scrolling page instead of the old tab bar: four glance cards (Battery, Uptime, Noise, Airtime) with 7-day sparklines (tap one for the full chart), "Updated N s ago", pull down to ask the repeater again, the status rows, and Neighbours, Telemetry, Regions, Health check, Settings, Access list and Console as normal drill-in rows. Guests see no admin rows and a footer that says why. Neighbours hide on old repeater firmware, and settings the repeater's firmware lacks are hidden. The ⋯ menu has Refresh, Auto-refresh (off by default, every 2 minutes, only while the app is open and the radio idle), Stay logged in, Reboot repeater (a confirm sheet, no typed word) and Log out; leaving the page logs out unless Stay logged in is on. A strip shows what the radio is asking a repeater and opens a "What the radio is doing" list you can cancel from. Each successful status read is saved (7 days, 2,000 readings per repeater) for the charts. The old tab shell stays for the Developer switch.
- **Route screen and Ping (chat redesign WP7).** "Route" replaces the old path sheet: a diagram of how messages reach a contact (You, repeaters, them, with link quality), a checkmark list **Automatic / Keep this route / Always search** (Keep this route never makes the last try flood and never clears the saved route; Always search floods every try; stored per contact as `path_mode`), **Find a route now** (path discovery, CMD 52 / push 0x8D, shows the route out and back and the round trip; "Use this route" keeps it or leaves it Automatic), **Test this route**, **Reset route** (asks first), and an Advanced page (hash size, recent deliveries, route history, copy route, Trace and Discover pre-filled for the contact). **Ping** is live on the profile: a person is pinged by route discovery, a repeater, room or sensor by a trace along the saved route with the signal at each hop; no reply is its own state ("Not heard. Out of range, path stale, or the radio is busy.") with Search wider; every result is saved to the contact's ping history. Trace, Discover and Telemetry accept a contact and open pre-filled. "Choose repeaters yourself" (pick, reorder, hash-collision warnings, Test route before Save) and the outbox's rewrite of a path the radio forgot are written but **hidden behind `AppFlags.routeWriteVerified` (off)** until the set-path radio write is proven on a real radio.
- **Contacts segment rewrite (Chat redesign WP6b).** Contacts now lists people only, Favourites first then A-Z under sticky letter headers, with no filter chips, one collapsed "New nodes nearby" row, "Search N contacts", and a row of avatar, name, "Person · Via 2 repeaters", heard bars and how long ago. Tap opens the profile; swipe right for Message and Favourite, left for Ping and Remove (with Undo). Add contact moved to the top-right button; contact settings are the "Manage contacts" row and "N of M on your radio" at the foot of the list. Repeaters and rooms are under Network.
- **Conversation screen rebuilt (chat redesign WP4).** Grouped bubbles (the time sits under the last bubble of a run, so a short message is one line tall), five delivery states with a glyph and a word (Waiting, Sent, Heard by N repeaters, Delivered, Not delivered; channels never say Delivered), tap a bubble to see how it travelled (route, SNR, RSSI) and tap again to close it, long-press for Copy / Open link / Details / Try Again / Delete, a red tap target on failed messages, "Retry all" when two or more failed, a jump-to-latest capsule with a count. The title is one 44 pt target to the profile or Channel info, with Direct / Via N repeaters / Searching / No route yet (channels and rooms get a subtitle too) and an ellipsis menu (Search, Route, Mute, Info). New composer: pill, byte ring with the number inside at 20 or fewer left, quick-reply chips (editable, stored in settings), @mention strip, "Trimmed to fit" after a long paste, offline hint, Cmd-Return. Message details is a sheet with the hop diagram and every try (and no longer leaks its event listener). Search hits (global and in-conversation) open the conversation on that message and flash it. Incoming messages now keep RSSI and the repeater hop hashes when the radio's rx log carries them.
## [0.27.2+44] — 2026-11-03 — Drive chrome (status capsule, strip, docks, control column), iPad and landscape card, inspector driving rules, clean map corners

What you will notice in this build: the Drive screen's top chrome is a status capsule and an always-on region chip, GPS and radio trouble is one strip with its fix button, the dock has Connecting/idle/big-text layouts, the right-hand buttons are Layers/Recenter/Compass in fixed slots, iPad and landscape phones get a floating card, nothing sits in the lower-left of the map, and the base map fills in about twice as fast.

- **Map tiles fill in about twice as fast (fix for the faint, blank base map in 0.27.1+43).** The full-bleed Drive map asked for about 40 tiles (the screen plus a ring of pre-load) through a 6-request limit while OpenStreetMap answers each tile in 2 to 5 seconds, so the visible tiles queued behind tiles nobody could see yet and the map showed only the grid for around 15 seconds; switching the base map restarted the whole fill, which looked like switching did nothing. Phones now load only the viewport (18 requests instead of 31 in the measured case); tablets keep a one-ring pre-load. A test renders the Drive screen with real tile images for every base style, checks the layers-sheet switch and caps the request count.

- **Conversation screen rebuilt (chat redesign WP4).** Grouped bubbles (the time sits under the last bubble of a run, so a short message is one line tall), five delivery states with a glyph and a word (Waiting, Sent, Heard by N repeaters, Delivered, Not delivered; channels never say Delivered), tap a bubble to see how it travelled (route, SNR, RSSI) and tap again to close it, long-press for Copy / Open link / Details / Try Again / Delete, a red tap target on failed messages, "Retry all" when two or more failed, a jump-to-latest capsule with a count. The title is one 44 pt target to the profile or Channel info, with Direct / Via N repeaters / Searching / No route yet (channels and rooms get a subtitle too) and an ellipsis menu (Search, Route, Mute, Info). New composer: pill, byte ring with the number inside at 20 or fewer left, quick-reply chips (editable, stored in settings), @mention strip, "Trimmed to fit" after a long paste, offline hint, Cmd-Return. Message details is a sheet with the hop diagram and every try (and no longer leaks its event listener). Search hits (global and in-conversation) open the conversation on that message and flash it. Incoming messages now keep RSSI and the repeater hop hashes when the radio's rx log carries them.
- **Contacts segment rewrite (Chat redesign WP6b).** Contacts now lists people only, Favourites first then A-Z under sticky letter headers, with no filter chips, one collapsed "New nodes nearby" row, "Search N contacts", and a row of avatar, name, "Person · Via 2 repeaters", heard bars and how long ago. Tap opens the profile; swipe right for Message and Favourite, left for Ping and Remove (with Undo). Add contact moved to the top-right button; contact settings are the "Manage contacts" row and "N of M on your radio" at the foot of the list. Repeaters and rooms are under Network.
- **Route screen and Ping (chat redesign WP7).** "Route" replaces the old path sheet: a diagram of how messages reach a contact (You, repeaters, them, with link quality), a checkmark list **Automatic / Keep this route / Always search** (Keep this route never makes the last try flood and never clears the saved route; Always search floods every try; stored per contact as `path_mode`), **Find a route now** (path discovery, CMD 52 / push 0x8D, shows the route out and back and the round trip; "Use this route" keeps it or leaves it Automatic), **Test this route**, **Reset route** (asks first), and an Advanced page (hash size, recent deliveries, route history, copy route, Trace and Discover pre-filled for the contact). **Ping** is live on the profile: a person is pinged by route discovery, a repeater, room or sensor by a trace along the saved route with the signal at each hop; no reply is its own state ("Not heard. Out of range, path stale, or the radio is busy.") with Search wider; every result is saved to the contact's ping history. Trace, Discover and Telemetry accept a contact and open pre-filled. "Choose repeaters yourself" (pick, reorder, hash-collision warnings, Test route before Save) and the outbox's rewrite of a path the radio forgot are written but **hidden behind `AppFlags.routeWriteVerified` (off)** until the set-path radio write is proven on a real radio.

- **Clean map corners (Drive redesign WP7).** On the new Drive screen nothing is drawn in the lower-left of the map in any state: the SIMULATED tag is gone (the amber SIM badge lives in the status capsule) and the "Map offline" note is an "Offline map" pill at the top under the region chip. A repeater label pass that met a not-yet-placed camera could crash with an infinity error; it now skips such rectangles.

- **Map inspector rules while driving, Nearby repeaters (Drive redesign WP4).** The panel that opens when you tap a cell, repeater or ping now follows the driving rules: while the car moves it stays at its one-line peek and says "Open when stopped" instead of expanding, and it closes itself 12 seconds after your last touch so it never lingers over the road (both rules were removed in 0.46.0). Its close and fit buttons are full 48 pt targets. Medium shows a "Nearby repeaters" list (the three closest on the region roster with distance); tapping one highlights it on the map and drops back to the Dock.

- **Drive on iPad, landscape phones, SE and big text (Drive redesign WP3c).** At width 700 pt and up (iPad portrait and landscape, a landscape phone) the bottom panel is a floating card at the bottom left, 380 pt wide (300 pt on a landscape phone), the only bottom surface: Dock is 88 pt high, Medium is half the screen (85% on a landscape phone) with Start/Stop and Ping pinned in its top row, and the controls and attribution stay at the right. Idle Immersive is now a clean map with a single 56 pt Start button and a nub that brings the Dock back (drag the Dock down to get there). On a 300 pt side card the hero caption scales down instead of overflowing.

- **Drive chrome: status capsule, region chip, strip, docks and control column (Drive redesign WP3b).** The connection chip is now a status capsule (radio and GPS dots, each with a word; amber SIM badge on the simulator radio; at text size 2x and up it collapses to a 44 pt dot with a spoken label). The region chip is always on screen top-left ("Locating", the region code, "Outside coverage" or "Choose region"). Offline-data, "as of" and dead-area states are small opaque pills under it, two at most. GPS, radio, permission and unsaved-ping trouble is one 28 pt strip at the top of the panel with its one fix button (Open Settings, Allow location), replacing the full-width GPS banner and the location banner row. The dock has idle (Not connected / Ready / Location is off), Connecting (spinner and Cancel, which backs out with no confirmation), driving and finished versions, and at text size 2x and up it becomes two rows (152 pt, Stop full width) so the map keeps at least 60% of the screen. The right-hand column is now Layers, Recenter/heading (three states) and Compass in fixed slots, 48 pt, opaque; base style and filter live only in the layers sheet, the leaderboard stays in More. Toasts on the Drive tab sit in a top-left band that clears the control column and the dock.
- **New chat sheet, mark unread, context menu fallback, quick switcher (chat redesign WP3; behind the New Chat screens switch).** The New button (and Cmd-N) opens one sheet: a To: field that filters people by name or key, a strip of recent and favourite people, and the things you can start: New message, Join a hashtag channel, Join Public channel, Create a private channel, Scan a QR code, Paste a link or key, Add a contact. The channel forms are pages inside the sheet (no keyboard over an alert): the # form shows the name it will use and the start of its key as you type, Create shows the QR code, link and secret when it is done, and every failure is one plain sentence inside the form. Joining shows a toast with Open. The "Add a channel" button at the foot of the old channel list is gone (the old tab gets a + in its bar that opens the same sheet). Swipe right now has Pin and Mark unread; Mark unread shows the conversation as one unread (and counts in the tab badge) until you open it. The long-press menu has Open, Pin, Mute, Mark unread, Contact info or Channel info, Route (people), Copy key and Delete, and falls back to an action sheet on Android. Screen readers get Pin, Mute, Mark unread, Contact info / Channel info and Delete on every row. On iPad, Cmd-K opens a quick switcher: type, Return opens the first match. Database v3 (invisible for now): columns and tables for per-message radio facts, route modes, ping and stats history (filled by later work), plus `marked_unread`; existing "always search" contacts keep that choice.

## [0.27.1+43] — 2026-11-03 — new Drive screen with a bottom panel, repeater badges, new layers sheet, repeater and room login, user stats

What you will notice in this build: (1) Drive is the map with a bottom panel you drag between Dock, Medium and Immersive; (2) repeaters are drawn as badges with readable names and three freshness states; (3) the layers sheet is rebuilt with ten layers and remembers your choices; (4) logging in to a repeater or room uses one sheet; (5) a person's Stats open as a sheet. Details below.

- **Drive visual harness (dev tooling, no user-visible change).** `integration_test/drive_visual_test.dart` plus `scripts/verify_sim.sh` (`FLOW_TEST=integration_test/drive_visual_test.dart DEVICES="iPhone 17 Pro|iPhone SE|iPad Pro 11-inch" VARIANTS="light:large dark:large light:accessibility-extra-large"`) capture the whole Drive capture list (27 frames: region switcher, cell/repeater inspectors, offline pill, toast, GPS weak/denied, guide, stop sheet, report) per device and appearance, with Location, region, antenna and prompts pre-seeded, and fail the run on any STEPFAIL, MISSING or OVERFLOW. Dev-build-only hooks: `TileFetchGate.debugForceOffline` (also `--dart-define=MS_FORCE_OFFLINE=1`), `TileFetchGate.tilesSettled`, `AppState.debugSetLocationAccess`. Release builds ignore all three.
- **New Drive screen: the map with a bottom panel (Drive redesign WP3a; ON by default, More > Developer > New Drive screen turns it off).** The AppBar is gone and the map is full bleed and never resizes. A hand-built panel sits on it with three positions: Immersive (dock only, tab bar hidden), Dock (88 pt above the tab bar, the map shows 77% or more of a 402x874 phone) and Medium (about 46% of the height). Drag the header or tap it to move; a fast flick moves one step; springs, no overshoot. The dock has three things only: how many repeaters heard the last ping and how long ago ("No echo" in the warning colour when none did, a warning mark after 5 silent pings), a 64 pt Ping circle whose ring drains to the next automatic ping (taps are ignored while a ping is out and for 2 s after), and Stop (Start drive when idle; Drive saved with View report and Start new after a drive). Medium holds the old footer's contents: pings heard ratio and a keep-open switch (removed in 0.46.0), distance, elapsed, last SNR, new cells, repeaters, GPS accuracy, the two repeaters that heard the last ping, antenna, ping settings, log, messages, map guide. Above 5 mph for 3 s Medium closes itself after 15 s without a touch unless that switch is on (removed in 0.46.0). Background repeater refreshes are paused while a drive runs. The panel remembers Dock or Medium between launches.
- **Repeater badges and readable names (Drive redesign WP5).** Every repeater on the map is now one badge drawn by one painter (heard, roster and network lists merge by key, heard > roster > network, so a repeater is never drawn twice): a tower badge from a sprite atlas (donut below z11, 20 pt to z13, 24 pt above, 28 pt with a green tick when heard this drive, 34 pt with an accent halo when selected; rooms are rounded squares), coloured by three freshness states that stay apart without colour (Fresh solid blue, Recent tinted amber with a ring, Stale hollow grey with a dashed ring; 24 h and 7 d, as on the website). Names are 13-14 pt semibold with a 3 pt halo (a pill on Street and Topo), up to 80 at once, placed on a grid only when the zoom or camera really moved, kept 300 ms before they fade. The old amber diamond markers, the name card and the SNR/name tags are gone; link distances are placed with the names. Repeater cluster bubbles are neutral with a freshness ring. `RepeaterRef` gains `kind` (room servers were always treated as repeaters). Default ON, replacing the old path (no flag).
- **Layers sheet redesign, one layer system, layer choices remembered, and ten layer fixes (Drive redesign WP6).** The Map layers sheet is now a non-modal sheet (detents 40% and 75%, the map stays live) with a base-map picker, the ten final layers in four sections (This drive, Coverage, Repeaters, Display), an inline colour key under every row built from the map's own colour functions, a Network coverage options page (colour by, detail, window, source, growth slider), the guide ("What do the symbols mean?"), credits, filter and a confirmed Reset. Every switch, the Pings mode and the network coverage options now survive a relaunch (`map_prefs.json`; the timeline, filter and selection do not). The bool-bag `MapLayers` and the dead `neighbours` entry are gone; "All MeshCore repeaters" (56,889 points) is off by default, region repeaters stay on. Fixes: Share heard shows heard-but-no-SNR cells purple like the website (F1); "Heard this drive" draws only repeaters this drive heard (F2); Your coverage hexagons follow the Heard / SNR mode (F3); range rings draw whenever there is a position, idle too (F4); a saved network copy says "Saved copy from {date}" (F5); the Lines switch gates tapped lines too (F9); tap-a-cell and tap-a-repeater lines no longer need a driver key (F8, live check: both endpoints answer 200 without one); the timeline says "No growth history yet" or "Only one day of data so far" instead of "could not be loaded" (F10). The guide gains Your coverage, the fresh / recent / older repeater badges and the purple and grey rows.
- **Repeater and room login sheet (chat redesign WP9; behind the chatRedesign flag).** One sheet for repeaters and rooms: a single password field, a "Log in as guest" button, no Admin/Guest switch (the node's reply decides the role), a warning when the password is the factory "password" or "hello", and a hint of the defaults when the field is empty. Failures are inline and different: "That password was not accepted." (the node answered with 0x86) versus "No reply after N s. Wrong password, out of range, or the saved route is stale." with Search for it / Try again, and "The radio is busy with another request (waiting 1 of 2)". The route (saved or search) sits under More options; a search login forgets the saved route first and clears the stale-route warning. Saved passwords use new Keychain keys per radio and node (`admin.pw.v2.<radio>.<node>`, old entries migrate on first read, one wipe removes everything) with an optional Face ID guard. Rooms: the join header is replaced by a thin bar (Log in to post, then Joined / Joined as admin / Joined, read only), the joined state shows in the Contacts list, and the stand-alone room screen is deleted (More > Repeaters now opens the room conversation). Resume through HAS_CONNECTION is built and tested but stays dormant until the link sends it (needs a real radio). Passwords are never logged (tested). With the flag off the old login screen and room header are unchanged.
- **Stats from a user (chat redesign WP8; behind the New Chat screens switch).** The Stats tile on a person and the Telemetry tile on a sensor now open a Stats sheet instead of "coming soon". It asks the contact's radio for telemetry through the shared remote-request queue (so it never collides with a login or repeater refresh), shows what came back (battery, position with distance when known, temperature/humidity/pressure and other readings), says in words what the person's radio withheld ("Maya's radio doesn't share location."), and shows a "No reply" card instead of a spinner when nobody answers. Sensors get a "Refresh every 10 s" switch (background priority, dropped when the radio is busy) and a sparkline per reading. Users are telemetry-only (a companion does not answer a status request).

## [0.27.0+42] — 2026-11-02 — the Map tab is now Drive, the whole app uses the system font, nicer popups, one map, a new contact profile, the ping-position fix

What you will notice in this build: (1) the whole app is in the iPhone system font (SF Pro) now; (2) the bottom tab that said Map says **Drive**, the tab bar is see-through and blurred, and there is a mini drive bar while a drive runs; (3) popups are iOS-style (action sheets for Stop drive and Export, page sheets for the drive report, small toasts instead of snackbars); (4) tapping a contact opens a proper profile screen; (5) pings right after you start a drive now use your real position, not an old one; (6) with a radio connected, the Radio screen has a new Device settings screen. The big Drive and Chat redesign screens are NOT on yet: they stay switched off behind flags (Chat redesign is in More > Developer) until they are finished.

- **Map core extraction, one map instance, new map credit (Drive redesign WP2; looks the same, behaves better).** `coverage_map.dart` is split: the private widgets moved to `ui/map/parts/`, the engine's camera/follow state to `core/map_view_controller.dart` (one `MapViewController` per app session inside `DriveMapModel`), tap arbitration to `core/map_hit_resolver.dart` (priority ping > repeater > observer > cell, decided in the same event-loop turn instead of after a 90 ms timer), overlay slots to `overlays/map_overlay_host.dart` (banner, top-left, top-right, controls, attribution, bottom; no lower-left slot; each slot clipped and bounded by the others; insets published once through `core/map_insets.dart`). The full-screen route is gone: the full-screen button expands the same map (footer collapses to the status line and Start/Stop/Ping, tab bar hidden), so the camera, selection and layers are one and the same. The GPS-banner height probe and its shared notifier are deleted (the host lays the slots out from the banner's own size). The old bottom-left credit stack (source chip, legend, credit pill, fold toggle) is replaced by **one always-visible 12 pt credit line, bottom-right, with an (i)** that opens a Credits sheet (licence text and links, OpenTopoMap/SRTM on Topo, MeshCore Map, where the base map comes from right now, the colour key). Banner, Heard box, info panel, pills and the SIMULATED tag are now opaque. `map_layers_adapter.dart` folded into `map_layers.dart`. Regression tests for the ghosted double text (overlay containment, opaque surfaces, no double text).
- **Drive report popups use the shared helpers (last Material popups gone).** The report's Export overflow is now an icon button opening an action sheet (Text summary, CSV, PDF; keys kept; CSV and PDF are omitted instead of greyed when a drive has no pings; the privacy notes moved into the sheet message), and the two share-failure snackbars are error toasts.
- **Contact profile replaces contact details (chat redesign WP6a).** One inset-grouped screen with an 88 pt avatar, "Person · Via 2 repeaters" and "Heard 2 min ago", Share and Edit in the nav bar, and flexible quick-action tiles per kind (Person: Message, Route; Repeater: Dashboard, Route; Room: Open room, Route; Sensor: Route; Ping, Stats and Telemetry join them, labelled "coming soon", only with More > Developer > New Chat screens on). Cards for Route, Last delivery, Public key (middle ellipsis, tap to copy, monospace), Location, Notes, Mute notifications (new: mute a person or room from the profile) and Share contact (QR, link, key, radios nearby, export as file). Name, notes, favourite, keep-on-radio, Block and Remove moved into an Edit sheet (nothing is saved until Done; a dirty Cancel asks first); Block and Remove ask first and offer Undo, and Remove can also delete the conversation. "Always search" and "Reset route" live in a Route sheet until the full Route screen lands. Routes read "Direct" / "Via N repeaters" / "Searching" / "No route yet" everywhere, avatars use the 24-hue contrast-checked palette, the amber star and Material switch are gone. New `AppFlags.chatRedesign` (off by default).
- **Device settings screen (chat redesign WP12).** New grouped list for the connected radio (entry at the top of the Radio screen when a radio is connected): battery and storage, firmware (link to the official flasher), Add-new-contacts / auto-add by type / max hops / overwrite oldest, who can request telemetry, share location in adverts, path hash size, always-confirm sends, Console (the radio's own command line), Bluetooth PIN, encrypted backup and restore of the identity key + contacts + channels, Reboot, and Factory reset (type RESET, lists what is lost). Every write is read back from the radio and offers Undo; a row the firmware cannot do is hidden and listed with its reason. New protocol encoders/decoders (commands 19, 23, 24, 37, 51, 61, 66; replies 14, 29), firmware-derived and not yet run on a real radio.
- **New Chat tab shell and Chats list (chat redesign WP2; behind the `chatRedesign` switch in More > Developer, off by default).** With it on, the Chat tab is a large "Chat" title with a New button, a pinned Chats | Contacts | Network control and a collapsing search field. Chats (the default, and where a cold launch always starts) is one list of direct messages, channels and rooms, pinned first then newest, with the wardrive channel in a System group at the bottom: 52 pt avatar with a type badge, delivery glyph before your own last message, "Draft:" prefix, pin and mute marks, unread pill. Swipe right to Pin, left for Mute (1 h / 8 h / 24 h / until I unmute / mentions only) and Delete (a DM is cleared with a bottom Undo; a channel asks first); long-press shows the last two messages and a menu; pull down to read the radio again; screen readers get the same actions. Network lists your radio, Repeaters, Rooms and Sensors (five each, Show all). The status banner replaces the old per-tab offline notes. The Chat tab badge now counts unread messages (muted and System excluded), not conversations. The old Contacts | Channels tab stays with the switch off; the dead second `ContactsView` and its `contactsBuilder` fallback are gone.
- **Chat-area popups use the shared helpers (chat redesign WP1; behaviour unchanged).** Every dialog, bottom sheet, popup menu and snackbar in Chat, Contacts and Radios (channel add/rename/region/delete, message actions, contact rename/remove/QR, repeater admin confirms and role picker, radio setup confirms, message details) now goes through `showAppSheet` / `showAppAlert` / `showAppActionSheet` / `showAppToast`, with widget keys kept. `confirmSettingsChange` and `editSettingText` in `settings_kit.dart` use them too, which migrates their callers in Settings, Account and Claims. A toast whose timer fired before its first frame no longer throws.
- **Drive-reachable popups use the shared helpers (Drive redesign WP8).** Stop drive is now an iOS action sheet (red Stop drive, separate Keep driving; same keys) from both the Start/Stop button and the mini bar via `confirmAndStopDrive`. The end-of-drive report opens through one `openDriveReport` as a full-height page sheet with a Done button on iPhone and iPad. The antenna, ping-settings, first-run telemetry, region-preset and notification pre-prompt popups are now `showAppSheet` sheets; the ones the phone raises itself (antenna auto prompt, telemetry, preset, notification pre-prompt after a first send) wait behind the drive guard while a drive runs. Antenna and ping-settings open at full height at the largest text sizes, scroll, and no longer cut off helper text or field names. Shell notices and the base-map toast are top-anchored toasts on the Drive tab. No `AlertDialog` is reachable from the Drive tab.
- **Ping position no longer lags at the start of a drive.** The first seconds of a drive have no speed (the app needs a 3 s baseline), and such a fix was treated as a parked car, so it could win over fresher fixes and the next ping measured its distance from a spot hundreds of metres back, pinging too early. A fix without a speed now takes the newest known speed.
- **Popup sweep (Drive redesign WP10).** Every remaining Material dialog, popup menu, dropdown, time picker, bottom sheet and SnackBar outside the Drive-tab and Chat files now uses the shared helpers: settings, privacy (erase and keep-on-phone prompts), Delete my account, offline packs (cellular prompt, delete), sessions (card menu, rename, delete), drive detail, report problem, plan and site pickers, map sheets, region and tools sheets, and copy/error confirmations as toasts (with Undo where promised). New `PickField`, `showConfirmSheet`, `showAppTimePicker` (Cupertino wheel on iPhone). Widget keys kept. The lint allow-list is now only the Drive-tab files and `settings_kit.dart`.
- **The Map tab is now the Drive tab (Drive redesign WP1; shell only, no new Drive screen yet).** Tab renamed everywhere (`AppTab.drive`; a saved `map` still restores it, new writes store `drive`; copy in onboarding, empty states and hints says "Drive tab"). The tab bar is translucent and blurred (sigma 20, opaque under Reduce Transparency or Increase Contrast) and the Drive tab runs behind it; `ShellController.immersive` hides the bar, the rail and the mini drive bar for the coming full-screen map. The Drive tab icon is the car (`AppSymbols`). The screen's "Map / Drive mode" title row is gone. The mini drive bar is now 56 pt: dot, last-ping hero ("2 heard" / "No echo"), elapsed time and a 44 pt Stop; Pause pings stays in the Drive controls only.
- **Remote request queue and radio capabilities (chat redesign WP5, no UI).** Every request to another node (login, status, telemetry, neighbours, access list, CLI, anonymous) now goes through one `RemoteRequestQueue` per radio: strictly one in flight, user requests ahead of waiting ones, auto-refresh (`CommandPriority.background`) dropped when the radio is busy, silence ends as `noReply` and frees the slot, a login is never auto-retried, and the Rx log is paused while a request is out. `RepeaterAdminSession` enqueues through it (behaviour unchanged); `radio/caps.dart` adds `RadioCaps` / `RemoteCaps` firmware and permission gates; the simulator can now answer logins (admin, guest, wrong password 0x86, silence) and status requests.
- **Offline pack tooling for Dayton and Cincinnati.** Documentation and tests only: `docs/MAP_TILES.md` lists the CMH/DAY/CVG packs and the additive-only publish rule, and a new test covers the DAY and CVG bounding boxes and a three-pack manifest. No app behaviour change; the packs themselves ship when published to tiles.meshsonar.com.
- **Shared design foundation (WP0 of the Drive and Chat redesigns; no visible screen redesigned yet).** The whole app now uses the **system font** (SF Pro on iPhone and iPad; Barlow retired as a UI typeface, with Apple's per-size tracking and tabular figures on numbers). The two OFL Barlow files stay only as plain assets for PDF export; no Apple font file is bundled. New `lib/ui/design/`: tokens, `AppType`, the four popup helpers `showAppSheet` / `showAppAlert` / `showAppActionSheet` / `showAppToast` (Cupertino on iOS, Material on Android, a drive guard that holds prompts the phone raised itself while a drive runs, toasts that never block the map), `AnchoredSheetHost`, semantic and map colours, avatar colours, `AppSwitchTile`, `ChatStatusBanner`, `TipCard`, state views, `AppSymbols` (open-licence icon glyphs behind a swappable API), a haptics channel and a **Haptics** switch in Settings > Units & display (on by default). Offline-map labels now draw in the system font. `flutter_slidable` and `local_auth` added for the Chat work. A lint test bans new `AlertDialog`/`showDialog`/`PopupMenuButton`/`showSnackBar`/`showModalBottomSheet` uses and Material widgets in Chat folders, with a shrinking allow-list of today's offenders. Map benchmark baseline recorded in `docs/MAP_PERFORMANCE.md`.
- **Development builds no longer create drivers on production.** A debug build (or a release build with the simulator switched on) skips the automatic driver key when the server is meshsonar.com or a subdomain, so simulator QA runs and integration tests stop leaving throwaway "Driver N" rows behind (18 on Nov 1 2026). Release and TestFlight builds are unchanged, and a key asked for in Settings still works. To let a dev build become a real driver on purpose: `--dart-define=MESHSONAR_ALLOW_PROD_KEY=true`. Code: `mayAutoCreateDriverKey` in `lib/app/build_flags.dart`, injected as `AppServices.mayAutoCreateKey`.

## [0.26.1] — 2026-11-02 — pings every 15 m by default, a cleaner drive map (folding legend; no coverage-% box, no region pointers)

- **Minimum distance between pings now defaults to 15 m** (was 100 m, which held pings back at stops and in slow traffic: gaps of 60-216 s showed in the first 0.26.0 drives). Still adjustable in Settings > Wardriving and the quick sheet on the Map (15-500 m). A settings file written before 0.26.1 that still holds 100 m moves to 15 m once; a 100 m chosen afterwards stays (`min_distance_default` marks files written by 0.26.1+).
- **Drive map legend folds away.** On the Drive screen's small map the source chip and the repeater-age legend (with MeshCore Map's credit) are hidden behind the attribution line, which stays visible (the tile licence needs it); tap the line to open or close them. The full-screen map still shows everything. Overlays above the credit stack follow its real height.
- **Removed the coverage-percentage box** on the right of the map (the "In view: 62% of 140 cells heard" pill).
- **Removed the pointers to neighbouring regions** (dashed outlines, names, off-screen arrows, tap-to-switch) from the map, and the "Neighbouring regions" row from the layers sheet. Regions are still switched from the region chip and the switcher.

## [0.26.0] — 2026-11-01 — native planning tools, region analytics, account pages and network views in the app; the Map and GPS core rebuilt (display-rate puck with direction arrow, follow camera, offline-safe tiles)

- **Map and GPS core rebuilt: the arrow follows you at the display's refresh rate, the map never janks, online and offline maps are one source.** (1) *Puck:* a navigation arrow (course while moving, compass when stopped, shortest-arc easing, no spin at north) on a velocity-matched dead-reckoning model (fix fusion, parked lock, coasts 5 s through a GPS dip then holds, "GPS weak" tag at 2.5 s, growing accuracy ring), ticking at 60/120 Hz from the engine's `rawFixes`. (2) *Camera:* follows from the same pose in the same frame with the arrow fixed in the lower third; a finger pauses it, the re-centre button or 10 s of quiet resumes it; Settings > Maps: heading-up (also a button on the map), auto re-centre, zoom out at speed. (3) *Cells:* the 3,900-cell coverage layer and the drive hexagons are painted once into a cached picture and blitted per frame (was: every polygon re-projected every frame, plus a 130 ms stall whenever the map rebuilt); big H3 sets build off the UI isolate; the map no longer rebuilds per GPS fix. (4) *Tiles:* own tile provider: cache first, stale beats blank, at most 6 requests, newest first, cancelled off screen, no retry storms, a circuit breaker for no signal; tiles an installed pack draws are never requested; pack outlines and a source chip (Online / Offline map: CMH / Saved map / No map here) on the map. (5) *Diagnostics:* `map_health.jsonl` per drive (Drives > menu > Share map health), overlay under Settings > Diagnostics, frame lateness also goes to the drive trace. Numbers: docs/MAP_PERFORMANCE.md. Tiles and licences: docs/MAP_TILES.md.

- **Native network (V3).** Analyze > Region gains Routes (flood routes: trace one packet hop by hop on a map with Play, or all floods: who carries them, corridors, hop histogram, where floods end, 1-byte collisions) and Findings (insights with evidence and recommendations). Observers open a detail page (noise floor, airtime, battery, packets per hour, packet types, nodes it hears, health chip when the server sends it). Packets and Live rows open a packet detail with a "Trace the flood route" button. More > How it works and More > Method are readable pages. The Trace screen's website link-out is now a native "Network flood routes" button. Needs the website's `region-findings` (capability `regionFindings`) for Findings; the rest uses existing endpoints.
- **Region analytics, native (Analyze > Region: Hops, Silent, Wardrive tabs).** Hop and route histogram (flood / direct, all packets or group text, 6/24/48 h), silent repeaters (advertising in 24 h, never a relay hop, with a what-to-check list; repeaters you claimed are marked), and the group-text share of transmissions and modelled airtime. Same data as the website's /analysis tabs (`region-hop-route`, `region-silent-repeaters`, `region-airtime-share`, website migration 0106). Every tab shows its window, the age of the newest packet and the sample size. The source holds no packet text, so wardrive pings cannot be told from other group text; the Wardrive tab says so and reports the group-text share as the ceiling. Airtime maths: `lib/core/airtime_share.dart`, pinned to the website's numbers by `test/core/airtime_share_test.dart`.
- **Plan tools are native screens** (no browser): Airtime and load, Radio presets, Point-to-point link, Coverage painter, Coverage check, Field data. Airtime/presets/link maths runs on the phone (`lib/core/plan/`, ports of the website's `airtime.ts`, `presets.ts`, `mesh.ts`, `profile.ts`, `coverage.ts`, golden-tested against numbers the website generates). Link and painter use the website's existing public `score-link` and `coverage` calls (only the points and settings are sent); channel load uses `airtime-load`. The last result of each is kept on disk and shown "as of" when offline. The Plan tab drops the external-link icon for these and the "Coming next" list is empty. Planner, Recommended build and Site explorer still open the website.
- Account pages are native (no browser hop; the website pages stay): Devices and keys (this phone's key shown for 30 s, a new key for this phone that keeps the drives, the account's other phones, MeshMapper forward key and its import link), a drive as the server holds it with every ping (rename, hide, delete on the server), My reports, the full Leaderboard (30 days / all time, this region / every region), Download my data and Delete my account (`DELETE driver-delete`) in Settings, and observer health and battery on My radios. New server calls: `driver-devices`, `driver-key-reveal`, `driver-key-rotate`, `driver-drive*`, `driver-reports`, `driver-export`, `network-leaderboard` (capabilities `driverAccount`, `networkLeaderboard`); each feature hides when the server lacks it. Settings gains `pending_driver_key` (only while a key change waits for the server's answer). Tests: `test/core/driver_account_test.dart`, `cmat_client_account_test.dart`, `test/ui/account_native_test.dart`.
- **Planning engine, native (Plan tab).** Planner, Recommended build, Site explorer (with site dossier, link terrain profile and Compare), Scenarios and Build tracker are now Flutter screens, not website links. Data: the website's new read-only `plan-native` endpoint (capability `planNative`; the server runs the website's own planning code) plus its public `candidates?ids=`. Planner: objective, number of sites, mount height, link tier, kinds of place, today or live network; numbered build order and links on the map, why each step was picked; the last question is kept and re-asked on open. Recommended build: Likely+ / Possible+ runs by phase, engine vs the original 20-site plan chart, an editable budget (maths on the phone, kept on the phone), risk register, sequence map. Site explorer: search, kind and town filters, sort, distance from a site, map view, select 2 to 4 to compare. Link profile: ground, trees, antenna line and Fresnel zone with height sliders and a link budget, computed on the phone (`lib/core/plan/link_profile.dart`, golden-tested against the website). Scenarios: presets, per-site marginal value, pin to compare, hand-off to the Planner. Tracker is read-only (host contact never shown). Answers go through the shared ETag cache, so the last results work offline with an "Offline - as of" label. Tests: `test/core/plan/`, `test/ui/plan/`, fixtures written by the website's `plan-native.test.ts`.

## [0.25.3] — 2026-11-01 — GPS and ping fix: drives now really use the best-accuracy GPS stream (hotfix)

- **GPS and ping engine: the drive's GPS was never running with drive settings; pings now go out on schedule from the best recent fix.** (1) *Root cause:* `Geolocator.getPositionStream` memoises its stream while anyone listens and ignores the settings of later callers (geolocator_apple 2.3.15 / geolocator_android 5.1.1). The idle region watcher listens in the foreground with accuracy `low`, a 500 m distance filter, auto-pause and no background updates, so a drive that started while it listened got THAT stream: Wi-Fi/cell-grade fixes (35-46 m), one fix per 500 m, no background session. `lib/platform/geolocator_stream_hub.dart` is now the only owner of the plugin stream and restarts it with the most demanding profile any consumer needs (drive beats idle), whatever order they start in. (2) *Fix policy* (`lib/core/fix_window.dart`): the engine keeps the last 8 s of fixes and picks the best one AT the due time (smallest accuracy plus how far the car has gone since) instead of waiting up to 4 s for the platform; the gate is 100 m (was 50) and pings above 50 m are flagged `low_acc` in the trace with their real `gps_accuracy_m`; the first ping needs a fix of 50 m or better (or waits 20 s) and a cached first fix (timestamp older than 8 s on arrival) is refused, so ping 1 no longer lands 1.2 km from ping 2; speed and course the OS does not report are derived from the window (never invented: null when the movement is within the fixes' own error), so `speed_mps` is filled. (3) *Schedule:* the cadence runs on a monotonic clock on a due-time grid (a ping 3 s late does not delay the next), the send is issued before the UI is told, and the fix listener does a list insert only. (4) *Filter:* the no-speed "parked" test took a 10 m/s car for parked at poor accuracy (the hold radius saturates at 40 m) and froze the dot and ping position for ~9 s at a time; it now needs 8 still, non-trending fixes, and the smoother predicts with velocity (alpha-beta) so it no longer trails the car. (5) *Visible:* `AppState.gpsHealth` (Waiting for GPS (12 s) / GPS weak (47 m) / No GPS for 8 s / Precise Location is off with an Open Settings button / While Using advice) with `GpsHealthBanner` in `lib/ui/drive/`, `AppState.rawFixes` (every fix, speed and course filled in) for the puck, `AppState.driveHealthSink` (`lib/core/drive_health_sink.dart`) for UI frame lateness, and a Ping timing card on the drive page (sent vs expected, gap p50/p95/max, lateness, what held pings back) read from the trace. Per-ping trace gains `fix_age_ms, acc, low_acc, fix_rule, cands, refused_poor, speed_src, late_ms, mono_ms`; the end of a drive writes a `timing` record. No wire-format change, no new permission string.

## [0.25.2] — 2026-11-01 — map quick wins (base maps, coverage modes, filters, coverage %, leaderboard, ping feedback), dead-area warning, observer wizard

- **Map tab quick wins.** Base-map cycler under the layers button (Chart, Street, Dark, Topo; offline packs still used except for Topo). Two new coverage colour modes in Coverage options: Ping age and Noise vs typical (own colour ramps; grey and purple keep their meaning, strength colours stay for signal). Filter drawer (result, age, repeater, my pings only). "In view: N% of M cells heard" pill. Trophy button: the region leaderboard plus your totals. Settings > Wardriving > Ping feedback: haptic tap on/off and an optional sound (off by default), different for heard and heard nothing.
- **Become an observer (More > Radios and tools).** A five-step guide from "I have a radio and a repeater" to a repeater that reports to MeshSonar: connect the radio, claim it, claim the repeater with its admin password (the existing login-attested claim; nothing on the repeater is changed and the app sends it no commands), point it at the broker (opens the website's /observers/setup), see it on the map. Free, no approval.
- **Dead-area warning.** On the Map tab, after 5 transmitted pings in a row with no repeater heard, a chip says "No repeaters heard for N pings" and clears on the next echo. Display only: no extra airtime, no change to the ping cadence.
- **The Ping chip and the Wardriving slider now agree.** The chip quotes the slider's label ("Ping 30 s / 300 ft"), not the exact conversion (328 ft).

## [0.25.1] — 2026-11-01 — integration pass, privacy-zone editor, region switching, Drive Format v1.3, Plan "Where to drive next"

- **Drive Format v1.3: ping-by-ping comparison with MeshMapper (website PR 194, migration 0099).** When the server lists `meshsonar.drive.v1.3` in `driveFormats`, uploads are v1.3 and each tx ping carries `outcome` (`echo` | `no_reply`) and `window_ms` (the listen window actually used, kept on the ping on disk). Older servers get the old body unchanged. Contract-tested against the website validator (`test/core/cmat_contract_test.dart`), wire shape in `test/core/drive_v13_wire_test.dart`.
### Integration pass (contacts, rooms, banners, Plan)
- Contacts: repeaters and rooms get an Admin button in their details (remote administration through your radio); rooms open as a conversation with the room-login header on top.
- One in-app banner per message (the Notifications layer owns it); tapping it during a drive on the Map tab opens the conversation over the map and Back returns to the live map.
- More has a Notifications row. Radio-away screens (Chat, Contacts, Tools, Repeaters) all say "Radio not connected" with a Connect button.
- Plan tab: "Where to drive next" lists grey (mapped, silent) and unmapped areas near you from the network coverage data, with a map, distance, direction and Navigate (Apple Maps).

- **Privacy zones in the app (website parity).** Settings > Privacy & data sharing > Privacy zones is a map editor: add a zone by tapping the map ("Add a zone", one tap = one zone) or "Use my location", radius 50-5000 m, a name, up to 10 zones, move on map, delete with Undo, and the trim distance for the start and end of each drive. Tapping a zone selects it and never adds a second one. Coordinates are rounded to 4 decimals and longitude wrapped before they are saved or sent (the same rules as the website's one validator, proven against its real code in a contract test). Works with no signal and no driver key yet: changes are saved on the phone and sent when there is a key and a connection (`GET/POST /api/cmh/driver-privacy`); the screen says which, and whether the zones are shared with your whole account. A server without `capabilities.driverPrivacy` gets a plain message. iPhone and iPad layouts, text up to 2.5x, dark mode, 48 px targets, VoiceOver.
- **Region switching from the map (website parity).** A "Neighbouring regions" map layer (on by default, shown when zoomed out to region level): dashed outlines and names of the 15 nearest regions, off-screen ones pinned to the edge with an arrow. Tap a name or an outline > "Switch to <region>?" with Cancel as the default > the map frames that region and the selection clears; colour mode, palette and layer switches stay. The region switcher gains Recent (last 3), and "Near <region>" when there is no GPS fix; the "Outside coverage" chip opens the nearest regions. Computed on the phone from the stored regions list, so it works offline; same order as the website (contract-tested).

## [0.25.0] — 2026-11-01 — one app, one radio: chat, contacts, tools, repeater admin, alerts; sonar dot; ping engine fixed

- **Contacts and direct messages (M2).** Chat > Contacts is real: search, filters, favourites, New nodes nearby (Add / Ignore),
  contact details (route, position on a map, QR, share, notes, block, remove), add by QR / link / key, the radio's list with
  "On your radio: 45 of 100" and a way to free space, and Contact settings (ask before adding, per-type auto-add, replace the
  oldest when full, hop limit). A direct message is written in the shared conversation screen with a route strip on top; delivery
  says Sending / Sent / Delivered in 2.4 s / Not delivered with the reason; long-press > Details lists every try. Every state (no
  radio, syncing with progress, failed with Try again, radio full) is explained in plain words. The conversation's empty state scrolls
  at the largest text size and its message field is 48 dp tall. Rooms stay read-only until room login exists. One camera screen
  (`QrScanScreen`) now serves channels and contacts.
- **Contacts and direct messages, foundation.** The phone is the master copy of your contacts; the radio's table is
- **Chat (wave 2A).** The Chat tab is real. Channels: your channels with last message, unread count, pin and mute; a pinned
  System section for the wardrive channel (pings sent, last ping, "paused by the airtime budget", read-only View traffic).
  Add a channel: join Public, join a # channel, scan a QR code, paste a link or a name and secret, create a private channel.
  Channel info: QR code and link to share, notifications (All / Mentions / Muted), pin, region, rename, delete; plain-language
  errors when the radio is away, full, or too old. Conversations: delivery state under each message (queued, sending, sent,
  heard by N repeaters, delivered, not sent with Retry / Delete), live byte counter, drafts, search in a conversation and
  across all, long-press copy / details (SNR, hops) / delete, tappable links, mentions. Driving: typing is off above 8 km/h
  unless the person says someone else is typing (removed in 0.46.0); new messages show as an in-app banner; Map has a Messages button that opens a half-height sheet.
  Chat never leaves the phone. New dependencies: `mobile_scanner` (QR camera, BSD-3, iOS camera string added) and `qr`.


- **Repeater administration and rooms (M4 part 1).** Free remote administration of your own repeaters and room servers, through your radio:
  More > Radios and tools > Repeaters and rooms, and "Administer this repeater" on a repeater's sheet. Login with the admin password (memory
  only; "Remember passwords on this phone" is an off-by-default Keychain opt-in); Overview (battery, uptime, noise, airtime, packets, errors,
  clock skew with a confirmed Sync clock, a plain-language Health check, flood and local adverts), a grouped Settings form where every change
  is reviewed (current to new, consequences, typed confirmation when it can cut the repeater off or lock you out), sent once, read back and
  shown as Verified / Could not verify / Not applied, with Undo; Neighbours, Regions, Access (access list, guest and admin password, test a
  password) and a Console that sends only commands it knows. Binary requests (status, telemetry, neighbours, access list, anonymous clock and
  regions) are used wherever the repeater offers them; CLI replies are matched by a two-character tag; reads retry, writes never do. Rooms:
  join and read posts in Chat (a room only pushes to radios that joined), post, manage as admin. Wire facts: PROTOCOL section 12.
- **Contacts and direct messages, foundation (M2, no screens yet).** The phone is the master copy of your contacts; the radio's table is
  a cache. `ContactManager` (`ChatService.contacts`) syncs incrementally and resumably, offers nodes it hears as "New nodes nearby"
  instead of letting the radio fill itself, keeps the radio's table from silently overflowing, puts a contact back on the radio before a
  DM to it, and floods a DM's last try with RESET_PATH. New radio frames (remove, reset path, export / import / share, ask-before-adding,
  per-type auto-add) with firmware byte fixtures; the simulator models the contact table, auto-add rules and CONTACTS_FULL.
  Database schema is now v2 (contact radio state, advert time, ignored nodes). Hardware checklist: PROTOCOL.md section 11.
- **Alerts (wave 2C, M3).** Alerts start when the chat UI wires `ChatService` in (`AlertsRuntime.bindChat`); the settings, reconnect and
  diagnostics below are live now. Local notifications behind an interface
  (`flutter_local_notifications`), per-conversation threads, badge from unread conversations, in-app banners while the app is in
  front, quiet hours, privacy default "New message" on the lock screen, Settings > Notifications with honest states (not allowed,
  blocked, restricted, radio not connected, iOS may pause the app), a test notification, per-conversation mute and mentions. The
  system permission prompt is never shown at launch: our explanation first, at the first send / join / the Settings switch.
- **Reconnect on launch:** the radio in use is remembered and reconnected within about a second of a start or of returning to the front
  ("Reconnecting to <radio>…", Reconnect button after about two minutes); cleared by a deliberate disconnect.
- **Radio queue warning** when a drain finds 12 or more of the radio's 16 waiting messages.
- **Spike S1 harness:** Settings > Diagnostics > Background Bluetooth test (log that survives the app being closed, notes, copy),
  `docs/BACKGROUND_BLE_SPIKE.md` with the source facts and the manual test script. Two experiments, both off by default: an iOS
  "wake keeper" (native, ios/Runner/BleWakeKeeper.swift) and a second Bluetooth engine on `universal_ble` (BSD-3, has iOS state
  restoration; `flutter_reactive_ble` has none). Background delivery is NOT claimed: no device result exists yet.
- Android: foreground service for the radio link and notification permissions declared; not compiled (no Android toolchain here).
- New dependencies: `flutter_local_notifications` 22.3.3, `universal_ble` 3.1.0 (adds about 2 MB to the iOS app).
- **Ping and detection pipeline audit (Nov 1 2026).** Root cause of "not as sensitive / sluggish" since the session rewrite:
  the TX arbiter treated a chat layer merely bound to the radio as chatting, so every drive got the 2% ping budget and an
  hourly 1% cap for an unknown region. Replay of the same scripted 2 h drive (15 s cadence, SF7): 336 of 480 pings sent with
  holes up to 931 s (pre-session engine: 451); 1 h at 10 s on SF8: 93 of 360 (pre-session: 328). Now 481 / 361, exactly on the
  interval. Fixes: arbiter budgets only for 10 min after a chat message, an unknown region has no hourly cap; auto pings fire
  from a one-shot timer at the due time (was up to 1 s late); the send leaves before the noise floor read; the listen window
  is 10 s (was 7 s, like MeshMapper) and extends while repeats are still arriving (15 s max, never past the next ping); pings no longer wait up to 15 s for the platform's current-position call; "Heard N repeaters so far" from
  the first echo; per-ping `trace.jsonl` of every frame and why it counted or not.
- **Settings > Wardriving**: wardrive channel, "Send pings to the mesh" (off = listen-only), what goes on the air
  (`MS:` + 10 characters), airtime per ping at the radio's SF/BW, cadence, and a This drive counter (pings sent, repeater
  hearings, observers confirmed). Replaces Radio > Channel / Discovery / Auto-ping / Minimum distance.
- **Observer feedback**: the Drive screen shows "Last ping: heard by N repeaters, M observers confirmed" using
  `GET drive-status?session=` (polled every 45 s while driving, uploaded pings only).

- **Sonar puck: the dot moves with you, continuously (Andy's field report: "GPS is jumpy and only shows when a ping is sent").**
  Every GPS fix used to rebuild the whole map (network cells, hexagons, repeaters, labels) and then jump the dot to it; as
  those layers grew (0.9 network cells, 0.22 grid-by-zoom and names, 0.23 link lines) the rebuild got slow enough to make the
  dot hop and stall between pings. Now the dot is its own layer (`lib/ui/map/live_puck.dart`, motion in `lib/core/puck_motion.dart`):
  it glides between fixes (pushed up to 1.2 s along your course, eased), rejects accuracy outliers and teleports (documented
  in the file), shows an accuracy disc and a heading cone, and repaints at 30 fps without touching the other layers; a ticker
  that sleeps when you stand still. The camera follows the dot until you drag the map; the re-centre button brings it back.
  Recorded pings are unchanged: they keep the engine's own fix, never the smoothed one.
- **Frozen position and skipped pings (prod evidence, session d4833627 / b1a556b8).** (1) The GPS stream is now held open for
  the whole drive (`AppState._driveFixKeepAlive`), whatever the engine, the Map tab or Pause pings do: with no listener the
  stream, and on iOS the background location session, was torn down, so behind another app the position froze on the last
  fix. (2) A ping is never sent from a fix worse than 50 m (`maxPingAccuracyM`); the status says "GPS is not accurate enough
  (±N m): waiting to ping" instead of pinging at a 300 m-wrong place, and Ping now refuses the same way. (3) The parked-phone
  hold no longer forms around a poor fix and its radius is capped at 40 m (it was 2x accuracy: a 300 m fix made a 600 m
  bubble that froze the dot and the distance rule for the next kilometre, i.e. 60-130 s gaps at speed). (4) A cached position
  older than 15 s from the OS is treated as no fix.
- **Ping rings and live lines.** A ping sends sonar rings from the dot while it waits for echoes; when it is answered the lines
  draw out from the moving dot to every repeater that heard it (link orange, never a signal strength, as the legend says), stay
  full for 5 s, then fade to the held look; nothing heard sends one grey ring. Reduced motion: the dot goes straight to each
  fix, no rings, lines appear at once.
- **Ping settings are easy to find again.** New Settings section **Wardriving** (More > Wardriving settings, or Settings >
  Wardriving) holds channel, discovery (listen-only), auto-ping interval, minimum distance and a new **listen window** (4-20 s,
  default 7). The same three sliders open from the Map tab's "Ping 30 s / 100 m" chip. Both apply straight away, even mid-drive.
  (They had moved from a main tab to Settings > Radio, collapsed, when the shell arrived in wave 1C.)
- **Radios and tools (wave 2E).** More > Radios and tools: Trace path (hop-by-hop SNR, distance, map, ambiguous 1-byte hashes flagged, saved and
  compared traces, link to the website's route tool), Discover nearby (both-direction SNR, 4-per-2-minutes cooldown, Add to contacts), Adverts
  (send local / mesh-wide with cooldowns and an airtime note; every advert heard with the region scope check "in scope: #cmh"), Rx log (header
  decode, counts, filters, pause, CSV; other people's message text is never read or stored), Noise floor and health (live chart, Quiet / Raised /
  Noisy with the website's thresholds, MeshSonar's own airtime), Telemetry (battery, temperature, position of a node or this radio), and Radio
  setup with guard rails (limits, a loud confirm for LoRa parameters, read-back after every write, undo, drive guard). Tool traffic goes through the
  command queue below chat and pings. New protocol pieces with fixtures from the live research runs: docs/PROTOCOL.md 2.6. The simulator answers
  all of it (and can show other nodes advertising). The Radio and Settings > Region texts that said MeshSonar never changes your radio now say it
  never does so by itself.
- **New app shell (wave 1C).** Five tabs: Chat, Map, Analyze, Plan, More (rail on iPad and landscape). The old Drive tab is
  Map (Drive is a mode of it), Region and Drives are Analyze, Radio and Settings are in More. Plan lists the website tools
  with working links; Chat shows an honest first-run state until chat arrives. The last tab is remembered.
- **Mini drive bar** on every tab but Map while a drive runs: pings sent / heard, next-ping countdown or what it is waiting
  for, last SNR, Pause pings, Stop (with confirm); tap to open the Map. Pause pings is new: automatic pings stop, Ping now
  still works, resume restores the interval.
- First-run intro gains a "Find your way around" page; More > How it works replays it. Shared `LoadingState` / `ErrorState`.
- Drive screen: the antenna chip and Log button wrap instead of overflowing at the largest text size. Copy that said
  "Drive tab" / "Radio tab" now says Map / More > Radio.
- **RadioSession foundation (internal, no visible change).** One owner for the radio link: `RadioSessionManager` +
  `LinkRadioSession` (`lib/radio/session*.dart`). AppState keeps the drive UX and hands link ownership, connect, reconnect
  and health sampling to it; claims run through it at priority P1. The command queue is its own class with priorities
  (user message > ack/admin > advert > ping > discovery), the offline-queue drain is `MessageSync` (persist-first,
  idempotent, polls every 5 s once something listens because the radio's BLE queue is lossy), and a `TxArbiter` gates pings:
  skipped (never queued late) while the radio's outbound queue is not empty, within 2 s of a user message, over 2% ping airtime
  in 10 minutes, or over the hourly transmit cap (unknown region 1%). With nobody chatting the arbiter is idle and pings behave
  exactly as before. `ScopeGuard` sets the flood scope right before a flood send.
- New protocol pieces for chat, each with a byte fixture written from the firmware source (`test/radio/chat_frames_test.dart`):
  GET_CONTACTS (incremental `since`), full CONTACT / ADD_UPDATE_CONTACT, SEND_TXT_MSG with ack tracking (SEND_CONFIRMED),
  PATH_UPDATED, ADVERT / NEW_ADVERT, CONTACT_DELETED / CONTACTS_FULL, CHANNEL_DATA_RECV, DEVICE_INFO limits, SET_FLOOD_SCOPE_KEY.
- The simulator gained chat traffic (channel messages and DMs injected from tests or a debug screen, ACKs, contacts, a 16-deep
  offline queue with the firmware's eviction rule). Still excluded from release builds.

## [0.24.3] — 2026-11-01 — claim a repeater by logging in (nothing on the repeater is touched)

- **Claim a repeater = log in.** The old flow renamed your repeater, sent an advert and waited for an observer. It no longer touches the repeater at all: no rename, no advert, no command. A successful ADMIN login from your own radio is the proof, and the app tells the server (`claim-start kind=login`, `claim-complete` with an attestation; no password is ever sent). The button shows only on servers that support it (`nodeClaimsLogin`); until then it says so. Leftover name-restore reminders from older builds can still be finished.
- Chat data layer (SQLite store, outbox, search, backup) is in the app but has no screens yet.

- **Chat data layer (no UI yet, no version bump).** `lib/chat/`, pure Dart, on-device only: SQLite (`package:sqlite3`, FTS5
  search that matches any script and folds accents) with versioned migrations; contacts, channels (secrets in the Keychain/Keystore
  through `SecretStore`, never in SQLite), messages with delivery states, drafts, unread counts, mute modes, retention and delete
  history; `ChatService` persists every inbound message before announcing it and ignores replayed frames; an outbox that survives
  restarts with DM retries (flood, then direct once a path is known, last attempt floods), ACK matching and clear give-up reasons;
  the wardrive channel is a hidden system channel that never counts as unread chat; `ChatBackup` export/import (JSON or zip,
  secrets only if you opt in, optional passphrase encryption); `meshcore://` channel/contact links and QR payloads. See
  `docs/DATA_MODEL.md` section 7 and `docs/PROTOCOL.md` sections 9-10.

## [0.24.2] — 2026-11-01 — repeater claim: the real fix; map legend and colour palettes

- Same as 0.24.1 below, now fixed at the root (the text type). Verified end to end against a real radio and repeater with a Bluetooth probe before shipping.
- **Map legend (Legend & Info).** One sheet explains every colour and symbol on the maps, with the real swatches in your
  colour palette and the map's current Colour by mode: your pings (grey = nothing heard, purple = heard but no signal
  reading), network cells (SNR steps with dB ranges, share heard, noise, grey, purple, faded under 3 pings), repeaters (advert
  age), link lines, observers, the heard box, "Owned by you", and short why lines. Info icon in the Map layers sheet, and
  Settings > About > Map legend.
- **Colour palette (Settings > Units & display).** Standard, Colour-blind safe (blue to yellow to orange, never red against
  green; tested against simulated protanopia, deuteranopia and tritanopia with CIEDE2000) and High contrast. Recolours hexes,
  ping dots, network cells, SNR pills, charts and the legend together. In the two accessible palettes link lines turn
  achromatic and dashed so they never blur into orange strength colours. Grey and purple stay distinct in all three. The
  setting is stored as `colour_palette` (older settings files read as standard).
- A repeater in the heard box with no SNR reading is now purple (heard, signal unknown) instead of teal, and the drive report's
  floor marks for pings heard without a reading use the same purple.

## [0.24.1] — 2026-11-01 — repeater claim: commands get answered

- **Claim a repeater no longer fails with "could not read the repeater's name".** Measured on a real radio against a real repeater (INNO-OB-2) with a Bluetooth probe: login worked, but the companion radio refuses a repeater command sent as text type 3 (CLI_COMMAND) with ERR 1 at once, and only passes type 1 (CLI_DATA) on; with type 1 the reply (`> INNO-OB-2`) arrives about a second later as a queued message. Commands are now sent as CLI_DATA. Also kept as defence in depth: commands are stamped from the radio's own clock and strictly increase (a repeater ignores a command not newer than the login). The fake radio and repeater in the tests now behave like the measured hardware (type 3 refused, replay rule enforced).

## [0.24.0] — 2026-11-01 — claim your radios; no approval anywhere

- **No approval wording**: the server no longer holds new keys or drives back (website 0096), so the app says "Not confirmed yet" for an old server's pending key and "once your key is ready" instead of "once the server accepts". The SNR trend says "observers placed in this region", not "trusted observers".

- **Claims follow the server's final contract.** A `409 {owner: "you"}` from `claim-start` means "already yours": the app shows the
  existing claim, touches nothing on the repeater and asks for no password (the claim screen also says so up front for a
  repeater you own). My radios keeps ended claims (last 90 days) in a collapsed "Past radios" list with the reason
  ("Another owner proved control", "You released it", "Removed by a moderator"). Error `code`s (`no_such_challenge`,
  `not_owner`, `no_such_claim`) get plain messages. A contract test asserts no claim request carries a password-like field.

- **Claim a radio or a repeater (needs a server with `capabilities.nodeClaims`).** Settings > My radios lists the radios your
  driver key manages and lets you rename one, choose whether its position is public, add notes, or give it up; the website
  (`/me/radios`) has the full multi-radio view. **A claim only manages a radio: it never decides whether its data is
  recorded, uploaded or counted.**
  - **Claim my radio**: the connected companion signs a server message with its own Ed25519 key (CMD_SIGN_START/DATA/FINISH).
    No password, nothing over the air.
  - **Claim a repeater**: pick it (map panel or repeater sheet "Claim this repeater", your repeaters, or paste its key), enter
    its admin password (kept in memory only, never sent to MeshSonar, 15 characters at most as the firmware reads), and your
    radio logs in over the mesh, reads the name, adds a short code (`MSxxxx`) to it, sends an advert so an observer hears the
    code, then ALWAYS puts the name back and reads it back to confirm. Handles: guest login (not admin), no answer (out of
    range or wrong password), cancel, app backgrounded, radio dropped (restored when it reconnects), restore not confirmed
    (the exact commands to type are shown, and a reminder stays in My radios until done). "Owned by you" shows on claimed
    repeaters. Room servers are not claimable yet.
  - Radio layer: login, logout, status, remote CLI, contacts, signing and export-contact frames, verified against the
    MeshCore firmware source (docs/PROTOCOL.md 2.5); a wrong repeater password gets no reply at all, so the app says "out of
    range or wrong password".
- **Fullscreen map**: the Heard box's maximum height can no longer go negative (soft keyboard over a short window threw "non-normalized height constraints" and left a blank sheet).

## [0.23.3] — 2026-11-01 — repeater lines at the finest cell size

- **Repeater -> cells lines use the server's finest cells** (H3 resolution 11, `capabilities.reachH3`, `repeater-reach?res=11`) instead of the old 270 m x 200 m squares, then roll up to the hexagons drawn at the current zoom. Older servers keep the square shape. Cached answers are kept apart by shape.
- **Thin cells are fainter**: a cell with 1 or 2 pings is drawn at half strength, so one lucky ping is not painted like a measured area.

## [0.23.2] — 2026-10-31 — taps that work, and a map that tells the truth

- **Repeater taps work everywhere.** The amber repeater markers of your own drive only toggled a label (no panel, no lines); they now open the info panel and draw the lines to every cell the repeater was heard in. A tap on a repeater drawn on top of a coverage cell no longer risks opening the cell underneath. (The panel's repeater taps in the network layer already worked.)
- **Ping dots are tappable** (they were ignoring touches, so the dots "showed nothing"): tap a dot for lines to the repeaters that heard it with their SNR, and its full details in the collapsed panel. A ping that heard nothing says "mapped, no signal".
- **Colours follow one rule.** Green and the other strength colours mean measured coverage. A ping or cell that was mapped but heard nothing is GREY (it was red). A ping or cell that was heard but has no signal reading is its own purple "heard, signal unknown" (it was teal, which read as good). Share-heard colouring no longer paints 0% heard in the red "weak" step. Legends say so, and the report's "red ticks" are "grey ticks".

## [0.23.1] — 2026-10-31 — link lines you can see, and an info panel that leaves the map alone

- **Link lines are orange** (one colour, dark casing) so they stand out from the SNR-coloured cells; the SNR stays in each label and in the panel.
- **Tapping a cell or a repeater opens a collapsed info panel** (one line: what you tapped and what the lines found; tap to expand) instead of a modal sheet that covered the map. It holds Fit all links and Close; a tap on empty map closes it.
- **Repeater info with the calculated figures** (from `repeater-reach` totals): cells heard in, pings heard, drives and drivers, best and median SNR, farthest heard, last heard, above the existing repeater details. A repeater no MeshSonar drive has heard says so ("No MeshSonar drive has heard it yet") instead of drawing nothing silently. The cell panel lists the repeaters heard there with pings and SNR.

## [0.23.0] — 2026-10-31 — map link lines

- **Map link lines (like MeshMapper).** Tap a repeater: a line runs to every coverage cell it was heard in. Tap a coverage
  cell: a line runs to every repeater heard there. Lines are coloured by best SNR (the map's own scale), the 24 with most
  pings carry an SNR label ("+6.5 dB"), at most 250 are drawn, and a chip under the map says "Alpha heard in 14 cells" /
  "12 repeaters heard here (+2 not on the map)" with Fit (frame all links) and Clear; a tap on empty map clears too.
  A repeater's cells come from `repeater-reach` (`reachDriverKey`), re-bucketed onto the hexagons drawn at the current
  zoom (pings add up, best SNR kept) and redone when the zoom crosses a band. A cell's repeaters come from the new
  `GET cell-links?h3=` (`capabilities.cellLinks`, approved key; meshcore-insights migration and handler). Only public
  drives, trimmed, as in repeater-reach. Failures say so in the chip; no key or no capability = no lines. Website
  counterpart: the same lines on the coverage and mesh maps (meshcore-insights). Code: `lib/core/map_links.dart`,
  `lib/ui/map/layers/link_lines_layer.dart`; tests `test/core/map_links_test.dart`, `test/ui/map/link_lines_test.dart`.

## [0.22.0] — 2026-10-31 — first field-test fixes

- Layers sheet: the MeshCore Map credit and its age are one line ("Data: MeshCore Map (map.meshcore.io), as of ..."), not two.

- **Weather and drive-data logging fixes (test drive: "weather not being logged").** Root causes: (1) a drive that
  went up as plain v1 (site-config not answered in time, or Weather switched on after the upload) never told the server
  `enrich.weather=true`, and nothing sent it later, so the server never looked the drive up; (2) the drive report hid
  the whole Weather block (silence) when the viewed region's site-config had not loaded, the key was not approved, the
  switch was off or the drive had not uploaded; (3) the "pending" text promised 30 minutes while the server also waits
  2 hours after the last upload (real delay 2 to 3 hours); (4) the launch catch-up was marked done for the run even when
  it failed offline. Fixed: the weather choice is part of the session fingerprint, so a drive the server holds with the
  other choice gets one small ping-less v1.2 upload (also when Weather is switched on or off, and on the next launch);
  drives older than 60 days are left alone. The report block always shows (switch off, no approved key, server does no
  weather, not uploaded yet with the real delay, pending, unavailable with the privacy-trim reason) and "no context
  recorded" names the categories that are off.
- **Map: repeater names, and the grid now follows the zoom** (Andy's test drive: "I have to click a repeater to see the
  name; the grid did not match the zoom"). Branch `fix/map-labels-grid`.
  - **Repeater name labels** on the Drive map, the full-screen map and the drive report map, beside every repeater the map
    draws (known/heard diamonds, region roster dots, global network dots). One painter (`ui/map/layers/repeater_name_labels.dart`)
    so labels never overlap each other, a marker, a cluster bubble, the link/ring captions, the heard box, the button
    column or the credit stack; right of the marker, else left, above, below, else dropped. Zoom-dependent: nothing below zoom
    9, heard-this-drive repeaters from 9, everyone else from 11, with a per-zoom budget (8, 14, 24, 36, 60 labels); heard
    first, then nearest to you (or the map centre). Halo in the surface colour for light and dark, Dynamic Type up to 1.6x,
    ellipsis at 150 px. Markers now speak their name to VoiceOver ("Repeater Westerville Water Tower").
  - **New layer "Repeater names"** in the layers sheet (Network section), default on, **saved** (`Settings.mapRepeaterLabels`,
    JSON `map_repeater_labels`, written only when off). Showing repeaters at all was already switchable (Repeaters, Region
    repeaters, All MeshCore repeaters).
  - **Grid vs zoom.** The drive's own hexagons were always H3 res 9 while the network layer used the zoom table, so at street
    zoom the drive's cells were about 5x bigger than the network's. Both now use one table (`kCoverageResBands`,
    `coverageResForZoom`): res 7 below zoom 11.5, 8 to 12.5, 9 to 14, 10 to 15.5, 11 above. The drive hexagons re-roll
    (`cellToParent(geoToCell(res 11))`, never a direct lookup) the moment a pinch crosses a band; the map also reports its opening
    zoom so the network fetch starts at the right resolution; the fetch debounce is 250 ms (was 500). A resolution pinned in
    Coverage options pins both layers. Tests: `test/core/coverage_res_table_test.dart`, `test/ui/map/hex_zoom_test.dart`.
  - **Other map fixes found in a simulated drive on iPhone 17 Pro and iPad Pro 11-inch:** the result flash and the report card
    covered the SIMULATED tag and the repeater-age legend (they now sit above the credit stack,
    `DriveMapModel.attributionStackHeight`); ring and link-distance captions and heard-repeater tags piled onto the cluster
    bubbles when zoomed out to a region (now drawn from zoom 10); labels were hidden under the heard box in full screen.

- **First-time-user and field-use UX pass (non-map screens).** Stop drive asks "Stop this drive?" first (Keep driving is the default). The
  connection chip says "Reconnecting…" instead of "Not connected" while a dropped radio reconnects. Log button and report-card dismiss
  are 48 px tall; the onboarding Skip is 48 px; every stat tile reads to VoiceOver as one thing ("Pings: 3"); the onboarding page dots and
  illustrations have proper semantics. Bluetooth permission refused: an **Open Settings** button next to the message. Radio signal in
  plain words ("Good signal") instead of dBm. Onboarding now says the phone will ask for Bluetooth and Location. Every user-visible string
  that contradicted the automatic key ("Pending approval", "Request a key", "An admin needs to approve", "approved key", "server admin")
  is reworded (key badge: Waiting for the server / Ready to upload / Turned down / Switched off); `test/ui/copy_consistency_test.dart`
  keeps them out. "Connect a radio (or the simulator) first." no longer appears in release builds. About no longer points at a file that
  is not in the app. The drive report card subtitle no longer truncates; the report map credit no longer says "flutter_map |".
  Largest Dynamic Type: the Drive tab used to overflow by 78 px with Start drive off screen (at 2.3x and up); it now scrolls
  the status, stats and chips under a fixed-height map and pins Start/Stop and Ping now at the bottom (test at 2x and 3.1x),
  the map overlays and the connection chip stop growing past 1.3x / 1.5x, stat labels shrink to fit, and a section label with an
  action ("Nearby radios" + "Scan again") stacks instead of breaking one letter per line.
  `integration_test/screens.dart` now also walks onboarding, the disclosure sheet, Connect (scan and Bluetooth-off), the antenna sheet, a
  live simulated drive, the Stop confirmation, the drive report, Drives, Radio and Region.

- **The Simulator is out of release builds.** `simulatorAvailable` (`lib/app/build_flags.dart`) is `kDebugMode ||
  --dart-define=MESHSONAR_SIMULATOR=true`: the Connect screen entry, the onboarding button and the simulator's code are
  gone from the App Store / TestFlight app (checked by `scripts/verify_release_no_sim.sh`). Debug builds and tests keep
  it. Onboarding and the Drive hint no longer mention it. App Review notes now rely on a demo video (docs/APP_STORE.md).

## [0.21.0] — 2026-10-30 — production readiness (TestFlight candidate)

- **Bluetooth now runs on `flutter_reactive_ble` (BSD-3-Clause)**, replacing `flutter_blue_plus`, whose licence needs a
  paid commercial licence for for-profit use. Same behaviour behind `RadioScanner` / `ByteTransport`: scan filtered on
  the MeshCore UART service, MTU 185 on Android, TX notifications, write without response when allowed. Bluetooth off,
  unauthorised or unsupported is reported before scanning or connecting. **Not yet exercised against a real radio.**

- **One-tap onboarding: the driver key creates itself.** A phone with no key asks the server for one at launch, on
  returning to the app, and when the server changes (`AppState.ensureKey`): no form, no approval wait on a server
  with open registration (production). The registration name is the generic "MeshSonar driver" (the public handle is
  "Driver N" until a callsign is set). Failures (offline, 429) are quiet and retried with a growing pause. Removing
  the key turns `Settings.autoKey` off so it never comes back unasked; Settings > Driver key then offers **Create my
  key** (name, callsign and email optional), which turns it back on. Onboarding page 3 now says nothing needs signing
  up. New setting key `auto_key` (default true). Tests: `test/app/auto_key_test.dart`.

App Store readiness audit (PR `fix/app-store-readiness`; details and App Store Connect answers in [APP_STORE.md](APP_STORE.md)).

- Privacy policy: linked in the app (Settings > Privacy & data sharing, About, and the driver-key request form) to `https://meshsonar.com/privacy`.
- Account and data deletion (guideline 5.1.1(v)): "Delete my collected data" is now "Delete my data and account": it adds Delete my account (opens the website page that deletes the account, drives and keys), Delete all drives on this phone, and Remove the driver key from this phone.
- Simulator drives are never uploaded and the Simulator's packets are never shared (a drive recorded with the simulated radio is made-up data and used to go to the community map when a key was present). The Simulator rows say so.
- Background location is for recording a drive only: the idle region watcher no longer keeps a low-power background stream with "Always" granted (it runs in the foreground only). The "Always" and "While Using" permission strings and the in-app explainer now describe exactly that.
- Info.plist: `ITSAppUsesNonExemptEncryption` = false, `UIRequiredDeviceCapabilities` (arm64, bluetooth-le, location-services), removed the unused `NSBluetoothPeripheralUsageDescription`.
- Tests: `test/ui/app_store_readiness_test.dart` (policy links, deletion screen, large text on iPad windows, plist and icon invariants), Simulator upload guard, idle watcher.

- Stream 7 finish: stats-parser edge-case tests (truncation, trailing bytes, extremes), PROTOCOL.md verification table marking which radio frame layouts are still unverified against real hardware, privacy manifest / App Store mapping documented in FEATURES.md. The drive hook, disclosure v2, per-category switches, phone sensors and v1.2 context upload were already on this branch.
Field-robustness pass (branch `fix/field-robustness`): the drive path audited end to end before real-device tests and App Review.

- **Radio drop mid-drive now reconnects and resumes in the same drive** (ROADMAP P1, was "stays in error"). `AppState` reconnects to the same radio with growing waits, `WardriveEngine.resumeOnLink` rejoins the channel on the new link and keeps the cadence; the radio-health sampler follows the new link. Plain reasons while it tries ("Bluetooth is off...", "radio isn't answering"). Stop ends the loop. The engine also notices a dead link between pings and in listen-only mode.
- **Exports are chunked** (ROADMAP P2, was "document or split"): a drive over 5,000 pings exports as `-partNofM.json` files that are each a valid upload body, shared in one sheet (`ChunkedExport`, `services.shareFiles`). A drive that fits is byte-identical to before.
- **Sync status codes**: 429 stops the run and pauses automatic uploads for `Retry-After` (default 60 s); 5xx, 408 and no network stop the run after the first failure (it used to wait out a 120 s timeout per queued drive); 413 halves the request until accepted; every one keeps all pings. New plain-language texts for 429, 413, 5xx.
- **Offline queue**: finished drives that never uploaded are retried at launch and on every resume (quietly, at most every 2 minutes, never while driving).
- **GPS gone mid-drive**: after 20 s the status says to check Location and permission; a remembered GPS fix older than 30 s is never used for a ping.
- **Phone clock off from GPS time** by more than 5 minutes (steady over three fixes): one warning per drive.
- **Drive list speed**: `JsonlDriveStore.sessions()` reuses a drive's summary while its files are unchanged (a 6,000-ping drive was fully re-parsed on every refresh, including each in-drive upload tick).
- Simulator pass (iPhone 17 Pro, iPad Pro 11-inch): the Drive map's "No pings yet" hint no longer sits under the region chip on a phone; the About licence text is unwrapped from its 75-column hard breaks.
- Tests added for each (`radio_reconnect_test`, `sync_status_codes_test`, `offline_queue_test`, `long_drive_test`, `wardrive_resilience_test`, long-drive cases in `drive_store_test`), including the two mutation-check gaps in TESTING.md (echo de-dup prefers fewer hops; out-of-range SNR/RSSI become null).

## [0.20.1] — 2026-10-28 — 559 regions

The platform went from about 5 to 559 active regions. Design, measurements and the asks for the server: [REGIONS_AT_SCALE.md](REGIONS_AT_SCALE.md). Not installed anywhere (the app is on hold).

- Region index: parsed on a background isolate, written to the cache only when it changed (a 304 no longer rewrites the 3.4 MB file or re-encodes it), re-asked after 6 h in the foreground (not while a 429 or a failure is backing off, `Retry-After` honoured), the same list object kept when the answer is the same. Launch no longer parses (40 ms) and re-encodes (150 ms) the 3.4 MB index on the main isolate (laptop figures; a phone is slower).
- Region detection: typed-array point-in-polygon (holes, MultiPolygon), a position held by several regions names the most specific (smallest real area) and reports the others ("you are also here (shared border)", "also CODE"); a seam between two thinned outlines (300 m) resolves to the nearest outline instead of "outside coverage"; near an edge the exact outline is fetched once (`regions-index?slug=`); "outside every region" picks the nearest by true edge distance (the old box-only pick was wrong for L-shaped zones).
- Region picker: lazily built list with search (accent-insensitive; name, code, slug, country), "Near you", countries as headings; nearest first now ranks by centre distance inside a big box; short lists unchanged.
- All regions screen: figures are read only for rows on screen, three at a time, politely (it used to fire 559 reads at once); a 429 pauses the reads and says so; countries as headings; the comparison table is a collapsed card at the top covering the regions read so far (at most 25) and says so.
- Server asks answered (meshcore-insights PR `api/app-559-asks`, migration 0087; the app reads each field when present and falls back when absent): `regions-index` rows carry `country`, `country_code` and `machine_derived` (the app no longer reads the country off the end of a region name when the server says; the name-suffix reading is the fallback for an older server); the All regions screen uses ONE `regions-figures` read for every region (per-region reads only when the server lacks it; a 429 waits and asks the same single question again); a region whose outline the server drew by machine shows a quiet "Machine-derived outline" note on the Region tab. `radioPresetNone` / `preset_none` and `timezone` were already read and are now sent.
- Radio preset: a region with no preset says so, shows the server's stored reason and evidence when sent (`radioPresetNone` / `preset_none`, forward compatible) and otherwise "The server has not said why"; never the US preset or another region's; provenance (published / community-observed, note) shown from the region catalogue (`/v1/regions`); the previous region's site-config is never shown after a switch; entering a region with no preset says so in the notice. Time zone shown when the server sends it.
- Brand-new region (no observers, no drives, no preset) checked against the real UKK answers: every panel says what is missing.
- The viewed region and the switcher order are computed once per index / fix, not on every notification. `CmatException.retryAfterSec`, `RegionStatsException.status`.
- Tests: new tests over a 559-region stand-in (`test/support/regions_559.dart`): geometry (agrees with the old ray cast on 20,000 points), border slivers, nested zones, seams, switcher order, search and accents, index service (fingerprint, back-off, refine, off-isolate parse, big file round trip, 304 on a 3.4 MB body), the picker sheet and All regions screen at 559 (built rows, reads in flight, 429 pause), preset states, crossing into a no-preset region, the foreground cadence, the empty new region.
- Gate: `flutter analyze` clean; `flutter test` 1,611 pass / 37 skip / 0 fail (baseline 1,534 / 37 / 0). Under heavy machine load `drive_report_v2_test`, `wardrive_cadence_test`, `wardrive_engine_test` and `offline_basemap_test` can time out; they pass alone.
- Tooling: `tool/bench_regions.dart`, `tool/bench_regions_new.dart` (AOT benchmarks over a real `regions-index` body); `scripts/verify_sim.sh` flow gains a region picker screenshot step and no longer exits silently when no simulator matches (it prints which one is missing; this Mac has no iOS simulator runtime installed, so the flow was not run).

## [0.20.0] — 2026-10-25 — Driver insights, RF windows, weather in reports

- Your progress shows your whole account's history from the server (`driver-summary`, capability `driverSummary`): totals, weekly charts (UTC Monday weeks), recent server drives and a comparison with this phone, with a stored offline copy and explicit error states. The Chart/Table switch moves under the title at large text sizes.
- Repeater detail (Region tab and drive repeater sheet): "Where MeshSonar drives heard this repeater" from `repeater-reach` with the driver key (`reachDriverKey`): tiles, map of reach cells, signal-by-distance chart, every state explicit, 10-minute on-disk cache with offline copy.
- RF tab: time window selector (24 hours, 7 days, 30 days, 90 days) when the server offers `rfWindow`; daily points for 30 and 90 days; per-window offline copies. `RegionFetch.fail` carries the HTTP status.
- Repeater detail: 30-day signal trend from `snrDaily` (daily mean direct SNR from our observers, honest gaps, trend sentence from 7 days of data).
- Drive report text, CSV (`weather` table) and PDF now include the server's hourly weather when it is ready (model values, Open-Meteo credit); nothing when it is not.
- Fix: the weather answer is kept 1 hour (was 6) and is dropped when the server's weather is erased or the Weather switch is turned off.
- Drive context is uploaded (Drive Format v1.2) to a server that lists `meshsonar.drive.v1.2` in its site-config: device and radio details, the weather flag, per-ping altitude/course/pressure/battery and the radio-health and phone samples (never a coordinate, never the local-only BLE signal). Any other server gets exactly the plain drive, byte for byte. A drive is never lost to its context: a v1.2 upload refused as a whole is sent again as the plain drive, a ping whose context is refused is stored without it, and refusals are counted in the upload line. Context recorded after its ping was uploaded, and the context of drives uploaded before the server accepted it, is delivered by itself (`POST drive-context`); retries never double count.
- Opt-out is real: a category switched off is never uploaded, its context is removed from every drive the server does not have it for (so turning it back on does not send it), and, with a key, a dialog offers to erase what the server already holds (Erase highlighted); a server that cannot erase says so. Weather off tells the server to stop and delete.
- Settings > Privacy & data sharing: each category says where its data goes with the connected server ("Uploaded with your drive." / "Saved on this phone only: this server does not accept it yet."); Weather for my drives is live when the server looks it up (about 5 km, Open-Meteo.com, CC BY 4.0).
- New: Delete my collected data (Settings > Privacy & data sharing): deletes all drive context and the shared packet headers on the server with the server's counts, handles the hourly limit, unknown key, no key, no connection and older servers in words; separately (never the default) deletes the context saved on this phone.
- Drive report: Weather block for uploaded drives (stream 7 WP6). Shows the server's Open-Meteo weather for the places and hours of the drive: tiles, charts with a Chart / Table switch (temperature and dew point, wind, air pressure), all hourly values, and the weather model's station pressure compared with the phone barometer (labelled as model value for about a 5 km cell vs cabin pressure). Every state is explicit (not looked up yet, partly looked up, off for this drive, nothing to look up, offline with the stored copy, 404, 429, errors with Retry); an old server or the category switched off hides the block. Answers are cached on disk per drive (`ready` 6 h, others re-asked after 5 min, at most 50 asks a minute). "Weather data by Open-Meteo.com (CC BY 4.0)" (link to open-meteo.com) sits under the values, in About and in THIRD_PARTY_NOTICES.md. New `Units.precipitation` (mm / in), `speedValue`, `pressureDelta`.
- Repeater list refresh by delta: when the server offers `networkRepeatersDelta`, the 55k-row "All MeshCore repeaters" list is kept fresh by asking only for what changed since the stored cursor (`network-repeaters?updated_since=`; live check Oct 25 2026: 332 KB decoded / 187 KB on the wire against 6.5 MB / 3.6 MB for the full list). Removed keys are deleted first, then changed rows replace or add by key, the cursor moves to the answer's `asOfS`, and the list is saved atomically (the repeat of the server's last two minutes is harmless). Any 410, refusal, inconsistent body (counts that do not match, half the list vanishing), stored list over 13 days behind, last full download over 30 days ago, missing capability or missing stored list falls back to the full list (with ETag) once, with one line in Diagnostics and nothing shown to you. The 6 h gate, the 10 s pull-to-refresh floor and the failure back-off are unchanged; a failing delta (offline, 5xx, 429) keeps the stored list and never turns into a full download.
- The launch repeater sync waits (up to 4 s) for the site config so the delta capability is known; without it the full list is used as before.
- Tests: delta apply, cursor math, fallbacks, persistence, bytes saved, AppState wiring with the capability on/off and region switch, global layer scope edge (39 km in / 41 km out), and a live contract test (`MESHSONAR_LIVE_CONTRACT=1 flutter test test/core/network_delta_live_contract_test.dart`).

- Offline maps verified against the real hosted CMH pack (tiles.meshsonar.com): header, directories and tiles checked byte for byte against an independent reader; real tiles rendered in both palettes.
- Fixed: the PMTiles reader failed every concurrent tile request ("async operation is currently pending"), so a downloaded pack would have drawn mostly blank on the map. Reads are now queued on the file handle.
- Offline map style now matches the online map: OSM Carto colours and road hierarchy through the same grey/paper (light) and chart (dark) colour matrix as the online tiles. Labels: place names by size, road names along roads, motorway refs, river and lake names, with wide halos for reading in the car. No glyph files needed in the app.
- The map now switches region pack as the view moves (sticky where packs overlap) and back to online tiles outside every pack, instead of choosing once from the starting centre.
- Offline maps screen: "Download on Wi-Fi only" (default on; on cellular it shows the size and asks), downloads queue and resume by themselves on Wi-Fi, on return to the app and after a restart; "Update available (size)" with the old pack kept in use until the new one is verified; pack list cached with ETag so the screen works offline ("Offline - pack list as of"); per-pack size, total and Delete all; stalled downloads fail after 30 s instead of spinning; a partial download from another version is discarded instead of appended to; honest full-disk message.
- Fixed: dark mode showed light offline map tiles (both palettes shared one tile-cache key); the style now has its own id and version per palette, so style changes also invalidate cached tiles.
- Fixed: the Reports tab asked `/api/<slug>/region-report`, which is 404 for every region but CMH; it now uses `/api/cmh/` on the region's host like the other region data, so DAY and CVG reports load and are cached.
- Fixed: Offline maps storage accounting could crash while a download finished (flaky screen test).
- Region tab offline-first: saved data shown with "Offline - as of", honest "No connection" states with a working Retry on every panel, and a clear "Live needs a connection" on the Live tab. Busiest-hours data is now saved for offline use.
- Units: besides Auto / Metric / Imperial, distance, speed, height and altitude, temperature (°C/°F) and air pressure (hPa/inHg/mmHg) can each have their own unit; each follows Units by default. Old settings files load unchanged.
- Settings on phones: app bar Search and Sections (jump to any section); every unavailable control now says why and how to enable it; removing the driver key says how to undo it.
- A last-known position older than 72 hours (was 24 h) is labelled and can still centre the map, but no longer switches the region or shows a region notice or preset prompt.
- Map layers sheet rebuilt from the layer registry: sections This drive / Coverage / Network / Around you, and every server-fed layer says where it stands (count and source, loading, "Couldn't load" with Retry, "Offline - as of …", or the switch disabled with the reason, e.g. "Not available on this server yet").
- New map layer "All MeshCore repeaters", on by default: every repeater with a public position from the server's network list (live: 55.6k), coloured by last advert (24 h / 7 d / 30 d / older), with a legend and the MeshCore Map credit. In your region it shows that region plus 40 km around it; with no region known it shows the whole world as count bubbles that split as you zoom in. Bubble counts are large, high-contrast and read by screen readers. Shows "Not available on this server yet" (switch off and disabled) on a server without the list.
- Region repeaters on the map are now clustered and come from the synced roster (offline too); tap one for its sheet with "Open repeater page" (was a name tooltip).
- New map layer "Observers": the region's observers that share their position; tap for online state, noise floor, packets per hour and more.
- Tap a cluster to zoom into it; tap a repeater or observer for its detail sheet.
- Fix: the network repeater list never loaded in the app (its background decode failed with "object is unsendable"); it is now decoded off the main isolate as intended.

- The Drive map and the Region tab open on the phone at once (last-known position), then move to the fresh GPS fix unless you moved the map; an old position is labelled "Last known location, 3 d ago". With no position the app opens on the last region, else on all regions.
- Location off, not asked, denied, restricted, approximate or services off: a plain note with the right action (Allow location, Open Settings) and "Choose region". Nothing is asked on launch.
- Repeater lists sync on app open and resume (region roster with ETag, and the server's network repeater list once it is offered) and are stored for offline names and map pins; the Repeaters panel shows "Updated 5m ago" / "Offline - as of 2d ago".
- Repeater names: region roster first, then MeshSonar's list, then the network list near you, then map.meshcore.io; prefixes the region marks as shared are never guessed. With the network list available the 17 MB map.meshcore.io download is skipped.

- Settings restructured into Account & driver key, Region, Units & display, Map & offline maps, Privacy & data sharing, Radio, Drives & uploads, Data & storage, Diagnostics and About, one file per section under `lib/ui/settings/`. Every row explains what it does; destructive and sharing changes ask first.
- Settings search: matches titles, explanations and keywords and jumps to the row (opens its section, tints the row, announces it to screen readers). Sections fold from their headers on phones; wide screens (>= 840 dp) show sections and content side by side.
- Privacy & data sharing: one switch per data category from a registry (today only packet headers); turning sharing on asks and lists exactly what is shared; erase what the server holds at any time; "What MeshSonar shares" page; the location explainer is reachable from Settings. The first-run sheet and Settings now use the same text, and it lists every field actually sent (packet fingerprint, app version and platform were missing).
- Data & storage: space used by drives, saved region data, repeater names, the public node map and offline maps, with clear actions that state the cost first. Only fully uploaded drives can be removed there; drives with pings waiting or rejected always stay.
- Diagnostics: view, copy (secrets hidden, coordinates rounded, same rules as problem reports) or clear the diagnostic log.
- Location explainer wording corrected: between drives a coarse position is used on the phone to keep the region right (it said "no tracking when you are not driving").
- Charts: every chart now has a Chart / Table switch and reads its numbers to VoiceOver (one chart kit, `lib/ui/charts`); the repeater sparklines use it too.
- Drive report v2: noise floor during the drive, reply RSSI, TX power, signal by distance to the repeater (direct links, the website's distance bands), heard by speed, GPS accuracy; Export as text or one CSV file (contains your exact track).
- Region tab: new RF tab (noise floor by observer, by hour of day, SNR histogram; an observer that went quiet is named and its line stops) and Growth tab (known nodes over time, weekly churn, roles, hash sizes).
- Region tab: Export region report as text, JSON, one CSV with every table, or any table as the website's own CSV file.
- Your progress (Drives tab card): every drive on this phone by ISO week (Monday start, your local time): distance, heard %, new grid cells, new repeaters; totals, best drives, and your radio's noise floor and TX power across drives. It says plainly that it covers drives stored on this phone.
- Repeater "Your drives": on the repeater detail screen and the drive repeater sheet, how often and where (grid cells on a small map, never your track) your drives heard it, best SNR, last heard and farthest.
- PDF export: the drive report and the region report as PDF (charts, every table row, Barlow embedded, your units), shared through the share sheet (Print / Save to Files). New dependency `pdf` (Apache-2.0, pure Dart, no network).
- Charts: the region overview sparkline, the Reports panel bars, the Analysis heatmap and the drive heard strip moved onto the chart kit; the sparkline, bars and drive-card strip now read their numbers to VoiceOver.
- Radio protocol: decoders, encoders and byte tests for GET_STATS core (battery, uptime, error flags, queue) and packets
  (30 B and 26 B), and GET_BATT_AND_STORAGE; `MeshCoreCompanionLink` reads them (unsupported asked once). The simulator
  answers all of them.
- Drive context core (stream 7, not yet switched on in a drive): `RadioHealthPoller` (60 s, never during a ping),
  `DriveContextRecorder`, per-drive `samples.jsonl` / `ctx.jsonl` / `context.json` beside the drive (uploads and
  exports byte-identical), category list with disclosure text (`lib/core/data_categories.dart`), GPS altitude, course
  and accuracies kept on `GeoFix`.
- Units: air pressure (hPa / inHg) and temperature (°C / °F).
- Data collected during drives (stream 7, opt-out): motion and altitude, phone barometer, phone battery, phone and app
  details, radio health (battery, uptime, error flags, packet counters, airtime, storage, every minute, never during a
  ping), the radio chip's temperature (from the radio's own telemetry, ESP32 / nRF52 boards) and radio settings,
  recorded with the drive on this phone only (not uploaded). Drive report: noise floor and SNR by radio temperature. Weather is listed as not
  available yet. No phone air temperature (iPhones have no sensor).
- First-run disclosure v2 "What MeshSonar collects": every category with its own switch, Continue / Turn all off;
  shown once to everyone who saw only the packet-header sheet; nothing new is collected before it is seen.
- Settings > Privacy & data sharing: a switch per category; off stops at once and offers to delete it from the drives
  on this phone. Drive report: new "Phone and radio context" section. Export files add the drive's context.
- iOS: Motion & Fitness usage text for the barometer and an app privacy manifest (PrivacyInfo.xcprivacy).
- Map engine groundwork (not on screen yet): grid clustering for 5-20k points (`core/cluster_index.dart`), map links compatible with the website's `/coverage` URL (`core/map_view_state.dart`), the layer registry with website `?show=` keys and honest per-layer availability, a single-painter clustered repeater layer for the global "All MeshCore repeaters" list and the region roster, and a repeater detail sheet (copy key, last advert, distance in your units, Open repeater page).

## [0.19.0] — 2026-10-24 — Timeline, telemetry, offline cache

- Map layers > Network coverage > Coverage options: "Coverage growth (as of)" slider with play/pause and a Live reset; the map shows a "Coverage as of <date>" badge while scrubbed back (server `public-coverage?until=`).
- Opt-out telemetry uploader: packet headers and metadata only (type, route, path hashes, SNR/RSSI, time, packet hash), never payloads or coordinates, never your own pings or private message types. Turning it off clears the queue and offers to erase what was already shared.
- Region data is cached with ETags; with no network the Region tab shows stored data labelled "Offline - as of ...".
- The region follows the phone's GPS when not driving (same preset: notice and switch; different preset: prompt; the radio is never changed silently).
- Repeater detail screen (tap a repeater in the Region tab > Repeaters).

## [0.18.0] — 2026-10-23 — Coverage layer controls

- Map layers sheet > Network coverage > "Coverage options": hex detail (Auto picks H3 resolution 7 to 11 by zoom, or pin one), colour by Best SNR / Share heard / Noise floor with a legend, since chips (1 h, 24 h, 7 d, All) and source chips (All, MeshSonar, MeshMapper); tapping a cell opens a sheet with pings, heard share, best and median SNR, repeaters heard, noise floor and last measured. The coverage timeline needs a server change and is not built.

## [0.17.0] — 2026-10-23 — Units everywhere, offline map packs

- Settings > Units (Auto / Metric / Imperial) now drives every distance, speed and height shown in the app: drive stats, drive detail and sessions, the drive report and its exported text, map rings and repeater link tags, heard box and repeater widgets, ping detail, the antenna sheet and the min-distance slider; the region Stats, All regions, Reports and Repeater detail screens follow it too. Auto follows the phone's region (US, Liberia and Myanmar are imperial).
- Offline map packs (Settings > About > Offline maps): download, pause, update and delete per-region PMTiles packs; the map draws a pack when one covers the view. No pack is published yet.

## [0.16.0] — 2026-10-23 — Stats, All regions, Live, Radio tab, border-crossing polish

- Region screen: Stats tab (live drivers, figures, 30-day leaderboard), All regions screen (groups, per-region figures, sortable compare table), and a Live tab streaming region packets over SSE (reconnect with backoff, 65 s watchdog, pauses in the background).
- Radio tab (read-only): the connected radio's settings beside the viewed region's preset with Matches/Differs per field, plus an on-demand community preset comparison. Telemetry: first-run disclosure and a Settings switch (on by default, opt-out); packet headers/metadata only, never message content; no uploader is wired yet.
- Region awareness: a region change commits after 3 consecutive fixes with 100 m edge hysteresis; banner on automatic switches; a different radio preset asks first and never writes to the radio; iOS "Always" location explainer; the map centres on the viewed region; region data cached on disk with an "Offline, as of" chip.

## [0.15.0] — 2026-10-23 — Packets panel

- The Region tab's Packets panel is live: recent packets for the viewed region with route filter chips (All, Flood, Direct, T-flood, T-direct), a Live/Paused switch that polls every 10 s while visible, pull-to-refresh and honest pending, busy and reconnecting states.

## [0.14.0] — 2026-10-23 — Region tab panels

- The Region tab now shows real data for the viewed region: Overview (stats, packets-per-hour sparkline, recent events), Repeaters (searchable, sortable, filterable list with detail sheet and an optional "Region repeaters" map layer), Observers, Analysis (role and hash-size mix, busiest-hours heatmap, hops, top repeaters) and Reports (24 h figures, trend, notable events, network health, data sources). Packets is still a placeholder.
- `hosts_static_test` allow-list includes the new region API clients.

## [0.13.0] — 2026-10-23 — region switcher and Region tab

`pubspec.yaml` is `0.13.0+17`.

- **Region tab (new, 2nd tab)** hosting website data for the viewed region as tabs (Overview, Repeaters, Observers,
  Packets, Analysis, Reports; panels land as their own files, see `lib/ui/region/region_panels.dart`).
- **Region switcher** (chip on the Region tab and the Settings "Region" tile): lists ALL regions from `regions-index`,
  the phone's GPS region first, then nearest; "Follow my location" returns to automatic. Outside every region the
  nearest region shows. The choice and the last viewed region are saved (`region_manual`, `region_last`).
- The coverage layer and the radio-preset display now follow the viewed region (read from that region's own host);
  a custom server keeps single-region behaviour. Region detection now uses the real boundary polygon.
- Settings: new "Region & units" section (region, preset of the viewed region, Auto/Metric/Imperial). The setting is
  stored; `lib/core/units.dart` (tested) is the formatting core, screens migrate next.

## [0.12.0] — 2026-10-21 — discovery (listen-only) mode

`pubspec.yaml` is `0.12.0+16`. Bundle id unchanged. A pure app-side feature — no server change (`docs/
MESHSONAR_DRIVE_FORMAT.md` already documents `"kind": "tx" | "rx"` as current, accepted, default `"tx"`), and no
collision with the in-progress drive-stats work in its own separate worktree.

Research grounding this build (`meshsonar-infra/docs/planning/meshmapper-teardown.md` §3.3-3.4, citing
`wiki.meshmapper.net` and `github.com/MeshMapper/MeshMapper_Flutter_App`): MeshMapper's own "Passive" mode still
transmits a zero-hop discovery request every 30 s — not fully silent. Its separate Passive RX logging pipeline is
continuous and independent of transmission: it overhears `GRP_TXT`/`ADVERT` traffic, keys each sighting by the
**last-hop** repeater (MeshCore's `Mesh.cpp` appends each repeater's hash to the end of the path before
re-flooding, so the last path entry is the one physically heard, not the first), keeps the best-SNR sighting per
repeater, and flushes a batch every 25 m moved or 30 s elapsed. This project's privacy stance is stricter than
MeshMapper's: listen-only means nothing goes out at all, so the DISC-every-30s transmission is dropped; everything
else about the Passive RX pipeline (continuous overhearing, last-hop keying, 25 m / 30 s batching, best-SNR per
repeater) is mirrored.

- **A discovery/listen-only drive mode: the phone transmits nothing — not even the privacy-hardened `MS:<tag>`
  ping — and only records what it overhears.** `WardriveConfig.listenOnly` (immutable mid-drive, same as
  `channel`) and `Settings.discoveryMode` (persisted, locked while driving). The engine still joins the channel
  (`ensureChannel` is BLE-local, never an RF transmission) to get the secret needed to decrypt overheard traffic,
  but a continuous RX collector (`DefaultWardriveEngine._onPassiveHeard`, running for the whole drive, not a
  few-second window around a ping) replaces the auto-ping cadence entirely. `pingNow()` throws in this mode;
  interval/distance/next-ping status fields go null — they don't apply when nothing is ever transmitted.
- **`HeardTracker.addPing`** (`lib/core/heard.dart`) no longer gates on `kind == PingKind.tx`: the live Heard
  panel/map now populates during a discovery drive too. Safe change — a normal tx drive never emits rx pings,
  before or after this, so tx-drive behaviour is unchanged.
- **UI**: Settings → Wardriving gains a "Discovery (listen-only)" switch, disabled (not hidden) while a drive is
  active — a privacy-critical toggle, no silent-ignore-mid-drive ambiguity. The interval/minimum-distance sliders
  show as greyed out with a "doesn't apply" caption when discovery mode is on. The Drive screen hides "Ping now"
  entirely in discovery mode (not just disabled) and the map hint/status text says "Listening" instead of
  ping-oriented language.
- **Fixed a real pre-existing bug this feature surfaced**: the drives list' "Heard %" (`heardCount/pingCount`)
  would show a misleading "0% heard" for an all-rx (discovery) drive — reading as a failed drive, not a successful
  listen session. `lib/ui/drive_stats.dart`'s `DriveStats.heardPercent` already guarded this correctly
  (`txPings == 0 ? null : …`); `SessionSummary` (`lib/core/api.dart`) gained the same tx-aware `txCount` field,
  computed in `lib/core/drive_store.dart`, and `lib/ui/sessions_screen.dart`'s percentage now guards on it the
  same way. `AppState.heardPercent` (the live Drive-screen stats strip) had the identical bug — only ever dormant
  before this feature made an all-rx drive possible — and got the same fix (`AppState._txCount`).
- Gate: `flutter analyze` clean, `flutter test` all green (baseline 591 passing / 7 skipped after the previous
  release below, plus this feature's new tests).

## [0.11.0] — 2026-10-21 — more live, mid-drive stats

`pubspec.yaml` is `0.11.0+15`. Bundle id unchanged. Pure UI/local-logic addition — no wire format change, no new
server calls.

- **A second stats strip on the Drive screen, shown only while actually driving** (hidden before Start and after
  Stop — the drive report covers the final figures once the drive is over):
  - **Distance** and **Elapsed** for this session, summed/measured the same way `DriveStats`/`DriveReport` already
    do (ping-to-ping haversine; `session.startedAt` vs. the clock) — just live instead of computed once at the end.
  - **A running new-vs-repeat grid-cell tally** ("N new" / "N repeat"): the live counterpart of the after-drive
    report's "new grids" figure. New `lib/ui/drive/drive_live_stats.dart` (`DriveLiveStats`, a `ChangeNotifier` owned
    by the Drive screen) reuses `drive_report.dart`'s exact cell identity (`cellIndexOf`, CMAT's 0.002°×0.0025° grid)
    and its earlier-local-drives history rule, reading that history once per drive (async) and then classifying each
    new tx ping against it incrementally, rather than recomputing the whole drive's cells on every ping.
  - **GPS accuracy of the current fix** ("±N m", colour-coded good/fair/poor by the same bands `position_filter.dart`
    already treats as acceptable/marginal; "No fix" while waiting for one). `DriveMapModel` gained a `fix` getter
    (the `GeoFix` behind the existing `position`) so this reads the same continuously-updated fix the live map
    position already uses, rather than opening a second GPS subscription.
- **Deliberately left out this pass:** a "time since last heard repeater" stat — the live heard box already shows
  each repeater's `pings ago`/`missed N` state, and a second, wall-clock-based number next to it would compete for
  attention rather than add anything a driver can't already see at a glance.

## [0.10.0] — 2026-10-20 — live region awareness

`pubspec.yaml` is `0.10.0+14`. Bundle id unchanged. Builds on the website's `GET /api/cmh/regions-index`
(already live, serving the same region codes/bboxes/boundaries for `meshsonar.com` and every `<region>.
meshsonar.com` host). This is purely live, local, in-app feedback — the server already tags every ping's true
region correctly at upload time regardless of connectivity, so this never changes what a ping is tagged as.

- **Drive-screen badge: which MeshSonar region the phone is physically in, right now.** A small chip above the
  map's full-screen/layers buttons shows the region's code (e.g. "CMH") once a fix and a regions index are both
  known. Detected at app startup (one-shot GPS fix, before any drive begins) and kept live during a drive by
  riding the engine's own GPS stream — no second, always-on `Geolocator` subscription. States handled
  explicitly, each shown plainly rather than left blank: nothing yet (no cache, no fetch has ever answered) —
  badge hidden; a fix but no regions-index data — "Locating…"; a fix outside every known region's bbox —
  "Outside coverage"; offline on a stale cache — the matched code, with the tooltip saying so; a normal match —
  the code, full name in the tooltip.
- **A one-shot "Entered DAY" notice on a border crossing mid-drive.** Reuses the same transient-notice mechanism
  as the upload success/error banners (`AppState._say`/`pendingNotice`/`takeNotice`, shown as a `SnackBar` by
  `HomeShell`) rather than inventing a new one. Only fires for a genuine change into a different *named* region
  while actively driving; silent background detection at startup or while idle never pops a toast.
  - New `CmatClient.regionsIndex()` (public, no driver key) in `lib/core/api.dart`/`cmat_client.dart`, following
    `siteConfig()`'s parsing/error convention exactly (malformed response → `CmatException`, not silent garbage).
  - New `lib/core/region_lookup.dart` (pure Dart): `RegionIndexEntry` model (code/slug/name/url/bbox/boundary),
    `regionAt()` — bbox-only point-in-rectangle matching with a nearest-bbox-centroid tiebreak for overlaps — and
    `RegionIndexCache`/`FileRegionIndexCache`/`MemoryRegionIndexCache` + `RegionIndexService`, a fetch-then-cache
    wrapper mirroring `FileRepeaterCache`'s shape: a failed fetch falls back to the last-cached index rather than
    going blank.
  - **Scope cut, deliberate:** matching is bbox-only this pass, not point-in-polygon against `boundary` (real
    algorithmic risk under a same-day deadline) — `boundary` (`Polygon` or `MultiPolygon`) is parsed and cached
    for later, never evaluated yet. No per-ping region/IATA field was added to the upload wire format (a
    separate, lower-value, cross-repo change). Overlapping bboxes at a point are resolved by nearest centroid —
    simple and defensible, not a geometric guarantee; a judgment call for this pass.
  - `AppServices` gained an optional `regionIndexCache` (null in tests unless set; the real app wires a
    `FileRegionIndexCache` next to `settings.json`).

## [0.9.0] — 2026-10-20 — network coverage on the live map

`pubspec.yaml` is `0.9.0+13`. Bundle id unchanged. Builds on the website's `GET /api/cmh/public-coverage`
(already live, serving the same cells `/coverage` draws on meshcore-insights).

- **Network-wide coverage, drawn on the Drive screen's map by default.** A new quiet background layer shows
  every driver's measured coverage (squares or H3 hexagons, whichever grid the region uses) underneath the
  pings, repeaters and links — "where hasn't this been driven", not just this drive's own pings. On by default,
  no extra step to find it, since basic visibility while driving was the point. Coloured by best SNR, the same
  4-step legend the website's `/coverage` page uses (strong/likely/possible/stretch green/blue/amber/red); an
  area nobody has measured is simply left blank — that absence is the gap indicator, so there's no "no data"
  placeholder to build or to misread.
  - New `CmatClient.publicCoverage()` (public, no driver key) and `CoverageCell`/`CoverageGrid`/`PublicCoverage`
    models in `lib/core/api.dart`, matching the server's response field for field (minus the per-source split,
    out of scope for this pass).
  - New `lib/core/network_coverage.dart`: pure logic turning a `PublicCoverage` answer into drawable cells
    (square bbox or H3 hexagon boundary) bucketed by colour-by dimension. Best SNR is the one wired into the map
    today; share-heard and noise-floor buckets are implemented and tested too, ready for a picker later if
    that's ever wanted.
  - `CoverageMap` (`lib/ui/map/coverage_map.dart`) gained a `networkCells` parameter, drawn as a new layer right
    above the basemap tiles (the bottom of the data stack) — reusing the exact same widget the live drive map
    already uses, not a parallel implementation.
  - New `MapLayers.networkCoverage` toggle (default on), with a matching switch in the existing layers sheet
    (`showMapLayersSheet`, shared by the Drive screen and the full-screen map) — "Network coverage" alongside
    "Hex coverage", "Pings", etc.
  - `AppState.refreshNetworkCoverage()` fetches once at startup and again on a server-URL change (mirroring
    `refreshSiteConfig()`'s pattern exactly); a failed refresh is logged quietly and never clears cells already
    on screen — stale coverage is still useful for "where hasn't this been driven", so a network hiccup keeps
    showing the last good answer instead of blanking the map.
- **Deliberately left out of this pass** (basic visibility, not full feature parity with the website's
  `/coverage` page): no colour-by picker in the UI (one dimension, best SNR, is enough for an always-on
  background layer — adding a mode switch would be UI weight in the wrong place); no since/source filters, no
  place-picker, no cell-click-for-detail drill-down; no separate region-picker "Stats" dashboard (considered,
  deferred — a good next step, not blocking this one).

## [0.8.0] — 2026-10-20 — Settings knows the server's region and its radio preset

`pubspec.yaml` is `0.8.0+12`. Bundle id unchanged. Builds on the server's `GET /api/cmh/site-config` region +
radio-preset fields (already live).

- **Server region, shown next to the Server URL tile:** a read-only "Connected to: `<host>`" row names the region
  the configured server resolves to (e.g. `cmh.meshsonar.com`). Shown only once the server answers; a slow or
  missing answer leaves today's Server URL tile exactly as it was.
- **Radio preset comparison (informational only — the app never writes to the radio):** a new Settings row shows the
  region's suggested MeshCore RF parameters (name, frequency, bandwidth, spreading factor, coding rate). If the
  region has none configured, it says so plainly. If a radio is connected, its own live parameters are shown
  alongside the region's, each clearly labeled ("Yours" vs. the region's); with no radio connected, the preset is
  shown with a "No radio connected to compare" note.
- **"Manage privacy zones on the website"** button next to "Get a key on the website": opens `<server>/me/privacy`
  in the system browser, same treatment as the existing key-request link. Drivers manage trim radius and privacy
  zones on the site's `/me` pages; no new driver-key endpoints were added.
- A server-URL change clears the old region/preset immediately (never shows a stale region against a new server)
  and refetches once the new URL is saved. All of this is best-effort: fetch failures are logged quietly, never
  shown as an error, and never affect the Server URL tile.

## [0.7.3] — 2026-10-18 — ping text is "MS:" + a random tag

`pubspec.yaml` is `0.7.3+11`. Bundle id unchanged.

- The ping on the public channel is now `MS:` plus a random 10-character tag from the secure random source, for example
  `MS:m3jnr7dan5`. Nothing else: no position, no power, no name. A new tag for every ping, never derived from position, time or driver.
- The tag is stored with the ping and uploaded as `wire_tag` (Drive Format v1.1, optional; servers that do not know it ignore it), so a
  heard repeat can be matched to exactly that ping in analysis. The transmit power is already sent as `tx_dbm`.

## [0.7.2] — 2026-10-18 — see your driver key

`pubspec.yaml` is `0.7.2+10`. Bundle id unchanged.

- Settings > Driver key: tap the eye to show the full key (monospace, selectable), Copy, and it hides again by itself after 30 s.
  It also says which server the key works on. The key stays only on this phone; nothing new is sent anywhere.

## [0.7.1] — 2026-10-18 — privacy: pings no longer carry your position

`pubspec.yaml` is `0.7.1+9`. Bundle id unchanged. **Fixes a privacy leak.**

- The ping text on the public channel was MeshMapper's `@[MapperBot] <lat>, <lon> [power]`, so anyone reading the channel saw the
  driver's position to 5 decimals (about 1 m). It is now `@[MeshSonar] [power]` (power only when known). **No coordinates, ever**:
  `formatPingText` no longer takes a position, and tests assert nothing coordinate-like is on air.
- The site does not need coordinates on the air: your position is recorded on the phone and uploaded with the drive, and the site
  joins observer receptions to each ping by packet hash (Drive Format v1.1 `pkt_hash`, sent since 0.6.0).
- Pings from 0.7.0 and earlier still carry coordinates on the channel. Update every phone and iPad.

## [0.7.0] — 2026-10-18 — hex coverage on the map

`pubspec.yaml` is `0.7.0+8`. Bundle id unchanged. Builds on 0.6.0.

- **Hex coverage layer** on the drive map, the full-screen map and the drive-detail map: your tx pings rolled up onto the same H3
  hexagons the website draws (resolution 9, about 350 m). Green when the mesh heard something from inside the hexagon (shade by best
  SNR), red when it heard nothing. Toggle: Map layers > Hex coverage (on by default).
- The roll-up is by the parent of the resolution-11 cell, like the server, never a direct resolution-9 lookup (they differ for about 6%
  of points). Tests compare cell ids and outlines with h3-js 4.5.0 (`test/hex_cells_test.dart`; needs `brew install h3` to run).
- New dependency: `h3_flutter` (H3 core v4 linked into the app). If the library cannot load, the map just draws no hexagons.

## [0.6.0] — 2026-10-17 — packet hash for the observer join (Drive Format v1.1 ping fields)

`pubspec.yaml` is `0.6.0+7`. Bundle id unchanged. Builds on 0.5.0. Spec: meshsonar-infra
`docs/specs/m2-observer-ingest.md` §3 (source `upload`); build plan M1 "v1.1 fields".

### Added
- **Every ping now carries `pkt_hash`, `tx_epoch_s` and `tx_dbm`** (Drive Format v1.1, all optional, null when unknown):
  - `pkt_hash`: the MeshCore packet hash of the ping (SHA-256(0x05 ‖ GRP_TXT payload), first 8 bytes, 16 hex), the
    key the server uses to join a ping to every observer that heard it. Taken from a heard repeat of this exact send
    when there is one; otherwise rebuilt from the send command (timestamp, the companion's node name, the ping text,
    the channel key). The companion's channel-send reply has no hash, but its packet is deterministic.
  - `tx_epoch_s`: the second inside the packet (the timestamp MeshSonar put in the send command), not a guess from `ts`.
  - `tx_dbm`: the radio's TX power for that ping.
- The wire `format` id stays `meshsonar.drive.v1`: the live server accepts only that id and ignores unknown fields,
  so uploads keep working before and after the server learns the new fields. Older saved pings load with the fields null.

### Tests
- New `test/radio/packet_hash_test.dart`: golden vectors from real #wardriving pings in the Oct 17 observer capture
  (observer hash = hash of the heard `raw` = hash predicted from the send), route/path independence, TRACE path_len,
  MAX_TEXT_LEN cut, JSON round-trip. Two engine tests (hash and send second per ping, with and without echoes).
  The Drive Format shape mirror (`test/core/helpers.dart`) checks the v1.1 fields.
- `no_cmat_strings_test` (0.5.0 re-review): the `\u0043` cases are written escaped again and checked to decode to
  exactly `CMAT`; a joined literal run attaches to the literal where it started, not one nested in an interpolation
  (`'CM' '${'x'}AT'` is `CMxAT`, not flagged); a literal-only interpolation counts as its text.

## [0.5.0] — 2026-10-17 — new server address, MeshSonar name

`pubspec.yaml` is `0.5.0+6`. Bundle id unchanged (`com.meshsonar.app`). Drive Format v1 and the problem-report body are
unchanged (`app.name` is still `MeshSonar`). Spec: `docs/specs/app-0.5.0.md`.
**Precondition:** meshsonar.com must serve `/api/cmh/*` and `/me/devices` before install.

### Upgrading from 0.4.0
- Nothing to do. If the app was set to the old address (`https://cmh-meshcore.lovable.app`), it switches to
  `https://meshsonar.com` on first launch and **keeps your driver key** (same server, same database).

### Changed
- **Default server is `https://meshsonar.com`.** The old Lovable address is rewritten at launch, whatever its spelling.
- **Same server, different address keeps the key:** moving between the old Lovable address, `meshsonar.com` and
  `cmh.meshsonar.com` in Settings no longer asks to remove the key, as long as both are plain `https://host` addresses
  (default port, no `user@`, no sub-path). Any other server change still removes it (and asks first). The list lives
  in `lib/core/server_url.dart`. The launch rewrite, and any failure to save it, is written to the app log.
- **The website is called MeshSonar in the app:** the repeater source badge, "not on MeshSonar" report tags, the
  report's grid and repeater lines, the repeater sheet and the onboarding key page no longer say "CMAT".

### Tests
- New: `server_url_test`, `server_migration_test`, `no_cmat_strings_test` (strips comments, then fails on any
  whole-word `CMAT` left in `lib/**/*.dart` with escapes decoded and joined literals, Android resources, Info.plists
  or the pubspec description; allow-list for wire values, empty today). Updated the settings, ping-log, report and hosts tests.

## [0.4.0] — 2026-10-17 — report a problem, antenna per radio

`pubspec.yaml` is `0.4.0+5`. Drive Format v1 is unchanged: uploads and exports carry the same keys as 0.3.x (the
antenna is still `{type, gain_dbi, height_m}`, and the new build number is not in the `app` object). Spec:
`docs/specs/m1-app-0.4.0.md`. Released to rings 1 and 2 only.

### Upgrading from 0.3.x
- **The app id is now `com.meshsonar.app`** (was `net.innovatexit.meshsonar`) on iOS, Android and macOS. 0.4.0
  installs as a **new app** next to the old one and does not see its drives or settings. Before switching, open the old
  app and upload (Sync all) or export every drive that is only on the phone; then set up the driver key in the new app
  again (paste it from the website, or request one). The old app can be deleted once its drives are safe.

### Added
- **Report a problem** (Settings → About, and "Report a problem with this drive" in a drive's ⋮ menu). You pick a
  category, describe the problem, choose whether to include the app log and whether to attach a drive (its id only,
  never its pings), then review the **exact text** that will be sent, its size ("0.2 MB of 5 MB") and what was
  removed before the only Send button. Sent with your driver key (pending or approved) to
  `<server>/api/cmh/problem-report`. Without a usable key, "Open driver key settings" opens the key over the form,
  so nothing typed is lost.
- **Redaction on the phone** (`lib/core/redact.dart`): CMAT's §8 rules (driver keys, JWTs, bearer tokens, URL and
  observer passwords, secret fields; coordinates rounded to 3 decimals, about 110 m). The driver key and the full
  server address are also removed word for word from the log. Same output and counts as the server (shared
  vectors file).
- **5 MB cap:** the oldest log lines are dropped until the report fits ("Log shortened to fit 5 MB.").
- **One saved report:** a report that can't be sent stays on the phone (`report_draft.json`, with what you typed in
  the form) until you send it ("Send saved report", which shows the same review again) or discard it. Nothing is ever
  sent in the background. If the server can't accept a report as written (400), the review offers Edit report and
  Discard.
- **Diagnostic log** (`lib/core/diagnostics.dart`): the last 1,000 app events (messages, radio connect and
  disconnect, drive start and stop, uploads, repeater name and node map refreshes, caught errors), in memory only.
  Reports add a settings snapshot (server host only, key status, channel, cadence, upload settings, antenna).
- **Antenna per radio** (Q4.14): the first time a radio connects, "How is this radio's antenna set up?" asks for the
  mount (handheld, inside car, roof mag-mount, fixed mast), gain in dBi or "Don't know", and height in metres. Start
  drive waits until it's set ("Set up this radio's antenna", also on the full-screen map), the simulator included.
  Settings → Antenna lists each radio to edit or forget (not the radio in use while driving).
  Upgrading from 0.3.x prefills gain and height from the old setting and offers the matching mounts first.

### Changed
- The drive screen's Internal/External toggle is now the radio's antenna chip ("Roof mag-mount · 5.8 dBi · 1.8 m");
  tap it to change the antenna before a drive. While driving it is locked and shows what the drive records
  ("External · 5.8 dBi · 1.8 m"). On the wire, handheld and inside car upload as
  `internal`, roof mag-mount and fixed mast as `external`.
- Large text: section headers, slider rows, the connection chip and the simulator tag no longer overflow at 2.0×
  text on a 320 dp screen.
- MeshSonar sends drive data **only to the server in Settings**. There is no MeshMapper or other forwarding (there
  never was); a test records every request through a full drive, sync and report to prove it.

## [0.3.0] — 2026-10-16 — roadmap fixes

`pubspec.yaml` is `0.3.0+3`. The upload contract with CMAT is unchanged (same endpoints, headers and Drive Format v1
bodies); a rename only re-sends the existing session object.

### Fixed
- **Drives cut off by a crash or app kill** are closed at the next launch at their last ping's time (or start time
  with no pings), then uploaded quietly when *Upload at end of drive* is on and the key is approved, so the server
  learns their end. (`closeOrphanedSessions` in `lib/core/drive_store.dart`, run from `AppState.init`.)
- **Failed start no longer leaves an empty drive:** when `engine.start` fails and nothing was recorded, the session
  folder is deleted. A drive that already has pings is closed and kept.
- **Rejected pings** are counted separately (`SessionSummary.rejectedCount`). They no longer show as "N not synced"
  or enable Sync; badges show "· N rejected" instead (drive card and drive detail).
- **Changing the server URL** now removes the driver key and its status (keys are per server). Settings asks first
  and explains why; with no key saved there's no prompt.
- **Settings file parsing** is num-tolerant (`30.0` loads as 30), and a field with the wrong type falls back to its
  own default instead of resetting every setting. Ping/echo/radio integers (`hops`, `delay_ms`, `sf`, `cr`) are
  read the same way.
- **Heard list hold** changes apply to the running drive at once (live/stale rule and pips), not at the next Start.
- **Rename is saved in the drive and uploaded:** `DriveStore.renameSession` rewrites `session.json` and marks the
  drive for re-send (`resend.txt`), so the next sync sends the session with its new `label`, as an upload with no
  pings if everything else is already up. Exports carry the name. Badges say "Name not synced" until then. Names
  typed under 0.2.x (kept only in `ui_prefs.json`) are moved into their drives once.
- **App version** comes from the build via `package_info_plus` instead of the hard-coded `appVersion` (which still
  said 0.1.0). `pubspec.yaml` is now the only place it's set.

### Added
- Settings → Driver key: "Manage your drives and privacy at `<server>/me` — sign in with the same email you
  registered with", and a **Get a key on the website** button that opens `<server>/me/devices` (new dependency:
  `url_launcher`; `package_info_plus` is now a direct dependency).
- iOS signing: `ios/Flutter/Debug.xcconfig` and `Release.xcconfig` end with `#include? "Signing.xcconfig"`. Put your
  `DEVELOPMENT_TEAM` in the git-ignored `ios/Flutter/Signing.xcconfig` (template:
  `Signing.xcconfig.example`) so a personal team id never touches `project.pbxproj`. See DEVELOPMENT.md §2.1.

### Changed (contracts)
- `lib/core/api.dart`: `DriveStore.renameSession`; `SessionSummary.rejectedCount`, `sessionResendPending`,
  `hasSomethingToSync` (`unsyncedCount` now excludes rejected pings). `SyncLedger` gains `sessionResendToken` /
  `clearSessionResend`. `HeardTracker.holdPings` is now a setter that re-applies the rule. `AppServices` gains
  `openUrl`; its and `DefaultSyncService`'s default `AppInfo` no longer carry a version.

## [0.2.0] — 2026-10-16 — field-test fixes

Commits `dbff5c4` (05:53, shared groundwork) and `d86ebd3` (07:32, field-test fixes). `pubspec.yaml` is now
`0.2.0+2`. **Note:** the in-app version and the `app.version` sent to servers come from `appVersion` in
`lib/app/wiring.dart`, which still reads `0.1.0`.

### Added
- **Heard box** on the Drive map: who's in range right now. A repeater stays *live* for a configurable number of
  pings after it was last heard (**Heard list hold**, 1–10, default 3), dims while holding, then greys out into
  "+N earlier". It never disappears during a drive. It shows live distance to repeaters with a known position. Tap a
  row to frame the repeater on the map.
- **Full-screen live map** with the heard box, layer toggles (pings by SNR or heard/not, repeaters, links, range
  rings), two-finger rotate + compass, and Stop / Ping now in thumb reach. Works in portrait and landscape.
- **Map links and distances:** solid or dashed links from your position to every live heard repeater, with distance
  labels. Heard repeaters pop up and glow on the map.
- **Ping log** (Log button, and Ping log in drive detail): every ping, newest first, filters All / Heard / Heard
  nothing, plus a Repeaters tab. **Ping detail** sheet with every echo (SNR, RSSI, hops, delay, distance and bearing,
  path) and "Copy as text". **Repeater detail** sheet with key, position, times heard, best/last SNR and an SNR
  sparkline.
- **Repeater lookup with distances:** names and positions from CMAT's list first, then the public MeshCore node map
  (map.meshcore.io, streamed, repeaters within 150 km, cached for 7 days and refreshed on the first ping of a drive).
  Ambiguous short ids are never guessed.
- **Uploads during the drive:** optional periodic upload every 1–30 min (default 5) while driving, as well as at Stop.
  Settings shows the last upload result.
- **Antenna toggle** (Internal / External) on the Drive screen and in Settings, locked while driving and saved with
  each drive. The default is now **internal**.
- **Drive report** (after Stop, from drive detail and from the drive menu): distance, duration and speeds, grids
  mapped on CMAT's ~220 m grid (new grids vs earlier drives on this phone), heard %, SNR over the drive, hop mix,
  repeater leaderboard (NEW / not on CMAT), best and dead spots, and a shareable text summary.
- **Next-ping indicator:** countdown ring, "Move N m", or "Waiting for GPS".

### Changed
- **Auto-ping cadence:** an auto-ping now needs **both** the interval (10–120 s, default 30) **and** the minimum
  distance (15–500 m, default 100) since the last ping. Manual-only mode (interval 0) was removed from Settings; an old
  0 loads as 10 s. Ping now works any time and resets both rules. Changes apply mid-drive.
- New settings: Auto-ping 10–120 s, Minimum distance 15–500 m, Upload during the drive + Upload interval, Heard list
  hold, and Antenna type with internal as the default.

### Fixed
- **GPS drift while parked** no longer "moves" the car or triggers distance pings. Real GPS goes through a filter that
  drops poor fixes (> 50 m), smooths, and holds a parked position until movement is consistent.

## [0.1.0] — 2026-10-16 — MVP

Commits `6e8c90a` (01:38) to `87dc6d4` (05:08).

### Added
- **Scaffold and shared contracts** (`model.dart`, `api.dart`, `radio_api.dart`, `docs/CONTRACTS.md`).
- **MeshCore companion protocol** in pure Dart: BLE transport (flutter_blue_plus), companion link (app start, device
  query, clock, channel find/install with the hashtag key, channel send, RX log, stats noise floor, offline-queue
  drain), over-the-air packet parsing with 1–3 byte path hashes, and pure-Dart SHA-256/HMAC/AES for echo recognition.
- **Wardrive engine:** MeshMapper-compatible `@[MapperBot] lat, lon [power]` pings on `#wardriving`, a 7 s listen
  window, echoes recognised by channel hash + MAC + timestamp + text, best echo per repeater, and heard-nothing pings
  kept. Optional neighbour discovery is in the code (off).
- **Simulator:** a fake companion radio that speaks real frames and floods real encrypted packets, plus a GPS loop
  through Westerville, Ohio. Reported SNR saturates like a real LoRa radio.
- **Local-first storage:** one folder per drive, JSONL pings flushed per ping, crash-truncated lines repaired, atomic
  JSON documents.
- **Sync to CMAT** (or any MeshSonar Drive Format v1 server): driver key request/status, chunks of ≤ 5,000 pings, synced
  only after a 200, rejected pings recorded and never re-sent, end time reported once.
- **Export** of any drive as one Drive Format v1 JSON file through the share sheet.
- **App UI:** Drive screen with a live coverage map (OSM tiles) and Start/Stop + Ping now (one line at every phone
  width), Connect screen (BLE scan + Simulator), Drives list, drive detail (map framed to the drive, fit zoom capped
  at 15.5 so short drives don't show upscaled tiles), Settings with the driver-key flow, About, first-run intro, app
  icon and a design system (Barlow typeface, in-car colour palette).
- **Tests:** unit and widget tests, a contract test and an end-to-end test against CMAT's real handlers (bun), an
  opt-in live smoke test against a deployed server, and an on-device `integration_test` flow that prints `SCREEN`
  markers for screenshots.
