#!/bin/bash
# Drives the built Mac app on a test Mac (the Mac screens job on GitHub) and photographs it into shots/. Prints CHECK OK
# or CHECK FAILED for what can be told without looking. The bench (bench/run.sh) must be running in this HOME.
# Not for the researcher's own Mac: it types and clicks.
mkdir -p shots
SE='tell application "System Events"'
shot() { sleep "${2:-2}"; screencapture -x "shots/$1.png" || echo "screencapture failed for $1"; }
osa()  { osascript "$@" 2>&1; }
front(){ osa -e 'tell application "Hoopoe" to activate' >/dev/null; sleep 0.4; }
key()  { front; osa -e "$SE to keystroke \"$1\" using {$2}"; }
type_(){ osa -e "$SE to keystroke \"$1\"" >/dev/null; }
esc()  { osa -e "$SE to key code 53" >/dev/null; sleep 0.8; }
menu() { front; osa -e "$SE to tell process \"Hoopoe\" to click menu item \"$2\" of menu \"$1\" of menu bar 1" >/dev/null || echo "menu refused: $2"; }
sheet(){ osa -e "$SE to tell process \"Hoopoe\"" -e 'repeat with w in windows' -e 'if (count of sheets of w) > 0 then' -e 'set s to sheet 1 of w' -e 'set p to position of s' -e 'set z to size of s' \
           -e 'return ((item 1 of p) as text) & " " & ((item 2 of p) as text) & " " & ((item 1 of z) as text) & " " & ((item 2 of z) as text)' -e 'end if' -e 'end repeat' -e 'return "none"' -e 'end tell'; }
check(){ if [ "$2" = 1 ]; then echo "CHECK OK: $1"; else echo "CHECK FAILED: $1 ($3)"; fi; }
click(){ cliclick "c:$1,$2"; sleep 0.7; }

# macOS asks whether the bench's Python may look at the local network: answered first, or its box covers the app
for i in 1 2 3; do osa -e "$SE to tell process \"UserNotificationCenter\" to click button 1 of window 1" >/dev/null; sleep 0.5; done
# the opener, filmed (one picture takes about as long as the opener), then a frame every 0.35 s
screencapture -v -V 7 -x shots/opener.mov & sleep 1.2
open mac/build/Hoopoe.app; wait
ffmpeg -loglevel error -i shots/opener.mov -vf "fps=1/0.35,crop=iw*0.34:ih*0.5:iw*0.33:ih*0.18" shots/00-opener-%02d.png || echo "no film of the opener"
rm -f shots/opener.mov
shot 01-window 10

# each space's ribbon; then a conversation: a selection left in its question when another is made in the answer
key 2 "control down"; shot 01a-configure 2; key 3 "control down"; shot 01b-corpus 3; key 1 "control down"; sleep 1.5
click 110 300; shot 01c-conversation 3
click 470 460   # the question box folds, and the page settles
QY="${QY:-364}"; AY="${AY:-433}"
cliclick "dd:405,$QY" "dm:440,$QY" "dm:560,$QY" "du:560,$QY"; sleep 1; shot 01d-question-selected 1
cliclick "dd:300,$AY" "dm:340,$AY" "dm:500,$AY" "du:500,$AY"; sleep 1; shot 01e-answer-selected 1; esc

# New Conversation: one sheet, its scope opening in it
key n "command down"; sleep 3
S="$(sheet)"; echo "sheet: $S"; read -r X Y W H <<< "$S"
check "Command-N opens the New Conversation sheet" "$([ "$S" != none ] && echo 1)" "$S"
type_ "Wheels and magic"; shot 02-new-conversation 1
if [ "$S" != none ]; then
  click $((X + W - 60)) $((Y + 129)); sleep 1; S2="$(sheet)"; echo "scope open: $S2"; read -r X Y W H2 <<< "$S2"
  check "the sheet grows when the scope opens" "$([ "${H2:-0}" -gt "$((H + 60))" ] && echo 1)" "$H to $H2"
  shot 03-scope-open 1
  # the websites row: its icon turns it on, then the field
  click $((X + 119)) $((Y + 248)); click $((X + 330)) $((Y + 248)); type_ "www.plato.st"; shot 04-site-listed 2
  osa -e "$SE to key code 36" >/dev/null; sleep 0.7; type_ "nytimes"; shot 05-site-online 3
  esc; shot 06-after-esc-in-field 1
  esc; esc; S3="$(sheet)"; check "Esc closes the sheet" "$([ "$S3" = none ] && echo 1)" "$S3"
fi
echo "online site names: $(curl -s -m 8 -w ' [HTTP %{http_code}]' 'https://autocomplete.clearbit.com/v1/companies/suggest?query=nytimes' | tail -c 300)"

# the status list and its Esc are photographed with the window; Settings: each page, a search, Esc
key "," "command down"; shot 07-settings-appearance 3
for i in 1 2 3; do osa -e "$SE to key code 125" >/dev/null; shot "08-settings-page-$i" 2; done
key f "command down"; type_ "dark"; shot 09-settings-search 2
esc; esc
n=$(osa -e "$SE to tell process \"Hoopoe\" to count (windows whose name is \"Settings\")"); check "Esc closes Settings" "$([ "$n" = 0 ] && echo 1)" "$n"
# a result opened: a native page, at the tab that holds it
key "," "command down"; sleep 1.5; key f "command down"; type_ "rename"; sleep 0.6; osa -e "$SE to key code 36" >/dev/null; shot 09b-settings-result 2; esc; esc
menu Help "Activity Log"; shot 10-activity-log 3
menu Help "How Hoopoe Works"; shot 11-how-it-works 3
osa -e "$SE to tell process \"Hoopoe\" to get name of windows"
ls shots | wc -l
