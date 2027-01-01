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

# GitHub's Macs may come with Reduce Motion on, which Hoopoe follows: off, to see the motions
echo "reduce motion was: $(defaults read com.apple.universalaccess reduceMotion 2>&1 | tail -1)"
defaults write com.apple.universalaccess reduceMotion -bool false || sudo defaults write com.apple.universalaccess reduceMotion -bool false; killall cfprefsd 2>/dev/null; sleep 1
echo "reduce motion now: $(defaults read com.apple.universalaccess reduceMotion 2>&1 | tail -1) · as apps see it: $(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion')"
# macOS asks whether the bench's Python may look at the local network: answered first, or its box covers the app
for i in 1 2 3; do osa -e "$SE to tell process \"UserNotificationCenter\" to click button 1 of window 1" >/dev/null; sleep 0.5; done
# the opener, filmed (one picture takes about as long as the opener), then a frame every 0.35 s
curl -s -X POST -H 'x-hoopoe-token: bench' -H 'content-type: application/json' -d '{"name":"Bijker","authors":["Bijker, Wiebe E."]}' http://127.0.0.1:8790/api/voices | head -c 160; echo   # a voice, there from the start
for i in 1 2 3 4 5 6 7 8 9; do curl -s -X POST -H 'x-hoopoe-token: bench' -H 'content-type: application/json' -d "{\"name\":\"zz-$i\",\"body\":\"Plainly.\"}" http://127.0.0.1:8790/api/prompts | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])'; done > /tmp/zz   # more skills than the / list shows at once
screencapture -v -V 7 -x shots/opener.mov & sleep 1.2
curl -s -X POST -H 'x-hoopoe-token: bench' -H 'content-type: application/json' -d '{"accent":"#b27a5f"}' http://127.0.0.1:8790/api/appearance | head -c 120; echo   # an accent that isn't blue: no picture may have any (bench/blue.py)
open mac/build/Hoopoe.app; wait
ffmpeg -loglevel error -i shots/opener.mov -vf "fps=1/0.35,crop=iw*0.34:ih*0.5:iw*0.33:ih*0.18" shots/00-opener-%02d.png || echo "no film of the opener"
rm -f shots/opener.mov
shot 01-window 10
CY="${CY:-266}"   # the first conversation in the sidebar
keyed(){ osa -e "$SE to tell process \"Hoopoe\" to get {frontmost, value of attribute \"AXMain\" of window 1, name of window 1, count of windows}"; }
echo "at launch: $(keyed) · front app: $(osa -e "$SE to get name of first process whose frontmost is true")"

# Configure's cards: one open, the next opened (its motion filmed), a new one; the marks' list; a space dragged to another place
B=http://127.0.0.1:8790; J='content-type: application/json'
curl -s -X PUT -H 'x-hoopoe-token: bench' -H "$J" $B/api/principles -d '[{"id":"a1","name":"My notebooks first","text":"Search my notebooks first."},{"id":"a2","name":"Quote first","text":"Quote, then paraphrase."},{"id":"a3","name":"Say what is missing","text":"Say so."}]' >/dev/null
key 2 "control down"; sleep 2; echo "before the first click: $(keyed)"; click 600 170; shot 01f-card-open 1.5; click 600 170; shot 01f2-second-click 1.5
screencapture -v -V 4 -x shots/fold.mov & sleep 1.6; cliclick c:600,322; wait
ffmpeg -loglevel error -i shots/fold.mov -ss 1 -t 2 -vf "fps=12,crop=iw*0.75:ih*0.6:iw*0.2:ih*0.1" shots/01g-fold-%02d.png; rm -f shots/fold.mov
osa -e "$SE to key code 53" >/dev/null; sleep 1.2; click 600 310; sleep 1; type_ "Fourth"; shot 01h-new-principle 1; esc; sleep 1.5
click 142 637; shot 01i-marks-list 1.5; esc
key 1 "control down"; sleep 1.5
for n in 1 2 3; do   # there and back, three times: it must land and settle each time
  cliclick -w 60 dd:110,152 dm:118,152 dm:130,152 dm:150,152 dm:170,152 dm:195,152 dm:225,152 du:225,152 w:400; echo "button after: $(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSEvent.pressedMouseButtons')"; shot "01j$n-dragged-last" 1.2
  cliclick -w 60 dd:200,152 dm:190,152 dm:175,152 dm:150,152 dm:120,152 dm:90,152 dm:65,152 du:65,152 w:400; shot "01k$n-dragged-first" 1.2
done
# a change of space, filmed
screencapture -v -V 4 -x shots/space.mov & sleep 1.6; key 2 "control down"; wait
ffmpeg -loglevel error -i shots/space.mov -ss 1 -t 2.4 -vf "fps=10,crop=iw*0.2:ih*0.4:iw*0.04:ih*0.1" shots/01l-space-%02d.png; rm -f shots/space.mov
# each space's ribbon; then a conversation: a selection left in its question when another is made in the answer
key 2 "control down"; shot 01a-configure 2; key 3 "control down"; shot 01b-corpus 3; key 1 "control down"; sleep 1.5
click 110 $CY; shot 01c-conversation 3
click 470 460   # the question box folds, and the page settles
QY="${QY:-364}"; AY="${AY:-433}"
cliclick "dd:405,$QY" "dm:440,$QY" "dm:560,$QY" "du:560,$QY"; sleep 1; shot 01d-question-selected 1
cliclick "dd:300,$AY" "dm:340,$AY" "dm:500,$AY" "du:500,$AY"; sleep 1; shot 01e-answer-selected 1; esc

# the sidebar's search: a title, words said in a conversation, nothing; from another space; Esc; then the New button
key f "command down, shift down"; sleep 0.6; shot 01m-search-empty 0.5; type_ "bijker"; shot 01n-search-title 1.5
osa -e "$SE to keystroke \"a\" using {command down}" >/dev/null; type_ "engine"; shot 01o-search-text 1.5
osa -e "$SE to key code 36" >/dev/null; shot 01p-search-opened 2
key f "command down, shift down"; sleep 0.5; osa -e "$SE to keystroke \"a\" using {command down}" >/dev/null; type_ "zzzz"; shot 01q-search-none 1.5; esc; shot 01r-search-cleared 1; esc
key 3 "control down"; sleep 1.5; key f "command down, shift down"; sleep 1.5; type_ "were"; shot 01s-search-from-corpus 1.5; esc; esc
osa -e "$SE to key down command" >/dev/null; shot 01t-command-held 1.5; osa -e "$SE to key up command" >/dev/null
click 204 597; sleep 2; S="$(sheet)"; check "the New button opens the New Conversation sheet" "$([ "$S" != none ] && echo 1)" "$S"; esc; sleep 0.5

# the @ list with a library of thousands: it must answer, stay within the window, and take a click over the conversation
python bench/big_library.py 6000; sleep 1
answers(){ perl -e 'alarm 15; exec @ARGV' osascript -e "$SE to tell process \"Hoopoe\" to get name of window 1" >/dev/null 2>&1 && echo 1; }
key 1 "control down"; sleep 1; click 110 $CY; sleep 2; click 424 622; sleep 0.8
type_ "@"; shot 01u-at-empty 1; type_ "Hu"; shot 01v-at-hu 1.5; check "the app answers with the @ list full" "$(answers)" "no answer in 15 s"
for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do osa -e "$SE to key code 125" >/dev/null; done; shot 01w-at-down 1
osa -e "$SE to key code 36" >/dev/null; shot 01x-at-picked 1.5
type_ "@"; sleep 0.8; type_ "chu"; shot 01y-at-chu 1.2
for w in bow cheng latour star hume qi; do osa -e "$SE to keystroke \"a\" using {command down}" >/dev/null; type_ "$w"; shot 01y-fast-$w 1; done     # typed fast: never left "Looking…" (0.44.75)
click 400 400; shot 01y-at-clicked 1.5; check "and after a click on it" "$(answers)" "no answer in 15 s"
osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null; type_ "/"; shot 01z-slash 1
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do osa -e "$SE to key code 125" >/dev/null; done; shot 01z-slash-end 1; esc; osa -e "$SE to key code 51" >/dev/null; sleep 0.5
for i in $(cat /tmp/zz); do curl -s -o /dev/null -X DELETE -H 'x-hoopoe-token: bench' http://127.0.0.1:8790/api/prompts/$i; done

# New Conversation: one sheet, its scope opening in it
key n "command down"; sleep 3
S="$(sheet)"; echo "sheet: $S"; read -r X Y W H <<< "$S"
check "Command-N opens the New Conversation sheet" "$([ "$S" != none ] && echo 1)" "$S"
# the keyboard is the sheet's: the cursor in the name, Tab to the next control, and the arrows leave the conversation behind alone
focus(){ osa -e "$SE to tell process \"Hoopoe\" to get {role, value} of (value of attribute \"AXFocusedUIElement\")"; }
behind(){ osa -e "$SE to tell process \"Hoopoe\" to get value of static texts of window 1" | cut -c1-200; }
type_ "Wheels and magic"; shot 02-new-conversation 1; F="$(focus)"; check "New Conversation opens with the cursor in the name" "$(echo "$F" | grep -c 'Wheels and magic')" "$F"
osa -e "$SE to key code 125" -e "$SE to key code 125" >/dev/null; shot 02b-arrows-in-sheet 1
osa -e "$SE to key code 48" >/dev/null; sleep 0.4; F2="$(focus)"; check "Tab goes to the next control in it" "$(echo "$F2" | grep -cE 'AXPopUpButton|AXMenuButton')" "$F2"
for i in 1 2 3; do osa -e "$SE to key code 48" >/dev/null; sleep 0.2; done; F3="$(focus)"; check "and round, back to the name" "$(echo "$F3" | grep -c 'Wheels and magic')" "$F3"; shot 02c-tabbed-round 0.5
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
# started: the cursor is in the question box, at once
key n "command down"; sleep 3; type_ "Cursor check"; osa -e "$SE to key code 36" >/dev/null; sleep 3; type_ "typed at once"; F="$(focus)"; shot 06b-started 0.5
check "a new conversation starts with the cursor in the question box" "$(echo "$F" | grep -c 'typed at once')" "$F"
osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null; menu Conversation "Move to Trash"; sleep 1.5
menu Help "Send Feedback…"; sleep 2.5; type_ "It broke"; F="$(focus)"; check "Feedback opens with the cursor in it" "$(echo "$F" | grep -c 'It broke')" "$F"; shot 06c-feedback 0.5; esc; esc
echo "online site names: $(curl -s -m 8 -w ' [HTTP %{http_code}]' 'https://autocomplete.clearbit.com/v1/companies/suggest?query=nytimes' | tail -c 300)"

# the status list and its Esc are photographed with the window; Settings: each page, a search, Esc
key "," "command down"; shot 07-settings-appearance 3
for i in 1 2 3; do osa -e "$SE to key code 125" >/dev/null; shot "08-settings-page-$i" 2; done
key f "command down"; type_ "dark"; shot 09-settings-search 2
esc; esc
n=$(osa -e "$SE to tell process \"Hoopoe\" to count (windows whose name is \"Settings\")"); check "Esc closes Settings" "$([ "$n" = 0 ] && echo 1)" "$n"
# a result opened: a native page, at the tab that holds it
key "," "command down"; sleep 1.5; key f "command down"; type_ "rename"; sleep 0.6; osa -e "$SE to key code 36" >/dev/null; shot 09b-settings-result 2; esc; esc
# notices: made by the app itself (archive, then trash, the conversation on screen), and an update's end
key 1 "control down"; sleep 1.5; click 110 $CY; sleep 1.5
menu Hoopoe "Check for Updates…"; sleep 2; shot 09c-notice 1; sleep 6
curl -s -X POST -H 'x-hoopoe-token: bench' -H "$J" $B/api/maintenance/update -d '{}' >/dev/null
for i in $(seq 12); do sleep 2; screencapture -x "/tmp/n$i.png"; done   # the app looks every 20 s: the picture with its notice is kept
for i in 1 3 5 7 9 11; do cp "/tmp/n$i.png" "shots/09d-update-end-$(printf %02d $i).png"; done
# a citation's source, with the page as printed and as the PDF counts; then its next page
for c in ${CITES:-368 395}; do
  key 1 "control down"; sleep 1; click 110 $CY; sleep 2; click $c ${CITEY:-411}; shot "09e-source-$c" 3
  osa -e "$SE to key code 119" >/dev/null; shot "09e-source-$c-end" 1.5; esc; sleep 1
done
key 1 "control down"; sleep 1; click 110 $CY; sleep 2
# Space on a citation: the passage, from a PDF, an EPUB and another PDF
code(){ if [ -n "$2" ]; then osa -e "$SE to key code $1 using {$2}" >/dev/null; else osa -e "$SE to key code $1" >/dev/null; fi; sleep "${3:-0.5}"; }
look(){ code 126 "control down, option down" 0.8; code 126 "command down"; code 48; code 49; }
look; shot 09e-look-0 0.2; shot 09e-look-1 2.5; code 48; shot 09e-look-2 2.5; code 48; shot 09e-look-3 2.5; esc; esc; esc
# undo and redo, from the keyboard: the conversation on screen pinned, then trashed; a rename; a question; a skill
get(){ curl -s -H 'x-hoopoe-token: bench' "$B$1"; }
pins(){ get /api/conversations | python3 -c 'import json,sys; print(sum(bool(c["pinned"]) for c in json.load(sys.stdin)))'; }
binned(){ get /api/conversations | python3 -c 'import json,sys; print(sum(bool(c["deleted"]) for c in json.load(sys.stdin)))'; }
edits(){ osa -e "$SE to tell process \"Hoopoe\" to get name of menu items 1 thru 2 of menu \"Edit\" of menu bar 1"; }
is(){ check "$1" "$([ "$2" = "$3" ] && echo 1)" "$2, not $3"; }
p=$(pins); d=$(binned); front; click 424 622
menu Conversation "Pin"; sleep 1.5; q=$(pins); check "Pin does something" "$([ "$q" != "$p" ] && echo 1)" "$p to $q"; echo "Edit menu: $(edits)"
key z "command down"; sleep 1.5; is "Command-Z undoes Pin" "$(pins)" "$p"
key z "command down, shift down"; sleep 1.5; is "Shift-Command-Z pins it again" "$(pins)" "$q"; key z "command down"; sleep 1.5
menu Conversation "Move to Trash"; shot 09f-trash 1.5; is "it is in the trash" "$(binned)" "$((d + 1))"
key z "command down"; shot 09g-trash-undone 2; is "Command-Z takes it out of the trash" "$(binned)" "$d"
click 424 622; type_ "one two"; sleep 0.8; echo "Edit menu, typing: $(edits)"; key z "command down"; sleep 0.8; shot 09h-typing-undone 0.5
for i in 1 2 3; do osa -e "$SE to key code 51" >/dev/null; done; osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null
type_ "How was the engine sold?"; osa -e "$SE to key code 36" >/dev/null; shot 09i-asked 7; echo "Edit menu, asked: $(edits)"
key z "command down"; shot 09j-question-back 2; key z "command down, shift down"; shot 09k-question-again 2
n=$(get /api/prompts | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')
key 2 "control down"; sleep 1.5; click 110 196; sleep 2; click 600 170; shot 09l-skill-open 2
key k "command down"; shot 09m-palette 1.5; esc
menu Edit "$(osa -e "$SE to tell process \"Hoopoe\" to get name of menu item 1 of menu \"Edit\" of menu bar 1")"; shot 09n-undone-from-configure 2
key 1 "control down"; sleep 1
# another conversation, named with @ (the list is read again after an undo)
curl -s -X POST -H 'x-hoopoe-token: bench' -H "$J" $B/api/conversations -d '{"title":"Hunger and method","description":"","context":[{"type":"library"}],"controls":{}}' >/dev/null
menu Conversation "Pin"; sleep 1.5; osa -e "$SE to key code 53" >/dev/null; key z "command down"; sleep 2; click 424 622
osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null; type_ "@"; shot 09o-at-conversations 1.5; type_ "hun"; shot 09p-at-hunger 1.5
for i in 1 2 3 4 5; do osa -e "$SE to key code 125" >/dev/null; done; osa -e "$SE to key code 36" >/dev/null; type_ "what did it say?"; shot 09q-at-conversation-named 1; osa -e "$SE to key code 36" >/dev/null; sleep 6; shot 09r-asked-of-it 1
check "a conversation named with @ goes with the question" "$(for c in $(get /api/conversations | python3 -c 'import json,sys; print(*[c["id"] for c in json.load(sys.stdin)])'); do get /api/conversations/$c/messages; done | grep -c '"conversations":\["')" "none sent"
# the ribbon, pulled down: a click elsewhere closes it, and so does typing. The scope: its list, from the books in the question
# box's row (here by the keyboard: ⌃⌥↓, → →, Return); the line; the question that takes the changes; undo
scope(){ get /api/conversations | python3 -c 'import json,sys
for c in json.load(sys.stdin):
  o=next((a["ops"] for a in c["context"] if a["type"]=="changes"),None)
  if o is not None: print("; ".join(x[0]+x[3] for x in o))'; }
again(){ osa -e "$SE to keystroke \"a\" using {command down}" >/dev/null; type_ "$1"; sleep 1.2; }     # other words in the list's search
STOPS="-e 1"
books(){ click 424 622; osa -e "$SE to key code 125 using {control down, option down}" >/dev/null; sleep 0.5
  if [ -n "$STOPS" ]; then osa -e "$SE to key code 124" >/dev/null; sleep 0.2; osa -e "$SE to key code 124" >/dev/null; sleep 0.2; STOPS=""; fi   # the row keeps its place
  osa -e "$SE to key code 36" >/dev/null; sleep 1.2; }
key 1 "control down"; sleep 1; click 110 $CY; sleep 2.5; click ${TX:-290} ${TY:-98}; shot 12a-ribbon-open 2
click 470 460; shot 12a-ribbon-clicked-away 1; click ${TX:-290} ${TY:-98}; sleep 1; click 424 622; click ${TX:-290} ${TY:-98}; sleep 1; type_ "w"; shot 12a-ribbon-typed-away 1
osa -e "$SE to key code 51" >/dev/null
mkdir -p ~/Drafts; echo "A draft about bicycles." > ~/Drafts/Bicycles.md
curl -s -o /dev/null -X POST -H 'x-hoopoe-token: bench' -H 'content-type: application/json' -d '{"names":["Notes","Drafts"]}' "$B/api/vaults/select"
books; shot 12b-menu 1; again "Drafts"; osa -e "$SE to key code 36" >/dev/null; shot 12b-notebook-out 1.5; is "−one notebook" "$(scope)" "-Drafts"
osa -e "$SE to key code 36" >/dev/null; sleep 1.2; is "and back in, the menu still open" "$(scope)" ""
again "whole"; osa -e "$SE to key code 36" >/dev/null; shot 12c-whole-out 2; esc
is "−Whole library" "$(scope)" "-Whole library"
books; again "#bench"; shot 12d-tags 1; osa -e "$SE to key code 36" >/dev/null; shot 12e-tag-in-lit 0.6; cliclick m:600,200; shot 12e-tag-in 2; echo "scope: $(scope)"
osa -e "$SE to key code 36 using {option down}" >/dev/null; sleep 1.5; is "Only: that tag and nothing else" "$(scope | tr -d ' ' | grep -c 'Notebooks.*#bench')" 1; shot 12e-tag-only 0.5; esc
shot 12f-line 1.5; click 330 ${LY:-506}; shot 12f-line-open 1.5; click 330 ${LY2:-506}; sleep 1
click 424 622; type_ '5 + 3 - 2 \\ 1' ; shot 12g-prose 1.2; osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null
# ⌘K, Tab to its Sources: Space puts a work in or out; ⌫ takes one that's in out (0.44.79)
key k "command down"; sleep 1.2; shot 12h-palette 0.3; for i in 1 2 3; do osa -e "$SE to key code 48" >/dev/null; sleep 0.4; done; sleep 0.8; type_ "wheels"; sleep 2; osa -e "$SE to key code 125" >/dev/null; sleep 0.4; s0="$(scope)"
osa -e "$SE to key code 49" >/dev/null; sleep 2; s1="$(scope)"; shot 12h-sources-space 0.5; check "Space in Sources changes the scope" "$([ "$s0" != "$s1" ] && echo 1)" "$s0 to $s1"
case "$s1" in *-Halden*) osa -e "$SE to key code 49" >/dev/null; sleep 2; s1="$(scope)";; esac      # out: in again
osa -e "$SE to key code 51" >/dev/null; sleep 2; s2="$(scope)"; shot 12h-sources-delete 0.5; check "Delete in Sources takes the work out" "$([ "$s1" != "$s2" ] && echo 1)" "$s1 to $s2"
esc; click 424 622
type_ "Were the designs alike, twice?"; osa -e "$SE to key code 36" >/dev/null; sleep 6; shot 12h-asked-in-scope 1; is "the changes went with the question" "$(scope)" ""
key z "command down"; sleep 2; is "Command-Z: they wait again" "$([ -n "$(scope)" ] && echo waiting)" waiting; shot 12i-undone 1
click 424 622; osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null
books; again "#large"; osa -e "$SE to key code 36" >/dev/null; sleep 1; again ""; osa -e "$SE to key code 51" >/dev/null; shot 12k-large-tag 2; esc; shot 12l-after 1
# how hard the app works while nothing happens: at rest it uses next to none; more is a loop (0.44.71), and its stack is printed
rest(){ sleep 1.5; p=$(pgrep -x Hoopoe | head -1); [ -z "$p" ] && { check "at rest $1" "" "Hoopoe isn't running"; return; }; t0=$(ps -o cputime= -p $p | awk -F'[:.]' '{print ($1*60+$2)*100+$3}'); sleep 3; t1=$(ps -o cputime= -p $p | awk -F'[:.]' '{print ($1*60+$2)*100+$3}'); c=$(((t1 - t0) / 3))
  check "at rest $1" "$([ "$c" -lt 40 ] && echo 1)" "$c% of a processor"
  if [ "$c" -ge 40 ]; then sample $p 2 -file /tmp/s.txt >/dev/null 2>&1; echo "SAMPLE $1"; grep -m1 -A130 "Call graph" /tmp/s.txt | cut -c1-190 | sed 's/^/S| /'; fi; }
rest "in a conversation"
# the margin: citations or comments, swapped by the tab at the window's edge; a comment written; a file attached
python3 - <<'P'
import json, urllib.request
def api(p, b=None):
    r = urllib.request.Request("http://127.0.0.1:8790" + p, None if b is None else json.dumps(b).encode(), {"x-hoopoe-token": "bench", "content-type": "application/json"})
    t = urllib.request.urlopen(r).read().decode()
    return json.loads(t) if t[:1] in "[{" else t
for c in api("/api/conversations"):
    a = [m for m in api(f"/api/conversations/{c['id']}/messages") if m["role"] == "assistant"]
    if a:
        for w, q in (("Passages", "Which passages are these?"), ("bears", "How does it bear on this?")):
            i = a[-1]["content"].find(w)
            k = api(f"/api/conversations/{c['id']}/comments", {"message_id": a[-1]["id"], "quote": w, "start": i, "length": len(w)})["id"]
            api(f"/api/comments/{k}/ask", {"text": q})
        break
P
click 110 300; sleep 1.5; click 110 $CY; sleep 2.5; shot 13a-margin-citations 1; rest "with comments, citations shown"
click ${EX:-962} ${EY:-178}; shot 13b-margin-comments 1.5; rest "with comments shown"; click ${EX:-962} ${EY:-178}; shot 13c-margin-back 1.5
wins(){ osa -e "$SE to tell process \"Hoopoe\" to count windows"; }; w0=$(wins)
for y in $(seq 352 8 488); do cliclick c:${NX:-366},$y; sleep 1.2; [ "$(wins)" -gt "$w0" ] && break; done
check "a citation opens its source" "$([ "$(wins)" -gt "$w0" ] && echo 1)" "no window"; [ "$(wins)" -gt "$w0" ] && { shot 13c-source-of-citation 2; esc; sleep 1.5; }
cliclick dc:${WX:-420},${WY:-470}; sleep 1; key m "command down, option down"; sleep 0.8; type_ "Is that so?"; shot 13d-comment-written 1; osa -e "$SE to key code 36" >/dev/null; shot 13e-comment-asked 4
key i "command down, option down"; shot 13f-swapped-by-key 1.2; key i "command down, option down"; sleep 1; osa -e "$SE to key code 53" >/dev/null
# a file attached: a chip in the box, then, once a question took it, under "Attached" in the scope's list
echo "Bicycles in Coventry, a note." > /tmp/coventry-note.md
key a "command down, shift down"; sleep 2; key g "command down, shift down"; sleep 1.5; type_ "/tmp/coventry-note.md"; sleep 1.5
osa -e "$SE to key code 36" >/dev/null; sleep 1.5; osa -e "$SE to key code 36" >/dev/null; shot 14a-file-chip 3
type_ "And in the note, twice?"; osa -e "$SE to key code 36" >/dev/null; sleep 6; shot 14b-file-asked 1
books; shot 14c-file-in-scope-list 1; esc
# a voice named with @: it answers that question, and the conversation's own stays
click 110 $CY; sleep 2; click 424 622
type_ "@"; shot 15a-at-voices 1.2; type_ "bijk"; shot 15b-at-voice 1.5; osa -e "$SE to key code 36" >/dev/null; sleep 0.6; type_ "were they alike?"; shot 15c-voice-named 1
osa -e "$SE to key code 36" >/dev/null; sleep 6; shot 15d-voice-answered 1
is "the voice named answers, the conversation keeps its own" "$(for c in $(get /api/conversations | python3 -c 'import json,sys; print(*[c["id"] for c in json.load(sys.stdin)])'); do get /api/conversations/$c/messages; done | python3 -c 'import sys,json
t=sys.stdin.read(); d=json.JSONDecoder(); i=0; n=0
while i < len(t):
  m,i=d.raw_decode(t,i); n+=sum(1 for x in m if x["role"]=="assistant" and ((x.get("run") or {}).get("voice") or {}).get("name")=="Bijker")
print(n)') $(get /api/conversations | python3 -c 'import json,sys; print(sum(bool((c["controls"] or {}).get("voice")) for c in json.load(sys.stdin)))')" "1 0"
# Configure, each section: a scope narrowed, a voice made, a skill edited, principles dragged, one deleted and undone (0.44.78)
ret(){ osa -e "$SE to key code 36" >/dev/null; }; tab(){ osa -e "$SE to key code 48" >/dev/null; sleep 0.4; }
py(){ get "$1" | python3 -c "import json,sys; d=json.load(sys.stdin); print($2)"; }
esc; key n "command down, option down"; sleep 2.5; type_ "Wheels"; tab; type_ "bench_h"; shot 16a-scope-suggest 1.5; ret; shot 16b-scope-token 2
W=$(py /api/contexts '[c["id"] for c in d if c["title"]=="Wheels"][0]'); is "a new scope keeps its name and its tag" "$(py /api/contexts/$W 'd["sources"]["library"]["rules"][0][:3]')" "['+', 'tag', 'bench_history']"
osa -e "$SE to key code 51" >/dev/null; sleep 1.5; is "Delete in the empty field drops the tag" "$(py /api/contexts/$W 'len(d["sources"]["library"]["rules"])')" 0; esc; shot 16c-scope-folded 1
key n "command down, shift down"; sleep 2; type_ "Halden"; tab; type_ "Hald"; shot 17a-voice-author 2; ret; shot 17b-voice-made 4
is "a voice is made with its first author" "$(py /api/voices 'sum(v["name"]=="Halden" for v in d)')" 1
key k "command down"; sleep 1.2; shot 17c-palette-on-voice 0.3; type_ "add a work"; sleep 0.8; ret; sleep 1.2; type_ "kitchen"; shot 17c-voice-add-work 2; ret; shot 17d-voice-work-added 2; esc
V=$(py /api/voices '[v["id"] for v in d if v["name"]=="Halden"][0]'); check "a work added to it stays" "$([ "$(py /api/voices/$V 'len(d["include"])')" = 1 ] && echo 1)" "$(py /api/voices/$V 'd["include"]')"
click 84 223; sleep 2; click 602 168; shot 18a-skill-open 2; click 640 250; type_ "zebra "; sleep 0.3; esc; sleep 1.5; is "a skill edited, then closed at once, is saved" "$(py /api/prompts 'sum("zebra" in p["body"] for p in d)')" 1; shot 18b-skills 1
click 84 195; sleep 2; O=$(py /api/principles '" ".join(p["id"] for p in d)')
cliclick -w 50 m:275,168 w:300 dd:275,168 dm:275,180 dm:275,200 dm:275,220 dm:275,240 dm:275,262 dm:275,280 w:400; shot 19a-principle-dragged 0.2; cliclick du:275,280; sleep 2; shot 19b-principle-dropped 0.5
check "a principle dragged down is saved there" "$([ "$(py /api/principles '" ".join(p["id"] for p in d)')" != "$O" ] && echo 1)" "$O"
N=$(py /api/principles 'len(d)'); click 602 168; sleep 1.5; click 916 263; shot 19c-principle-deleted 2; is "the trash deletes it" "$(py /api/principles 'len(d)')" $((N - 1))
click 480 520; key z "command down"; sleep 2; shot 19d-principle-back 0.5; is "Command-Z brings it back" "$(py /api/principles 'len(d)')" "$N"
# without the mouse (0.44.81): the citations as stops, a look, the source, the scope; "/"; a note's button; the cards
key 1 "control down"; sleep 1.2; click 110 $CY; sleep 2.5; click 424 622; osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null
code 126 "control down, option down" 0.8; code 126 "command down"; code 48; shot 23a-citation 0.8; code 49; shot 23b-look 2.5; code 48; shot 23c-look-next 2.5
w0=$(wins); code 36 "" 2.5; check "Return on a citation opens its source" "$([ "$(wins)" -gt "$w0" ] || [ "$(wins)" -gt 1 ] && echo 1)" "$w0 to $(wins)"; shot 23d-source 0.3; esc; sleep 0.5; shot 23e-back-on-citation 0.5
s0="$(scope)"; key k "command down"; shot 23f-palette-on-citation 1.5; esc; code 51 "command down" 2; s1="$(scope)"; check "Command-Delete leaves its source out" "$([ "$s0" != "$s1" ] && echo 1)" "$s0 to $s1"; shot 23g-left-out 0.3
code 51 "command down" 2; is "and again puts it back" "$(scope)" "$s0"
osa -e "$SE to key down command" >/dev/null; for i in 1 2 3 4 5; do shot 23h-command-held-$i 0.3; done; osa -e "$SE to key up command" >/dev/null; sleep 1; shot 23h-let-go 0; cliclick m:600,300; sleep 1; osa -e "$SE to key down command" >/dev/null; for i in 6 7 8; do shot 23h-command-held-$i 0.3; done; osa -e "$SE to key up command" >/dev/null
esc; shot 23i-word 0.5; esc; type_ "How were /study they sold?"; sleep 0.8; F="$(focus)"; shot 23j-slash-set 0.2; check "/study sets it and leaves the question" "$(echo "$F" | grep -c 'How were they sold')" "$F"
is "for the whole conversation" "$(get /api/conversations | python3 -c 'import json,sys; print(sum((c["controls"] or {}).get("depth")=="deep" for c in json.load(sys.stdin)))')" 1
type_ " /"; shot 23k-slash-list 0.8; type_ "re"; shot 23l-slash-re 0.6; code 36 "" 1; is "/read, chosen from the list" "$(get /api/conversations | python3 -c 'import json,sys; print(sum((c["controls"] or {}).get("depth")=="deep" for c in json.load(sys.stdin)))')" 0
osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null
d=$(binned); code 51 "command down" 1.5; is "Command-Delete in the question: the conversation, to the trash" "$(binned)" $((d + 1)); osa -e "$SE to key down command" >/dev/null; shot 23m-note-key 0.8; osa -e "$SE to key up command" >/dev/null
code 36 "command down, option down" 2; is "Option-Command-Return presses the note's Undo" "$(binned)" "$d"
key 2 "control down"; sleep 1.2; click 84 195; sleep 1.5; code 125; code 125; shot 24a-card-ring 0.8; O=$(py /api/principles '" ".join(p["id"] for p in d)'); code 125 "command down, option down" 1.5; shot 24b-card-moved 0.3
check "Option-Command-Down moves the principle" "$([ "$(py /api/principles '" ".join(p["id"] for p in d)')" != "$O" ] && echo 1)" "$O"
N=$(py /api/principles 'len(d)'); code 51 "command down" 2; is "Command-Delete deletes the card" "$(py /api/principles 'len(d)')" $((N - 1)); code 36 "command down, option down" 2; is "and its note brings it back" "$(py /api/principles 'len(d)')" "$N"
code 126; code 36 "" 1.2; shot 24c-card-opened 0.5; esc; shot 24d-card-closed 0.8; key n "command down"; sleep 1.5; type_ "Fifth"; F="$(focus)"; check "Command-N: a new card, the cursor in its name" "$(echo "$F" | grep -c Fifth)" "$F"; shot 24e-new-card 0.5; esc
code 126; code 123; shot 24f-sections 0.5; code 125 "" 1.2; code 124; code 125; shot 24g-next-section 0.8
# Settings → Corpus: a mistake isn't saved, and Esc puts the value back; then what's right is, on leaving the box
key "," "command down"; sleep 2; click 123 166; sleep 1.5; key "]" "command down, shift down"; shot 20a-settings-reading 1.2; key "]" "command down, shift down"; shot 20b-settings-search 1.2; key "]" "command down, shift down"; shot 20c-settings-upkeep 1.2; key "]" "command down, shift down"; sleep 1
set_of(){ py /api/index/settings "next(s['value'] for s in d['settings'] if s['key']=='$1')"; }
was=$(set_of READ_TAG); click 813 245; osa -e "$SE to keystroke \"a\" using {command down}" -e "$SE to key code 51" >/dev/null; shot 20d-settings-mistake 1; esc; shot 20e-settings-restored 1; is "a mistake is not saved" "$(set_of READ_TAG)" "$was"
click 813 245; osa -e "$SE to keystroke \"a\" using {command down}" >/dev/null; type_ "cited"; tab; sleep 1.5; is "a box left is saved" "$(set_of READ_TAG)" "cited"; esc; esc
# the Corpus: its parts, its sites, when it repeats, its log
key 3 "control down"; sleep 1.5; click 592 287; shot 21a-corpus-notebooks 2; click 681 287; sleep 1; click 640 400; type_ "iep.utm.edu"; shot 21b-corpus-websites 1; click 592 287; sleep 2; is "the sites typed are saved" "$(set_of WEB_DOMAINS | grep -c iep.utm.edu)" 1
click 886 232; shot 21c-repeat 1.5; osa -e "$SE to key code 49" >/dev/null; sleep 0.6; type_ "weekly"; ret; shot 21d-repeat-weekly 2; esc; sleep 1; echo "repeat: $(py /api/index/repeat 'd["text"]')"
click 84 221; shot 21e-snapshots 1.5; click 84 248; sleep 1.5; click 640 305; shot 21f-log-open 2
curl -s -X POST -H 'x-hoopoe-token: bench' -H "$J" $B/api/maintenance/update -d '{}' >/dev/null; shot 21g-log-running 1.5; sleep 12
# in the dark: the switch itself, then a page of each kind
key "," "command down"; sleep 2; click 918 159; shot 22a-dark-appearance 2.5; is "dark, from its switch" "$(py /api/appearance 'd["theme"]')" dark
click 606 113; shot 22b-dark-conversations 1.2; click 704 113; shot 22c-dark-icons 1.5; click 123 166; shot 22d-dark-corpus 1.5; esc
key 2 "control down"; sleep 1.5; click 602 168; shot 22e-dark-principle 1.5; click 84 282; sleep 1.5; click 602 220; shot 22f-dark-voice 2.5; key 3 "control down"; shot 22g-dark-sources 2; key n "command down"; shot 22h-dark-new 2; esc
key 1 "control down"; sleep 1; click 110 $CY; sleep 2.5; look; shot 22k-dark-look 2.5; osa -e "$SE to key down command" >/dev/null; shot 22l-dark-held 1.2; osa -e "$SE to key up command" >/dev/null; key k "command down"; shot 22m-dark-palette 1.2; esc; esc; esc
menu Help "Feedback Reports"; shot 22i-dark-feedback 2; esc; menu Help "How Hoopoe Works"; sleep 2; click 560 118; shot 22j-dark-how 1; esc
curl -s -X POST -H 'x-hoopoe-token: bench' -H "$J" $B/api/appearance -d '{"theme":"system"}' >/dev/null
menu Help "Activity Log"; shot 10-activity-log 3
menu Help "How Hoopoe Works"; shot 11-how-it-works 3
osa -e "$SE to tell process \"Hoopoe\" to get name of windows"
ls shots | wc -l
# a crash: the app may have been opened again by the next key, so the reports say it, not the window
sleep 5; cr=$(ls ~/Library/Logs/DiagnosticReports/Hoopoe*.ips 2>/dev/null | wc -l | tr -d ' '); check "no crash" "$([ "$cr" = 0 ] && echo 1)" "$cr"
# opened again, macOS's own parts take the accent's nearest color: a menu, a field's ring, an alert
echo "the system's color for Hoopoe: $(defaults read local.hoopoe.app AppleAccentColor 2>&1) · words chosen: $(defaults read local.hoopoe.app AppleHighlightColor 2>&1)"
osa -e 'tell application "Hoopoe" to quit' >/dev/null; sleep 3; open mac/build/Hoopoe.app; sleep 11; key 1 "control down"; sleep 1; click 110 $CY; sleep 2.5
osa -e "$SE to tell process \"Hoopoe\" to click menu bar item \"Conversation\" of menu bar 1" >/dev/null & sleep 1.5; osa -e "$SE to key code 125" >/dev/null; shot 25a-menu 0.6; esc
click 424 622; type_ "one two three"; osa -e "$SE to keystroke \"a\" using {command down}" >/dev/null; shot 25b-question-selected 0.6; osa -e "$SE to key code 51" >/dev/null
osa -e "$SE to tell process \"Hoopoe\" to click menu item \"Rename…\" of menu \"Conversation\" of menu bar 1" >/dev/null & sleep 2; shot 25c-rename 0.3; esc
osa -e "$SE to tell process \"Hoopoe\" to click menu item \"Rebuild from Saved Records…\" of menu \"File\" of menu bar 1" >/dev/null & sleep 2; shot 25d-alert 0.3; esc
key n "command down"; shot 25e-new 2; esc; key "," "command down"; shot 25f-settings 2; esc
for f in ~/Library/Logs/DiagnosticReports/Hoopoe*.ips; do [ -f "$f" ] && python3 - "$f" <<'P'
import json, sys
t = open(sys.argv[1]).read(); h, b = t.split("\n", 1); d = json.loads(b)
print("CRASH", d.get("captureTime"), d.get("exception"), d.get("termination"), d.get("asi"), d.get("lastExceptionBacktrace") and "ObjC exception")
im = d["usedImages"]
def show(fr):
    for x in fr[:45]: print("CRASH  ", im[x["imageIndex"]].get("name"), x.get("symbol"), x.get("sourceFile"), x.get("sourceLine"), x.get("imageOffset"))
if d.get("lastExceptionBacktrace"): show(d["lastExceptionBacktrace"]); print("CRASH ---")
show(d["threads"][d["faultingThread"]]["frames"])
P
done
[ "$cr" = 0 ]   # a crash fails the run
