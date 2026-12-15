# Latency

Every interaction in Wax shows its result within **50 ms** (#656): every click, key, scroll,
menu, playback control, search keystroke and page change. When the real result needs the network
or Apple Music, the app shows at once that it heard the input (the button changes, the page opens
with a loading state), and that first reaction is what counts.

A PR that touches an interaction runs `scripts/latency-test.sh` on a Mac and puts the times before
and after in its description.

## How it's measured

```sh
scripts/latency-test.sh                                # every interaction, Release build
scripts/latency-test.sh --only palette.open,list.scroll # just these
```

The script builds the Release app and starts it in [screenshot mode](screenshots.md) on the sample
library, with a 1000-song playlist added for scrolling. No account and no sound are involved. The
window is 1320 by 860 points; when the script can't place it (System Events refused, as over ssh),
the probe makes it that size, since a smaller window lays the player bar out differently. The app
then runs its own probe
([`InteractionLatencyProbe`](../Spotiglass/Infrastructure/InteractionLatencyProbe.swift)): it
presses each shortcut and clicks each control 8 times. Keys and clicks are real events posted to
its own event queue, so they go through the same key monitors, menu shortcuts and hit testing as a
press on the keyboard; the window server step before that is left out. Keys are made the way the
keyboard makes them, from a Core Graphics event on the key that types each character on the Mac's
layout: SwiftUI's menu bar ignores a key made with `NSEvent.keyEvent` or with its characters set by
hand (#677), and macOS moves a shortcut the layout can't type to another key (⌘[ is ⌘ö on a Swiss
German keyboard), so Back is pressed with the key its menu item shows. A scroll goes straight to
the list's scroll view, where a real one ends up. The clock starts when the first event goes out.

Clicks are found by place in the window's views, since SwiftUI's own controls aren't in the app's
accessibility tree unless an assistive app asks for it: play/pause by its label in the player bar
only (a Home card's Play button never takes the click), the scrubber by its track, the artist under
the song as the bar's one scrolling line, the volume slider at the bar's right end. A right-click
goes straight to the list under the pointer (every page, the sidebar and Home are lists), which asks
the clicked row or card for its menu and opens it: posted to the window, SwiftUI's rows open their
menu only for the real mouse button. A menu runs its own loop while it's open, in which the probe
doesn't run, so a menu's try ends when it starts showing and the menu closes itself right away. Play
Now in the queue is the item of a queue song's menu, chosen from that menu.

A try ends at the first frame Core Animation commits after the state the screen draws from has
changed (the player says paused, the palette is open, the list has moved). One display refresh
(16.7 ms at 60 Hz) is added for that frame to reach the screen. A main thread that is busy after
the input delays that frame, so it counts in full. This rests on SwiftUI updating the views from
that state before the same commit, which is how it draws; the probe doesn't read pixels back.

The script waits as long as the steps keep coming: the app writes the step it starts to
`build/latency/report.json.progress`, and a step that runs over 5 minutes stops the run with its
name (`scripts/latency-wait.sh`). There's no limit for the whole run, so more steps never turn a
slow run into "no report".

`menu.firstShortcut` runs before every other step and has one try: the first menu bar shortcut
after launch, which no later try can be again. It took 69-110 ms while later ones took 8-40 ms,
and dropping each step's slowest try hid it (#862). The step presses Seek Forward (⌘→): no keymap
entry and no `MenuOnlyShortcuts` item takes that key, so the menu bar finds the item with its own
key lookup, where #862 was slow, and the player bar shows the jump without waiting for the player.
Until #962 it pressed ⌥⌘S, which the key monitor runs itself, so a slow first lookup wouldn't have
shown. Right after the menu bar changes, the first shortcut looked up in it brings SwiftUI's menu
items up to date, 50 ms the first time after launch.
From launch until the first key or click (at most a minute), the app now looks up one nobody uses
(⌃⌥⇧⌘F19) whenever the menu bar has been quiet for 0.3 s, so that work is done before anyone
presses a key ([`MenuBarWarmUp`](../Spotiglass/App/SpotiglassApp.swift)).

The same happens later on: selecting a song turns Pin and Add to Queue on in the menu bar, and
⌥⌘P pressed right after the click took 53-75 ms in some tries, since it brought the menu bar up to
date itself (#997). `menu.pinAfterClick` and `menu.enqueueAfterClick` click a song in the long
playlist, untimed, and press ⌥⌘P or ⌥⌘E the usual 0.35 s later. After launch the warm-up now looks
up again 60 ms after each change to the menu bar, once no key, click, drag or scroll has come in
that time either, so it waits until a stream of input stops. One such lookup takes 8-15 ms; the key
after it doesn't pay for it. In a full probe run there were 359 (median 9 ms, 1 in 100 over 19 ms),
about one per interaction that changes the menu bar, and none in a stretch where the app played
with nothing touched. Add to Queue shows nothing until the player has the song,
which is the player's time and not the key's, so its try ends when the command runs.

The time checked against 50 ms drops the single slowest try, since a busy machine now and then
stalls for a frame; a try that never showed within 3 s counts as the slowest. The report lands in
`build/latency/report.json`, with what the app showed for every try that went wrong. Run it on a
quiet Mac: with builds or tests running next to it, times rise.

Another app on the same desktop (a test run's window) can take the keyboard in the middle of a run.
Before each try the app takes its window back; a try it had no key window for, before or when it
timed out, is done again, since its input went to the other app. When that happens as often as
there are tries (at least three times), the check fails as `SETUP` ("the app had no key window"), never as `SLOW` (#1195).

Interactions that are over 50 ms on a Mac today (a `.frames` one: over one display refresh) are listed under `known` in
[`scripts/latency-baseline.json`](../scripts/latency-baseline.json), with the issue that fixes
each one and its time when it was listed. They're reported but don't fail the run, unless one gets
more than twice as slow as that time or stops showing. Anything else over 50 ms fails it. When a
fix lands, its entry goes.

## Long lists

The `list.*` interactions are the ones `LongListScrollCostTests` makes in a 2,000-song playlist
(#655, #683), here in the probe's 1000-song one, so CI holds them too (#749): `make test-speed`
checks the same things against 50 ms, but nothing runs it on its own. The probe clicks only songs a
click reaches (the page's pinned header and the player bar cover some of the list's rows), and the
first click hands the keyboard to the sidebar before each try, as a freshly opened playlist has
it. A shift-click selects 30 songs: the first song on screen is clicked, the list scrolled until
the 30th is in its middle, and that one shift-clicked. ↓, shift-↓ and the click after a range come
after a song clicked and a shift-click up to the second song on screen (up to 8 songs), as the
test's arrow keys do (#718); the click lands below the range. The test's right-click is
`menu.song` (#680), its playback `playback.toggle.longList`.

`list.scroll` and `list.flick` time one wheel event each: from the event to the first frame that
shows the list moved. The test holds every frame of a whole flick to 50 ms; the probe holds the
first one.

`list.sort` makes the pick the playlist's sort menu makes (#1052), each try another column or the
playlist's own order: a menu runs its own loop, in which the probe doesn't run. It ends at the
first frame that lists the songs in the new order. A new sort is shown in a new list, with the
first 100 songs in that frame and the rest right after it. Each column's sort keys are worked out
once while the songs stay the same, from the bytes of plain ASCII text, and the sort moves places,
not rows: the sort took about 10 ms of the pick before and 1-4 ms after. 47-51 ms (checked 52-54)
on an idle Mac on 2026-12-10, still listed with #1077: most of the rest is the new list laying out
its first screen.

`list.removeSong` and `list.moveSong` change the page's songs (#1127). Whatever changes them,
SwiftUI's list then goes through all of its rows in that frame: it diffs them and runs each row's
view, 25-35 ms for 1000 songs, so Delete showed after 60-85 ms and a drop after about 73. Three
things bring them down:

- A row is built again only when its own song changed. Each row's key held a counter of the whole
  list, so taking one song out built every row again.
- The list shows the change before the page makes it. For Delete it hides the song's row and moves
  the rows under it up, in the key's frame, without touching the table's rows: hiding a row in the
  table built the rows that come up from below in that frame, about 8 ms each. The space they fill
  at the bottom stays empty for that one frame. For a drop the table moves the rows itself
  (`moveRow`), only when every row it moves is on screen: a row it had to build would come from the
  order the page still has.
- The page's change follows in the next frame, in the pass that puts the rows back, so both land
  in one frame (`MainRunLoop.afterThisFrame`). The list does this only when the page says it changes
  the songs at once (`TrackListRowsEdit.showsAtOnce`): Liked Songs asks first, and a refused removal
  or drop shows a message, so their rows would come back a frame later.

`TrackListRowsEditTests` records what each frame showed and fails if one shows the song again
between the two steps. Before and after, Release build on a Mac mini M4 with other agents running,
2026-12-11: Delete 82.7 ms median (83.5 checked) → 24.1-24.9 (26.8-30.0) in three runs; the drop
72.5 (73.8) → 18.8-20.0 (21.1-22.0).

Measured on 2026-12-02, Release build of 0.8.118, Mac mini M4 with other builds running, two runs
(a range where they differ). Median and checked time in ms:

| Interaction | Median | Checked |
|---|---|---|
| `list.scroll` | 31 | 34 |
| `list.flick` | 40 | 41 |
| `list.firstClick` | 44-47 | 44-54 |
| `list.click` | 40 | 41 |
| `list.shiftClick` | 53-54 | 55-57 |
| `list.shiftDown` | 44-46 | 46-58 |
| `list.down` | 52-56 | 61-67 |
| `list.clickAfterRange` | 59-63 | 69-71 |
| `list.selectAll` | 77-84 | 78-93 |
| `menu.song` | 18 | 21 |

On CI's runner, as `LongListScrollCostTests` found (#748), a plain click posted to the app's event
queue reaches the window and the list's own handling of clicks, but the table never selects its
row. The probe tries one before the first click step; where it doesn't select, each click is still
posted, and handed out at once, and for a plain click the table then selects the row itself, as
the test does; the report says so next to those steps' names. Shift-click and ⌘A (#710) and the
arrow keys after a shift-click (#718) are the list's own there too, so a slowdown in them fails CI
(#840). What CI can't hold is the table's own selection on a plain click. Their `ci` times: the
first click, a click and the flick are the slower median of two runs (51, 50 and 62 ms). The rest
showed in one run so far and have half again on top: the click after a range 40 ms (60) and the
right-click 24 (36) on 2026-12-02, and on 2026-12-03, once they went through the list's own
handling, the 30-song shift-click 46 ms (69), shift-↓ 50 (74), ↓ 51 (77) and ⌘A 65 (98). Before
that the table made the range there, at 163, 97, 106 and 140 ms.

#694 has ⌘A at 7.7 s and a shift-click over 30 songs at 98 ms in the test's 2,000-song playlist.
Here ⌘A and the shift-click are still over 50 ms. Going from a range back to one song, with ↓ or a
click, took 52-71 ms and shift-↓ up to 58 ms: each row the selection left or reached was built
again, and its track number, a string literal, was looked up as a key in the app's language, which
makes macOS parse the whole strings file again each time. The localization audit now refuses such
literals (scripts/audit-localization.sh). Since #843 the three are at 33-46 ms median, but their
checked times still reached 46-50 ms in six runs on a busy Mac, so they stay listed with #837 at
those times until they're under 40 in every run. The probe's range is at most 8 songs.
Over a range of 30, measured with a temporary probe change on 2026-12-02 (six runs, load around
30), shift-↓ mostly stays at 33-36 ms, but ↓ (40-50 ms median, up to 55 checked) and the click after
it (34-46 ms median, up to 54 checked) reach 50: each row on screen whose selection changes costs
about 1 ms, and there are more of them. That is left with #837. The first click
was at 61 ms checked in an earlier run the same night, so it stays listed with #689 until a quiet
Mac gets it under 40.

## In CI

CI runs `scripts/latency-test.sh --ci` on every push to `main` and once per pull request before it merges (job "Interaction latency (Release)", see [ci-and-releases.md](ci-and-releases.md)).
GitHub's macOS runners are 2-4 times slower than a Mac: play/pause takes about 80 ms there and ⌘K
200-290 ms, so the 50 ms line can't be checked on them. Instead every interaction has its median
on that runner under `ci` in the baseline file, and the job fails when its median gets more than
twice that, when its checked time is over four times that (a few tries got far slower), when more
than one try never shows, or when it is new and has no time there yet. That catches a change like
#645 (play/pause going from 50 to 610 ms with a long playlist open). A `ci` time of `null` means
the step has no time there yet and isn't held to one: the job reports it and asks for its median
once it shows. Whether something is within 50 ms is what the run on a Mac says, and a PR
that touches an interaction puts that run's times in its description.

When a change makes an interaction faster, set its `ci` time from the job's uploaded report, so it
can't drift back.

## Every interaction

Measured on 2026-11-25, Release builds of 0.8.64 to 0.8.68, Mac mini M4, 60 Hz. Median and checked time
in ms. These are the "before": the probe changes no behaviour. Each fix adds its "after" here.

| Interaction | What you do | Median | Checked | Issue |
|---|---|---|---|---|
| `menu.firstShortcut` | ⌘→ (Seek Forward, found by the menu bar's own lookup) as the first key after launch, timed once; ⌥⌘S before #962 | 69-110 → 34-48 (⌥⌘S) → 27-44 (⌘→) | 69-110 → 34-48 (⌥⌘S) → 27-44 (⌘→) | fixed in #862, #962 |
| `playback.toggle.key` | Space pauses or resumes | 40-48 → 31-34 → 29-31 | 43-50 → 32-36 → 30-38 | #678, #726§ |
| `playback.toggle.click` | Click the play/pause button | 39-47 → 31-35 → 32-34 | 41-47 → 35-38 → 33-42 | #678, #726§ |
| `playback.toggle.mediaKey` | A media key pauses or resumes Spotify: screenshot mode's stand-in player pauses itself in its page, which reports it to the app as Spotify's does | 24-27 | 26-27 | new in #651 |
| `playback.next` | ⇧⌘→ skips to the next song | 37 → 46-48 → 33-36 | 39 → 50-51 → 36-52 | #704 (fixed in #687, was never; over 50 again at the probe's full window size since #801; single tries still a frame late)¶ |
| `playback.previous` | ⇧⌘← goes back a song | 38 → 31-38 | 39-53 → 35-44 | out of `known` in #894 (#704; was never; shows at once since #687)¶ |
| `playback.seek` | ⌘→ jumps ahead in the song | 24-30 → 24-29 | 30-46 → 26-45 | #730 (was never) |
| `playback.shuffle` | ⌥⌘S turns shuffle on or off | 38-55 → 25-33 | 42-59 → 26-35 | #730 (was never) |
| `playback.repeat` | ⌥⌘R changes repeat | 41-58 → 25-34 | 44-60 → 26-43 | #730 (was never) |
| `playback.like` | Click the heart in the player bar | 23-26 → 22-23 | 25-30 → 23-24 | new in #976; the heart turns at once, the service is asked after; one heart with the pop-out's since #1003 |
| `playback.like.key` | ⌥⇧B likes the playing song: it clicks the same heart | 21 | 23 | new in #1064 |
| `palette.open` | ⌘K opens the command palette | 79 → 26 | 88 → 36 | #671 |
| `palette.type` | Typing a letter in the palette | 71* → 41 | never → 44 | #671 |
| `palette.close` | Esc closes the palette | 72 → 37 → 29-43 | 78 → 46 → 37-45 | #671, #949 (12 runs, load 4-200) |
| `sidebar.toggle` | ⌘S hides or shows the sidebar | 81 → 43 → 40-51 | 83 → 43 → 51-54 | #672, now #873 (at full window size) |
| `queue.toggle` | ⌥⌘Q opens or closes the queue | 72 → 52† | 77 → 61† | #673 |
| `lyrics.toggle` | ⌥⌘L opens or closes the lyrics | 37 → 35 | 40 → 38 | fixed in #674 (was 114 / 123)‡, #870 |
| `lyrics.toggle.frames` | The slowest frame of the lyrics' 0.22 s fade after ⌥⌘L (held to one refresh, 16.7 ms) | 41 → 14-21 → 7-8 per pass; 16 → 7-9 per refresh | 42 → 15-34 → 10-12 per pass; 20-26 → 14-16 per refresh | #752‖, #933, #987 |
| `page.search` | ⌘F opens Search | 86 → 25-27 | 89 → 28-30 | fixed in #701 and #799° |
| `page.back` | ⌘[ goes back a page | 41-62 → 35-38 → 24-28 | 45-63 → 38-48 → 30-42 | #730, #799°, the rest #675 (was never) |
| `page.currentSong` | ⌘L goes to the song that's playing: the sample song plays from no list in Wax, so its album page opens | 17 | 17 | new in #1062 |
| `album.libraryButton` | Add / In Library on an album page (the button turns before the service answers). The header is a SwiftUI list row, outside the in-app accessibility tree, so the probe runs the button's action, as for `list.sort` | 38 | 39 | new in #1069 |
| `page.sidebarClick` | Click a playlist in the sidebar | 60 → 34-45 | 66 → 46-55 | #675° |
| `playback.toggle.longList` | Space with the 1000-song playlist open | 40-52 → 30-36 → 31-35 | 44-63 → 31-48 → 32-45 | #678, #726§ |
| `list.scroll` | Scrolling a 1000-song playlist | 30 | 37 | |
| `settings.open` | ⌘, opens Settings (Settings on screen) | 99 → 43-53 | 113 → 46-61 | #676 |
| `menu.pinAfterClick` | ⌥⌘P 0.35 s after a click selected a song (the pin is there) | 42-54 → 31-41 | 43-67 → 34-49 | fixed in #997 (51 once at load 14) |
| `menu.enqueueAfterClick` | ⌥⌘E 0.35 s after a click selected a song (until the command runs) | 34-42 → 18-21 | 35-46 → 19-21 | fixed in #997 (30 once) |
| `list.removeSong` | Delete on a selected song in the 1000-song playlist: the song leaves the list before the service answers; its rows are numbered anew in the frame after. Since #1127 the list hides the song's row and moves the rows under it up in the key's frame, and the page takes the song out in the next. Runs where the service can remove songs: in screenshot mode the local stand-in for Spotify (#1119). The before is against that stand-in, so Spotify's own time comes on top of it | 264 → 60-83 → 24-25 | 274 → 65-84 → 27-30 | #1121, #1127 |
| `list.moveSong` | A drop that moves the second song on screen one place up in the 1000-song playlist (#543). Moving a row with the pointer runs only with the real mouse, so the probe hands the list the drop the table took and times the list and the page, not the drag: the list moves the row in its own frame and the page's new order lands in the next. Only where the service can reorder | 73 → 19-20 | 74 → 21-22 | new in #1127 |
| `menu.song` | Right-click a song in the 1000-song playlist (its menu opens) | 18-19 | 20-21 | |
| `menu.playlist` | Right-click a playlist in the sidebar | 18 | 19-27 | |
| `menu.album` | Right-click an album on Home | 18-19 | 18-21 | |
| `player.scrub` | Click in the scrubber (the song is there) | 48-57 | 55-61 | #798 |
| `player.volume` | Click in the volume slider (the volume is set) | 48-55 | 55-62 | #798 |
| `player.volumeKey` | ⌘↑ or ⌘↓ turns the volume up or down a step (the slider moves) | 23 | 24 | new in #1063 |
| `page.artistFromSong` | Click the artist under the song in the player bar (the artist's page opens) | 52-55 | 59-64 | #798 |
| `queue.playNow` | Play Now on a song in the queue (the bar shows it starting) | 29 | 33-36 | |
| `switcher.open` | Click the service switcher (its list opens) | 21-22 | 26-27 | |
| `service.switch` | ⌃1 / ⌃2 switches to the other service (it shows with its sidebar's playlists) | 81-95 | 92-102 | #939 |
| `queue.remove` | Remove on a song in Apple Music's queue (its row has left the panel) | 39-40 | 41-45 | |
| `palette.pick` | Return on a highlighted palette result (palette closed, the playlist selected in the sidebar) | 48-50 → 32-42 | 50-60 → 38-45 | #799° |
| `palette.pin` | ⌘↩ on a highlighted palette result (the pin is there) | 67-76 → 23-38 | 74-79 → 33-41 | #797 § |
| `settings.colorScheme` | Click Light or Dark in Settings (the main window has turned) | 158-164 → 109-122 | 168-178 → 123 | #796¶ |
| `settings.language` | Click another language in Settings (the app speaks it) | 157-169 → 109-112 | 162-177 → 119 | #796¶ |
| `settings.shortcut` | Press a new shortcut in Settings' Keyboard page (the field shows it) | 94-96 → 21-29 | 102 → 36 | fixed in #815 |
| `lyrics.holdLine` | Holding the lyrics, drag one line further (the next line is held) | 42-44 | 45-47 | |
| `lyrics.holdRelease` | Let go of the held lyrics (the hold ends, the timing is saved) | 41-43 | 42-45 | |
| `popOut.toggle.click` | Click Play/Pause in the pop-out (in front, as after a first click on it) | 35-43 | 36-47 | #977 |
| `popOut.resize` | A two-finger swipe grows or shrinks the pop-out, until the glass starts to move | 25-33 | 29-35 | #977 |
| `popOut.resize.frames` | The slowest frame of that resize, every step both ways since #993 (held to 16.7 ms) | 9-19 → 15-18 | 19-28 → 22-26 | #977, listed for #993 ‡ |
| `popOut.widen` | Drag the glass's right edge 160 pt wider or narrower over 0.4 s, a move every 8 ms (the glass's width changes) | 36 → 39-45 | 50 → 45-52 | new in #1131, listed for #1148 (Release runs, load 4-9) |
| `popOut.widen.frames` | The slowest frame of that drag (held to 16.7 ms) | 29 → 18-20 | 21-28 | #1131, listed for #1148 ‡ |
| `popOut.holdLine` | The same drag in the pop-out | 40-43 | 44-52 | #879 |
| `popOut.holdRelease` | Letting go in the pop-out | 38-45 → 36-41 | 43-50 → 38-44 | #879 ¶ |
| `popOut.strip.holdLine` | The same drag in the pop-out's one-line strip | 22-34 | 25-36 | |
| `popOut.strip.holdRelease` | Letting go in the strip | 39-49 → 32-34 | 52-62 → 36-38 | fixed in #867 ¶ |
| `dock.toggle` | Choose Play/Pause in the Dock menu, timed from building the menu (the Dock asks for it when it opens) to the bar showing the change | 24 | 24 | #1057 ◊ |
| `dock.next` | Choose Next Track in the Dock menu (the bar names another song) | 32 | 35 | #1057 ◊ |

◊ From one Release run of 0.8.209 on the Mac mini under load 15-24 on 2026-12-09. The Dock draws its menu and takes the click itself, out of the app's reach, so the probe builds the menu the way the Dock asks for it and runs the chosen item; the Dock's own open animation isn't timed.

`service.switch` and `queue.remove` (#805) run on screenshot mode's Apple Music stand-in, which
answers from memory, next to the Spotify one, and come last, since they leave Apple Music on
screen for a moment and its player with a queue. They're from three Release runs of 0.8.160 with
only those two steps on 2026-12-03, on the Mac mini under load 15-47. Each switch try presses the
key of the service that isn't on screen, so 8 tries end on Spotify. The first switch of a run
builds Apple Music's space for the first time (190-240 ms, #939 too); the probe makes that one
untimed before its first try, so the one try the check drops is left for noise. Every timed switch
goes to a space that is built and loaded and still takes 75-100 ms: the window's own work (#939). For Remove
the probe switches to Apple Music, plays the stand-in's 18-song playlist and opens the queue
(untimed), then picks Remove from the first song's menu under Up Next. Up Next lists at most 20
songs, so the playlist fits in it and each removal leaves a row less; with more, a removal would
bring the 21st song up and the list's length wouldn't change.

The six timing hold rows (#640, #858) are from five Release runs of 0.8.130 on 2026-12-02 with
only those steps, on the Mac mini under load 9-70 (the first run's strip times left out: a setup
bug the final probe doesn't have). Holding the lyrics to fix their timing starts 400 ms after a
right press on purpose, so a short right-click still opens its menu; that wait isn't timed. Before
each try the probe presses the right button on the lyrics and moves the pointer sideways past the
drag slop, which starts the hold at once without moving the lyrics. Then it times one drag of a
line's height (up, or back down when the last line is held), from the drag event to the first
frame that shows the next line held, or the release, to the first frame after the hold ended with
the song's new timing saved. After each try it forgets that timing, so nothing stays shifted. The
lyrics come from LRCLIB as in any screenshot-mode run, so these steps need the network. The
pop-out is opened from the menu command and set by the probe to its size with lyrics, then to the
slim size for the strip (#977), and put back as it was afterwards. In the lyrics view both stayed
under 50 ms in every run. In the pop-out they went over it in some runs, the strip's release in
every one (#867).

‡ Until #993 the window changed size with the glass: at once at the start of a grow, and around
the smaller glass at the end of a shrink. A window that changes size gets a new backing, and that
frame took 18-30 ms. Now the window keeps one size, room for the biggest glass and its shadow, and
the glass grows and shrinks inside it; it only moves when the glass would run off the screen. The
window draws no shadow of its own (it outlined the whole window around a smaller glass), the glass
draws one. A Time Profiler trace of the resize then showed every frame laying out the whole pop-out
again, and AppKit working out which parts of the window move it each time any AppKit view in it
changed size. The pop-out is now laid out once at the biggest size, and the glass's outline, rim,
shadow and tint, the lyrics' visible part and the controls' place change as drawn: as stretched
bitmaps, masks and a scale. The window is dragged by its glass, the app moving it with the pointer, since the hidden title
bar's strip, the only part AppKit drags by, now lies over the clear room above it (SwiftUI's window
drag held the window 17 pt under the menu bar; macOS holds a titled window's top at the menu bar
either way, so the pop-out applies that rule to the glass's top instead and the glass parks flush
under it, #1045). The probe now steps through every size both ways (lyrics, medium,
slim, medium, lyrics). Release runs on 2026-12-09 at a load average of 4-10, the first two taking
turns with main: medians 15.6, 15.2, 17.6 and 15.4 ms, checked 23.9, 25.3, 26.4 and 22.4 (main,
lyrics and medium only: medians 25.0 and 23.9, checked 26.7 and 24.8). Most frames of a resize now take 7-12 ms; what is
left over one refresh is single frames, mostly the first one of a step into or out of the size
with lyrics (the lyrics starting or stopping to follow the song, and the new size's layout), so it
stays listed under `known` for #993. The glass's width (#1131) works the same way: the window keeps
room for the widest glass and only the glass gets wider or narrower inside it. While the window
itself followed the pointer, the drag's slowest frames took 25-30 ms. What a drag's frame still
costs is laying the pop-out out at the new width, which the lyrics need to wrap to it, so
`popOut.widen` and `popOut.widen.frames` are listed for #1148.

¶ Letting go saves the song's timing in the shared store. Until #867 every view that read the store
was built again when it changed: the whole pop-out (its header, controls and background, not only
the lyrics), and the main window's lyrics, kept built while closed (#674). Now only the lyrics'
position reader follows it, and only while the lyrics show. The "after" times are three Release
runs of 0.8.132 with the six hold steps on 2026-12-02 (load 8-13). A full pop-out's line step and
the rest of its release are the list restyling every line (#879).

§ Play/pause had crept up to 45-49 ms (#726), close to the line and over it in some runs with
the long playlist open. Nothing after 0.8.68 made it slower. The table's 36-38 ms came from one
night (2026-11-25) while this probe was still being written, and its first run that night, on
0.8.62, gave 40 / 53 ms. 0.8.72 and 0.8.73 measured back to back on one afternoon gave 39-43 ms,
and three runs of main (0.8.105) medians of 40-54 ms. Play/pause had always sat between the high
30s and the low 50s, depending on how busy the Mac was.

What kept it near the line was work the bar had done for weeks. It built its title and volume
again on every press (#678). And on a play or pause SwiftUI asked its layout for its size, its
placement and its alignment guides at the bar's width. Each answer measured every part of the bar
again (the song, the buttons, the scrubber, the device menu, the volume), three times per update
at that width plus once more for each of the window's size limits. The bar now works its frames
out once per width until a part changes, and has no alignment guides of its own. Five runs in a
row of this fix alone, on a Mac with a load average of 22-35, gave medians of 35-45 ms and checked
times of 37-48 ms. The table's last times are five runs in a row with both #678 and this fix, on
2026-12-02 under load 4-38: medians 29-35 ms, checked 30-45 ms.

† After #673's first part (median 52, checked 61 on a busy Mac): closing takes 36-47 ms, opening
50-61 ms. Opening still builds the queue's list in its first frame; the rest of the window no
longer redraws.
‡ The middle of five runs at a load average of 3-7 (medians 34-39 ms, checked 36-48 ms). Opening
takes 33-52 ms, the first one too: the lyrics are built a second after the window shows and kept,
hidden and paused, while they are closed. Closing takes 28-52 ms.
At the probe's full 1320×860 window (since #801), where the lyrics use their wide layout, ⌥⌘L
checked over 50 ms again (#870): opening took 52-61 ms. In its frame the lyrics caught up with the
song they had stopped following while closed, the current line, every line's style around it and
the scroll to it, a layout pass of 20-30 ms. They now start following it in the frame after the one
that shows them, while they fade in from nothing. Five runs in a row on 2026-12-02, Release 0.8.134,
load 5-48, taking turns with main: checked 38.2, 38.3, 38.0, 35.6 and 38.5 ms (medians 34-36 ms),
with main at 54.9, 39.5, 49.8, 54.4 and 42.5 ms (medians 38-43 ms) in the runs between them.
Opening takes 28-41 ms. Closed, the lyrics do the same as before, so skipping isn't touched:
`playback.previous` had medians of 39-44 ms in those runs (main 38-42), `playback.next` 38-42 ms
in four of them and 50 ms in the first, right after the load average fell from 48 (main 38-42).
Their tries that come a frame late are #704's.
‖ The lyrics fade in and out over 0.22 s, and a frame that takes longer than one display refresh
makes the fade skip a step, however soon its first frame came. `lyrics.toggle.frames` times the
main thread's work in every display refresh of the fade (#937). Core Animation commits once per run
loop pass, and each pass is timed from one commit to the next, without the time the main thread
slept in between. A pass counts towards the refresh it started in, by the display link's deadlines:
two short passes in one refresh add up, and a pass that overran into the next refresh stays its own
frame, apart from the pass that runs right after it without a sleep. The slowest refresh counts, and it is held to
one refresh (`budgetMilliseconds` in the report) instead of 50 ms. Before #752 everything ⌥⌘L left
for after its first frame ran right after it: the toolbar's items, the window's name, the player
bar's Lyrics buttons, the page under the lyrics switching off for the keyboard and VoiceOver, the
keyboard moving into the lyrics and the lyrics catching up with the song, 32-42 ms in one frame, and
the menu bar rebuilding in the next two (20-37 ms each). A Time Profiler trace put most of the first
on the window's toolbar laying out its items again (about 20 ms) and the page's cover (about 15 ms).
Now work left for after a frame runs one piece per frame (`AfterThisFrame`), and the toolbar, the
cover (opening; closing it comes back while the page fades in, so the page is usable as it shows)
and the menu bar follow once the fade has played, where a long frame no longer lands in it. The
toolbar's items swap at once there, so there is no animation of theirs to cut short. For those
0.22 s the menus keep the old Show/Hide Lyrics title and dimming (until #752, about three frames):
⌥⌘L itself reads the lyrics' state when pressed, and a page shortcut like ⌘F in that moment opens
its page and closes the lyrics, as it does once they are closed. Four Release runs of
0.8.153 on 2026-12-03 with only `lyrics.toggle`, on the Mac mini at a load average of 6-53: medians
14.8-16.1 ms, checked 15.2, 15.8, 17.8 and 30.4 ms (main before it: median 40.9, checked 42.0). The
frame right after ⌥⌘L, now only the window's name and the bar's buttons, takes 8-14 ms; the slowest
left come two or three frames in, where by their order the lyrics start following the song
(opening) and the page draws again as it fades in (closing), 12-20 ms each, so on a busy Mac the
fade can still skip a step there.
`lyrics.toggle` itself stays at medians of 33-37 ms.
The wait for the fade is counted from the frame that shows the lyrics, where the fade starts, not
from the press 30-40 ms before it: counted from the press, the toolbar and the menus swapped during
the fade's last two frames. Three more runs with that on 2026-12-03 at a load average of 8-20:
medians 13.8-17.4 ms, checked 16.0, 34.2 and 18.3 ms. Over one refresh in two of three runs, so
`lyrics.toggle.frames` is listed under `known` for #933 (the frames two or three in) at 20 ms: it
fails once it is twice that, as slow as before #752. A frame counts when it starts during the fade,
so one that stalls across its end counts too, however long. Until #937 it timed each run loop pass
on its own, so two short passes that shared one refresh counted as two frames; the times above
and below from before then are per pass. Work left over from a toggle (the toolbar, the cover
and the menus, a frame each after the fade) is dropped once the lyrics toggle again, so it never
lands in the next fade. Four runs with those, and the bar's buttons changing with the fade again, at
a load average of 7-80: `lyrics.toggle` medians 34.7-37.5 ms, `lyrics.toggle.frames` medians
13.6-21.1 ms, checked 15.4, 18.1, 24.7 and 27.6 ms. Three runs of the toolbar swapping at once, at a
load average of 6-19: `lyrics.toggle` medians 31.1-37.1 ms, `lyrics.toggle.frames` medians
14.4-16.0 ms, checked 15.5, 19.8 and 20.8 ms.
What was left (#933) was the window's name. It still changed with the bar's Lyrics buttons during
the fade, to Lyrics and back, and whether it shows at all (Home shows none). The name is part of the
window's toolbar, so the toolbar laid out all its items again. A Time Profiler trace of the slow
frames on closing, 11-18 ms each two or three frames in, put about a third of them there. The name
now swaps with the toolbar's items once the fade has played. Three runs in a row of only
`lyrics.toggle` on 2026-12-07 at a load average of 4-7: `lyrics.toggle.frames` medians 7.1, 8.2
and 7.4 ms, checked 11.9, 12.4 and 9.8 ms (main the same evening at a load average of 9-12:
median 16.6 ms, checked 20.9 ms); `lyrics.toggle` medians 34.9-38.2 ms. Closing has no
frame over 7 ms left. The slowest try is the first open of a song, whose lyrics are laid out for
the first time once they open (about 23 ms, once per song); the checked time drops it.
Counted per display refresh (#937), the same fade is over one refresh again: two passes of 7-8 ms
often share a refresh. Three Release runs of only `lyrics.toggle` on 2026-12-07 at a load average
of 5-8: `lyrics.toggle.frames` medians 15.5, 15.6 and 16.1 ms, checked 26.1, 24.1 and 19.8 ms;
`lyrics.toggle` medians 35.5-43.7 ms. It was listed under `known` for #987 at 26 ms.
Logging every pass of the fade showed what shared those refreshes (#987). The lyrics also grew
from 98 % as they faded in, and a scale reaches their scroll view, an AppKit scroll view under
SwiftUI: every refresh of the opening fade moved its scroll offset and ran a second pass that
laid the lines out again, about 5 ms a refresh, and as a line left the scaled view, one pass of
12-15 ms about 180 ms in. And opening the lyrics loads the song's lyrics and reads the queue
again, mostly to find them as they were: the same lyrics were set again, and the queue set its
items and its loading state (shown nowhere) again, so the lyrics and the page under them
rendered two or three more times in the fade's first refreshes. Now only the opacity fades,
and the lyrics and the queue publish only what changed. Opening refreshes take 4-5 ms in the
middle of the fade (7-13 before), closing ones 2-4 (about 3.5). Three Release runs in a row of
only `lyrics.toggle` on 2026-12-08, at load averages of 20, 41 and 80: `lyrics.toggle.frames`
medians 7.9, 8.6 and 8.5 ms, checked 14.2, 14.5 and 16.2 ms; `lyrics.toggle` medians
39.6-40.8 ms. The first open of a song still takes 27-35 ms once (its lyrics laid out for the
first time); the checked time drops it.
¶ At the full window size the closed lyrics followed every skip: their cover, the song's details
and Next in Queue were updated in the skip's own frame. That share is measured, not traced: with
the lyrics not built at all, skips took 33-36 ms median, about what they take now. Now a song or play-state
change while they are closed takes them out of the window before that frame, and they come back
half a second after the songs stop changing (#894). Either service's changes count: while the other
service is the one you hear, the lyrics show its song. Two runs on 2026-12-02, Release 0.8.144, load
11-35, taking turns with main: Previous median 33.4 and 35.6 ms, checked 34.7 and 44.1 (main 41.4 /
48.9, 38.7 / 45.6); Next median 36.4 and 35.2, checked 44.0 and 35.9 (main 40.1 / 44.1, 39.9 /
43.5); ⌥⌘L median 34.8 and 35.4, checked 39.6 and 39.1 (main 35.1 / 37.6, 36.2 / 41.8).
Three more runs in a row the same evening, load 10-19: Previous checked 35.8, 39.5 and 39.9 ms
(medians 31-38), so it comes out of `known`. Next's medians are 33-36 ms, but in two of the runs
one or two of the 8 tries still came a frame late (51.5-55 ms; checked 51.5, 38.7, 41.9), so it
stays listed under #704 until those tries are found.
The last twelve rows (#680) are from three full runs on 2026-12-01, Release 0.8.104, on the same
Mac mini while it was busy (load 8-46); the other rows ran a few ms slower than above in those runs
too. A menu counts until it starts showing (see above). The language step checks a word every page
shows, in the app's language.
`settings.shortcut` (#800) is from two Release runs on 2026-12-02, 0.8.107, with only the Settings
steps, on the same Mac mini under very heavy load (load 70-163): medians 93.5 and 96 ms, checked
102 ms in the first. In the second, another app took the keyboard from Wax for four of the eight
tries. Settings' other steps ran at their usual times in the same runs, so the shortcut's time is
not only load.
After #815 (three Release runs of 0.8.107 with only that step, 2026-12-02, load 10-40): medians
20.6, 29.0 and 20.9 ms, checked 36 ms in each, every try 19-37 ms. The field shows the new keys in
the frame of the key press; saving them, refreshing the Keyboard page and the menu bar, and ending
the recording run right after that frame is committed.
Two more Release runs of 0.8.120 with only that step (2026-12-02, load 65-81): median 20.3 ms in
both, checked 20.9 and 34.5 ms.
§ After #797: nine Release runs with `palette.pick` on 2026-12-02 (0.8.120 to 0.8.128, load 7-29).
Medians 23-38 ms, checked 33-41 ms: seven at 40 or less, two just over (40.2 and 41.3) on a busy Mac,
when Return on a result in the same run was slow too (checked 48 and 57; 47-57 over all nine). A pin used to render the app's menu bar, the window from its
root, the whole browser twice, the open page and every visible song row before it showed. Now it
renders the new pin's row in the Library and the pinned item's own row: the views
that show pins read them themselves, and the root and the browser only act on them.
° After #799 (2026-12-07, Release, three runs of each build back to back with only the page and palette
steps; main at load 8-15, the change at load 32-52): where the browser is (the sidebar's selection,
the title's trail and Back) is observed on its own, so a page change first runs only the sidebar,
the toolbar and the window title instead of every view of the browser. Main gave Return on a palette
result 49-52 / 51-66 ms, a sidebar click 56-65 / 62-77, ⌘F 34-41 / 40-45 and Back 30-33 / 37-47; with
the change 32-42 / 38-45, 34-45 / 46-55, 25-27 / 28-30 and 24-28 / 30-42. What is left of a pick is
the palette's own close: Esc alone took 42 / 49 in the same runs. These steps end when the sidebar
shows the new place, not when the page's songs do. Timed to the songs instead (three runs of each,
alternating, load 5-11), a sidebar click took 89-103 / 98-114 on main and 71-79 / 76-94 with the change,
and a pick 74-85 / 89-93 and 73-81 / 81-95: the page doesn't come any later.
Back stays listed with #675: its checked time was 30-42 across those runs, and a listed step comes off at
40. On CI's runner the change gave medians of 27-52 for ⌘F, 23-29 for Back and 35-62 for a sidebar click over
four runs, so their `ci` times are the slowest of those with half again on top: 78, 43 and 93 (were 104, 79
and 129). A pick's medians there swung from 44 to 161 with the same code, so its 168 stays.
¶ After #796's first part (2026-12-02, two Release runs at load 13-23; in the second, another app
held the key window for three tries of each step, so only the first has a checked time): a settings edit no longer
re-runs the app's scenes and rebuilds the menu bar (an unrelated setting took 59 ms, now 33-35),
Light or Dark is the app's own appearance instead of a preference each window's content hands up,
and the menu bar takes a new language after the frame that shows it in the windows (its own titles
take the store's language, so nothing in it reads the language the way views do). With Settings
closed, Light or Dark takes 74 ms (was 144) and a new language 75 ms (was 98). The rest is SwiftUI
drawing the main window and the Settings page again: resolving every text anew, working out the
window's smallest size from its content, and laying it out.
\* Run on its own; after the palette had been opened and closed 8 times, the letters never reached
the field: ⌘K while the panel was still fading out brought that panel back without focusing its
field. "→" is the time after #671, measured on 2026-11-25 in the same full run.
"never" means nothing changed on screen within 3 s in any try. Next and previous count once the
player bar names another song, or for a previous more than 3 s into a song, shows it again from
its start. Since #687 the bar shows that at once, from the songs Spotify's page lists around the
current one, and settles on what Spotify reports. Screenshot
mode's player never moves for a skip, so it lists more songs around the current one than Spotify's
two, and a run of skips keeps finding the next one.
Settings after #676: the window is built once after launch and kept, so ⌘, only shows it, and
it takes key a turn of the run loop after it is on screen. The first ⌘, after launch went from
about 250 ms to 42.
Its checked time is 46-61 ms on a busy Mac, not yet under 40 in every run, so it stays listed.
Play/pause was measured again with the probe's fixes (the clock starts at the first input, and a
try's timer no longer ends a later try): every press showed, and one try in 8 reached 43-52 ms.
Seek, shuffle, repeat and ⌘[ are from 2026-11-25 with #677, on a Mac mini under load 5. Before it
they never showed: the probe's keys never reached SwiftUI's menu bar, and on the Mac mini's Swiss
German keyboard ⌘[ is ⌘ö. Once they did, shuffle and repeat took 65 ms and ⌘[ 58 ms, because every
change rebuilt the menu bar inside the frame that showed it and the next shortcut first brought
the menu bar's items up to date. The menu bar now hears of a change once, right after that frame,
and updates its items then. The lower times are from one run under load 5; on the final #677
branch, three runs under load 3-7 gave the higher ones. Play/pause was at 45-47 ms on main too
(#726, fixed since: see § above), so that's not only load. Shuffle, repeat and ⌘[ stay on the `known` list until #730 gets
them to 40 ms checked, and so does seek: it passes, but its checked time reached 45-46 ms in two
runs, too close to 50 for the list's 40 ms rule (#678).

Play/pause after #678 (2026-12-01, three runs each of the old and the new bar taking turns, on a
Mac mini under load 9-51): about 10 ms less per press. The bar built views again on every press:
the title swapped between a row with Paused and one without, which built the title three times
over inside a `ViewThatFits` and measured it again, and the volume control ran again with the bar
and built its slider and its compact button anew to measure them. The title row now keeps the
title and Paused and only places them, and the volume runs again only when the volume changes. The
old bar went over 50 ms in one of the three runs; the new one's highest checked time was 48 ms,
once, with the long playlist open while the Mac was under load 22.

After #675 (same Mac, with other builds running beside it, so all four times are higher than the
table's): ⌘F to Search went from 94 / 110 to 36 / 39 ms, a sidebar click from 82 / 88 to 51 / 54.
A page change set some twenty of the palette's and the lyrics' values to what they already were,
and each set re-rendered the window from its root and rebuilt the menus; the player bar was also
built again on every page change. What's left of a sidebar click is SwiftUI's sidebar list: it
updates the browser twice for one selection.
A sidebar click never showed on CI's runner (#688): its window is too narrow for the sidebar and
the queue side by side, so the queue step before it left the sidebar folded away, and the probe
clicked a row of the page's list instead. The probe now brings the sidebar back (untimed) before it
clicks. On the runner it then showed in all 8 tries of two runs, medians 73 and 86 ms; its `ci`
time is the slower one with half again on top, 129 ms.
On CI's runner ⌘F to Search went from 370 ms to 46-69 ms (median of three runs). The runner's
speed swings between runs (the lyrics toggle's median went from 351 to 793 ms with the same code),
so its `ci` time is the slowest of those medians with half again on top, 104 ms.
On the Mac, ⌘F's median is under 50 ms (43-45 ms with other builds running), but the try that's
checked is still 50-52 ms under load, above the 40 ms a listed interaction needs to come off the
list, so it stays listed at 52 ms with #675.

The "→" times for these four are from #730, 2026-11-26, ten runs on a Mac mini shared with other
builds (load 4-25). Two things made shuffle, repeat and ⌘[ slower than seek:

- **The menu bar's search.** They are menu-only commands, so their keys went to the menu bar,
  which looks through every menu and brings SwiftUI's items up to date before it runs one: 15-23 ms
  from the key to the command, where ⌘→ runs from the key monitor in under 2 ms. The key monitor
  now runs these three items itself (`MenuOnlyShortcuts`): the same item, only when it is enabled,
  with the key its menu shows.
- **The whole window drew again.** The menu bar's state (shuffle's checkmark, repeat, whether Back
  is enabled) is mirrored on the window's command palette manager, and the window's root view
  observed the scene that passes those changes on. So each change ran the root view's body and,
  under it, the whole browser's, in the frame that showed the change: 20 ms instead of seek's 5.
  The root view now keeps the scene without observing it.

Shuffle and repeat are off the `known` list. Shuffle stayed at or under 40 ms checked in all ten
runs, and repeat in the five on the final code (it reached 43 ms once in the five before the player
bar change). ⌘[ is at 35-38 ms median, but its checked time still reached 42-48 ms in some runs:
what's left is the page change itself (the browser's body runs again and draws the sidebar and the
page a second time), the same work as ⌘F and a sidebar click. It stays listed, at 47 ms, with #675.

Again on top of #675's page-change work above (2026-11-26, five runs in a row, load 3-4, median /
checked): shuffle 30-31 / 30-33 ms, repeat 30-31 / 31-34, seek 28-29 / 29-45, ⌘[ 31-40 / 38-45.
Shuffle and repeat stayed under 40 checked in all five; ⌘[ only in two, so it stays listed with #675.
On main of 2026-12-01 (with #674's lyrics work), five more runs in a row under load 10-33: shuffle
27 / 27-37 ms, repeat 28-31 / 29-39, seek 25-27 / 26-43, ⌘[ 31-32 / 43-49.

Seek stays listed with #730. Its median is 24-29 ms and this work didn't change its path (it runs
from the key monitor already), but its checked time still reaches 45 ms now and then, also in one
of these five, at load 3, so it isn't under the list's 40 ms yet.

Clicks in the player bar after #678 and #726 (2026-12-02, Release builds of 0.8.116 with and
without #798's volume model taking turns, five rounds of 8 tries each, on a Mac mini under load
5-110): the scrubber is at 29 ms median (3 of 40 tries over 40 ms) and the volume at 39 ms (14 of
40 over 40 ms). The artist link stays at 52-57 ms: a cached artist's page is built in full in the
click's frame.

- The volume has its own model (`PlaybackVolumeModel`, like the position's since #409), which only
  the slider reads (#798). Before, every new value, each step of a drag too, re-rendered the whole
  bar and every view that watches the player. The click itself didn't get measurably faster (38.4
  ms median against 39.3).
- Seeking in the release's own turn (`Task.immediate`) instead of the next one was tried and made
  the scrubber slower in every round (31 ms median against 29, 9 tries over 40 ms against 3): the
  seek already shows in the click's first frame. Opening the artist in the click's own turn made
  that click slower too (98 ms), since the page then also finished loading before the first frame.

Next song and the sidebar at the probe's full 1320×860 window (2026-12-02, Release 0.8.134, three
runs of 8 tries each, load 5-8, median / checked): ⇧⌘→ 46-48 / 50-51 ms, ⌘S 40-51 / 51-54. Both
were measured under 50 on a smaller window before #801 sized it. They're listed again:

- ⇧⌘→ pays for the lyrics built ahead and kept in the window while closed (#674): with them off its
  median drops to 33-36 ms, though single tries still reach 48-50. That's the same cost as ⇧⌘←,
  so #704 tracks both. Taking the closed lyrics out of the window during skips (#894) brought both
  medians to 31-38 ms and ⇧⌘← out of `known`; ⇧⌘→ keeps a late try now and then and stays.
- ⌘S isn't the lyrics: with them off it stays at 42-44 ms median. A Time Profiler trace of 80
  presses shows one layout pass of 22-27 ms in the frame that shows the sidebar, almost all of it
  SwiftUI updating the window's view graph at the new width. Wax's own view bodies in that pass
  take about 3 ms (the browser's 0.7 ms, the Home cards and rows under 1 ms), and the sidebar list
  reconfiguring its rows another 2.5 ms. So there's no single piece to cut; #873 tracks it.

## The sound (Apple Music)

Pause, resume and skipping should change what you hear within 50 ms too (#679). The interaction
probe above sees only the screen, and the sample library plays nothing, so the sound has its own
tool:

```sh
scripts/sound-latency.sh               # Wax is running and playing an Apple Music playlist
scripts/sound-latency.sh --rounds 12 --only next,previous
```

It presses Space (pause, then resume), ⇧⌘→ and ⇧⌘← in the running Wax, 6 rounds by default, and
listens to the Mac's audio output through a Core Audio process tap. It times each press to the
first silent output cycle (pause), the first sound again (resume), and for a skip the first sound
after the old song went quiet. The tap hears the output before volume and mute, so the Mac can stay
muted. The first run asks for System Audio Recording permission for the terminal that runs it. The
tool is a script for your Mac only: the app itself never listens to audio
(`scripts/eq-mic-permission-audit.sh`). A song that begins with silence adds that silence to a
skip's time, so look at the fastest time next to the median.

### Measured

Release builds, Mac mini M4, built-in speakers, macOS 27, 8 rounds through Wax, Liked Songs
playing. Median, fastest and slowest, in ms:

| Press | Before (0.8.68) | After (this change) | MusicKit alone |
|---|---|---|---|
| Space, pause | 75 (72-108) | 74 (71-89) | 51-74 |
| Space, resume | 245 (243-248) | 249 (245-255) | 232-256 |
| ⇧⌘→, next | 204 (192-213) | 212 (199-217) | 206-223 |
| ⇧⌘←, previous | 445 (416-477) | 440 (410-465) | 455-545 |

"MusicKit alone" sends `ApplicationMusicPlayer`'s own commands from a test, with no Wax in
between. Wax sends a skip to the player in the same millisecond as the press, and a Space press
15-20 ms after it (the log's `sound` lines give both times), so nearly all of it is Apple's player:

- MusicKit doesn't play the sound in Wax's process. It hands it to a macOS service
  (`RemotePlayerService`), and the times above are that service's, whatever the app does. Keeping
  the speakers running with silence, pausing through the playback rate instead of `pause()`, and
  jumping to the next queue entry directly instead of skipping changed none of them.
- MusicKit has no way to load a song's audio ahead. Its queue already holds the songs around the
  current one, and next was as slow 25 s into a song as right after it started.
- Previous is slower than next with the same songs, also with MusicKit alone.

So 50 ms can't be reached for resume and skips with Apple Music. What Wax does instead:

- **It shows the press at once.** Play/pause flips as you press (see `playback.toggle.key` above).
  A song, album or playlist that is started and still being looked up (the first play of Liked
  Songs took 1.45 s to sound) turns Play into a small spinner at once, until the song plays or the
  play fails. The log's `bar updated to starting` line measured it 16 ms after the press.
- **The playback log says how long the player took.** After each pause, resume, skip and new
  queue, a `sound` line says when the player's position stopped or started moving, after the
  command and after the press, for example
  `sound skipToNext: playing 95.0 ms after the command, 98.0 ms after the press`. That position is
  what the app can see; the sound follows it by about another 30-200 ms (the table's times minus
  the log's). A start that never comes is logged after 10 s.

## CI times of the newer steps

Seek, shuffle, repeat and ⌘[ have shown on CI's runner since #677; their CI times are the slower
median of two runs each (seek 27 and 41 ms, ⌘[ 59 and 79), as one run is a thin base for a 2x
check. Next and previous (shown since #687), the interactions #680 and #801 added and
`settings.shortcut` (#800) and the lyrics' hold steps got theirs the same way (#802): the slower
median of the two main runs on the morning of 2026-12-03 (06:41 and 06:58 UTC) with half again
on top, in ms. ⌥⌘P and ⌥⌘E 0.35 s after a click selected a song (#1002) got theirs the same way
from the two main runs of 2026-12-08 that started at 08:08 and 08:31 UTC (the last two rows):

| Step | Medians | `ci` |
|---|---|---|
| `playback.next` | 45, 36 | 68 |
| `playback.previous` | 34, 39 | 58 |
| `menu.playlist` | 21, 21 | 32 |
| `menu.album` | 20, 21 | 32 |
| `player.scrub` | 57, 88 | 133 |
| `player.volume` | 41, 44 | 66 |
| `page.artistFromSong` | 78, 102 | 153 |
| `queue.playNow` | 42, 54 | 81 |
| `switcher.open` | 29, 32 | 48 |
| `palette.pick` | 64, 112 | 168 |
| `palette.pin` | 25, 32 | 47 |
| `settings.colorScheme` | 259, 296 | 443 |
| `settings.language` | 296, 304 | 457 |
| `settings.shortcut` | 25, 25 | 38 |
| `lyrics.holdLine` | 47, 53 | 79 |
| `lyrics.holdRelease` | 49, 41 | 73 |
| `popOut.holdLine` | 43, 48 | 72 |
| `popOut.holdRelease` | 46, 33 | 69 |
| `popOut.strip.holdLine` | 35, 33 | 53 |
| `popOut.strip.holdRelease` | 42, 37 | 62 |
| `menu.pinAfterClick` | 56, 44 | 84 |
| `menu.enqueueAfterClick` | 21, 22 | 33 |

None of the 18 green runs of the latency job between the 2026-12-03 runs and the evening before
would have failed against their times. `player.scrub` missed one of its 8 tries in every run
there: the first, pressed where the pointer had never been. The probe now moves the pointer onto
the scrubber before each click, as a real pointer does (#936).

## What isn't measured yet

- **Apple Music's screens.** The probe runs on screenshot mode's Spotify stand-in, because CI has
  no Apple Music account; only `service.switch` and `queue.remove` use its Apple Music stand-in
  (#805), a small sample library in memory. The views are the same for both services; the data
  behind them isn't.
- **What the probe can't press** (#800) is in the next section, with how each is checked instead.

To add an interaction, add a `Step` to `InteractionLatencyProbe.steps` with what to press and how
to tell it showed.

## What the probe can't press

These interactions aren't timed by `scripts/latency-test.sh`. Each says why, and what checks it
instead.

- **Dragging a song** to the sidebar to pin it, within a playlist to reorder it, or within Up next
  in Apple Music's queue (#1059). A drag is run
  by the window server with the real pointer: events the app posts to itself can't start one, and
  the probe won't move the real pointer on a Mac someone is using (or on GitHub's runner, where a
  run could move it too). What the drop does is checked instead. A reorder shows the new order
  before the service is asked
  (`PlaylistTrackReorderTests.testADroppedTrackShowsAtItsNewSpotAtOnceAndTheServiceGetsTheOrder`
  holds the service's answer back and checks the rows already moved), and so does a drop in Up
  next (`QueueMoveTests.testDraggingASongToTheTopPlaysItNext` checks the row's new place right
  after the drop, before the player moved the song). A drop on the sidebar pins
  with the same `PinnedItemsStore.pin` that ⌘↩ in the palette uses, which `palette.pin` times
  (#797).
- **A media key, Control Center or AirPods on Spotify.** macOS hands these to Spotify's player in
  its page, not to the app, and screenshot mode has no Spotify account behind it. So
  `playback.toggle.mediaKey` starts where the page has the pause: the stand-in player pauses
  itself and reports it the way Spotify's does, and the time runs until the bar shows it. How long
  Spotify's own player takes from the key to that report isn't measured. The playback log has it
  on a real account: `player state playing -> paused` when the report comes in, then
  `bar updated to paused … after the player reported it` (#651).
- **Double-clicking a song in the queue.** A double-click the app posts to itself doesn't start
  the song (SwiftUI's double-click on a row seems to need the real mouse). The double-click runs
  the same action as Play Now in the row's menu, so `queue.playNow` times it, without the moment
  macOS takes to tell a double-click from a single one.

Changing a shortcut in Settings is timed (`settings.shortcut`): the probe clicks Refresh's field on
the Keyboard page (untimed), presses ⌃⌥⇧J, waits for the field to show it, and puts ⌘R back after
each try. The run's settings file is screenshot mode's own, never the one Wax uses.
