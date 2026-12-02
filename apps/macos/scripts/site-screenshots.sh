#!/bin/zsh
# Website screenshots of the popover, the video export window and Settings, in English and Slovak (apps/site/images).
#
# Usage: apps/macos/scripts/site-screenshots.sh [en|sk ...]
#
# - Build the Debug app first (apps/macos/README.md). It runs with -screenshotMode YES:
#   no Screen Recording permission is necessary, the Screen switch is off (Audio only).
# - The popover uses invented sample sessions from site_samples.py in a temporary folder. The "sprint planning"
#   session gets a video of an invented screen (site_demo_screen.swift) for the export window. ffmpeg is necessary.
# - The Minutes icon must be visible in the menu bar. A menu bar manager must not hide it.
# - Terminal needs Accessibility (System Events) and Screen Recording (screencapture).
# - Look at every image before you commit it: no real meetings, names or internal addresses.
set -u
here=${0:A:h}
repo=${here:h:h:h}
app=$repo/apps/macos/build/DerivedData/Build/Products/Debug/Minutes.app
images=$repo/apps/site/images
work=$(mktemp -d)
trap 'rm -rf $work' EXIT
[[ -d $app ]] || { echo "Build the Debug app first: $app"; exit 1; }

# Window list helper: window number, layer and bounds of the Minutes windows.
cat > $work/win.swift <<'SWIFT'
import CoreGraphics
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as! [[String: Any]]
for w in list where (w["kCGWindowOwnerName"] as? String) == "Minutes" {
    print(w["kCGWindowNumber"]!, w["kCGWindowLayer"]!)
}
SWIFT
swiftc -O $work/win.swift -o $work/win || exit 1

# Mouse helper for the crop frame and the transcript: "drag x1 y1 x2 y2", "click x y" or "move x y" (global points).
cat > $work/mouse.swift <<'SWIFT'
import CoreGraphics
import Foundation
let mode = CommandLine.arguments[1]
let a = CommandLine.arguments.dropFirst(2).compactMap(Double.init)
func post(_ type: CGEventType, _ x: Double, _ y: Double) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: x, y: y), mouseButton: .left)!
        .post(tap: .cghidEventTap)
    usleep(30_000)
}
switch mode {
case "move": post(.mouseMoved, a[0], a[1])
case "click": post(.mouseMoved, a[0], a[1]); post(.leftMouseDown, a[0], a[1]); post(.leftMouseUp, a[0], a[1])
default:
    post(.mouseMoved, a[0], a[1]); post(.leftMouseDown, a[0], a[1])
    for i in 1...20 {
        let t = Double(i) / 20
        post(.leftMouseDragged, a[0] + (a[2] - a[0]) * t, a[1] + (a[3] - a[1]) * t)
    }
    post(.leftMouseUp, a[2], a[3])
}
SWIFT
swiftc -O $work/mouse.swift -o $work/mouse || exit 1

ax() { osascript -e "tell application \"System Events\" to tell process \"Minutes\" to $1" >/dev/null 2>&1; }
activate() { osascript -e 'tell application id "sk.softverse.OfflineMeetingSummary" to activate' >/dev/null 2>&1; }
quit_app() {
  osascript -e 'quit app "Minutes"' >/dev/null 2>&1
  for i in {1..30}; do pgrep -x Minutes >/dev/null || break; sleep 0.5; done
  sleep 1.5
}
launch() { # <lang> <sessions folder>
  quit_app
  for t in 1 2 3; do
    open $app --args -screenshotMode YES -captureScreen NO -sessionsFolder $2 -AppleLanguages "($1)" -appLanguage $1
    sleep 4; pgrep -x Minutes >/dev/null && break
  done
}
# <file> <window layer: 101 popover, 0 window> [expected width]
grab() {
  local id w
  for t in 1 2 3 4; do
    activate; sleep 1.5
    id=$($work/win | awk -v l=$2 '$2==l{print $1; exit}')
    [[ -n $id ]] && screencapture -x -l$id $1
    w=$(sips -g pixelWidth $1 2>/dev/null | awk '/pixelWidth/{print $2}')
    [[ -n $w && ( -z ${3:-} || $w == ${3:-} ) ]] && { echo "  ${1:t} ($w px)"; return 0; }
  done
  echo "  FAILED ${1:t}"; return 1
}

# The export window of the open session: range from 25:00, a crop of two columns, the playhead at 25:00.
export_window() { # <file> <lang>
  local win='(first window whose subrole is "AXStandardWindow")'
  local left="scroll area 1 of group 1 of splitter group 1 of group 1 of $win"
  local crop="Crop to a part of the screen"; [[ $2 == sk ]] && crop="Orezať na časť obrazovky"
  # The popover closes after the screenshot and opens again on its first tab. Open the session again.
  for t in 1 2 3 4 5; do
    ax 'get window 1' || { ax 'click menu bar item 1 of menu bar 2'; sleep 2; }
    ax 'click radio button 2 of radio group 1 of group 1 of window 1'; sleep 1
    ax 'perform action "AXPress" of button 3 of UI element 1 of scroll area 1 of group 1 of window 1'; sleep 1.5
    ax 'perform action "AXPress" of (last button of scroll area 1 of group 1 of window 1)'; sleep 2
    ax "get $left" && break
  done
  for i in {1..10}; do ax "get $left" && break; sleep 1; done
  ax "set size of $win to {1240, 840}"; ax "set position of $win to {80, 60}"; sleep 1
  activate; sleep 1
  # The preview: the top of the settings column, 45 % of its height, the 16:10 video in the middle.
  local frame=(${(s:, :)$(osascript -e "tell application \"System Events\" to tell process \"Minutes\" to get {position, size} of $left")})
  local -F sx=$frame[1] sy=$frame[2] sw=$frame[3] sh=$frame[4]
  local -F ph=$(( sh * 0.45 < 180 ? 180 : (sh * 0.45 > 460 ? 460 : sh * 0.45) )) pw=$(( sw - 32 ))
  local -F vw=$(( ph * 1.6 < pw ? ph * 1.6 : pw )); local -F vh=$(( vw / 1.6 ))
  local -F x0=$(( sx + 16 + (pw - vw) / 2 )) y0=$(( sy + 16 + (ph - vh) / 2 ))
  ax "click checkbox \"$crop\" of $left"; sleep 1
  $work/mouse drag $(( x0 + 3 )) $(( y0 + 3 )) $(( x0 + vw * 0.33 )) $(( y0 + vh * 0.14 )); sleep 0.5
  $work/mouse drag $(( x0 + vw - 3 )) $(( y0 + vh - 3 )) $(( x0 + vw * 0.965 )) $(( y0 + vh * 0.95 )); sleep 0.5
  ax "set focused of text field 1 of $left to true"; ax "set value of text field 1 of $left to \"25:00\""
  ax 'keystroke return'; sleep 0.5
  # A click on the transcript line at 25:00 moves the playhead there.
  local row=(${(s:, :)$(osascript -e "tell application \"System Events\" to tell process \"Minutes\" to get {position, size} of UI element 7 of UI element 1 of scroll area 1 of group 2 of splitter group 1 of group 1 of $win")})
  $work/mouse click $(( row[1] + 120 )) $(( row[2] + row[4] / 2 )); sleep 1
  # The pointer must not be over the preview, else the player shows its controls.
  $work/mouse move $(( sx + sw + 200 )) $(( sy + sh - 20 )); sleep 2
  grab $1 0
  ax "click button 1 of $win"; sleep 1
}

# A click on the empty middle of the popover footer makes the popover the key window.
# Without it, the popover can look inactive: gray material, gray buttons.
focus_popover() {
  activate; sleep 0.5
  local f=(${(s:, :)$(osascript -e 'tell application "System Events" to tell process "Minutes" to get {position, size} of window 1' 2>/dev/null)})
  (( ${#f} == 4 )) || return 0
  $work/mouse click $(( f[1] + f[3] / 2 )) $(( f[2] + f[4] - 24 )); sleep 0.5
  $work/mouse move $(( f[1] + f[3] + 300 )) $(( f[2] + 40 )); sleep 0.5
}

shoot() { # <lang>
  local lang=$1 suffix=""; [[ $lang == sk ]] && suffix="-sk"
  echo "$lang"
  swift $here/site_demo_screen.swift $work/screen-$lang.png $lang || return 1
  python3 -I $here/site_samples.py $work/samples-$lang $lang $work/screen-$lang.png >/dev/null || return 1
  launch $lang $work/samples-$lang
  for i in {1..60}; do ax 'get menu bar 2' && break; sleep 1; done
  ax 'get menu bar 2' || { echo "The Minutes icon is not in the menu bar."; return 1; }
  sleep 2
  for t in 1 2 3 4 5; do ax 'click menu bar item 1 of menu bar 2'; sleep 2; ax 'get window 1' && break; done
  ax 'click radio button 1 of radio group 1 of group 1 of window 1'
  focus_popover
  grab $images/popover-new-session$suffix.png 101
  ax 'click radio button 2 of radio group 1 of group 1 of window 1'
  # Wait until the list shows the sessions. Else the image shows an empty list.
  for i in {1..20}; do ax 'get button 3 of UI element 1 of scroll area 1 of group 1 of window 1' && break; sleep 1; done
  sleep 1
  focus_popover
  grab $images/popover-sessions$suffix.png 101
  # The third session is "sprint planning" with two summaries. Open it and the summary form.
  # The cards: Transcript, Outputs, Summary, Screen recording. The second to last button opens the summary form.
  ax 'perform action "AXPress" of button 3 of UI element 1 of scroll area 1 of group 1 of window 1'; sleep 1.5
  ax 'perform action "AXPress" of button -2 of scroll area 1 of group 1 of window 1'; sleep 1
  focus_popover
  grab $images/popover-session$suffix.png 101
  # The last button is Export video… in the Screen recording card.
  export_window $images/export-video$suffix.png $lang

  # Settings with the default sessions folder, so the path shows as ~/Meetings.
  launch $lang $HOME/Meetings
  for t in 1 2 3 4 5 6; do
    activate; sleep 1
    osascript -e 'tell application "System Events" to tell process "Minutes" to keystroke "," using command down'
    sleep 2; ax 'get (first window whose subrole is "AXStandardWindow")' && break
  done
  local names=(general recording transcription summary models about)
  for i in {1..6}; do
    ax "click button $i of toolbar 1 of (first window whose subrole is \"AXStandardWindow\")"
    ax 'perform action "AXRaise" of (first window whose subrole is "AXStandardWindow")'
    # 1504 px is the window with its shadow. Without the shadow, the window was not active.
    grab $images/settings-$names[$i]$suffix.png 0 1504
  done
}

language=$(defaults read sk.softverse.OfflineMeetingSummary AppleLanguages 2>/dev/null | tr -d ' \n()"')
(( $# )) || set -- en sk
for lang in "$@"; do shoot $lang; done
quit_app
# -appLanguage writes AppleLanguages for the app. Put the earlier value back.
if [[ -n $language ]]; then defaults write sk.softverse.OfflineMeetingSummary AppleLanguages -array $language
else defaults delete sk.softverse.OfflineMeetingSummary AppleLanguages 2>/dev/null; fi
echo "Done. Check the images in $images before you commit them."
