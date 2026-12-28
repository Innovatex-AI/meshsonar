"""do.py NAME DISPLAY 'command' 'command' ... : drives an app that start.sh started, one command at a time.

Commands: tab Map|Chats|Contacts|Tools|Settings, tap TEXT, tap #key, down N, drag x,y,dy, wait N, back, keys,
type key|text, dm Name|text, chan slot|Name|text, account, names on, drive start|stop.
'shot NAME' saves the window to $WORK/app/NAME/shots/NAME.png.
"""
import os
import subprocess
import sys
import time

app, display = sys.argv[1:3]
folder = f"{os.environ['WORK']}/app/{app}"


def log():
    with open(f'{folder}/log.txt', errors='ignore') as f:
        return f.read()


for command in sys.argv[3:]:
    if command.startswith('shot '):
        time.sleep(.5)
        subprocess.run(['import', '-window', 'root', f'{folder}/shots/{command[5:]}.png'], env={**os.environ, 'DISPLAY': f':{display}'}, check=True)
        continue
    before = log().count('REPL')
    with open(f'{folder}/cmd', 'a') as f:
        f.write(command + '\n')
    for _ in range(600):
        time.sleep(.1)
        now = log()
        if now.count('REPL') > before:
            print(command, '=>', [x for x in now.splitlines() if x.startswith('REPL ')][-1][-300:])
            break
    else:
        sys.exit(f'{command}: no answer in 60 s')
