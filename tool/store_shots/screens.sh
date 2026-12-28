#!/bin/bash
# screens.sh NAME DISPLAY : takes the raw screens of one started app. About 20 minutes, most of it the made-up drive.
# The scroll distances fit the screens of 1.0.37. Look at every picture and move them when a screen has changed.
set -u; cd "$(dirname "$0")"; run() { python3 do.py "$NAME" "$DISP" "$@"; }; NAME=$1 DISP=$2
run account 'names on' 'wait 2' 'tab Map' 'drive start' 'wait 300' 'shot map'
sleep 600
run 'shot map2' 'drive stop' 'tab Map' 'wait 3' 'tap View report' 'wait 14' 'shot report-top' 'down 400' 'wait 8' 'shot report' 'down 390' 'wait 2' 'shot charts' back
run 'tab Tools' 'tap My repeaters' 'wait 14' 'shot repeaters' 'down 850' 'wait 2' 'shot health'
run 'tab Tools' 'tap Planner' 'wait 5' 'tap Will two places connect?' 'wait 3' 'tap Union Tower' 'wait 4' 'tap Grant Park' 'wait 6' back 'wait 10' 'shot planner'
run 'tab Tools' 'tap Network explorer' 'wait 40' 'shot live'
run 'chan 0|Lee|Net starts at 8 tonight 📻' 'chan 1|Maya|Meet at the north lot at 9' 'dm Lee|Got your message, thanks' 'dm Sam|I put the new repeater up on the roof 📡' 'dm Sam|Can you check it from the park?' \
  'tab Chats' 'wait 1' 'tap Sam' 'wait 2' 'type composer-field|On it. Give me ten minutes.' 'tap #composer-send' 'wait 6' 'dm Sam|Take the hill side, it sees more' \
  'type composer-field|At the park now. Two bars and a clear reply 👍' 'tap #composer-send' 'wait 6' 'dm Sam|Perfect. Net at 8 then?' \
  'type composer-field|See you at 8 📻' 'tap #composer-send' 'wait 6' 'tab Chats' 'wait 1' 'tap Sam' 'wait 2' 'shot dm'
