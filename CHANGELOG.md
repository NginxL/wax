# Changelog

Wax was called Spotiglass until November 2026. Entries from before the rename use the old name.

## [0.8.260] - 2026-12-15

### Fixed

- When you check for updates and nothing is new, the "You're up to date" alert stays open until you press OK. The app's log wrongly reported a frozen app for that whole time, with a stack trace that was only the alert waiting for a click. An open update alert no longer counts as a freeze in the log, and a real freeze still gets logged. ([#1190](https://github.com/isaaclins/wax/issues/1190), [#1199](https://github.com/isaaclins/wax/pull/1199))
- When saving a copy of the log failed, the error alert held up the rest of the app until you pressed OK. The error alert from saving a log copy no longer holds up the rest of the app while it is open. ([#1190](https://github.com/isaaclins/wax/issues/1190), [#1199](https://github.com/isaaclins/wax/pull/1199))

## [0.8.259] - 2026-12-15

### Fixed

- With only Apple Music added, Wax still asked Spotify for the player and device list every time it came to the front. Each request failed with a missing permission error, and Spotify's player was left showing 'Playback command failed, reconnect' even though Spotify was never set up. Wax skips Spotify completely unless Spotify is added and signed in, so there are no errors and no false reconnect message. ([#1189](https://github.com/isaaclins/wax/issues/1189), [#1197](https://github.com/isaaclins/wax/pull/1197))

## [0.8.258] - 2026-12-15

### Fixed

- Wax could freeze for up to a second at launch before its window appeared. The first menu text lookup searched every loaded framework on the main thread. The menu text lookup now only checks the app's own language files, so it takes a few milliseconds. ([#1188](https://github.com/isaaclins/wax/issues/1188), [#1196](https://github.com/isaaclins/wax/pull/1196))

### Improved

- Spotify's hidden player started loading at launch, before the first window appeared, which added to the startup delay. The hidden Spotify player now starts when the main window first shows the player. ([#1188](https://github.com/isaaclins/wax/issues/1188), [#1196](https://github.com/isaaclins/wax/pull/1196))

## [0.8.257] - 2026-12-15

### Fixed

- The Search, Home and Liked Songs tiles were a little bigger and rounder than the playlist covers below them, so the sidebar column did not line up. Pinned artists were circles. Every sidebar tile, covers and pinned artists included, is now the same size and the same squircle shape. ([#1047](https://github.com/isaaclins/wax/issues/1047), [#1185](https://github.com/isaaclins/wax/pull/1185))

### Improved

- Search had a grey tile while Home and Liked Songs were blue, and Liked Songs switched between a filled and an outlined heart depending on whether it was selected. Search, Home and Liked Songs share one blue tile with the same white symbol, at the same size and weight. ([#1047](https://github.com/isaaclins/wax/issues/1047), [#1185](https://github.com/isaaclins/wax/pull/1185))

### Behind the scenes

- The sidebar test only checked tile frames and solid pixels, so it passed even though the drawn tiles still differed. A test now compares every pixel each sidebar tile draws against one shared shape, and it fails on the old code. ([#1047](https://github.com/isaaclins/wax/issues/1047), [#1185](https://github.com/isaaclins/wax/pull/1185))
- Nobody had written down who chooses Apple Music's streaming quality, or what had been checked about songs failing to decode on their first play after launch. The notes now say who picks the stream quality and what was verified about the first-play failures, and the cause is still open. ([#1186](https://github.com/isaaclins/wax/issues/1186), [#1193](https://github.com/isaaclins/wax/pull/1193))

## [0.8.256] - 2026-12-15

### Fixed

- When Apple Music failed to play songs one after another, Wax kept jumping down the playlist on its own, skipping five songs in about three seconds in one 27-song playlist. Nothing on screen said a song couldn't be played. Wax stops at the first song that won't play, keeps that song in the player bar with a "Couldn't play" message, and leaves the rest of the playlist in Up Next. ([#1187](https://github.com/isaaclins/wax/issues/1187), [#1192](https://github.com/isaaclins/wax/pull/1192))

## [0.8.255] - 2026-12-11

### Fixed

- In Apple Music mode, a playlist's description could stay blank after signing out of Apple Music or switching Apple Accounts, because the first open used the old account's ID and got nothing back. When a playlist was deleted and made again, the description could also stay blank for up to 12 hours. The description shows on the first open after a sign-out or account switch, and it recovers when a playlist's remembered ID is out of date. ([#1181](https://github.com/isaaclins/wax/issues/1181), [#1182](https://github.com/isaaclins/wax/pull/1182))

## [0.8.254] - 2026-12-11

### Fixed

- When a saved album's catalog copy could not be read, for example while offline, the album page dropped the editorial notes it had already shown. The album page keeps its notes when the catalog copy cannot be read, whether the album was opened from the library or from Home. ([#1183](https://github.com/isaaclins/wax/issues/1183), [#1184](https://github.com/isaaclins/wax/pull/1184))
- An open Spotify playlist kept showing its old description after the description was edited or deleted in Spotify, until the playlist was opened again. A refresh of the playlist list updates the description on the open playlist page. ([#1183](https://github.com/isaaclins/wax/issues/1183), [#1184](https://github.com/isaaclins/wax/pull/1184))

### Improved

- Opening an Apple Music playlist whose name is shared by another playlist re-read the whole playlist list every time, and still showed no description. A failed name match is remembered for an hour, so opening the playlist no longer re-reads the whole list each time. A rename is checked again straight away. ([#1183](https://github.com/isaaclins/wax/issues/1183), [#1184](https://github.com/isaaclins/wax/pull/1184))

## [0.8.253] - 2026-12-11

### New

- Playlist and album pages showed only the cover, the name, the track count and the buttons. Descriptions were never shown, in Apple Music or Spotify mode. A playlist's description now sits under its name, with long text cut to two lines and a More button to read the rest. Album pages can show their notes the same way. ([#1178](https://github.com/isaaclins/wax/issues/1178), [#1180](https://github.com/isaaclins/wax/pull/1180))

## [0.8.252] - 2026-12-11

### Fixed

- In a playlist of about 1,000 songs, deleting a song took 60 to 85 ms before the list showed it closing up. The song disappears and the rows close up in about 25 ms, so the change shows right away. ([#1127](https://github.com/isaaclins/wax/issues/1127), [#1177](https://github.com/isaaclins/wax/pull/1177))
- In a playlist of about 1,000 songs, dropping a dragged song in a new place took about 73 ms to show. The drop shows in about 20 ms. ([#1127](https://github.com/isaaclins/wax/issues/1127), [#1177](https://github.com/isaaclins/wax/pull/1177))

## [0.8.251] - 2026-12-11

### Fixed

- Dropping songs onto a big Spotify playlist a second time in a row read the whole playlist again, about 2,000 songs or 40 requests for each drop, so the question about duplicates took a long time to appear. A second drop on the same Spotify playlist asks once for a small status check and skips the full read, unless the playlist was changed somewhere else in between. ([#1175](https://github.com/isaaclins/wax/issues/1175), [#1176](https://github.com/isaaclins/wax/pull/1176))

## [0.8.250] - 2026-12-11

### Fixed

- Dropping a song on a playlist that already had it added a second copy with no warning. Nightcall ended up in Gym three times, and the note only said "Added 1 track to Gym.". Adding songs a playlist already has asks once whether to add them anyway or skip them, and the note counts the repeats. ([#1137](https://github.com/isaaclins/wax/issues/1137), [#1169](https://github.com/isaaclins/wax/pull/1169))

## [0.8.249] - 2026-12-11

### Fixed

- If Music quit partway through a drag-and-drop reorder of an Apple Music playlist, Wax said Music wasn't available and put the old order back, even though some songs had already moved. Delete, drop and Move stayed open on a list that might no longer match Music. Wax now says Music stopped partway through, so some songs may have moved, and holds back further edits to that playlist until it has read the real order. ([#1168](https://github.com/isaaclins/wax/issues/1168), [#1174](https://github.com/isaaclins/wax/pull/1174))
- A playlist read that started before a drag-and-drop reorder could finish afterwards and lift the hold, so edits could go through again on a list that was out of date. A read that started before such a failed reorder no longer lifts the hold, so the playlist waits for a read taken after the reorder. ([#1168](https://github.com/isaaclins/wax/issues/1168), [#1174](https://github.com/isaaclins/wax/pull/1174))

## [0.8.248] - 2026-12-11

### Fixed

- When a move or add to a playlist stopped part way, Wax selected the songs that hadn't been added yet so the same menu item could finish the job. If the source playlist had been reordered in the meantime, that selection kept songs that had already been added, so a second Move added them again. When the leftover songs can't be matched any more, the selection is cleared, so retrying can't add a song twice. ([#1157](https://github.com/isaaclins/wax/issues/1157), [#1173](https://github.com/isaaclins/wax/pull/1173))

### Behind the scenes

- Nothing tested a removal of the first of two identical songs in a row after the playlist had changed somewhere else, so a removal could take out the wrong copy without a test failing. Tests now replay that case and check that nothing is sent to Spotify and the playlist is read again. ([#1140](https://github.com/isaaclins/wax/issues/1140), [#1172](https://github.com/isaaclins/wax/pull/1172))

## [0.8.247] - 2026-12-11

### Fixed

- Opening the lyrics again could show them where they had been scrolled before closing, not on the line that is playing. This happened only now and then. Reopening the lyrics always goes back to the current line, even when the list kept an old scroll position. ([#1160](https://github.com/isaaclins/wax/issues/1160), [#1171](https://github.com/isaaclins/wax/pull/1171))

## [0.8.246] - 2026-12-11

### Fixed

- In Apple Music mode, a saved song credited to several artists, such as "Bad Bunny & Daddy Yankee", showed only one Go to Artist in its right-click menu, and that item always opened the first artist. Go to Artist lists every artist credited on the song, and picking one opens that artist's page. ([#1165](https://github.com/isaaclins/wax/issues/1165), [#1167](https://github.com/isaaclins/wax/pull/1167))

### Behind the scenes

- The queue's song menu kept its own copy of the artist list, separate from the path the other song menus use. The artist list was also built without a stop point. The queue now uses the same artist path as Liked Songs, playlists, Home, search and artist pages, and building the list stops at 30 entries. ([#1165](https://github.com/isaaclins/wax/issues/1165), [#1167](https://github.com/isaaclins/wax/pull/1167))

## [0.8.245] - 2026-12-11

### Fixed

- In a long list, a saved Apple Music song that was still on screen could only show its whole credit in the Go to Artist menu, such as "Bad Bunny & RaiNao", instead of each artist. Wax kept asking for the song again and never found its artists. The Go to Artist menu lists each artist of a song that is still on screen, even in a very long list. ([#1116](https://github.com/isaaclins/wax/issues/1116), [#1161](https://github.com/isaaclins/wax/pull/1161))

## [0.8.244] - 2026-12-11

### Fixed

- Counts of 1,000 or more appeared without a thousands separator, such as 2000 tracks under a 2,000-song playlist and (it has 2000) in Add to Queue. Counts of a thousand or more are grouped the way the app language writes them, so 2,000 in English and 2.000 in German. ([#1124](https://github.com/isaaclins/wax/issues/1124), [#1162](https://github.com/isaaclins/wax/pull/1162))

## [0.8.243] - 2026-12-11

### Fixed

- Dropping an album, artist, playlist or song in the small gap between two Library rows, such as just below Home, did nothing. Nothing got pinned and nothing showed why. Dropping into a gap pins the item in that exact spot, and a line shows where it will land while you hover. ([#1147](https://github.com/isaaclins/wax/issues/1147), [#1158](https://github.com/isaaclins/wax/pull/1158))

### Behind the scenes

- One Library-edit test could crash the test run at random, because its fake server wrote its records from several tasks at the same time without a lock. The fake server's records are guarded by a lock, and the test passes reliably under load. ([#1122](https://github.com/isaaclins/wax/issues/1122), [#1125](https://github.com/isaaclins/wax/pull/1125))
- A lyrics pop-out drag test could fail on CI now and then, because its mouse events sat in a queue and sometimes never reached the window. The events go straight to the app and the test window stays off screen, so the drag test runs reliably. ([#1151](https://github.com/isaaclins/wax/issues/1151), [#1153](https://github.com/isaaclins/wax/pull/1153))

## [0.8.242] - 2026-12-11

### Fixed

- After signing out or switching services, song lookups for Go to Artist and Go to Album that were still waiting their turn kept running. They asked the library and catalog on behalf of the account that had just left. A sign-out or service switch now stops those waiting lookups, and nothing more is asked for. ([#1098](https://github.com/isaaclins/wax/issues/1098), [#1159](https://github.com/isaaclins/wax/pull/1159))

## [0.8.241] - 2026-12-11

### Fixed

- Removing one copy of a song that is in a Spotify playlist twice could take out every copy, and Move to playlist could do the same. Spotify seems to ignore which row you picked. Remove and Move are greyed out when they would take out another copy, Delete says why, and selecting every copy still removes them all. ([#1139](https://github.com/isaaclins/wax/issues/1139), [#1154](https://github.com/isaaclins/wax/pull/1154))

### Behind the scenes

- The screenshot-mode stand-in for Spotify removed only one copy of a song, unlike Spotify, so screenshots could not show the real behavior. The stand-in now removes every copy of a song, as Spotify does, and tests cover the new rule. ([#1139](https://github.com/isaaclins/wax/issues/1139), [#1154](https://github.com/isaaclins/wax/pull/1154))
- The equalizer tests shared one target file in /tmp, so two test runs on the same Mac could overwrite or delete each other's file and fail with nil. They could also delete the target of a running Wax with the equalizer on. Each test uses its own target file and waits for an explicit signal instead of relying on the order of tasks, so runs no longer interfere. ([#1149](https://github.com/isaaclins/wax/issues/1149), [#1152](https://github.com/isaaclins/wax/pull/1152))

## [0.8.240] - 2026-12-10

### Fixed

- After dragging songs onto a sidebar playlist, the next drag in the track list often did nothing, and the press after it finished that old drag. Songs then moved on their own, like Nightcall jumping from 2nd to 7th place in Night Drive, and plain clicks selected a whole range of rows. Each drag ends when you let go, and the next press is a new click, so the playlist under the pointer lights up and every selected song is added. ([#1134](https://github.com/isaaclins/wax/issues/1134), [#1145](https://github.com/isaaclins/wax/pull/1145))

### Behind the scenes

- No test covered several real drags in a row, so a drag that stayed alive after a drop went unnoticed. A new screenshot script runs real pointer drags one after another and checks where each song ends up. ([#1134](https://github.com/isaaclins/wax/issues/1134), [#1145](https://github.com/isaaclins/wax/pull/1145))

## [0.8.239] - 2026-12-10

### Fixed

- On Home, the album cards in Recently played and the playlist tiles at the top could not be dragged anywhere, so you could not pin them to Library from there. Album cards and playlist tiles on Home can be dragged to Library, and they pin the same way as other sources. ([#1136](https://github.com/isaaclins/wax/issues/1136), [#1146](https://github.com/isaaclins/wax/pull/1146))

### New

- Artist, album and playlist cards in search results could not be dragged into the sidebar. Artist, album and playlist cards in search results can be dragged to Library to pin them. ([#1136](https://github.com/isaaclins/wax/issues/1136), [#1146](https://github.com/isaaclins/wax/pull/1146))
- Dragging an album onto one of your playlists did nothing, so its songs could not be added that way. Dropping an album on a playlist you can edit adds all of its songs in order, including songs past the first page of the album. ([#1136](https://github.com/isaaclins/wax/issues/1136), [#1146](https://github.com/isaaclins/wax/pull/1146))

### Improved

- Pressing a Recently played or search card shrank the whole card, including its artist links. Only the cover and title shrink when you press a Recently played or search card. ([#1136](https://github.com/isaaclins/wax/issues/1136), [#1146](https://github.com/isaaclins/wax/pull/1146))

### Behind the scenes

- The pinning guide listed album cards on artist pages as a drag source without listing only the sources that really work, and the Home press effect read a drag gesture that blocked drags from starting. The pinning guide lists only the drag sources that work, and the press effect comes from one shared button style. ([#1136](https://github.com/isaaclins/wax/issues/1136), [#1146](https://github.com/isaaclins/wax/pull/1146))

## [0.8.238] - 2026-12-10

### Fixed

- Moving songs out of an open playlist could fail halfway, or remove the wrong copy of a duplicated song, after a collaborator changed the playlist. The removal used a newer version of the playlist than the rows on screen. The removal now uses the version of the playlist you are looking at, so the move finishes on the right songs. ([#1123](https://github.com/isaaclins/wax/issues/1123), [#1128](https://github.com/isaaclins/wax/pull/1128))
- Dropping or removing a song while a move was still taking songs out of the same playlist could remove the wrong song, such as Four instead of Three. Dropping, removing or moving songs out of that playlist waits until the first move has finished. ([#1123](https://github.com/isaaclins/wax/issues/1123), [#1128](https://github.com/isaaclins/wax/pull/1128))

## [0.8.237] - 2026-12-10

### Fixed

- Add to Queue on a long playlist only looked at its first 150 songs. When most of those were local files or songs no longer on Spotify, fewer than 100 were queued, and the message said "Added the first 60 songs" even though the playlist had playable songs further down. Add to Queue keeps reading the playlist until it has 100 songs that can play or reaches the end, and the message reports the real count. ([#1097](https://github.com/isaaclins/wax/issues/1097), [#1130](https://github.com/isaaclins/wax/pull/1130))

## [0.8.236] - 2026-12-10

### Fixed

- When you removed songs from a playlist, they stayed on screen, still selected, until Apple Music or Spotify had answered and the playlist had reloaded. On a long playlist that could take seconds, and nothing showed that the removal had been taken. Removed songs leave the list right away. If the service refuses, they come back where they were, with the same one-line message as before. ([#1121](https://github.com/isaaclins/wax/issues/1121), [#1129](https://github.com/isaaclins/wax/pull/1129))

## [0.8.235] - 2026-12-10

### New

- The pop-out lyrics window could only change between its three sizes (slim, medium, lyrics) with a two-finger swipe. Dragging its edges or corners did nothing, and a mouse couldn't resize it at all. Dragging any edge or corner of the pop-out lyrics window now resizes it, with a mouse or a trackpad, and it can also get wider or narrower. ([#1131](https://github.com/isaaclins/wax/issues/1131), [#1144](https://github.com/isaaclins/wax/pull/1144))

### Behind the scenes

- The Static audits check sometimes failed before any audit ran, because the CI runner's apt could not find ripgrep. A rerun usually passed. The check falls back to a pinned, checksum-verified ripgrep release when apt can't find it, and it reports which source it used. ([#1142](https://github.com/isaaclins/wax/issues/1142), [#1143](https://github.com/isaaclins/wax/pull/1143))

## [0.8.234] - 2026-12-10

### Fixed

- In Spotify mode, songs could not be removed from your own playlists. The song menu had no Remove from this playlist, and Delete did nothing. Spotify playlists you own or collaborate on now have Remove from this playlist, and Delete removes the selected songs as it does in Apple Music. ([#1091](https://github.com/isaaclins/wax/issues/1091), [#1138](https://github.com/isaaclins/wax/issues/1138), [#1119](https://github.com/isaaclins/wax/pull/1119))

## [0.8.233] - 2026-12-10

### Fixed

- Sometimes, if you pressed ⎋ and then ⌘K right after the app was busy for a moment, the command palette opened but your typing went into the page behind it. You had to click into the palette to use it. The palette's search field takes the keyboard every time it opens, including right after ⎋ on a busy app. ([#1102](https://github.com/isaaclins/wax/issues/1102), [#949](https://github.com/isaaclins/wax/issues/949), [#1110](https://github.com/isaaclins/wax/pull/1110))

## [0.8.232] - 2026-12-10

### New

- Song rows in Liked Songs, playlists, Search and artist pages showed only the title, artist and length, even in a wide window, so you couldn't tell which album a song was from. Song rows now show each song's album in a column of its own when the window is wide enough, and clicking the album name opens that album. ([#1065](https://github.com/isaaclins/wax/issues/1065), [#1086](https://github.com/isaaclins/wax/pull/1086))

## [0.8.231] - 2026-12-10

### Fixed

- In Apple Music's Liked Songs, pressing ⌘⌫ with songs selected did nothing, so removing songs meant answering the confirmation every time. Plain Delete was the only key that worked. ⌘⌫ now removes the selected songs straight away in Liked Songs, as in the Music app, and in your own playlists it works like Delete. ([#1092](https://github.com/isaaclins/wax/issues/1092), [#1118](https://github.com/isaaclins/wax/pull/1118))

## [0.8.230] - 2026-12-10

### Fixed

- Add to Queue on a long playlist that isn't in your library reported the wrong size. For a 2,000-song playlist from Search, it said the playlist had 150 songs, because only the first pages were read and the count fell back to those. The message uses the playlist's real size when Wax knows it, and leaves the number out when it doesn't know it. ([#1095](https://github.com/isaaclins/wax/issues/1095), [#1120](https://github.com/isaaclins/wax/pull/1120))

## [0.8.229] - 2026-12-10

### Improved

- Every song row in a playlist, album, search or Home list redrew whenever the browser redrew for something unrelated, such as a change in the player. The rows did that extra work even though nothing on them had changed. Song rows stay still when the browser redraws for another reason, so lists do less work while music plays. ([#1094](https://github.com/isaaclins/wax/issues/1094), [#1117](https://github.com/isaaclins/wax/pull/1117))

## [0.8.228] - 2026-12-10

### Fixed

- On Spotify, a playlist's song count in the sidebar and in the playlist header stayed at the old number after you added songs or dropped a song onto it, until the playlist reloaded. Apple Music already updated right away. On Spotify the count now updates right away too, the same as on Apple Music. ([#1082](https://github.com/isaaclins/wax/issues/1082), [#1111](https://github.com/isaaclins/wax/pull/1111))

## [0.8.227] - 2026-12-10

### Fixed

- Liking and unliking songs in Spotify mode, and the hearts' saved state, used Spotify endpoints that Spotify removed in February 2026. On a new install, liking a song would fail. Likes, unlikes and the hearts' saved state now use Spotify's current library endpoints, in batches of 40 songs. ([#1112](https://github.com/isaaclins/wax/issues/1112), [#1113](https://github.com/isaaclins/wax/pull/1113))

### Behind the scenes

- The screenshot-mode fake Spotify still answered the removed endpoints, so a slip back to them could not show up there. The fake Spotify answers only the new library endpoints and returns 404 for the removed ones, and the tests check the exact requests. ([#1112](https://github.com/isaaclins/wax/issues/1112), [#1113](https://github.com/isaaclins/wax/pull/1113))
- The Apple Music docs listed playlist reordering as missing, although it had shipped, and listed artist pages as missing as well. The docs describe playlist reordering and full artist pages as working, and the remaining missing items were checked against the code. ([#1070](https://github.com/isaaclins/wax/issues/1070), [#1108](https://github.com/isaaclins/wax/pull/1108))

## [0.8.226] - 2026-12-10

### New

- There was no way to save the playing song to Liked Songs from the Playback menu or the keyboard. The heart in the player bar was the only way. The Playback menu, the command palette and the ⌥⇧B shortcut now like or unlike the playing song, doing exactly what the heart does. ([#1064](https://github.com/isaaclins/wax/issues/1064), [#1106](https://github.com/isaaclins/wax/pull/1106))

## [0.8.225] - 2026-12-10

### Fixed

- Opening an Apple Music playlist sent two small requests for every visible row at once, so a page of 20 to 30 songs caused a burst of 40 to 60 requests. The artist links for a whole page of playlist rows are read in one batch. ([#1084](https://github.com/isaaclins/wax/issues/1084), [#1114](https://github.com/isaaclins/wax/pull/1114))
- When an artist link lookup failed, for example while offline, the song was looked up again on every hover for the rest of the session. A failed lookup is retried after a wait that doubles with each failure, up to 10 minutes. ([#1084](https://github.com/isaaclins/wax/issues/1084), [#1114](https://github.com/isaaclins/wax/pull/1114))

## [0.8.224] - 2026-12-10

### New

- No menu for songs, albums, playlists or artists in Wax had a way to copy a link, so sharing one meant finding it again in the Music or Spotify app. Right-click a song, album, playlist or artist and choose Copy Link to get its public Apple Music or Spotify link, and items with no public link are greyed out with the reason. ([#1067](https://github.com/isaaclins/wax/issues/1067), [#1107](https://github.com/isaaclins/wax/pull/1107))

## [0.8.223] - 2026-12-10

### Improved

- Picking another sort order in a playlist's sort menu took about 55 ms before the songs showed the new order on a 1,000-song playlist. Most of that time went to working out the new order. The new order is worked out in a few milliseconds instead of about 10, so the list updates a little sooner. ([#1077](https://github.com/isaaclins/wax/issues/1077), [#1105](https://github.com/isaaclins/wax/pull/1105))

## [0.8.222] - 2026-12-10

### Fixed

- Pressing Delete with songs selected in one of my own playlists did nothing. Removing them only worked through right-click, Remove. The same happened in Apple Music and Spotify mode. Pressing ⌫ with songs selected in your playlists or Liked Songs removes them the same way right-click Remove does, including the question Apple Music asks before taking songs out of your library. ([#1066](https://github.com/isaaclins/wax/issues/1066), [#1088](https://github.com/isaaclins/wax/pull/1088))

## [0.8.221] - 2026-12-10

### Fixed

- In Apple Music mode, the artist under a song was plain text and could not be clicked, so there was no way to get from a song to its artist. Spotify mode already had links. The artist under a song is a link that opens their page in Liked Songs, playlists, album pages, Search and Home. ([#1060](https://github.com/isaaclins/wax/issues/1060), [#1080](https://github.com/isaaclins/wax/pull/1080))
- Songs in Apple Music playlists came back with no artist at all, so there was nothing to click. Songs in playlists take their artists from the catalog, so their artist names are clickable and open the artist page. ([#1060](https://github.com/isaaclins/wax/issues/1060), [#1080](https://github.com/isaaclins/wax/pull/1080))

### New

- There was no way to reach the other artists on a song credited to several of them, and Apple Music often lists a collaboration under its first artist alone. Each artist in a song's credit gets its own link, and a name with no artist page stays plain text. ([#1060](https://github.com/isaaclins/wax/issues/1060), [#1080](https://github.com/isaaclins/wax/pull/1080))

## [0.8.220] - 2026-12-10

### New

- In Spotify mode the Playback menu had no Volume Up or Volume Down, and there was no keyboard shortcut for volume. The only way to turn Wax down was the player bar's slider. Volume Up (⌘↑) and Volume Down (⌘↓) are in the Playback menu in Spotify mode. Each press moves the volume by 5%, the slider follows, and holding the key repeats. Text fields still use ⌘↑ and ⌘↓ to move the cursor. ([#1063](https://github.com/isaaclins/wax/issues/1063), [#1103](https://github.com/isaaclins/wax/pull/1103))

### Behind the scenes

- The lyrics latency check failed on CI in 3 of 8 tries, because the player bar still showed a skipped-to song's preview and the check started on the wrong song. That failed the latency job on main and blocked merges. After each skip, the check puts the player bar back on the song that is really playing, and a failed try now says which song the bar shows. ([#1093](https://github.com/isaaclins/wax/issues/1093), [#1099](https://github.com/isaaclins/wax/pull/1099))

## [0.8.219] - 2026-12-10

### Fixed

- Dragging a song from a playlist's track list onto the sidebar did not pin it to the Library. The song followed the pointer, but letting go over the sidebar did nothing. Dropping a song from a track list on the sidebar pins it to the Library. ([#1081](https://github.com/isaaclins/wax/issues/1081), [#1100](https://github.com/isaaclins/wax/pull/1100))
- Dragging an album, artist or playlist onto the sidebar slid back without pinning anything. Albums, artists and playlists dropped on the sidebar now pin to the Library, and the row under the pointer lights up while you hold them over it. ([#1081](https://github.com/isaaclins/wax/issues/1081), [#1100](https://github.com/isaaclins/wax/pull/1100))

## [0.8.218] - 2026-12-10

### Fixed

- In Apple Music, Go to Artist never showed for songs saved in your library. The artist and album are read from the song itself, so Go to Artist shows for those songs too. ([#1049](https://github.com/isaaclins/wax/issues/1049), [#1089](https://github.com/isaaclins/wax/issues/1089), [#1050](https://github.com/isaaclins/wax/pull/1050))
- Go to Album on a song in an Apple Music playlist opened a Not found page when the album wasn't saved in your library. When the album's own ID doesn't open it, the album is found by its title and artist. ([#1049](https://github.com/isaaclins/wax/issues/1049), [#1089](https://github.com/isaaclins/wax/issues/1089), [#1050](https://github.com/isaaclins/wax/pull/1050))
- Go to Artist on some saved Apple Music songs said Not found, for example for Travis Scott. The artist is opened by name instead of by the library ID the artist page couldn't read. ([#1049](https://github.com/isaaclins/wax/issues/1049), [#1089](https://github.com/isaaclins/wax/issues/1089), [#1050](https://github.com/isaaclins/wax/pull/1050))

### New

- Song right-click menus had no way to a song's artist or album. Every song menu has Go to Artist and Go to Album right under Play, with a pick list when a song has several artists. ([#1049](https://github.com/isaaclins/wax/issues/1049), [#1089](https://github.com/isaaclins/wax/issues/1089), [#1050](https://github.com/isaaclins/wax/pull/1050))

## [0.8.217] - 2026-12-10

### New

- There was no way to jump to the song that is playing. After browsing away, you had to remember which playlist or album it came from and scroll to it yourself. Go to Current Song (⌘L) opens the playlist, album or Liked Songs the song is playing from and selects its row. ([#1062](https://github.com/isaaclins/wax/issues/1062), [#1085](https://github.com/isaaclins/wax/pull/1085))

## [0.8.216] - 2026-12-10

### Fixed

- Add to Queue on a very long playlist sent one request per song from a single click, so a 2,000-song playlist made thousands of requests and was slow. Add to Queue adds at most the first 100 songs and says so when it stops there. ([#1068](https://github.com/isaaclins/wax/issues/1068), [#1090](https://github.com/isaaclins/wax/pull/1090))

### New

- Right-clicking a playlist or album only offered editing and pinning. There was no way to play, shuffle or queue a whole album from its menu. Playlist and album right-click menus start with Play, Shuffle and Add to Queue, in both Spotify and Apple Music mode. ([#1068](https://github.com/isaaclins/wax/issues/1068), [#1090](https://github.com/isaaclins/wax/pull/1090))
- Album right-click menus had no way to jump to the album's artist. Album menus have Go to Artist, which opens the first credited artist. ([#1068](https://github.com/isaaclins/wax/issues/1068), [#1090](https://github.com/isaaclins/wax/pull/1090))

### Improved

- Add to Queue gave no clear result when it added nothing, and the reason only showed in the queue panel. Add to Queue says in one line how many songs it added, or why none could be added, and a new Add to Queue stops one that is still running. ([#1068](https://github.com/isaaclins/wax/issues/1068), [#1090](https://github.com/isaaclins/wax/pull/1090))

### Behind the scenes

- Each playlist and album card built its menu actions on every render, so cards that read them redrew more than needed. The menu actions are built once and passed down, and the tests cover the new menus. ([#1068](https://github.com/isaaclins/wax/issues/1068), [#1090](https://github.com/isaaclins/wax/pull/1090))

## [0.8.215] - 2026-12-09

### Fixed

- After opening an album or another page from Home, Home stayed highlighted in the sidebar. Clicking Home did nothing, so the only way back was the back button. This happened in both Apple Music and Spotify mode. Clicking the highlighted sidebar item, such as Home, Search, Liked Songs or a playlist, takes you back to that item's own page. ([#1056](https://github.com/isaaclins/wax/issues/1056), [#1073](https://github.com/isaaclins/wax/pull/1073))

## [0.8.214] - 2026-12-09

### Fixed

- Dragging songs onto a playlist in the sidebar only pinned them to the sidebar. The playlist did not change, and nothing lit up while the songs were held over it. Dropping one song or several selected songs on a playlist you can edit adds them to that playlist, and the playlist highlights while you hold songs over it. ([#1058](https://github.com/isaaclins/wax/issues/1058), [#1078](https://github.com/isaaclins/wax/pull/1078))

## [0.8.213] - 2026-12-09

### Fixed

- Right-clicking an album in Recently played showed the menu of a playlist from the quick-access grid above it, so Delete playlist… or Edit playlist name acted on that playlist. Album cards on the artist page had the same problem. Right-clicking an album or artist card now opens that item's own menu, and Pin to Sidebar pins the item you clicked. ([#1055](https://github.com/isaaclins/wax/issues/1055), [#1074](https://github.com/isaaclins/wax/pull/1074))

## [0.8.212] - 2026-12-09

### New

- Playlist pages had only Play and Shuffle, so the songs could only be heard in the order they were saved. A sort button next to Play and Shuffle orders a playlist by title, artist, album or duration, ascending or descending, and can go back to the saved order. ([#1072](https://github.com/isaaclins/wax/pull/1072))

## [0.8.211] - 2026-12-09

### New

- On an album page, the artist name under the title (like "Bonobo • 1 track") was plain text. Clicking it did nothing in Spotify or Apple Music mode, so the only way to the artist was through one of the album's songs. The artist name under an album title is a link that opens the artist's page, and an album with several artists links each one. ([#1061](https://github.com/isaaclins/wax/issues/1061), [#1079](https://github.com/isaaclins/wax/pull/1079))

## [0.8.210] - 2026-12-09

### New

- Right-clicking Wax in the Dock showed only the standard window items. There was no way to play, pause or skip from the Dock, even while music was playing. The song you hear leads the Dock menu, followed by Play/Pause, Next Track and Previous Track, and they work the same as the buttons in the player bar. ([#1057](https://github.com/isaaclins/wax/issues/1057), [#1075](https://github.com/isaaclins/wax/pull/1075))

## [0.8.209] - 2026-12-09

### Fixed

- The Search and Home tiles were smaller than the Liked Songs tile and the playlist covers under it, and sat 4 pt in from that column, so the sidebar tiles never lined up in one straight column. Search, Home, Liked Songs and pinned Liked Songs tiles are now the same size as the covers and sit in one straight column. ([#1047](https://github.com/isaaclins/wax/issues/1047), [#1048](https://github.com/isaaclins/wax/pull/1048))

### Improved

- The Liked Songs heart was outlined when its row wasn't selected and only filled when it was, while Home's house was always filled, so the icons changed style from row to row. The Liked Songs heart is always filled like Home's house, and only the row highlight changes when a row is selected. ([#1047](https://github.com/isaaclins/wax/issues/1047), [#1048](https://github.com/isaaclins/wax/pull/1048))

## [0.8.208] - 2026-12-09

### Fixed

- Dragging the pop-out up to the top of the screen left its glass stopped about 24 pt below the menu bar, with a visible gap that wasn't there before. The glass parks flush under the menu bar again, for every size, as it did before the last change. ([#1045](https://github.com/isaaclins/wax/issues/1045), [#1046](https://github.com/isaaclins/wax/pull/1046))

## [0.8.207] - 2026-12-09

### Fixed

- Resizing the pop-out window could drop a frame when the window itself changed size, which showed as a small stutter. The window keeps one size, so resizing no longer rebuilds it and most frames of a resize take a fraction of the time. ([#993](https://github.com/isaaclins/wax/issues/993), [#1044](https://github.com/isaaclins/wax/pull/1044))
- A faint outline box, the size of the largest pop-out, stayed visible around a smaller one. The pop-out draws its own shadow, so only the glass shows around a smaller size. ([#993](https://github.com/isaaclins/wax/issues/993), [#1044](https://github.com/isaaclins/wax/pull/1044))

### Behind the scenes

- A media-key resume within six seconds of starting a Spotify playlist was missing from the playback log, and its timing line was not written. The first playing report of a playlist start counts as its answer, so later resumes are logged and timed like any other. ([#1039](https://github.com/isaaclins/wax/issues/1039), [#1040](https://github.com/isaaclins/wax/pull/1040))
- Spotify pauses and plays from the media keys had no timing in the playback log, so their speed could not be checked. The log writes the page's report and the time until the bar shows it, the same as for Apple Music. ([#651](https://github.com/isaaclins/wax/issues/651), [#1031](https://github.com/isaaclins/wax/pull/1031))
- There was no latency probe step for media-key pauses on Spotify. A new probe step measures a media-key pause on Spotify at about 25 ms, well under the 50 ms target. ([#651](https://github.com/isaaclins/wax/issues/651), [#1031](https://github.com/isaaclins/wax/pull/1031))

## [0.8.206] - 2026-12-08

### New

- The pop-out lyrics window came in one size only, with no progress bar and no full row of playback controls. The pop-out comes in three sizes: slim, medium, and with lyrics, and a two-finger swipe down or up changes the size. ([#977](https://github.com/isaaclins/wax/issues/977), [#993](https://github.com/isaaclins/wax/issues/993), [#983](https://github.com/isaaclins/wax/pull/983))

### Improved

- The pop-out window did not match the new Wax look. The pop-out is a piece of glass on the desktop: clear in light mode and tinted, darkest at the top, in dark mode. ([#977](https://github.com/isaaclins/wax/issues/977), [#993](https://github.com/isaaclins/wax/issues/993), [#983](https://github.com/isaaclins/wax/pull/983))

## [0.8.205] - 2026-12-08

### Fixed

- Changing pages took 80 to 105 ms to show. The sidebar highlight, the window title and the Back button only updated after the whole window had redrawn for the change. The sidebar, the window title and the Back button switch to the new place right away, so the page change shows sooner. ([#799](https://github.com/isaaclins/wax/issues/799), [#675](https://github.com/isaaclins/wax/issues/675), [#979](https://github.com/isaaclins/wax/pull/979))
- Pressing Return on a result in the command palette took 49 to 52 ms to close the palette and show the page. That was slower than the 40 ms target. Pressing Return on a palette result closes the palette and opens the page faster. ([#799](https://github.com/isaaclins/wax/issues/799), [#675](https://github.com/isaaclins/wax/issues/675), [#979](https://github.com/isaaclins/wax/pull/979))

### Behind the scenes

- The one-heart test could hang until the two-minute time limit ran out after one failed check, because each later wait started its own full timeout. Its timers also ran on the real clock, so the result depended on how loaded the test machine was. The test waits on explicit signals from a manual clock, stops at the first step that never happens, and closes its held save at the end. ([#1042](https://github.com/isaaclins/wax/issues/1042), [#1043](https://github.com/isaaclins/wax/pull/1043))

## [0.8.204] - 2026-12-08

### Fixed

- When a song started on Apple Music from a state with nothing on screen yet, such as Liked Songs right after launch, the player bar showed Play for about 85 ms between the spinner and Pause, even though the song was already playing. The spinner now goes straight to Pause when a song starts on Apple Music, with no Play in between. ([#1038](https://github.com/isaaclins/wax/issues/1038), [#1041](https://github.com/isaaclins/wax/pull/1041))

### Behind the scenes

- The screenshot script exited silently with code 1 when no open window matched the given title, so the 'no matching window' message never printed. It prints a 'no matching window' message and exits with code 1, and a test checks both. ([#1027](https://github.com/isaaclins/wax/issues/1027), [#1029](https://github.com/isaaclins/wax/pull/1029))

## [0.8.203] - 2026-12-08

### Fixed

- If Sync Library was turned off while Wax was closed, a pinned playlist from your library that the Mac no longer lists still looked normal in the sidebar and opened an error page when clicked. A saved playlist list less than 30 minutes old was also not re-read at launch, so it could still show playlists from before Sync Library was turned off. When Sync Library is already off at launch, the pin is marked Not on this Mac straight away, stays where it is when clicked, and the playlist list is re-read so it matches the library. ([#1030](https://github.com/isaaclins/wax/issues/1030), [#1035](https://github.com/isaaclins/wax/pull/1035))

### Behind the scenes

- The player bar code was one 1946-line file, so changes to one part of the bar kept causing regressions in the others. The player bar code is split by responsibility into six files (layout, volume, title and artist line, buttons, the bar itself, and transport controls), with no change to how the bar looks or behaves. ([#1025](https://github.com/isaaclins/wax/issues/1025), [#1037](https://github.com/isaaclins/wax/pull/1037))
- When the play state changed twice within a fraction of a second, the playback log could miss the line for the second change, so the log did not show every state the bar showed. Every play state the bar shows is written to the playback log, including quick changes one after another, for both Spotify and Apple Music. ([#1034](https://github.com/isaaclins/wax/issues/1034), [#1036](https://github.com/isaaclins/wax/pull/1036))
- The CI latency check reported the timings for ⌥⌘P and ⌥⌘E after a song is selected but had no limit for them, so they could get slower without anyone noticing. CI now holds ⌥⌘P and ⌥⌘E to a time limit, the same way as the other menu steps. ([#1005](https://github.com/isaaclins/wax/issues/1005), [#1032](https://github.com/isaaclins/wax/pull/1032))

## [0.8.202] - 2026-12-08

### Fixed

- A playlist that Music removed from this Mac when Sync Library was turned off still opened from Back and from its pin in the sidebar. The pin showed an error page instead of the songs. Such a playlist is dropped from Back, and its pin says it is not on this Mac and stays put when clicked. Once Sync Library is back on, the pin opens the playlist again. ([#1016](https://github.com/isaaclins/wax/issues/1016), [#1026](https://github.com/isaaclins/wax/pull/1026))

### Behind the scenes

- The lists of exceptions for test coverage, unused code and text keys could keep growing, so a failing check could be got past by adding an entry to its list. Some of those lists also held entries that no longer applied. The checks fail if one of these lists grows or keeps an entry that no longer applies. The stale entries were removed, and the docs for the lists were updated. ([#351](https://github.com/isaaclins/wax/issues/351), [#1028](https://github.com/isaaclins/wax/pull/1028))

## [0.8.201] - 2026-12-08

### Improved

- The heart in the player bar and the heart in the pop-out were two separate controls with their own rules. A second click on the bar's heart while the first was still being sent was ignored, and a failed like showed a pop-up message. Both hearts now follow the same rules, so a quick second click goes through after the first, and a failed like shows its note right at the heart. ([#1003](https://github.com/isaaclins/wax/issues/1003), [#1017](https://github.com/isaaclins/wax/pull/1017))
- Liking or unliking a song from the player bar showed a toast message, while the pop-out's heart did not. The player bar's heart no longer shows a toast, so it behaves the same as the pop-out's heart. ([#1003](https://github.com/isaaclins/wax/issues/1003), [#1017](https://github.com/isaaclins/wax/pull/1017))

## [0.8.200] - 2026-12-08

### Fixed

- When Wax was playing a song and I moved playback to my phone in Spotify while Wax was in the background, Wax didn't notice. Autoplay didn't follow to my phone, so the queue could run out with nothing added. Wax now finds my phone within a few seconds of the hand-over, even while it is in the background, and Autoplay continues there. ([#1011](https://github.com/isaaclins/wax/issues/1011), [#1021](https://github.com/isaaclins/wax/pull/1021))

## [0.8.199] - 2026-12-08

### Fixed

- In a rare timing race, the Spotify sign-in listener could accept a connection meant for another local listener in the same app. The sign-in could then pick up the wrong connection. The sign-in listener now keeps its own connection open until it has finished waiting, so it only ever accepts its own callback. ([#776](https://github.com/isaaclins/wax/issues/776), [#1033](https://github.com/isaaclins/wax/pull/1033))

### Behind the scenes

- A Mac CI test could fail at random with exit code 141 (a broken pipe) instead of the expected refusal. Each failure cost about an hour of waiting in the Mac CI queue. The release and screenshot scripts read their full input before moving on, so the test no longer fails from a closed pipe. ([#1023](https://github.com/isaaclins/wax/issues/1023), [#1024](https://github.com/isaaclins/wax/pull/1024))

## [0.8.198] - 2026-12-08

### Fixed

- The lyrics fade that opens with ⌥⌘L took more than one screen refresh (16.7 ms at 60 Hz) to finish its steps, so it could look choppy. The lyrics also grew from 98% to 100% while fading in. The fade changes only opacity, and each step fits within a single screen refresh. ([#987](https://github.com/isaaclins/wax/issues/987), [#1018](https://github.com/isaaclins/wax/pull/1018))

## [0.8.197] - 2026-12-08

### Fixed

- Cancelling a Spotify reconnect, or signing out, could sign you out of Spotify if a background token refresh started at that same moment. Spotify had already issued a new token, but the app sent the old one. The app waits for the newest token before refreshing, so a refresh that starts right after a cancel uses the current sign-in. ([#992](https://github.com/isaaclins/wax/issues/992), [#1010](https://github.com/isaaclins/wax/pull/1010))

## [0.8.196] - 2026-12-08

### Fixed

- When Wax only reads your phone, in the background or with Apple Music, Autoplay could miss that a repeat had started again if the reads were slow or had slowed down after an error. It used a fixed 6 second window to decide that, so when the first read came later than that, nothing was added after the last song. Autoplay now measures the real time between reads, so a repeat that starts again is still caught after the reads slow down. ([#1015](https://github.com/isaaclins/wax/issues/1015), [#1022](https://github.com/isaaclins/wax/pull/1022))

## [0.8.195] - 2026-12-08

### Fixed

- Clicking the heart beside the playing song and then using a song menu to like or unlike that same song could reach Spotify or Apple Music in the wrong order. The library could end up liked while the heart and the menus showed it as not liked, or the other way round, until something refreshed. Likes and unlikes for the same song are sent in the order you made them, so the last one you did is what the library, the heart, the song menus and Liked Songs show. ([#989](https://github.com/isaaclins/wax/issues/989), [#1014](https://github.com/isaaclins/wax/issues/1014), [#1009](https://github.com/isaaclins/wax/pull/1009))
- On Apple Music, the same out-of-order problem happened when a song was reached from two places, such as Search or Home on one side and your own library on the other, because the two places used different IDs for it. Clicks on the heart and song-menu likes for the same Apple Music song are kept in order even when one comes from the catalog and the other from your library. ([#989](https://github.com/isaaclins/wax/issues/989), [#1014](https://github.com/isaaclins/wax/issues/1014), [#1009](https://github.com/isaaclins/wax/pull/1009))

### Improved

- When a song's menu was used to like or unlike the playing song, the heart only changed after the request came back, so a quick heart click could repeat the menu's action instead of undoing it. The heart changes at once when a song's menu likes or unlikes the playing song, so the next heart click undoes it. ([#989](https://github.com/isaaclins/wax/issues/989), [#1014](https://github.com/isaaclins/wax/issues/1014), [#1009](https://github.com/isaaclins/wax/pull/1009))

## [0.8.194] - 2026-12-08

### Fixed

- While all your songs loaded, the menu bar was rebuilt several times a second, even though its entries only change when a load starts or stops. On a large library this kept the app busy for the whole load. The menu bar is rebuilt only when a load starts or stops, and the progress counts still update in the palette. ([#1006](https://github.com/isaaclins/wax/issues/1006), [#1020](https://github.com/isaaclins/wax/pull/1020))

## [0.8.193] - 2026-12-08

### Fixed

- With Sync Library on, playlists opened earlier stayed on the Back stack after Sync Library was turned off in Music. Pressing Back opened them again and showed an error page, because Music had removed them from the Mac. Playlists that left with Sync Library are dropped from Back and from the breadcrumb trail, so Back no longer leads to them. ([#1000](https://github.com/isaaclins/wax/issues/1000), [#1012](https://github.com/isaaclins/wax/pull/1012))

## [0.8.192] - 2026-12-08

### Fixed

- When another Spotify device such as your phone was playing and Wax was in the background, Wax stopped reading that device. Autoplay never heard the next song, so when the queue ran out nothing was added and playback stopped. Wax keeps reading the playing device in the background while Autoplay is on, so Autoplay adds songs when that device's queue runs out. ([#980](https://github.com/isaaclins/wax/issues/980), [#1008](https://github.com/isaaclins/wax/pull/1008))

### Behind the scenes

- The background read loop waited with Task.sleep, so its tests had to wait in real time and could be timing-dependent. The loop waits on the session's own clock, so the tests can run it without waiting. ([#980](https://github.com/isaaclins/wax/issues/980), [#1008](https://github.com/isaaclins/wax/pull/1008))

## [0.8.191] - 2026-12-08

### Fixed

- With a playlist from the sidebar open, turning off Sync Library in Music kept its songs on screen after Music had removed the playlist from the Mac. The sidebar said Sync Library was off, but the songs stayed. Coming back to Wax after Music removes the open playlist takes you Home, and a playlist the Mac still keeps stays open with its songs. ([#963](https://github.com/isaaclins/wax/issues/963), [#998](https://github.com/isaaclins/wax/pull/998))

### Behind the scenes

- On CI's macOS runner, the first of the eight scrubber latency tries never registered, so every run measured only seven. The scrubber latency check now moves the pointer onto the scrubber before clicking, so all eight tries register. ([#936](https://github.com/isaaclins/wax/issues/936), [#1007](https://github.com/isaaclins/wax/pull/1007))

## [0.8.190] - 2026-12-08

### Fixed

- After a long offline stretch, saved albums whose songs couldn't be read waited for them, and each one was looked up with its own catalog request, all at once. A single Liked Songs read could send hundreds of requests. Waiting albums are looked up in batches of 100, so 500 waiting albums take 5 requests instead of 500. ([#923](https://github.com/isaaclins/wax/issues/923), [#971](https://github.com/isaaclins/wax/pull/971))

## [0.8.189] - 2026-12-08

### Fixed

- Pin (⌥⌘P) and Add to Queue (⌥⌘E) were slow when pressed right after clicking a song, taking about 45 ms where they normally take about 30, and sometimes over 60 ms. The menu bar is now prepared in the background shortly after a song is selected, so both shortcuts respond as fast as usual. ([#997](https://github.com/isaaclins/wax/issues/997), [#1002](https://github.com/isaaclins/wax/pull/1002))

### Behind the scenes

- The latency probe did not time Pin or Add to Queue right after a click, so this slowdown was not being measured. The latency probe now times both shortcuts right after a song is clicked, and docs/latency.md lists the results. ([#997](https://github.com/isaaclins/wax/issues/997), [#1002](https://github.com/isaaclins/wax/pull/1002))

## [0.8.188] - 2026-12-08

### Fixed

- Pressing Esc to close the command palette sometimes took just over 50 ms when the Mac was busy, so the close felt slightly slow. Esc closes the command palette faster, and in repeated tests under load it stayed under 50 ms. ([#949](https://github.com/isaaclins/wax/issues/949), [#996](https://github.com/isaaclins/wax/pull/996))

## [0.8.187] - 2026-12-08

### Fixed

- About 30 log lines wrote errors raw, and a sign-in request error could print the request with its user token or bearer token. Those lines go into the log file people attach to bug reports. Every error line in the log now has secrets removed before it is written, so tokens never reach the file. ([#974](https://github.com/isaaclins/wax/issues/974), [#1001](https://github.com/isaaclins/wax/pull/1001))
- Spotify's response headers went into the log unchanged, so a Set-Cookie header could end up in the log and in copied error details. Spotify response headers are cleaned of secrets before they are logged, for both reads and writes. ([#974](https://github.com/isaaclins/wax/issues/974), [#1001](https://github.com/isaaclins/wax/pull/1001))

### Behind the scenes

- Nothing stopped a new log line from writing an error raw, so the same token leak could come back. The error audit now fails the build and CI when a log line writes an error raw, and tests check that tokens stay out of the log. ([#974](https://github.com/isaaclins/wax/issues/974), [#1001](https://github.com/isaaclins/wax/pull/1001))

## [0.8.186] - 2026-12-08

### Fixed

- The main branch stopped building because two changes each added a heart with the same name, so the 0.8.186 release stalled. The player bar has one heart beside Next, the pop-out keeps its own, and the build works again. ([#1004](https://github.com/isaaclins/wax/pull/1004))

### New

- The playing song could not be liked from the player bar or the pop-out. The pop-out had a pin in its corner instead. A heart beside the playing song in the player bar and the pop-out likes or unlikes it for Spotify and Apple Music, and every open window shows the change. ([#982](https://github.com/isaaclins/wax/issues/982), [#985](https://github.com/isaaclins/wax/pull/985))

### Improved

- Keep on top sat in the pop-out's corner as a pin. Keep on top moved into the pop-out's right-click menu, which opens on the artwork, the title or the controls. ([#982](https://github.com/isaaclins/wax/issues/982), [#985](https://github.com/isaaclins/wax/pull/985))

### Behind the scenes

- The lyrics fade check counted each run loop pass as a frame, so two short passes in one display refresh looked like two frames under budget. The check now adds up the work per display refresh, and the latency docs say so. ([#937](https://github.com/isaaclins/wax/issues/937), [#988](https://github.com/isaaclins/wax/pull/988))

## [0.8.185] - 2026-12-08

### Fixed

- With shuffle on, songs added with Add to Queue could get mixed up with Autoplay's songs when Autoplay added at the same moment. In that case the song that was playing could stop. Songs you added with Add to Queue stay right after the current song when shuffle starts a new queue, even while Autoplay is adding songs. ([#956](https://github.com/isaaclins/wax/issues/956), [#994](https://github.com/isaaclins/wax/pull/994))

## [0.8.184] - 2026-12-08

### Fixed

- If you cancelled Reconnect, or signed out while Spotify was refreshing your sign-in, Spotiglass could throw away the new login token Spotify had already sent back. Later the app signed you out and cleared your library caches. The new login token is kept even when the refresh is cancelled right after Spotify answers. ([#947](https://github.com/isaaclins/wax/issues/947), [#991](https://github.com/isaaclins/wax/pull/991))

## [0.8.183] - 2026-12-08

### Fixed

- With the lyrics open in the light appearance, the window's title "Lyrics" was drawn in dark text on the lyrics' dark background, so it barely showed. The dark appearance looked fine. While the lyrics are open, the bar shows its own title in white, so it reads clearly in the light appearance like it does in the dark one. ([#934](https://github.com/isaaclins/wax/issues/934), [#986](https://github.com/isaaclins/wax/pull/986))

## [0.8.182] - 2026-12-08

### New

- The player bar had no heart button for the song that was playing. A heart in the player bar likes the song that is playing. ([#976](https://github.com/isaaclins/wax/issues/976), [#873](https://github.com/isaaclins/wax/issues/873), [#783](https://github.com/isaaclins/wax/issues/783), [#984](https://github.com/isaaclins/wax/pull/984))

### Improved

- The main window was painted solid behind the page, queue and track lists, so the wallpaper never showed through. The toolbar also drew its own strip at the top of pages with a title. The window is warm translucent glass that shows the blurred wallpaper behind it, and the toolbar runs up to the top edge on every page. ([#976](https://github.com/isaaclins/wax/issues/976), [#873](https://github.com/isaaclins/wax/issues/873), [#783](https://github.com/isaaclins/wax/issues/783), [#984](https://github.com/isaaclins/wax/pull/984))
- Sidebar rows used plain icons, and Search gave no hint of its keyboard shortcut. Search and Home have glossy icon tiles, Liked Songs uses the same accent tile everywhere, and Search shows a ⌘K hint that follows your shortcut settings. ([#976](https://github.com/isaaclins/wax/issues/976), [#873](https://github.com/isaaclins/wax/issues/873), [#783](https://github.com/isaaclins/wax/issues/783), [#984](https://github.com/isaaclins/wax/pull/984))
- The Home header and quick tiles had no card look, and the section titles were large headings. The greeting sits beside a Home icon, the quick tiles are cards, and section titles are small grey labels. ([#976](https://github.com/isaaclins/wax/issues/976), [#873](https://github.com/isaaclins/wax/issues/873), [#783](https://github.com/isaaclins/wax/issues/783), [#984](https://github.com/isaaclins/wax/pull/984))
- The player bar was a flat strip across the whole window, with a thin progress bar and its controls not grouped in one row. The player bar floats as a piece of glass beside the sidebar, with a thicker progress bar that shows times on both sides and its controls in one row: Repeat, Previous, Play/Pause, Next and the heart. ([#976](https://github.com/isaaclins/wax/issues/976), [#873](https://github.com/isaaclins/wax/issues/873), [#783](https://github.com/isaaclins/wax/issues/783), [#984](https://github.com/isaaclins/wax/pull/984))

### Behind the scenes

- The string-error audit counted any call starting with report as showing a failure, and it shared error logs across sibling switch cases, so some missing failure text could slip past it. The audit now accepts only real error-reporting calls, checks each switch case on its own, and has tests for both. ([#925](https://github.com/isaaclins/wax/issues/925), [#972](https://github.com/isaaclins/wax/pull/972))

## [0.8.181] - 2026-12-07

### Fixed

- With Autoplay on Spotify, a song you queued again on purpose could get a wrong song added before it. This happened when you had queued the copy from another Spotify app, like your phone, or queued another edition of the song, like a live version or remaster, in Wax. Autoplay then added a song that played before the album's copy. Autoplay now counts copies queued from another app and other editions of the song, so it adds nothing before your copy. ([#930](https://github.com/isaaclins/wax/issues/930), [#978](https://github.com/isaaclins/wax/pull/978))

## [0.8.180] - 2026-12-07

### Fixed

- Opening or closing the lyrics had a stutter. A couple of frames in the fade took longer than one screen refresh, so the animation skipped a step. The window's toolbar was rebuilding during the fade. The window's name and toolbar now change together after the lyrics fade finishes, so the fade plays without the skipped step. ([#933](https://github.com/isaaclins/wax/issues/933), [#981](https://github.com/isaaclins/wax/pull/981))

### Behind the scenes

- The lyrics reopen UI test could fail now and then on slow CI runners. The list snapped back to the current line after the test had scrolled it away, because an earlier scroll landed late. The test waits for the lyrics list to report its real size and scroll position before it checks, so it no longer depends on timing. ([#968](https://github.com/isaaclins/wax/issues/968), [#969](https://github.com/isaaclins/wax/pull/969))
- A Spotify request left running after the last unit test only printed a warning, so the test run still passed. Such a request now fails the test run with an error that names the request. ([#912](https://github.com/isaaclins/wax/issues/912), [#965](https://github.com/isaaclins/wax/pull/965))

## [0.8.179] - 2026-12-07

### Fixed

- If you signed out of Apple Music or switched services while an Add to Queue was still waiting for Apple Music, that song could end up in the queue of your next session. The next Add to Queue then landed one place too far down. An add that was still pending when a session ended is dropped and no longer changes the queue of the session that comes after it. ([#920](https://github.com/isaaclins/wax/issues/920), [#970](https://github.com/isaaclins/wax/pull/970))

## [0.8.178] - 2026-12-07

### Fixed

- When a play or skip failed in Apple Music mode, the error written to the local log could include the user's Apple Music token and the developer token, because the error text contained the raw request headers. Failed plays and skips are still logged with what failed and which request, but the tokens are removed from the log. ([#927](https://github.com/isaaclins/wax/issues/927), [#973](https://github.com/isaaclins/wax/pull/973))

## [0.8.177] - 2026-12-07

### Fixed

- When Music switched to another Apple Account without Wax noticing a sign-out, Wax forgot the playlists it had last read but kept the old account's other pending edits, such as playlists created, renamed or deleted and songs or albums saved or removed. Those edits stayed on top of the new account's library for up to 12 hours, so it could show the old account's items or hide its own. When the Apple Account in Music changes, Wax drops all of the old account's pending edits, and it keeps them when the account is the same. ([#898](https://github.com/isaaclins/wax/issues/898), [#964](https://github.com/isaaclins/wax/pull/964))

## [0.8.176] - 2026-12-07

### Fixed

- If Sync Library was turned off in Music while Wax was open, Wax kept showing your playlists and Liked Songs, even though Music had already removed them. Only a fresh launch showed the Sync Library is off message. Wax now notices the change when you come back to it and shows that Sync Library is off, with the playlists and Liked Songs cleared. ([#882](https://github.com/isaaclins/wax/issues/882), [#957](https://github.com/isaaclins/wax/pull/957))

## [0.8.175] - 2026-12-03

### Fixed

- The first menu bar shortcut after Wax launched, such as ⌥⌘E for Add to Queue, took about 110 ms before anything appeared. Later presses took 8 to 40 ms. Wax quietly prepares the menu bar while it starts, so the first menu bar shortcut now shows within about 50 ms. ([#862](https://github.com/isaaclins/wax/issues/862), [#952](https://github.com/isaaclins/wax/pull/952))

### Behind the scenes

- The latency test never timed the first menu bar shortcut after launch, because every step warmed the menu first or dropped its slowest try, so the slow first press went unseen. The latency test now has a separate step that times the first menu bar shortcut after launch. ([#862](https://github.com/isaaclins/wax/issues/862), [#952](https://github.com/isaaclins/wax/pull/952))
- The lyrics keyboard test failed on some runs, depending on which tests ran before it, because work left over from an earlier test was still waiting in a queue. Each test now starts with that queue cleared, and the lyrics keyboard test passed on every iteration in three runs of 345 tests. ([#953](https://github.com/isaaclins/wax/issues/953), [#961](https://github.com/isaaclins/wax/pull/961))

## [0.8.174] - 2026-12-03

### Fixed

- With Sync Library off, the sidebar and Liked Songs could keep saying "Sync Library is off" after I turned it on, if the change happened while Wax was still loading the library for the first time. Wax only looked again when I switched accounts or came back to the app, so the wrong message stayed until then. Wax now checks again when the Sync Library change arrives during that first load, so the playlists and songs fill in without needing a switch back to Wax. ([#866](https://github.com/isaaclins/wax/issues/866), [#954](https://github.com/isaaclins/wax/pull/954))

## [0.8.173] - 2026-12-03

### Fixed

- When an Apple Music album started with some of its songs missing, Wax put them back outside the line that Autoplay and Add to Queue wait in. An Autoplay song added at the same moment could land in the wrong place, and it could stop the song that was playing. The missing songs now wait in the same line as other additions, so they land in the right order and the playing song keeps going. ([#872](https://github.com/isaaclins/wax/issues/872), [#955](https://github.com/isaaclins/wax/pull/955))

## [0.8.172] - 2026-12-03

### Fixed

- In the command palette, keyboard focus could sometimes jump back from the page after pressing esc. The palette now keeps keyboard focus where it belongs. ([#759](https://github.com/isaaclins/wax/issues/759), [#951](https://github.com/isaaclins/wax/pull/951))

### Behind the scenes

- Three separate helpers ran work right after each frame, each with its own timing, so a later fix could pick the wrong one and run work in a frame it should have left alone. One shared helper runs that work right after the frame is committed, and its timing is documented. ([#759](https://github.com/isaaclins/wax/issues/759), [#951](https://github.com/isaaclins/wax/pull/951))
- The latency test could not time switching services with ⌃1 and ⌃2, or removing a song from the queue, because screenshot mode had no Apple Music stand-in. Screenshot mode has an Apple Music stand-in with its own sample library, so the test times both interactions. ([#805](https://github.com/isaaclins/wax/issues/805), [#939](https://github.com/isaaclins/wax/issues/939), [#943](https://github.com/isaaclins/wax/pull/943))
- The latency test often lost its first try on the first long-playlist step, because the list was still filling in when the try started. The test waits until the whole long playlist is loaded before any try, so no try is lost. ([#864](https://github.com/isaaclins/wax/issues/864), [#950](https://github.com/isaaclins/wax/pull/950))

## [0.8.171] - 2026-12-03

### Fixed

- While Settings › Account › Reconnect waited for the browser, which can take up to two minutes, the library showed a sign-in error once the old token ran out. The player could also lose its token until the reconnect ended. The old token is refreshed during the reconnect, so the library and the song keep working and the reconnect carries on. ([#860](https://github.com/isaaclins/wax/issues/860), [#945](https://github.com/isaaclins/wax/pull/945))
- If a refresh of the old sign-in was still running when a reconnect saved the new one, the old account's refresh could overwrite the new sign-in or bring the old session back on screen. The new sign-in always wins, and a late answer for the old sign-in is ignored. ([#860](https://github.com/isaaclins/wax/issues/860), [#945](https://github.com/isaaclins/wax/pull/945))

## [0.8.170] - 2026-12-03

### Fixed

- Reconnecting to the same account from Settings › Account restarted the song and started the library over whenever the old Spotify sign-in had already run out, such as when reconnecting from the offline or "Spotify is busy" state. The app could not confirm it was the same account and treated it as a switch. Reconnecting to the same account keeps the song playing and the library on screen, even when the old sign-in has expired. ([#861](https://github.com/isaaclins/wax/issues/861), [#946](https://github.com/isaaclins/wax/pull/946))

## [0.8.169] - 2026-12-03

### Fixed

- With an artist page open, pinning something (⌘↩ in the palette, a context menu, or dragging to the sidebar) redrew the whole page, including the top songs list and every album card with its menu. Pinning while an artist page is open updates only the badge or card that changed. ([#852](https://github.com/isaaclins/wax/issues/852), [#948](https://github.com/isaaclins/wax/pull/948))
- Every Home tile, cover and card rebuilt its right-click menu whenever anything was pinned, even when the pin had nothing to do with it. Only the item you pinned or unpinned updates its menu, and Pin and Unpin still work everywhere. ([#852](https://github.com/isaaclins/wax/issues/852), [#948](https://github.com/isaaclins/wax/pull/948))

## [0.8.168] - 2026-12-03

### Fixed

- Undoing the removal of three or more songs from the Apple Music queue put them back in several quick inserts with no pause, and the song that was playing could stop. Autoplay also held back songs the user had asked to have again. Undo puts the songs back one at a time, waiting for each to be taken in, and the song that is playing keeps playing. ([#851](https://github.com/isaaclins/wax/issues/851), [#940](https://github.com/isaaclins/wax/pull/940))

### Behind the scenes

- The playback log counted the per-song restore lines as part of the last play and marked them REPEATED, which looked like a runaway loop. An undo logs its own planned count of songs to put back, the same way Add to Queue does. ([#851](https://github.com/isaaclins/wax/issues/851), [#940](https://github.com/isaaclins/wax/pull/940))
- On GitHub's runner the latency probe skipped the shift-click, arrow-key and ⌘A checks for long lists, so a slowdown in those paths could pass CI unnoticed. CI runs those long-list steps through the list's own handling and fails the build when they slow down. ([#840](https://github.com/isaaclins/wax/issues/840), [#942](https://github.com/isaaclins/wax/pull/942))

## [0.8.167] - 2026-12-03

### Fixed

- In Apple Music mode, a song you unliked and then added back to a playlist could show up at its old spot instead of at the end, if another device added a song to that playlist in between. A song added back to an Apple Music playlist now shows once, at the end, even when the playlist changed on another device in the meantime. ([#821](https://github.com/isaaclins/wax/issues/821), [#938](https://github.com/isaaclins/wax/pull/938))

## [0.8.166] - 2026-12-03

### Fixed

- Songs added while an Apple Music album was still starting, with shuffle on, went into the queue one at a time, back to back. That could stop the song that was already playing. The carried songs go into the queue together in one step, in the order they were added, and the playing song keeps going. ([#847](https://github.com/isaaclins/wax/issues/847), [#941](https://github.com/isaaclins/wax/pull/941))

### Behind the scenes

- No test caught songs carried into a shuffled Apple Music queue being inserted one by one, which stops the playing song. A test models that stop and fails if carried songs go in one at a time, and an unused playback log count was removed. ([#847](https://github.com/isaaclins/wax/issues/847), [#941](https://github.com/isaaclins/wax/pull/941))

## [0.8.165] - 2026-12-03

### Fixed

- Pressing ⌥⌘L to show or hide the lyrics made the fade stutter. The toolbar, window title, player bar buttons and menu bar were redrawn in the middle of the fade, so it skipped steps. Those parts now update after the fade has played, so the fade runs in smooth steps on a quiet Mac. ([#752](https://github.com/isaaclins/wax/issues/752), [#933](https://github.com/isaaclins/wax/issues/933), [#929](https://github.com/isaaclins/wax/pull/929))

## [0.8.164] - 2026-12-03

### Improved

- Opening an artist page with a long list of saved songs took a noticeable moment, around 40 ms with 250 songs, compared with about 15 ms for an artist page with no saved songs. Most of that time went into building the song rows on screen. The page opens a few milliseconds faster, because each song row builds its artist name links only while the pointer is on that row. ([#910](https://github.com/isaaclins/wax/issues/910), [#926](https://github.com/isaaclins/wax/pull/926))

### Behind the scenes

- Some interactions that the latency check times on GitHub's macOS runner had no CI time in the baseline, so CI could not warn when they slowed down. Every timed interaction now has a CI time, so a slowdown on the runner gets flagged. ([#802](https://github.com/isaaclins/wax/issues/802), [#935](https://github.com/isaaclins/wax/pull/935))

## [0.8.163] - 2026-12-03

### Fixed

- In a long playlist, a selection that reaches past the screen (⌘A, for example) showed "Add to Liked Songs" greyed out the first time you right-clicked it. Reopening the menu showed it correctly. The first right-click on a big selection offers a usable Liked Songs item straight away. ([#784](https://github.com/isaaclins/wax/issues/784), [#932](https://github.com/isaaclins/wax/pull/932))

## [0.8.162] - 2026-12-03

### Fixed

- Lyrics for a song that was queued up ahead could be missing or belong to another song. Artist names with a comma, like Tyler, The Creator & Kali Uchis, were split into separate artists before the lyrics were looked up. Queued songs look up their lyrics with the full artist credit, the same way they do when the song plays. ([#790](https://github.com/isaaclins/wax/issues/790), [#931](https://github.com/isaaclins/wax/pull/931))

## [0.8.161] - 2026-12-03

### Fixed

- When I queued a song again on purpose, Autoplay could mistake it for a stale queue entry and drop it. On Spotify it then added a song that played before my repeat, and on Apple Music it added one more song than needed. Autoplay keeps a song I queued again on purpose as the next thing to play and adds the following songs after my repeat. ([#777](https://github.com/isaaclins/wax/issues/777), [#922](https://github.com/isaaclins/wax/pull/922))
- When a repeated song started again from its beginning, Autoplay did not notice the change and could let playback stop after it. Autoplay notices when the repeated song starts over and keeps going with the next song. ([#777](https://github.com/isaaclins/wax/issues/777), [#922](https://github.com/isaaclins/wax/pull/922))

## [0.8.160] - 2026-12-03

### Fixed

- With the app set to German or Spanish, a cancelled Spotify queue request could still show an error banner in the queue. The banner only hid cancelled requests whose error text said the English word for cancelled. A cancelled request is now recognised by its type, so the banner stays hidden in every language. ([#785](https://github.com/isaaclins/wax/issues/785), [#928](https://github.com/isaaclins/wax/pull/928))

## [0.8.159] - 2026-12-03

### Improved

- When Autoplay could not add a suggested song, its log line wrote the raw error. If that error held a sign-in token, the token could end up in the log file. The log line describes the error field by field, and sign-in tokens are hidden in every form they can take in the log. ([#778](https://github.com/isaaclins/wax/issues/778), [#924](https://github.com/isaaclins/wax/pull/924))

### Behind the scenes

- The error-handling audit only checked properties whose names contained "error" or "failure", so failure text under other names, like unusableRowsText and fileNotice, got through. The audit also flags failure text in any property that a catch block or error log sets, and new tests cover those cases. ([#772](https://github.com/isaaclins/wax/issues/772), [#921](https://github.com/isaaclins/wax/pull/921))

## [0.8.158] - 2026-12-03

### Fixed

- Saving an Apple Music album could leave its songs out of Liked Songs when the song lookup failed, and they stayed missing until Music listed them on its own. The album's songs wait in the background and show in Liked Songs, in album order, once the lookup works. ([#760](https://github.com/isaaclins/wax/issues/760), [#918](https://github.com/isaaclins/wax/pull/918))
- When two new playlists with the same name were created in a row, the second one's entry could disappear early if the first showed up in the library before the second was confirmed. Each new playlist keeps its own pending entry until it really appears, even when another playlist has the same name. ([#760](https://github.com/isaaclins/wax/issues/760), [#918](https://github.com/isaaclins/wax/pull/918))

## [0.8.157] - 2026-12-03

### Fixed

- When Apple Music started a queue with songs missing, Wax matched songs by title only. An Autoplay song with the same title as an album song could be counted as that album song, so the real album song stayed missing, or the queue was left out of order. A queued song only counts as a match when its title, artist and length all agree, so an Autoplay song with a shared title no longer blocks the album song. ([#742](https://github.com/isaaclins/wax/issues/742), [#915](https://github.com/isaaclins/wax/pull/915))

### Behind the scenes

- Three behaviours of the lyrics view that is kept built while closed had no tests: it skips fetching the queue, it returns to the current line when reopened, and it leaves scroll-wheel events to the page. Tests now cover all three behaviours, and each one fails if its code is removed. ([#753](https://github.com/isaaclins/wax/issues/753), [#919](https://github.com/isaaclins/wax/pull/919))

## [0.8.156] - 2026-12-03

### Fixed

- With shuffle on, songs added with Add to Queue could land behind the rest of an Apple Music album after it started, and a song added while the album was still loading ended up there too. Your added songs then stopped playing next. Songs you added stay next in line, ahead of the album's missing songs. ([#743](https://github.com/isaaclins/wax/issues/743), [#916](https://github.com/isaaclins/wax/pull/916))
- If Apple Music refused the first try to start an album, a song added during the retry dropped out of your added songs. The next Add to Queue then jumped ahead of it, and a later play left it out. A song added during the retry stays in your added songs and keeps its place. ([#743](https://github.com/isaaclins/wax/issues/743), [#916](https://github.com/isaaclins/wax/pull/916))

## [0.8.155] - 2026-12-03

### Fixed

- Pausing and resuming a song without lyrics asked the lyrics service the same questions again on every resume, which could run into rate limits. Opening lyrics remembered the answer, but resuming did not. Resuming a song without lyrics reuses the earlier answer instead of asking the lyrics service again. ([#747](https://github.com/isaaclins/wax/issues/747), [#917](https://github.com/isaaclins/wax/pull/917))

### Behind the scenes

- The view tests sent real prefetch requests to the LRCLIB lyrics service, so repeated runs hit its rate limit and depended on the network. The view tests use a stand-in lyrics source with no disk cache, and a test that tries to reach LRCLIB fails at once. ([#747](https://github.com/isaaclins/wax/issues/747), [#917](https://github.com/isaaclins/wax/pull/917))
- The equalizer documentation described temporary file paths with a user ID suffix, but the code uses fixed paths. The documentation names the fixed paths and explains that they do not include a user ID, because the app and the audio driver run as different users. ([#819](https://github.com/isaaclins/wax/issues/819), [#913](https://github.com/isaaclins/wax/pull/913))
- Several view tests created a real Spotify player and API client with a fake token, so every test run sent requests to Spotify and got errors back, and results depended on timing and network access. The tests use stand-ins instead, and a guard fails any unit test that tries to send a request to Spotify. ([#731](https://github.com/isaaclins/wax/issues/731), [#908](https://github.com/isaaclins/wax/pull/908))

## [0.8.154] - 2026-12-03

### Fixed

- The first right-click on a liked song in the queue or in search results showed "Add to Liked Songs" greyed out, even though the song was already liked. Only a second right-click showed "Remove from Liked Songs". The first right-click already shows "Remove from Liked Songs" for a liked song, in both the queue and the search results. ([#728](https://github.com/isaaclins/wax/issues/728), [#909](https://github.com/isaaclins/wax/pull/909))

### Behind the scenes

- The artist page speed test sat close to its 50 ms budget and could fail under load, because its first open also paid for one-time drawing setup that the app only pays once per launch. The test shows the page once before timing it, so it measures only the open itself and passes reliably. ([#901](https://github.com/isaaclins/wax/issues/901), [#911](https://github.com/isaaclins/wax/pull/911))
- Running make test could delete the speed test's build folder, even while make test-speed was running from it. The clean step now only deletes inside the test's temp folder and fails the test if anything else would be removed. ([#901](https://github.com/isaaclins/wax/issues/901), [#911](https://github.com/isaaclins/wax/pull/911))

## [0.8.153] - 2026-12-03

### Fixed

- After lyrics failed for lack of a connection, the lyrics pop-out kept re-requesting that song in the background, even after it had moved on to a podcast, a local file or nothing playing. It did this each time the wait ran out and again when the network came back. The lyrics pop-out now stops waiting for the connection as soon as it has no song to show lyrics for, and when its window closes. ([#724](https://github.com/isaaclins/wax/issues/724), [#907](https://github.com/isaaclins/wax/pull/907))

### Behind the scenes

- The settings isolation tests failed whenever another copy of Wax on the same Mac saved a setting during the test run, such as a volume change, even though the tests' own writes were correct. Each test now checks only a value made up for that run, so another app saving its settings no longer makes the tests fail, while a real leak still does. ([#905](https://github.com/isaaclins/wax/issues/905), [#906](https://github.com/isaaclins/wax/pull/906))

## [0.8.152] - 2026-12-03

### Fixed

- On a big selection, the song menu only counted and acted on the songs drawn on screen. Adding 150 selected songs to a playlist could quietly add only 14, with no warning, and the same went for move, remove, add to queue, pin and Liked Songs. The menu counts and acts on every selected song, and Play now plays the first selected song in the list. ([#902](https://github.com/isaaclins/wax/issues/902), [#904](https://github.com/isaaclins/wax/pull/904))

## [0.8.151] - 2026-12-03

### Fixed

- A shift-click on an artist's name in a song row selected a range of songs instead of opening the artist. A shift-click on an artist's name opens the artist again, and a shift-click on a row's hover play button plays that song, as it did before. ([#719](https://github.com/isaaclins/wax/issues/719), [#900](https://github.com/isaaclins/wax/pull/900))
- A plain click on an artist name or a row's play button moved where the next shift-click starts selecting from, even though nothing on screen changed. Clicking a button inside a song row no longer changes where the next shift-click starts selecting. ([#719](https://github.com/isaaclins/wax/issues/719), [#900](https://github.com/isaaclins/wax/pull/900))

### Behind the scenes

- Running the dead-code scan in two checkouts of Wax at once failed with 'database is locked', and one scan could read another branch's code. Each checkout builds into its own folder for the dead-code scan, so scans can run side by side and each reads its own code. ([#899](https://github.com/isaaclins/wax/issues/899), [#903](https://github.com/isaaclins/wax/pull/903))
- Findings under /tmp were reported as new because the same path was spelled /tmp in one place and /private/tmp in another, so every finding failed the baseline check. Paths are resolved before they are compared with the baseline, so known findings match again. ([#899](https://github.com/isaaclins/wax/issues/899), [#903](https://github.com/isaaclins/wax/pull/903))
- Running the tests could delete the real dead-code scan and speed-test build folders. The clean-up test points at temporary folders, so the tests leave the real builds alone. ([#899](https://github.com/isaaclins/wax/issues/899), [#903](https://github.com/isaaclins/wax/pull/903))

## [0.8.150] - 2026-12-03

### Fixed

- On an artist page with a long "In your library" section, opening the page took about 380 ms, showing 50 more songs took about 230 ms, and selecting a saved song took about 120 ms. Everything in the section was redrawn on every click, play or pause. The page only draws the saved songs you can see, so opening, scrolling, selecting and playing stay fast even with 300 saved songs. ([#887](https://github.com/isaaclins/wax/issues/887), [#897](https://github.com/isaaclins/wax/pull/897))

### Improved

- On an artist page, the arrow keys stopped at the top songs, and ↩ did nothing when a saved song was selected. The saved songs take part in the same selection as the top songs, so the arrow keys reach them and ↩ plays a selected saved song. ([#887](https://github.com/isaaclins/wax/issues/887), [#897](https://github.com/isaaclins/wax/pull/897))
- The saved songs on an artist page had no dividers between them, unlike the Tracks above. The saved songs have the same thin dividers as the Tracks, and the rest of the page looks the same. ([#887](https://github.com/isaaclins/wax/issues/887), [#897](https://github.com/isaaclins/wax/pull/897))

## [0.8.149] - 2026-12-02

### Improved

- While you hold the lyrics to fix their timing in the full pop-out, each line step took about 50 ms and briefly showed two highlight boxes, two labels and ghosted lines. Every visible line was rebuilt on each step. The highlight morphs from one line to the next, with no duplicate boxes, labels or ghosting, and the lines keep their look. ([#879](https://github.com/isaaclins/wax/issues/879), [#895](https://github.com/isaaclins/wax/pull/895))

## [0.8.148] - 2026-12-02

### Fixed

- When Spotify never answered a skip, the player bar went back to how it looked before the skip. A pause pressed during the skip preview was undone on screen, so the bar showed playing, and the progress bar jumped back to where the song was when Next was pressed. A held report also showed up to 5 seconds behind, and as playing even if the song had been paused. When Spotify doesn't answer a skip, the bar keeps your pause and shows the song at the position it has reached. ([#709](https://github.com/isaaclins/wax/issues/709), [#890](https://github.com/isaaclins/wax/pull/890))

## [0.8.147] - 2026-12-02

### Fixed

- After signing out of Music and into a different Apple Account without quitting Wax, creating a playlist could make the new playlist vanish from the list if the new library had a playlist with the same name. Wax was comparing against the old account's playlists. Wax forgets the old account's playlists when the Apple Music account changes, so a new playlist stays in the list. ([#712](https://github.com/isaaclins/wax/issues/712), [#892](https://github.com/isaaclins/wax/pull/892))

## [0.8.146] - 2026-12-02

### Fixed

- The In your library section on an Apple Music artist page stopped at 20 albums and 50 songs, so the rest of what you had saved from that artist could not be reached. A Show more from your library button under the section reveals the rest, 50 songs and 20 albums at a time, until everything saved from the artist is on the page. ([#690](https://github.com/isaaclins/wax/issues/690), [#878](https://github.com/isaaclins/wax/pull/878))

### Behind the scenes

- On a full latency test run, Next song (⇧⌘→) and the sidebar toggle (⌘S) sometimes took just over 50 ms, and neither was listed as a known slow interaction, so the run failed. Both are listed as known slow interactions with their measured times, so the full latency run passes again. ([#873](https://github.com/isaaclins/wax/issues/873), [#876](https://github.com/isaaclins/wax/pull/876))

## [0.8.145] - 2026-12-02

### Fixed

- An artist you only have uploads from, whose name is shared by another Apple Music artist, could open that other artist's releases and top songs instead of your saved artist's page. Your saved page stays put unless the Apple Music artist clearly matches one of your saved albums. ([#691](https://github.com/isaaclins/wax/issues/691), [#881](https://github.com/isaaclins/wax/pull/881))

### Improved

- Reopening an artist that Apple Music has no match for repeated the whole catalog search every time. A confirmed no-match is remembered for an hour, so reopening that artist is quick. ([#691](https://github.com/isaaclins/wax/issues/691), [#881](https://github.com/isaaclins/wax/pull/881))

## [0.8.144] - 2026-12-02

### Fixed

- After going back to a previous song, Up next could drop songs when the playlist had the song showing on the player bar twice. It cut off everything before the second copy until Spotify caught up. Up next keeps all of its songs after a previous, even when the playlist has the same song more than once. ([#708](https://github.com/isaaclins/wax/issues/708), [#888](https://github.com/isaaclins/wax/pull/888))

## [0.8.143] - 2026-12-02

### Fixed

- The "In your library" section on an Apple Music artist page listed saved songs by other artists whenever a saved compilation or collab album was filed under that artist. Saving one compilation song could fill the page with unrelated saved songs. The section lists only the saved songs that credit this artist, including songs where the artist is a featured guest in the title. ([#692](https://github.com/isaaclins/wax/issues/692), [#883](https://github.com/isaaclins/wax/pull/883))

## [0.8.142] - 2026-12-02

### Fixed

- In playlists with thousands of songs, the menu bar's Add to Queue and Pin items were recalculated on every selection update, even when the selected songs had not changed. That was wasted work on the main thread, which made large playlists feel heavier to click through. The menu bar items are only recalculated when the selected songs actually change. ([#698](https://github.com/isaaclins/wax/issues/698), [#884](https://github.com/isaaclins/wax/pull/884))

### Behind the scenes

- Some window resize tests could check the result before work on the main thread had finished, so a check that said nothing re-rendered could pass without really testing it. The resize test helpers now wait for main-thread work to finish before they run their checks. ([#695](https://github.com/isaaclins/wax/issues/695), [#885](https://github.com/isaaclins/wax/pull/885))

## [0.8.141] - 2026-12-02

### Fixed

- When you let go of a held lyric in the pop-out window or its one-line strip, the whole pop-out redrew, including the header, transport controls and background. The strip took 52 to 62 ms after release, over the 50 ms mark. Letting go only redraws the lyrics, so the strip's release now takes about 36 to 38 ms. ([#867](https://github.com/isaaclins/wax/issues/867), [#880](https://github.com/isaaclins/wax/pull/880))

## [0.8.140] - 2026-12-02

### Fixed

- At full window size, opening the lyrics with ⌥⌘L sometimes took 50 to 56 ms. The lyrics caught up with the song in the same frame they appeared, which added the delay. Opening the lyrics with ⌥⌘L now takes under 50 ms at full window size, and they still fade in and land on the current line as before. ([#870](https://github.com/isaaclins/wax/issues/870), [#704](https://github.com/isaaclins/wax/issues/704), [#877](https://github.com/isaaclins/wax/pull/877))

## [0.8.139] - 2026-12-02

### Fixed

- In Apple Music mode, a song you added to a playlist kept showing at the end of it after someone removed it on another device. It stayed there until a 12-hour timer ran out. Once a playlist update shows the song is gone, it disappears right away. ([#686](https://github.com/isaaclins/wax/issues/686), [#875](https://github.com/isaaclins/wax/pull/875))
- At launch, a player check during the first sign-in retry could say "This Spotify session is missing permissions" before the calm waiting message appeared. The permission check reads the saved grant, so that message no longer shows at launch while Spotify is being reached. ([#623](https://github.com/isaaclins/wax/issues/623), [#846](https://github.com/isaaclins/wax/issues/846), [#845](https://github.com/isaaclins/wax/pull/845))

### Improved

- While Spotify was busy or you were offline, the player bar showed an orange warning triangle as if something had broken, even though it reconnects by itself. It shows a grey clock with "Waiting for Spotify" instead, and Reconnect stays available. ([#623](https://github.com/isaaclins/wax/issues/623), [#846](https://github.com/isaaclins/wax/issues/846), [#845](https://github.com/isaaclins/wax/pull/845))
- While Spotify was busy or you were offline, pinned items showed "Could not load your pinned items" with Retry, and Home rows showed warning triangles with Retry, although both fill in by themselves. Pins show what they have or nothing, and Home says once, calmly, that its rows fill in when Spotify is back. The warnings no longer flash back while the rows reload. ([#623](https://github.com/isaaclins/wax/issues/623), [#846](https://github.com/isaaclins/wax/issues/846), [#845](https://github.com/isaaclins/wax/pull/845))

### Behind the scenes

- The latency probe did not time the lyrics timing hold, so changes to it could not be measured before and after. The probe now times dragging lyrics to adjust their timing and letting go, in the lyrics view, the full pop-out and the one-line pop-out strip, and the docs list the results. ([#858](https://github.com/isaaclins/wax/issues/858), [#869](https://github.com/isaaclins/wax/pull/869))

## [0.8.138] - 2026-12-02

### Fixed

- With Sync Library turned off in Music's settings and a library in iCloud, the sidebar and Liked Songs showed loading for up to 5 minutes, then said there were no playlists or liked songs, with no hint why. Wax now says straight away that Sync Library is off and where to turn it on in Music's settings. ([#661](https://github.com/isaaclins/wax/issues/661), [#865](https://github.com/isaaclins/wax/pull/865))
- The sidebar message was cut down to one line, so most of its text never showed. The sidebar message now wraps onto as many lines as it needs, so you can read all of it. ([#661](https://github.com/isaaclins/wax/issues/661), [#865](https://github.com/isaaclins/wax/pull/865))

## [0.8.137] - 2026-12-02

### Fixed

- When Autoplay added a song to the Apple Music queue right after you added one yourself, the two could land back to back and stop the song that was playing. Each queue add now waits until the previous one has been taken in, so the playing song keeps playing. ([#625](https://github.com/isaaclins/wax/issues/625), [#844](https://github.com/isaaclins/wax/pull/844))
- When a new album started while an Autoplay add was still pending, the next Add to Queue could wait up to two seconds behind it. Adds no longer wait behind a pending Autoplay add from before a new album started. ([#625](https://github.com/isaaclins/wax/issues/625), [#844](https://github.com/isaaclins/wax/pull/844))

### New

- In the one-line lyrics strip of the pop-out window, right-click and hold did nothing, so the timing of a song could not be fixed there, and Reset timing was missing. Right-click and hold in the strip moves through the lines to fix timing, and a short right-click offers Reset timing. ([#643](https://github.com/isaaclins/wax/issues/643), [#856](https://github.com/isaaclins/wax/pull/856))

### Behind the scenes

- The GitHub Actions build checks used an outdated actions/checkout (4.4.0) and an older upload-artifact. The workflows use actions/checkout 7.0.1 and the newer upload-artifact. ([#871](https://github.com/isaaclins/wax/pull/871))

## [0.8.136] - 2026-12-02

### Improved

- Any change in Settings, such as Light or Dark, a toggle or the lyrics size, made the whole app redraw. Switching Light or Dark or the language took about 160 to 180 ms to show on screen. A settings change or a language change now redraws only what it touches, so the change appears sooner. ([#796](https://github.com/isaaclins/wax/issues/796), [#838](https://github.com/isaaclins/wax/pull/838))
- Light, Dark and System were applied window by window, so Settings and the menu bar could lag behind the main window after a change. Light, Dark and System apply to every window, Settings and the menus in one pass. ([#796](https://github.com/isaaclins/wax/issues/796), [#838](https://github.com/isaaclins/wax/pull/838))
- The pop-out lyrics window always followed macOS's Light or Dark setting and ignored the one in Wax. The pop-out lyrics window follows Wax's Light or Dark setting, and its lyrics keep their dark background. ([#796](https://github.com/isaaclins/wax/issues/796), [#838](https://github.com/isaaclins/wax/pull/838))

## [0.8.135] - 2026-12-02

### Fixed

- On an Apple Music album page, the small check after each song's title didn't change when I saved a song to my library or removed one from the row's menu. It stayed as it was until I opened the album again. The check moves as soon as I pick Save to Library or Remove from the menu, and goes back if the change fails. ([#668](https://github.com/isaaclins/wax/issues/668), [#868](https://github.com/isaaclins/wax/pull/868))
- Adding or removing a whole album from my library didn't update the checks on the album page I had open, so they stayed as they were until I reopened it. Adding or removing the open album marks or clears the checks on all its songs at once, and puts them back if the change fails. ([#668](https://github.com/isaaclins/wax/issues/668), [#868](https://github.com/isaaclins/wax/pull/868))

## [0.8.134] - 2026-12-02

### Fixed

- In a long playlist, going from a range of selected songs back to one (↓, or clicking a song below the range) took 52 to 71 ms, and ⇧↓ took up to 58 ms. Every row redrew its track number and its whole body on each selection change. Each row only updates its selection marks when the selection changes, so the selection moves quickly again. ([#837](https://github.com/isaaclins/wax/issues/837), [#843](https://github.com/isaaclins/wax/pull/843))

### Behind the scenes

- The localization check missed text with values pasted in, such as a track number, when the call or the text sat on another line. Several translation keys made this way were no longer used. The check now catches these cases and the unused keys are removed. ([#837](https://github.com/isaaclins/wax/issues/837), [#843](https://github.com/isaaclins/wax/pull/843))

## [0.8.133] - 2026-12-02

### Fixed

- When the Spotify player started, Wax put back your saved volume but dropped any error silently. If Spotify refused the change, the player started at a different volume than the slider, and the log gave no reason. A failed volume restore now writes one line to the log with the error code and the saved volume, and the slider keeps the saved value until the player reports its real volume. ([#632](https://github.com/isaaclins/wax/issues/632), [#848](https://github.com/isaaclins/wax/pull/848))

### Behind the scenes

- Pinned CI actions and the Xcode version had no update check, so they could go stale without anyone noticing. Nothing also stopped the workflows from drifting to different Xcode versions. Dependabot checks the pinned actions monthly and groups the updates into one pull request, and a test fails when the pins or Xcode versions drift. The CI docs explain how to bump the Xcode pin. ([#659](https://github.com/isaaclins/wax/issues/659), [#854](https://github.com/isaaclins/wax/pull/854))

## [0.8.132] - 2026-12-02

### Fixed

- With an Apple Music subscription that can't play, or when that's unknown, Wax asked Apple for a fresh sign-in check every time it came back to the front. Each check was a round trip to Apple, even when nothing had changed. Wax reuses a recent sign-in answer when you switch back from other apps, and asks Apple again only when the answer could have changed. ([#666](https://github.com/isaaclins/wax/issues/666), [#855](https://github.com/isaaclins/wax/pull/855))

## [0.8.131] - 2026-12-02

### Fixed

- When a song was playing and you opened the pop-out lyrics, they sometimes stayed scrolled to the top, with the current line near the bottom, until the next line started. Opening the main lyrics view could do the same. The current line is centred as soon as the lyrics open, even if the window changes size while it opens. ([#644](https://github.com/isaaclins/wax/issues/644), [#857](https://github.com/isaaclins/wax/pull/857))

### Behind the scenes

- Three hang-watch tests really blocked the main thread for up to a second and a half, so on a busy machine Xcode sometimes marked the whole test run as hung and failed it for no reason related to the change. The tests simulate the wait instead, taking only milliseconds of real time, so Xcode no longer aborts the run because of them. ([#853](https://github.com/isaaclins/wax/issues/853), [#859](https://github.com/isaaclins/wax/pull/859))

## [0.8.130] - 2026-12-02

### Fixed

- When the log file filled up a second time in one session and moving the full file aside failed, the older part of the log had already been deleted, so both parts were lost. The older part is only deleted once the move succeeds, and it is put back if the app quits in between. ([#636](https://github.com/isaaclins/wax/issues/636), [#849](https://github.com/isaaclins/wax/pull/849))

### Behind the scenes

- Log lines for Apple Music reads, Spotify player requests and volume changes had no tests, so a leaked address, a leaked token or a doubled line could slip in unnoticed. Each of these log lines is now checked against the real log file, including the failure cases. ([#636](https://github.com/isaaclins/wax/issues/636), [#849](https://github.com/isaaclins/wax/pull/849))
- A paused sign-in that retried and failed again was logged as if it had been paused a second time. The log now says the sign-in was kept paused. ([#636](https://github.com/isaaclins/wax/issues/636), [#849](https://github.com/isaaclins/wax/pull/849))

## [0.8.129] - 2026-12-02

### Fixed

- Pinning a result in the command palette with ⌘↩ was slow, taking 70 to 80 milliseconds, while opening the same result with Return took about 48. Each pin made large parts of the app redraw before the pin showed. Pinning from the command palette with ⌘↩ now shows the pin about as fast as opening a result with Return. ([#797](https://github.com/isaaclins/wax/issues/797), [#834](https://github.com/isaaclins/wax/pull/834))

### Behind the scenes

- The long-list test's click helper selected rows itself whenever a posted click didn't select them, so a real click bug could pass without a failure, and one keyboard check was quietly skipped. A click that doesn't select its row now fails the test; only GitHub's CI runners, where posted clicks never arrive, get the fallback. ([#748](https://github.com/isaaclins/wax/issues/748), [#804](https://github.com/isaaclins/wax/pull/804))
- The check that a click on a song gives the song table keyboard focus was switched off, so a focus regression would go unnoticed. The test now moves the keyboard to the sidebar and checks that clicking a song brings it back to the table. ([#748](https://github.com/isaaclins/wax/issues/748), [#804](https://github.com/isaaclins/wax/pull/804))
- The long-list test's song ids looked like those of another test, so that test could count rows left over from this one. The long-list songs now have their own ids, long-list-0 to long-list-1999. ([#748](https://github.com/isaaclins/wax/issues/748), [#804](https://github.com/isaaclins/wax/pull/804))

## [0.8.128] - 2026-12-02

### Improved

- Each new volume value re-rendered the whole player bar and every view that watches the player, though only the volume slider shows the volume. A volume change redraws only the volume slider, so the rest of the player bar stays as it is. ([#798](https://github.com/isaaclins/wax/issues/798), [#822](https://github.com/isaaclins/wax/pull/822))

### Behind the scenes

- The three screenshot staging tests that check signing and staging failed whenever another process was using port 43900, such as screenshot mode in another checkout. They stopped at the port check before reaching what they test. The tests use their own free port and simulate a busy 43900, so they pass whether or not that port is in use. ([#841](https://github.com/isaaclins/wax/issues/841), [#842](https://github.com/isaaclins/wax/pull/842))
- CI's Release latency job only timed a few player bar clicks, so long-list scrolling, clicking, shift-click, Select All and flicks in a 1,000-song playlist were not checked on every change. The Release latency job now also times those long-list interactions in a 1,000-song playlist, so a slowdown there gets caught. ([#749](https://github.com/isaaclins/wax/issues/749), [#830](https://github.com/isaaclins/wax/pull/830))

## [0.8.127] - 2026-12-02

### Fixed

- The sidebar notice about pins that couldn't be read came back on every launch, even when nothing had changed since the last one. The notice is said once per file, and a launch with the same pins file says nothing new. ([#619](https://github.com/isaaclins/wax/issues/619), [#836](https://github.com/isaaclins/wax/pull/836))
- A settings.json that is a link to a folder which doesn't exist yet could be turned into a plain file. The link stays a link. Wax runs on its defaults and writes nothing until the folder exists. ([#619](https://github.com/isaaclins/wax/issues/619), [#836](https://github.com/isaaclins/wax/pull/836))

### New

- The sidebar notice about unreadable pins had no way to get rid of it. The notice has Dismiss and Reveal in Finder buttons, like the one in Settings. Dismissing hides only that notice, and a save-failure notice stays until saving works again. ([#619](https://github.com/isaaclins/wax/issues/619), [#836](https://github.com/isaaclins/wax/pull/836))

### Improved

- Settings showed only the first shortcut that was off in the keyboard file, so the others stayed hidden. Settings lists every shortcut that is off, with its command and keys as the file has them. ([#619](https://github.com/isaaclins/wax/issues/619), [#836](https://github.com/isaaclins/wax/pull/836))
- When some pins couldn't be read and no copy could be made, the sidebar said the pins "couldn't be read or copied". The notice says that some pins couldn't be read, so changes to your pins aren't saved. ([#619](https://github.com/isaaclins/wax/issues/619), [#836](https://github.com/isaaclins/wax/pull/836))

### Behind the scenes

- The embed-driver build step printed "embedded" and reported success even when copying or signing the driver had failed. The sign-driver check could also miss a missing team identifier. Both build steps stop with an error when copying, signing or reading the signature fails. ([#600](https://github.com/isaaclins/wax/issues/600), [#827](https://github.com/isaaclins/wax/pull/827))
- The screenshot script ignored a failed backup of the real app preferences, then could delete them when it stopped. The script stops before changing anything if the backup fails, and it never deletes the real preferences without a backup to restore them from. ([#600](https://github.com/isaaclins/wax/issues/600), [#827](https://github.com/isaaclins/wax/pull/827))
- A failed notarization or disk image step left full copies of the app in the temp folder on every try. The release script puts all its temporary files in one folder and removes it on any failure or interrupt. ([#600](https://github.com/isaaclins/wax/issues/600), [#827](https://github.com/isaaclins/wax/pull/827))
- Bad window frame or key input to the screenshot script crashed it or failed only after the app had started. The script checks the window frame and key arguments before it starts anything and reports a clear error. ([#600](https://github.com/isaaclins/wax/issues/600), [#827](https://github.com/isaaclins/wax/pull/827))
- The docs did not say what the Sparkle update settings do. The release docs explain that updates are checked every 4 hours, downloaded in the background, and installed on quit unless automatic install is turned off. ([#600](https://github.com/isaaclins/wax/issues/600), [#827](https://github.com/isaaclins/wax/pull/827))

## [0.8.126] - 2026-12-02

### Fixed

- When you press a new shortcut in Settings' Keyboard page, the field took about a tenth of a second to show the new keys. That is noticeably laggy for a simple keypress. The new keys appear almost the moment you press them, in about 20 to 30 milliseconds. ([#815](https://github.com/isaaclins/wax/issues/815), [#835](https://github.com/isaaclins/wax/pull/835))

## [0.8.125] - 2026-12-02

### Fixed

- When Spotify asked the app to wait before retrying a change, such as adding a song to a playlist, the app retried after a fixed 8 seconds or read the wait wrong. A negative wait time could crash the app. Changes wait out the full time Spotify asks for and don't retry early, and a bad wait value no longer crashes the app. ([#601](https://github.com/isaaclins/wax/issues/601), [#828](https://github.com/isaaclins/wax/pull/828))

### Improved

- The app followed the next-page links that Spotify and Apple Music send to any web address, and attached the Spotify login to requests sent there. Nothing a person could see was going wrong, but it was a real exposure. Next-page links are only followed when they stay on Spotify's or Apple Music's own servers. ([#601](https://github.com/isaaclins/wax/issues/601), [#828](https://github.com/isaaclins/wax/pull/828))
- Long Spotify lists such as playlists, Liked Songs and followed artists kept loading page after page with no limit. A chain of links that kept repeating could grow memory without end. These lists stop loading at 100,000 items. ([#601](https://github.com/isaaclins/wax/issues/601), [#828](https://github.com/isaaclins/wax/pull/828))
- A chain of Apple Music catalog pages that only repeated the same items could keep loading forever. Apple Music catalog lists stop after 200 pages, and library album tracks stop after 100 batches. ([#601](https://github.com/isaaclins/wax/issues/601), [#828](https://github.com/isaaclins/wax/pull/828))

### Behind the scenes

- Each Spotify request read the Retry-After wait time with its own slightly different code, so the same fix had to be made in several places. All Spotify requests share one reader for the wait time. ([#601](https://github.com/isaaclins/wax/issues/601), [#828](https://github.com/isaaclins/wax/pull/828))
- The release-notes check rejected any line with a square bracket, so a line naming the Back shortcut (⌘[) made the whole release fall back to bare PR titles. Only real Markdown links are rejected, so shortcuts with brackets such as ⌘[ and ⌘] pass the check. ([#829](https://github.com/isaaclins/wax/issues/829), [#832](https://github.com/isaaclins/wax/pull/832))

## [0.8.124] - 2026-12-02

### Fixed

- After you clicked Cancel on the Spotify sign-in, clicking Connect again did nothing. If a sign-in got stuck, Connect stayed dead until you quit Wax. Connect works again right after Cancel, and a stuck sign-in no longer blocks the next one. ([#594](https://github.com/isaaclins/wax/issues/594), [#831](https://github.com/isaaclins/wax/pull/831))
- Something else on your Mac that connected to Wax's sign-in port could end a Spotify sign-in, and whatever text it sent could appear on the connect screen. Only Spotify's own redirect can end a sign-in, and a refused sign-in shows a plain sentence instead of Spotify's raw error text. ([#594](https://github.com/isaaclins/wax/issues/594), [#831](https://github.com/isaaclins/wax/pull/831))

## [0.8.123] - 2026-12-02

### Fixed

- Updating from an older version only showed the notes of the newest release. Updating from 0.8.83 to 0.8.88 never showed the changes from 0.8.84 to 0.8.87, such as the faster ⌘S sidebar and the removed equalizer driver. The update window lists the notes of every version you skipped, newest first, each under its version number. ([#764](https://github.com/isaaclins/wax/issues/764), [#812](https://github.com/isaaclins/wax/pull/812))

## [0.8.122] - 2026-12-02

### Fixed

- In Apple Music mode, a song you unliked and then added back to a playlist with no pending edits could show in the wrong place, at the front, or twice. This lasted until Apple's copy arrived, which can take about half an hour. The song shows once, at the end of the playlist, for the whole time until the library catches up. ([#569](https://github.com/isaaclins/wax/issues/569), [#813](https://github.com/isaaclins/wax/pull/813))

### Behind the scenes

- No test replayed the reads between an unlike and an add back, or a mix of Music app edits with changes from another device. The sequence was not checked on every read. New tests replay both sequences and check every read in between. ([#569](https://github.com/isaaclins/wax/issues/569), [#813](https://github.com/isaaclins/wax/pull/813))

## [0.8.121] - 2026-12-02

### Fixed

- In a long playlist that had just been opened, the first click on a song took about 55 milliseconds to show its selection, slower than the other clicks. The table also did not always take keyboard focus with that first click. The first click shows its selection as fast as the later ones, and the song table takes keyboard focus right away. ([#689](https://github.com/isaaclins/wax/issues/689), [#713](https://github.com/isaaclins/wax/pull/713))
- After a double-click, the click that followed could fail to select its row, because the table was still waiting for a mouse-up that had already happened. Every click selects its row right away, and a double-click still plays the selected song. ([#689](https://github.com/isaaclins/wax/issues/689), [#713](https://github.com/isaaclins/wax/pull/713))
- The first right-click on a song showed the Liked Songs item greyed out, because the menu only checked whether the song was liked after it had already opened. The song menu knows whether the song is liked from the first right-click, so the Liked Songs item is right at once. ([#689](https://github.com/isaaclins/wax/issues/689), [#713](https://github.com/isaaclins/wax/pull/713))

### Behind the scenes

- Some language-switch tests checked the value a view reads instead of the view itself, so putting the old value back still passed. The lookup counter was shared across the whole process, so a leftover task from another test could make the compare test fail under load. Each language-switch path has a test that renders the view and fails if it shows the old language, and the lookup count only counts lookups made inside its own test. ([#577](https://github.com/isaaclins/wax/issues/577), [#826](https://github.com/isaaclins/wax/pull/826))

## [0.8.120] - 2026-12-02

### Improved

- Say that Spotify's own Autoplay takes over while it's on. ([#781](https://github.com/isaaclins/wax/issues/781), [#808](https://github.com/isaaclins/wax/pull/808))

## [0.8.119] - 2026-12-02

### Fixed

- If you switched the app's language while a command palette search was waiting out a Spotify rate limit, the results Spotify had already sent kept their old-language subtitles, such as "Artist" or "Playlist", until the wait ended and you searched again. Those subtitles now change to the new language right away, without asking Spotify again. ([#576](https://github.com/isaaclins/wax/issues/576), [#825](https://github.com/isaaclins/wax/pull/825))

## [0.8.118] - 2026-12-02

### Improved

- Shuffle and repeat show within 30-34 ms: no menu bar search, no whole-window redraw. ([#730](https://github.com/isaaclins/wax/issues/730), [#675](https://github.com/isaaclins/wax/issues/675), [#674](https://github.com/isaaclins/wax/issues/674), [#758](https://github.com/isaaclins/wax/pull/758))
- Time changing a shortcut in Settings, and say how the rest of #680's list is checked. ([#800](https://github.com/isaaclins/wax/issues/800), [#818](https://github.com/isaaclins/wax/pull/818))

## [0.8.117] - 2026-12-02

### Fixed

- The in-memory cache for Apple Music playlists could drop the playlist you had just opened, because it ranked uses by the clock. Two uses in the same moment, or a clock set back, scrambled that order, so the playlist had to be loaded from Apple Music again. The cache keeps its own count of uses, so the playlist you just opened stays cached. ([#565](https://github.com/isaaclins/wax/issues/565), [#811](https://github.com/isaaclins/wax/pull/811))
- Artist album lists and playlist song counts could be thrown out right after they were loaded if the Mac's clock was set back. They then had to be fetched again. These caches now drop the entry that was stored first, whatever the clock says. ([#565](https://github.com/isaaclins/wax/issues/565), [#811](https://github.com/isaaclins/wax/pull/811))

### Behind the scenes

- The equalizer documentation said coreaudiod runs as a root daemon. It actually runs as the _coreaudiod user, which is why the app and the driver share fixed temp paths. The table in the equalizer docs now says coreaudiod runs as the _coreaudiod user, not root. ([#809](https://github.com/isaaclins/wax/issues/809), [#816](https://github.com/isaaclins/wax/pull/816))

## [0.8.116] - 2026-12-02

### Fixed

- Dragging the scrubber while a seek was still on its way to Spotify sent every position in between. The song could jump back to an old position for a moment, and the extra requests counted against Spotify's rate limit. Only the first seek and the latest one are sent, so the song no longer jumps back to stale positions. ([#559](https://github.com/isaaclins/wax/issues/559), [#810](https://github.com/isaaclins/wax/pull/810))

### Behind the scenes

- The docs gave an out-of-date reason for why Wax runs without the App Sandbox and did not say which feature needs it off. The docs now explain that the equalizer is what needs the App Sandbox off, and why. ([#387](https://github.com/isaaclins/wax/issues/387), [#806](https://github.com/isaaclins/wax/pull/806))
- Release notes were one vague line with no link to the issue or pull request, and releases that changed nothing in the app still offered an update that said small fixes were made behind the scenes. Release notes now say what was wrong, link the issue and pull request, and releases that change nothing in the app are not offered as updates. ([#763](https://github.com/isaaclins/wax/issues/763), [#803](https://github.com/isaaclins/wax/pull/803))

## [0.8.115] - 2026-12-02

### Fixed

- Pressing play or pause was getting slow, around 45 to 50 ms, and with a 1000-song playlist open it went over 50 ms in some runs. The player bar re-measured all of its parts several times on every press. The player bar works out its layout once per width and reuses it, so play and pause respond in about 30 to 40 ms. ([#726](https://github.com/isaaclins/wax/issues/726), [#795](https://github.com/isaaclins/wax/pull/795))

## [0.8.114] - 2026-12-02

### Behind the scenes

- The three skip-preview tests decided between going back a song and restarting it by reading the real clock. On a busy machine, more than a second could pass between the test's setup and its press, so the tests failed at random. The decision reads the position from the same clock the tests run on, so the tests give the same result however long they take. ([#707](https://github.com/isaaclins/wax/issues/707), [#787](https://github.com/isaaclins/wax/pull/787))

## [0.8.113] - 2026-12-02

### Behind the scenes

- Right-click menus, the scrubber and volume slider, the command palette, the service switcher, Play Now in the queue and Settings had never been timed by the latency test, so nobody knew whether they stayed within 50 ms. The test also stopped after a fixed time limit, even while a run was still making progress. The latency test now times twelve more everyday interactions and waits as long as each step keeps making progress, stopping only when a step gets stuck. Seven of the new timings are over 50 ms and are tracked for follow-up. ([#680](https://github.com/isaaclins/wax/issues/680), [#801](https://github.com/isaaclins/wax/pull/801))

## [0.8.112] - 2026-12-02

### Behind the scenes

- Nothing checked that song rows in playlists, artist pages and Home offer VoiceOver's show-menu action. Moving the song menu to the whole table would quietly remove that action from each row. A new test fails if a song row loses VoiceOver's show-menu action, so that change cannot slip through unnoticed. ([#729](https://github.com/isaaclins/wax/issues/729), [#792](https://github.com/isaaclins/wax/pull/792))

## [0.8.111] - 2026-12-02

### Behind the scenes

- The speed test build failed to link on main, so no speed test could run. Tests could see a SwiftUI internal type that the optimized Release test build couldn't find. The toast is now a named modifier that the tests can see, so the Release test build links again and the speed tests run. ([#782](https://github.com/isaaclins/wax/issues/782), [#786](https://github.com/isaaclins/wax/pull/786))
- Nothing in CI built the Release test bundle, so a link failure like this only showed up on someone's Mac. The latency job in CI now also builds the Release test bundle, so this kind of failure shows up on main. ([#782](https://github.com/isaaclins/wax/issues/782), [#786](https://github.com/isaaclins/wax/pull/786))

## [0.8.110] - 2026-12-02

### Fixed

- In a library playlist or saved album opened soon after launch, the rows stayed on Apple Music's plain library artwork, such as the black and white tile, when the library took longer to load. They only updated after something else redrew the list, even when the song's catalog cover was already known from Liked Songs. Those rows switch to the catalog cover as soon as the library finishes loading, without reopening the list. ([#745](https://github.com/isaaclins/wax/issues/745), [#794](https://github.com/isaaclins/wax/pull/794))

## [0.8.109] - 2026-12-02

### Fixed

- Pressing Space or the play/pause button took close to 50 ms to show the new state. Some presses took longer, and in one test run one press in 8 never showed at all. The player bar shows the new play or pause state about 10 ms sooner, well under 50 ms, and no press goes missing anymore. ([#678](https://github.com/isaaclins/wax/issues/678), [#788](https://github.com/isaaclins/wax/pull/788))
- When a song was paused, a long title stopped short even when the whole title fit beside the Paused label, and sometimes left a gap before Paused. The title now uses all the room up to the Paused label, and Paused sits right after the last letter of the title. ([#678](https://github.com/isaaclins/wax/issues/678), [#788](https://github.com/isaaclins/wax/pull/788))

## [0.8.108] - 2026-12-01

### Fixed

- After a ⇧-click upwards, the arrow keys carried on from the bottom of the selection instead of the song you clicked. After clicking song 10 and ⇧-clicking song 5, ⇧↓ selected 5 to 11 and ↓ jumped to 11. The arrow keys now carry on from the song you clicked, the way they do in a standard Mac list. ([#718](https://github.com/isaaclins/wax/issues/718), [#789](https://github.com/isaaclins/wax/pull/789))

## [0.8.107] - 2026-12-01

### Behind the scenes

- The latency test's sidebar-click step failed on GitHub's macOS runner in all 8 tries. The narrow runner window hid the sidebar, so the probe clicked a row in the page's own list instead. The step brings the sidebar back with ⌘S before it clicks, and a failed try now reports the window size and which panels are showing. ([#688](https://github.com/isaaclins/wax/issues/688), [#793](https://github.com/isaaclins/wax/pull/793))
- The sidebar-click step had no CI time in the latency baseline, so CI could not tell when it got slower. The step has a CI baseline time of 129 ms, and the latency docs explain where that number comes from. ([#688](https://github.com/isaaclins/wax/issues/688), [#793](https://github.com/isaaclins/wax/pull/793))

## [0.8.106] - 2026-12-01

### Fixed

- In Apple Music mode, queue rows past the first 25 songs cut the artist credit at every comma. A row credited "Tyler, The Creator & Kali Uchis" got a link called "Tyler", and clicking it searched for and opened a different artist who is just called Tyler. Each artist credit stays whole, so the link for "Tyler, The Creator" opens Tyler, The Creator, and the queue and the lyrics view's Next in Queue both behave this way. ([#639](https://github.com/isaaclins/wax/issues/639), [#779](https://github.com/isaaclins/wax/pull/779))

## [0.8.105] - 2026-12-01

### Fixed

- In German and Spanish, when a newer queue edit replaced a pending Apple Music request, the cancelled request could still pop up an error banner. A replaced Apple Music request now stays quiet in every language the app supports. ([#365](https://github.com/isaaclins/wax/issues/365), [#780](https://github.com/isaaclins/wax/pull/780))

### Behind the scenes

- The lint target reported thousands of formatting errors on main, and CI never checked formatting, so a clean checkout always failed lint. The formatting check passes on main and CI runs it on every pull request, so new violations fail the build. ([#365](https://github.com/isaaclins/wax/issues/365), [#780](https://github.com/isaaclins/wax/pull/780))

## [0.8.104] - 2026-12-01

### Fixed

- Pressing ⌘A in a playlist of 2,000 songs froze Wax for several seconds. Shift-clicking a range of songs was also slow. Select All and shift-click are much faster, and they select the same songs as before. ([#694](https://github.com/isaaclins/wax/issues/694), [#710](https://github.com/isaaclins/wax/pull/710))
- With many songs selected, opening the right-click menu repeated the same work for every selected row. The menu works out its details once per row, so it is much lighter with big selections. ([#694](https://github.com/isaaclins/wax/issues/694), [#710](https://github.com/isaaclins/wax/pull/710))

## [0.8.103] - 2026-11-26

### Fixed

- Opening or closing the lyrics with ⌥⌘L was sluggish, taking about 140 ms before the screen changed. Closing was the slower of the two, and the whole window redrew on every press. Opening and closing the lyrics now takes about 40 ms, because only the lyrics area changes and the page underneath stays put. ([#674](https://github.com/isaaclins/wax/issues/674), [#715](https://github.com/isaaclins/wax/pull/715))

## [0.8.102] - 2026-11-26

### New

- In Spotify mode there was no infinity button, so the queue could not keep adding similar songs on its own the way it does with Apple Music. Autoplay now works on Spotify too. It picks songs from the artists in your queue and from artists who share your playlists, and the queue panel says what it is using. ([#617](https://github.com/isaaclins/wax/issues/617), [#769](https://github.com/isaaclins/wax/pull/769))

## [0.8.101] - 2026-11-26

### Fixed

- When Autoplay's suggestions failed to load, the app wrote the full raw error into the log file. That dump included the artist it had searched for and the Apple Music user token, so the token ended up in the log. A failed Autoplay suggestion load is logged once with a short status, the Apple Music token is kept out of the log, and Autoplay's message says it added nothing and will try again with the next song. ([#631](https://github.com/isaaclins/wax/issues/631), [#775](https://github.com/isaaclins/wax/pull/775))

## [0.8.100] - 2026-11-26

### Fixed

- After rolling back an update, or when a second Mac on a newer build shared the same settings, saving a change here silently deleted any setting or pin detail this version didn't recognize. Nothing was kept or warned about. Settings and pin details written by a newer version are kept unchanged when you save here. ([#627](https://github.com/isaaclins/wax/issues/627), [#773](https://github.com/isaaclins/wax/pull/773))

## [0.8.99] - 2026-11-26

### Fixed

- When a Home section failed to load, it showed a line saying so but offered no way to try again. A failed Home section says why and has a Retry button. ([#608](https://github.com/isaaclins/wax/issues/608), [#770](https://github.com/isaaclins/wax/pull/770))
- When the queue could not be read, the orange card gave no way to retry. The queue panel shows one line with the title first, a Retry button when reading failed, and a Dismiss button. ([#608](https://github.com/isaaclins/wax/issues/608), [#770](https://github.com/isaaclins/wax/pull/770))
- Messages after a library edit, such as adding a track to a playlist, only appeared on some screens and often showed up late. They appear right away on every screen, failures carry a warning sign, and VoiceOver reads them out. ([#608](https://github.com/isaaclins/wax/issues/608), [#770](https://github.com/isaaclins/wax/pull/770))
- An artist page whose songs or extra sections failed to load looked like an artist with nothing on it. The page opens with whatever did load, under a banner that says what failed. ([#608](https://github.com/isaaclins/wax/issues/608), [#770](https://github.com/isaaclins/wax/pull/770))

### Improved

- Errors in Settings for keyboard shortcuts, the equalizer and the save-preset sheet were plain orange text. They use the same calm message line as the settings-file notices, with a warning sign and action buttons. ([#608](https://github.com/isaaclins/wax/issues/608), [#770](https://github.com/isaaclins/wax/pull/770))
- Cached-data notices had no Retry button, the sidebar repeated the same error above its list, and the sign-in error looked different from other errors. Cached-data notices can be retried, the sidebar shows each error once, and the sign-in error uses the same message line as the rest of the app. ([#608](https://github.com/isaaclins/wax/issues/608), [#770](https://github.com/isaaclins/wax/pull/770))

### Behind the scenes

- Errors were shown and logged through about 14 separate paths, so a failure could reach the screen without a log line, or the reverse. Every failure goes through one shared path that writes the log line and returns what to show. ([#608](https://github.com/isaaclins/wax/issues/608), [#770](https://github.com/isaaclins/wax/pull/770))

## [0.8.98] - 2026-11-26

### Fixed

- Spotify sign-in could stall for minutes. If a connection to the local sign-in callback opened and sent nothing, as a browser's speculative connection can, the wait had no time limit, so sign-in sat there until the browser gave up. A silent connection is dropped after 5 seconds and the sign-in callback still gets through, so sign-in finishes promptly. ([#771](https://github.com/isaaclins/wax/issues/771), [#774](https://github.com/isaaclins/wax/pull/774))

### Behind the scenes

- The Spotify sign-in loopback test could hang a whole test run for minutes when another test run was going on at the same time, and it could mark an unrelated presenter test as failed. The test waits on an explicit signal with a 30 second bound and fails with the name of the step that stalled, so a test run can no longer hang on it. ([#771](https://github.com/isaaclins/wax/issues/771), [#774](https://github.com/isaaclins/wax/pull/774))

## [0.8.97] - 2026-11-26

### Fixed

- Opening Search with ⌘F took about 105 ms, and clicking a playlist in the sidebar about 78 ms, so page changes felt sluggish next to a 50 ms target. The app was redrawing the whole window and menus on every page change. Opening Search with ⌘F now takes about 40 ms, and a sidebar click about 50 ms, because only what changed is redrawn. ([#675](https://github.com/isaaclins/wax/issues/675), [#701](https://github.com/isaaclins/wax/pull/701))

## [0.8.96] - 2026-11-26

### Fixed

- When Autoplay's top suggestion failed to add the same way every time, it kept picking that same song first, failed again, and never added anything. The queue header could sit on "failed". A song that fails to add the same way twice is skipped for the rest of the session, and Autoplay moves on to the next suggestion so the queue keeps filling. A network outage still doesn't count against any song. ([#626](https://github.com/isaaclins/wax/issues/626), [#767](https://github.com/isaaclins/wax/pull/767))

## [0.8.95] - 2026-11-26

### Fixed

- On macOS 26, opening or closing the queue redrew the player controls and every song row on screen, even though nothing on them had changed. On a long playlist that meant hundreds of rows being redrawn for every press. Opening or closing the queue no longer redraws the player controls or the song rows on macOS 26. ([#751](https://github.com/isaaclins/wax/issues/751), [#761](https://github.com/isaaclins/wax/pull/761))

### Behind the scenes

- The redraw test skipped the player controls on macOS 26 and didn't count the song rows, so the problem could slip past CI. The redraw test checks the player controls and song rows strictly on every macOS version. ([#751](https://github.com/isaaclins/wax/issues/751), [#761](https://github.com/isaaclins/wax/pull/761))

## [0.8.94] - 2026-11-26

### Behind the scenes

- The security policy sent people to a private reporting form that was switched off, and no security checklist asked contributors about privileged code, file handling, outside data, secrets or dependencies in their pull requests. Some docs also linked to the old repo name. Private vulnerability reporting is on, and the policy, contributing guide and pull request template now ask the security questions for every change. ([#609](https://github.com/isaaclins/wax/issues/609), [#765](https://github.com/isaaclins/wax/pull/765))

## [0.8.93] - 2026-11-26

### Fixed

- Opening Settings with ⌘, lagged noticeably, taking about a tenth of a second before the window showed. Settings now appears in roughly 40 to 60 milliseconds on a quiet Mac, about two and a half times faster. ([#676](https://github.com/isaaclins/wax/issues/676), [#723](https://github.com/isaaclins/wax/pull/723))
- Every log line was also sent to the macOS system log marked as public, so any app that reads system logs could see searches, song names and device IDs. Wax's lines in the system log are marked private, so they no longer show these details there. ([#603](https://github.com/isaaclins/wax/issues/603), [#762](https://github.com/isaaclins/wax/pull/762))

### New

- There was no safe way to send a log with a bug report. The raw log files held searches, song and playlist IDs, device names and web addresses that people should not post publicly, yet Settings told people to attach them. Account, then Diagnostics, has a Save Copy of the Log option that writes one cleaned file, with personal details swapped for stand-ins, and the footer asks people to attach that copy instead of the raw files. ([#603](https://github.com/isaaclins/wax/issues/603), [#762](https://github.com/isaaclins/wax/pull/762))

### Behind the scenes

- Text from outside, such as an error message or a server response, could contain line breaks that wrote fake lines into the log file, making it hard to read or trust. Every log entry is now exactly one line, with line breaks and control characters escaped. ([#603](https://github.com/isaaclins/wax/issues/603), [#762](https://github.com/isaaclins/wax/pull/762))

## [0.8.92] - 2026-11-26

### Improved

- Shuffle, repeat, Back and seek forward, the menu-bar shortcuts ⌥⌘S, ⌥⌘R, ⌘[ and ⌘→, were slower to update the screen than other keys. Every change rebuilt the menu bar in the same frame that showed it, so shuffle took about 65 ms. The menu bar now updates after the screen has changed, so these shortcuts respond faster. ([#677](https://github.com/isaaclins/wax/issues/677), [#730](https://github.com/isaaclins/wax/issues/730), [#722](https://github.com/isaaclins/wax/pull/722))

### Behind the scenes

- The latency test sent these four menu-bar shortcuts in a way the menu bar never received, so they never showed a result and could not be timed. The latency test now presses these shortcuts the way a user does and times how long each one takes to show. ([#677](https://github.com/isaaclins/wax/issues/677), [#730](https://github.com/isaaclins/wax/issues/730), [#722](https://github.com/isaaclins/wax/pull/722))

## [0.8.91] - 2026-11-26

### Fixed

- Long playlists stuttered while scrolling, especially with a fast trackpad flick and album covers still loading. In a playlist of about 2,000 songs, clicking or selecting a song also made the whole window redraw, so the response lagged. Scrolling a long playlist is much smoother, and clicking or selecting songs in it no longer redraws the whole window. ([#655](https://github.com/isaaclins/wax/issues/655), [#683](https://github.com/isaaclins/wax/pull/683))

## [0.8.90] - 2026-11-26

### Fixed

- Switching the equalizer on froze the whole app with a spinning beachball for up to about a minute and a half, especially right after an install. Changing the output device from the player's menu or Control Center could also hang for a moment. The app stays responsive while the equalizer starts, and the Equalizer page shows "Starting…" until it is ready. ([#604](https://github.com/isaaclins/wax/issues/604), [#755](https://github.com/isaaclins/wax/pull/755))
- With the equalizer on, the app showed no window at launch until the equalizer driver was ready, which could take a long time. The window appears right away at launch, and the equalizer starts in the background. ([#604](https://github.com/isaaclins/wax/issues/604), [#755](https://github.com/isaaclins/wax/pull/755))

## [0.8.89] - 2026-11-26

### Fixed

- When an edit to a playlist or your likes stopped part way, Spotiglass only said it had failed. Adding 101 songs where the second batch failed left 100 in the playlist while the screen showed none, and trying again could add the first songs twice. A failed edit now says how many songs went through, and the playlist on screen matches your library. ([#596](https://github.com/isaaclins/wax/issues/596), [#702](https://github.com/isaaclins/wax/pull/702))
- When moving songs to another playlist stopped part way, the destination could get some of the songs while the source playlist still showed all of them, and the screen did not reflect either change. If adding to the destination stops part way, nothing is removed from the source, and the note says how many songs were added. ([#596](https://github.com/isaaclins/wax/issues/596), [#702](https://github.com/isaaclins/wax/pull/702))
- If adding songs to a new playlist failed, the playlist was still created, but Spotiglass didn't show it and it appeared as an empty playlist on the next refresh. The new playlist shows up right away, with a note saying how many songs could be added. ([#596](https://github.com/isaaclins/wax/issues/596), [#702](https://github.com/isaaclins/wax/pull/702))

## [0.8.88] - 2026-11-26

### Fixed

- Opening and closing the queue with ⌥⌘Q, or the toolbar button, was slow. Every press redrew the whole window, including the sidebar, the song list and the player bar, even though only the queue and the page width change. Closing the queue now takes under 50 ms. Opening it is faster too, though still a little over 50 ms. ([#673](https://github.com/isaaclins/wax/issues/673), [#705](https://github.com/isaaclins/wax/pull/705))

## [0.8.87] - 2026-11-26

### Fixed

- With the equalizer on and the sound going to a USB DAC or to a monitor over HDMI or DisplayPort, the volume keys and the menu bar slider moved, but the music stayed at full volume. The volume keys and slider now change the level on those outputs too, with a short smooth fade instead of a click. ([#605](https://github.com/isaaclins/wax/issues/605), [#756](https://github.com/isaaclins/wax/pull/756))

### Improved

- The volume slider's decibel readout did not match how loud a level actually sounds, so the same slider position could play much louder on a DAC than on speakers. The same slider position now gives about the same loudness on every output. ([#605](https://github.com/isaaclins/wax/issues/605), [#756](https://github.com/isaaclins/wax/pull/756))

## [0.8.86] - 2026-11-26

### Fixed

- If the equalizer was on during a restart, the Mac's sound output could stay on Spotiglass EQ, a device that plays nothing. No app made any sound until someone picked another output by hand. Deleting Wax with the equalizer on could leave the Mac silent in the same way. When the equalizer driver has nowhere to send sound, it plays through the built-in speakers or the first other output available, so the Mac always has a working sound device. ([#606](https://github.com/isaaclins/wax/issues/606), [#757](https://github.com/isaaclins/wax/pull/757))
- Quitting Wax with the equalizer on could leave the Mac's sound on the equalizer device, which played nothing until the next launch. Quitting Wax puts the sound back on your real speakers or headphones. The equalizer stays switched on, so it comes back the next time you open Wax. ([#606](https://github.com/isaaclins/wax/issues/606), [#757](https://github.com/isaaclins/wax/pull/757))

### New

- There was no way in the app to remove the equalizer's audio driver once it was installed. Removing it meant digging into the system files by hand. Settings, Equalizer has a Remove Equalizer Driver button. It first moves your sound back to your previous output, then deletes the driver and restarts the Mac's audio. ([#606](https://github.com/isaaclins/wax/issues/606), [#757](https://github.com/isaaclins/wax/pull/757))

### Behind the scenes

- The written instructions had nothing on removing the equalizer driver by hand. The equalizer doc has a section on removing the driver, both from the app and by hand. ([#606](https://github.com/isaaclins/wax/issues/606), [#757](https://github.com/isaaclins/wax/pull/757))

## [0.8.85] - 2026-11-26

### Behind the scenes

- A Settings window test that checks the title bar failed on the build server from time to time, because it looked for the toolbar before the app had finished adding it. The app itself was fine. The test now waits for the toolbar to appear before checking it, so it passes reliably on slow build machines. ([#714](https://github.com/isaaclins/wax/issues/714), [#750](https://github.com/isaaclins/wax/pull/750))

## [0.8.84] - 2026-11-26

### Fixed

- Pressing ⌘S to hide or show the sidebar took about 80 to 100 milliseconds. The whole window redrew several times for each press before the sidebar changed. The sidebar switches within one or two frames of the key press, and nothing else on screen redraws. ([#672](https://github.com/isaaclins/wax/issues/672), [#656](https://github.com/isaaclins/wax/issues/656), [#706](https://github.com/isaaclins/wax/pull/706))

### Behind the scenes

- Nothing checked how many times the browser, sidebar, page and track rows redraw when the sidebar toggles, so a slowdown could return unnoticed. A test toggles the sidebar with a 20-song playlist open and fails if any of those views redraw more than once per toggle. ([#672](https://github.com/isaaclins/wax/issues/672), [#656](https://github.com/isaaclins/wax/issues/656), [#706](https://github.com/isaaclins/wax/pull/706))

## [0.8.83] - 2026-11-26

### Fixed

- Clicking a song in an album, such as song 13 of a 20-song album, could leave the player holding only that song. Autoplay then took over after it instead of playing the rest of the album. Clicking a song plays it and then the songs after it in the album or playlist. If Apple Music refuses the start, Wax puts the missing songs back into the queue. ([#736](https://github.com/isaaclins/wax/issues/736), [#738](https://github.com/isaaclins/wax/pull/738))
- The queue on screen could show 20 songs while the player only held one. When Apple Music refused a start, Wax reported success and gave no reason. The queue on screen shows the songs the player really holds, and each refused start is logged with its error and what Wax tried next. ([#736](https://github.com/isaaclins/wax/issues/736), [#738](https://github.com/isaaclins/wax/pull/738))

## [0.8.82] - 2026-11-26

### Fixed

- Some saved songs in long lists, such as Liked Songs on Apple Music, showed a black and white diagonal tile instead of their cover. Saved songs show their real album cover again, not the broken tile. ([#737](https://github.com/isaaclins/wax/issues/737), [#754](https://github.com/isaaclins/wax/issues/754), [#741](https://github.com/isaaclins/wax/pull/741))

### Improved

- Covers took a long time to appear in long lists, because every row decoded a full-size image even though it was drawn small. Covers download at the size they are drawn, so they appear faster while you scroll. ([#737](https://github.com/isaaclins/wax/issues/737), [#754](https://github.com/isaaclins/wax/issues/754), [#741](https://github.com/isaaclins/wax/pull/741))

### Behind the scenes

- A cover that failed to load left no line in the log, so these failures could not be traced. Every failed cover download writes one log line with its source, the error and how long it took. ([#737](https://github.com/isaaclins/wax/issues/737), [#754](https://github.com/isaaclins/wax/issues/754), [#741](https://github.com/isaaclins/wax/pull/741))
- A lyrics test failed on slower CI runners because it checked the result after one fixed wait. The test waits for an explicit signal instead of a fixed delay, so runner speed no longer affects it. ([#737](https://github.com/isaaclins/wax/issues/737), [#754](https://github.com/isaaclins/wax/issues/754), [#741](https://github.com/isaaclins/wax/pull/741))

## [0.8.81] - 2026-11-25

### Behind the scenes

- The play/pause test for long song lists failed when background work ran between presses. Its scripted player never had a song started, so presses were refused or drew rows twice. The test starts a song in the scripted player, waits like the other async view tests, and passes reliably even with every core busy. ([#693](https://github.com/isaaclins/wax/issues/693), [#746](https://github.com/isaaclins/wax/pull/746))

## [0.8.80] - 2026-11-25

### Fixed

- The command palette took 70 to 100 ms to open, close and show each typed letter, so it felt laggy. Every change inside it made the whole main window redraw first. The palette now opens, closes and shows typed letters in about 25 to 45 ms. ([#671](https://github.com/isaaclins/wax/issues/671), [#720](https://github.com/isaaclins/wax/pull/720))
- Pressing ⌘K right after esc, while the app was busy, could leave the search field without a cursor, so typed letters went nowhere. ⌘K right after esc puts the cursor straight into the search field. ([#671](https://github.com/isaaclins/wax/issues/671), [#720](https://github.com/isaaclins/wax/pull/720))

## [0.8.79] - 2026-11-25

### Fixed

- While Wax was in the background, the log gave the wrong reason for song changes. Every song that ended there was logged as if Apple Music had moved on by itself. The log gives the right reason for song changes in the background and says when the song position is only an estimate. ([#734](https://github.com/isaaclins/wax/issues/734), [#740](https://github.com/isaaclins/wax/pull/740))

### New

- The log only showed part of what Wax did. Failed Apple Music calls were swallowed, and nothing was recorded about covers, audio quality, the audio device, or what the app was busy with while you waited. The log now records every click, key and window change, every call Wax makes with its full error, every song change with its reason, audio device changes, slow moments, and cover loads. ([#734](https://github.com/isaaclins/wax/issues/734), [#740](https://github.com/isaaclins/wax/pull/740))

## [0.8.78] - 2026-11-25

### Fixed

- With Autoplay on, starting a song in a long playlist made the player jump from song to song by itself. Autoplay kept adding one song to the end of the queue for every new song, even with hundreds of songs still queued ahead, so 15 songs went by in about 18 seconds. Autoplay only adds songs when the queue is nearly empty, so a long playlist plays through in order. If the player still keeps jumping ahead, Autoplay stops adding and says so in the queue. ([#735](https://github.com/isaaclins/wax/issues/735), [#739](https://github.com/isaaclins/wax/pull/739))

### Behind the scenes

- The log did not say why the player moved to another song, and no test covered the case where the player jumps after each Autoplay add. Each song change in the log gives its reason, and a test replays the jump sequence so it fails if the bug comes back. ([#735](https://github.com/isaaclins/wax/issues/735), [#739](https://github.com/isaaclins/wax/pull/739))

## [0.8.77] - 2026-11-25

### Fixed

- After a failed Spotify connect, pressing Retry with no device selected could leave the player bar spinning on "connecting" forever, with no button and no error. Retry uses the same connect timeout as the first connect, so a failed attempt shows an error with a Retry button instead of spinning. ([#598](https://github.com/isaaclins/wax/issues/598), [#716](https://github.com/isaaclins/wax/pull/716))
- When the Spotify device list failed to refresh, the Connect devices menu went empty, and playback could not move back to the last device. A failed refresh keeps the last device list and marks it as possibly out of date, and auto-resume asks again after 2 seconds. ([#598](https://github.com/isaaclins/wax/issues/598), [#716](https://github.com/isaaclins/wax/pull/716))
- An expired Spotify login on the player endpoints was ignored, so the bar kept checking every 2 seconds with the same old login and never recovered. The login is renewed once and the request is sent again, and if that still fails the bar asks you to sign in again and stops checking. ([#598](https://github.com/isaaclins/wax/issues/598), [#716](https://github.com/isaaclins/wax/pull/716))
- When Spotify did not answer a play or pause press, the play/pause icon could stay wrong and nothing explained it. The controls go back to the last state Spotify confirmed and say the press didn't happen, and a late answer is shown or sent again so the icon matches what is playing. ([#598](https://github.com/isaaclins/wax/issues/598), [#716](https://github.com/isaaclins/wax/pull/716))

## [0.8.76] - 2026-11-25

### Behind the scenes

- The macOS checks ran on every push to a pull request. Their runners are shared and few, so jobs waited about 50 minutes in the queue for about 11 minutes of work, and most runs were cancelled by the next push before finishing. The macOS checks run once per pull request, right before it merges, and the merge waits for that run to pass. ([#733](https://github.com/isaaclins/wax/pull/733))

## [0.8.75] - 2026-11-25

### Fixed

- Lyrics no longer stay hidden for 15 minutes after a short Wi-Fi drop.

## [0.8.74] - 2026-11-25

### Fixed

- Apple Music artist pages now show the artist's full catalog of songs and albums, with your saved music in its own section.

## [0.8.73] - 2026-11-25

### Fixed

- Apple Music shows the song you start right away, before it begins playing.

## [0.8.72] - 2026-11-25

### Fixed

- Lyrics that LRCLIB has now show up for singles and smaller artists, instead of "No lyrics found".

## [0.8.71] - 2026-11-25

### Fixed

- Next and previous now show the new song right away instead of waiting for Spotify to report it.

## [0.8.70] - 2026-11-25

### Fixed

- Small fixes behind the scenes.

## [0.8.69] - 2026-11-25

### Fixed

- When something fails to load, Wax now says it failed instead of showing "No results" or an empty playlist.

## [0.8.68] - 2026-11-25

### Fixed

- Removing a song from a long Apple Music playlist now removes the copy you picked, and your edits stay correct while the rest of the list loads.

## [0.8.67] - 2026-11-25

### Fixed

- Small fixes behind the scenes.

## [0.8.66] - 2026-11-25

### Fixed

- Wax now tells you when Apple Music isn't signed in, instead of showing an empty library.
- After signing in to Apple Music, your playlists and covers appear right away, without restarting Wax.

## [0.8.65] - 2026-11-25

### Fixed

- Menu bar commands now act on the tracks you select in Home's top tracks.

## [0.8.64] - 2026-11-24

### Fixed

- Small fixes behind the scenes.

## [0.8.63] - 2026-11-24

### Fixed

- Screenshot mode now resizes its time window correctly on Spotify playlists with 1000 songs.

## [0.8.62] - 2026-11-24

### Fixed

- Pause and play now show right away when you use the media keys or in long lists, instead of still saying "playing" for 20+ seconds.

## [0.8.61] - 2026-11-23

### Fixed

- Small fixes behind the scenes.

## [0.8.60] - 2026-11-23

### Fixed

- Hold the lyrics and drag the line being sung into the middle to fix a song's lyric timing, and the fix is saved for each song.
- Clicking a lyrics line now jumps to the right spot when a song has a timing shift.

## [0.8.59] - 2026-11-18

### Fixed

- Clicking a song's artist now opens that artist's own page, not the first search result.

## [0.8.58] - 2026-11-18

### Fixed

- Small fixes behind the scenes.

## [0.8.57] - 2026-11-18

### Fixed

- Small fixes behind the scenes.

## [0.8.56] - 2026-11-18

### Fixed

- You can now remove songs from the queue.
- You can select several songs at once in every list and act on them together.
- Removed songs can be brought back with undo.

## [0.8.55] - 2026-11-18

### Fixed

- Spotify sign-in stays active through brief network drops and Spotify rate limits instead of signing you out.
- Reconnecting to Spotify no longer discards a sign-in that still works.

## [0.8.54] - 2026-11-18

### Fixed

- Small fixes behind the scenes.

## [0.8.53] - 2026-11-18

### Fixed

- Your settings, shortcuts and pins are no longer wiped out when one entry can't be read. Wax keeps a copy of the unreadable file first.

## [0.8.52] - 2026-11-18

### Fixed

- When your queue runs out on Apple Music, it keeps playing new songs in the style of what you were just listening to.

## [0.8.51] - 2026-11-18

### Fixed

- Small fixes behind the scenes.

## [0.8.50] - 2026-11-18

### Fixed

- When the equalizer can't start, Wax now tells you why it's off.

## [0.8.49] - 2026-11-17

### Fixed

- The app is now called Wax, and it keeps receiving updates from your existing install.

## [0.8.48] - 2026-11-17

### Fixed

- Apple Music playback no longer stops, cuts out or speeds up.

## [0.8.47] - 2026-11-17

### Fixed

- Small fixes behind the scenes.

## [0.8.46] - 2026-11-16

### Fixed

- Apple Music no longer offers a song that can't play after you reopen the app.
- When there's nothing to resume on Apple Music, the app now says so instead of doing nothing.

## [0.8.45] - 2026-11-16

### Fixed

- Sound now goes back to your normal output device when the equalizer isn't processing anything, instead of staying routed through it.

## [0.8.44] - 2026-11-15

### Fixed

- Apple Music artist pages no longer show the clean and explicit versions of an album as two identical tiles. Each edition now gets its own tile, and the explicit one is marked Explicit.

## [0.8.43] - 2026-11-15

### Fixed

- Apple Music artist pages list each album once, even when Apple repeats it on their page.

## [0.8.42] - 2026-11-14

### Fixed

- Messages already on screen, like the device-lost line and sign-in errors, now switch language along with the rest of the app.
- The sidebar stays below the window buttons when you change the language while the app is open.
- Changing the language no longer sends you back to Home.
- Apple Music previews show the right copies when several edits to the same song come in quickly.
- Retry after a failed Spotify command runs that command again.
- You can reorder tracks in a playlist by dragging them.
- Items without a name show their placeholder in German and Spanish too.
- Connect Playback is no longer offered for Apple Music.
- The bar above Home is empty now instead of saying Spotiglass.
- Screenshot mode no longer changes your saved Spotify settings.
- Unavailable playlist rows explain why in German and Spanish.
- The song info and the headphones button are centred in the player bar.
- Keyboard settings work like Raycast's, and the Disconnect Spotify row is gone.

## [0.8.41] - 2026-11-11

### Fixed

- Saved Apple Music songs that are explicit now show the Explicit label, and the clean-only setting hides them.

## [0.8.40] - 2026-11-11

### Fixed

- Small fixes behind the scenes.

## [0.8.39] - 2026-11-11

### Fixed

- Small fixes behind the scenes.

## [0.8.38] - 2026-11-11

### Fixed

- Dragging an Apple Music library pin now shows its cover.

## [0.8.37] - 2026-11-11

### Fixed

- Pinned Apple Music playlists show their cover again, even while they stay saved.

## [0.8.36] - 2026-11-11

### Fixed

- The command palette no longer shows a saved Apple Music playlist twice, once next to its catalog copy.

## [0.8.35] - 2026-11-11

### Fixed

- VoiceOver now stays inside the search palette while it is open, so it no longer reaches the page behind it.

## [0.8.34] - 2026-11-11

### Fixed

- The play controls are centred in the player bar again.

## [0.8.33] - 2026-11-11

### Fixed

- Resizing the Spotiglass window with a window manager is now as fast as resizing a Finder window.

## [0.8.32] - 2026-11-11

### Fixed

- Search palette no longer shows old results when its list updates, and Return now runs the item you see.

## [0.8.31] - 2026-11-11

### Fixed

- Apple Music search no longer lists a saved album twice, but other versions of it, such as the clean edit, still show.

## [0.8.30] - 2026-11-11

### Fixed

- Small fixes behind the scenes.

## [0.8.29] - 2026-11-11

### Fixed

- The search palette no longer offers Next Track or Previous Track when nothing is loaded.

## [0.8.28] - 2026-11-11

### Fixed

- The sidebar's glass now runs all the way behind the player bar instead of stopping at its edge.
- The lyrics backdrop now fades smoothly behind the player bar instead of ending in a hard line above it.

## [0.8.27] - 2026-11-11

### Fixed

- Small fixes behind the scenes.

## [0.8.26] - 2026-11-11

### Fixed

- Apple Music albums can no longer be pinned to the sidebar twice.

## [0.8.25] - 2026-11-11

### Fixed

- Pressing a top track in Apple Music now plays instead of failing and showing as Paused.

## [0.8.24] - 2026-11-11

### Fixed

- Album and playlist covers on Home and Search now open the right-click menu, and their artist names are clickable.

## [0.8.23] - 2026-11-10

### Fixed

- Apple Music playlists without their own picture now show the cover from the Music app instead of a grey tile.

## [0.8.22] - 2026-11-10

### Fixed

- Lyrics now follow the song in the player bar, even when you're browsing the other service.

## [0.8.21] - 2026-11-10

### Fixed

- The sidebar now collapses when there isn't room for it at narrow window widths, so the main content is no longer cut off.

## [0.8.20] - 2026-11-10

### Fixed

- Network errors in the Spotify queue now show in the app's language, so German users see them in German.

## [0.8.19] - 2026-11-10

### Fixed

- Command palette filters stay visible when the window is short.
- The selected filter in the command palette keeps its label in narrow windows.
- The search palette is now one clean panel near the top of the window.

## [0.8.18] - 2026-11-10

### Fixed

- Appearance option labels now switch to your new language right away when you change the app's language.

## [0.8.17] - 2026-11-10

### Fixed

- Shelves on Home and artist pages now scroll smoothly with a mouse wheel, including Shift-scrolling, instead of jumping.

## [0.8.16] - 2026-11-10

### Fixed

- Home has its own greeting after midnight, so it no longer says "Good evening" overnight.

## [0.8.15] - 2026-11-10

### Fixed

- The player bar now stays on the song you paused, even when the other service is on screen.

## [0.8.14] - 2026-11-09

### Fixed

- Lyrics can now pop out into a small window that stays on top of your other apps.

## [0.8.13] - 2026-11-09

### Fixed

- Opening an Apple Music artist page no longer closes Spotiglass.

## [0.8.12] - 2026-11-09

### Fixed

- Big Apple Music playlists and Liked Songs now open without a long wait.

## [0.8.11] - 2026-11-09

### Fixed

- The back button now uses a normal label that says where it goes, instead of tiny "Spotiglass" text.

## [0.8.10] - 2026-11-09

### Fixed

- Play and pause now show up the moment you press them, instead of taking about 5 seconds.

## [0.8.9] - 2026-11-09

### Fixed

- ⌘S now shows and hides the sidebar.

## [0.8.8] - 2026-11-09

### Fixed

- The player bar stays visible while lyrics are open, and the top bar shows only lyrics controls.

## [0.8.7] - 2026-11-09

### Fixed

- The lyrics backdrop now shows album art for songs from your Apple Music library, instead of staying black.

## [0.8.6] - 2026-11-09

### Fixed

- The sidebar now looks consistent, with matching rows, headers and tiles.

## [0.8.5] - 2026-11-09

### Fixed

- Play, pause and track changes are smoother, because only the rows and the player bar that change get redrawn.

## [0.8.4] - 2026-11-09

### Fixed

- Spacing and alignment now follow one grid, so elements in the app line up.
- The Reconnect button no longer shows up in the player bar when you use Apple Music.
- Updates now install by themselves, and the app checks for them every few hours.
- Playlists with explicit songs play on a Mac set to allow only clean music, including Your top tracks.

## [0.8.3] - 2026-11-09

### Fixed

- The lyrics button in the player bar is centred again.
- Apple Music covers in Recently played are sharp instead of blurry.

## [0.8.2] - 2026-11-09

### Fixed

- Small fixes behind the scenes.

## [0.8.1] - 2026-11-08

### Fixed

- Small fixes behind the scenes that make sign-in more reliable (#392).

## [0.8.0] - 2026-11-08

### Added

- **Apple Music.** Add it on the welcome screen or with **Add a service…** in the service switcher and allow access when macOS asks. Spotiglass then shows your library, playlists, Home and search, plays songs, and lets you like songs, add them to playlists, create, rename and delete playlists, remove songs from a playlist, and add or remove albums. Playing needs an Apple Music subscription. Some library edits go through the Music app, so the first of those asks once whether Spotiglass may control Music. In Apple Music, Liked Songs is your library, so unliking a song takes it out of your playlists on all your devices too; Spotiglass asks before it does that.
- A **service switcher** at the top left of the sidebar, like profiles in Arc. Spotify and Apple Music sit side by side, each with its own sign-in, pins and place, and switching never signs anything out. ⌃1 switches to Apple Music and ⌃2 to Spotify; both can be rebound in Settings › Keyboard, and the command palette has **Switch to Spotify** and **Switch to Apple Music**.
- Apple Music playlists show their track counts in the sidebar.
- The equalizer installs its audio driver itself, through a privileged helper registered with the Service Management framework. macOS asks for your approval in its own words; the previous build asked you to run `sudo` commands in Terminal.
- **More from your library** in the track menu queues more music from your own Spotify library after the current song.
- A universal track options menu, so the same actions are available wherever a track appears rather than a different subset per surface.
- Artist pages have selectable rows and play and shuffle actions in the header.
- The ten equalizer band faders are reachable and adjustable from the keyboard.

### Fixed

- The progress bar seeks on the first click while a song plays. The first click used to be lost.
- Playback no longer keeps a CPU core busy. With a playlist open and a song playing, Spotiglass now redraws only the progress bar instead of the whole window.
- The play bar and Space control the music you actually hear, even when it comes from the other service, and signing out of Apple Music stops its music.
- The queue panel fits at every window width, shows the queue while Spotiglass is in the background, and says "Next 20 tracks" instead of a wrong exact count when more are queued.
- German and Spanish no longer show English or misspelled text in several places, and Apple Music mode names Apple Music on screen and shows calm errors instead of raw MusicKit messages.
- ⌃1 and ⌃2 work while lyrics are open, and while another service is added, a Spotify session that lapsed can be removed without signing in again first.
- Apple Music songs can be pinned from track lists, covers no longer disappear in large libraries, and a library album on an artist page counts the songs it really has in your library.
- After a language switch your own playlists keep **Edit playlist name**, and the sidebar collapses in a narrow window instead of getting cut off.
- In Apple Music, adding songs from your playlists and library albums to a playlist works, **New playlist…** never leaves an empty playlist behind, and a failed add takes back what it added.
- An Apple Music edit that takes Music longer than 60 seconds no longer goes through after Spotiglass said it failed. Spotiglass waits for Music and reports what really happened.
- In Apple Music, songs that are only in a playlist, not in your library, no longer show as liked.
- The Spotify response and lyrics caches on disk now have size limits and drop what they no longer need.
- Clicking a track with shuffle on played a different one, the transport could stay stuck on "Transferring playback...", and picking an album in the command palette did nothing.
- The device menu showed no checkmark, the scrubber could shrink to nothing in a narrow window, the transport buttons had no VoiceOver labels, Toggle Lyrics did nothing without saying why, Shuffle and Repeat showed no state in the Playback menu, and File › Load All Your Songs showed no progress.
- The equalizer could never install its driver on a real Mac. A daemon that has never been registered reports "not found", which the app treated as fatal; it connected to the helper before launchd had the job running; its retry path discarded an approval you had already granted and asked again, forever; and the helper carried a debug-only entitlement that launchd refuses to run a daemon with, so registration reported success while the job silently never loaded.
- Enabling the equalizer without permission to run in the background flipped the switch back with nothing on screen. Install failures are deliberately kept out of the settings pane, which is right for every case except the one only you can resolve. It now says what happened and offers the trip to Login Items.
- The equalizer reported itself live as soon as it selected the virtual output device, long before the driver had opened a route to real speakers, so a missing or disconnected target left the pane green with audio going nowhere.
- Disabling the equalizer discarded the saved output device even when restoring it failed, and the pre-equalizer device was held only in memory, so it did not survive a relaunch.
- External edits to the settings file did not reach the running equalizer engine, and a default-output change made outside Spotiglass was ignored rather than reconciled.
- Preamp values were clamped where they were drawn instead of where they were saved, and the equalizer editor accepted edits while the equalizer was off.
- A second window could not play anything, because the playback host belonged to the first one.
- Playback started elsewhere on Spotify Connect did not appear in the transport, volume changed on another device did not come back, and the scrubber could seek the wrong track across a track change.
- Rapid play and skip presses interleaved into an inconsistent state, and disconnecting left work in flight that could resurrect a signed-out session.
- The now-playing summary had disappeared, the lyrics button in the transport did nothing when clicked, and Repeat had two competing shortcuts and no single cycling one.
- The lyrics overlay swallowed transport and global shortcuts, and did not trap focus.
- Two track context menus disagreed about whether a track was liked, Search and Home did not refresh, and browsing used non-canonical entity identity.
- Removing several tracks from a playlist removed the wrong ones, because batched removals were applied from the front. Liked Songs stopped paginating partway.
- Missing Spotify permission scopes were discovered only by failing, and a raw 403 was printed into the sidebar. Token retry-after windows were ignored, and account lifecycle state leaked across sign-ins.
- Shortcut conflicts were swallowed silently, one bad field in the keymap discarded the rest of the file, upgraded installs lost keybindings a migration should have carried across, and numeric shortcut keys were mishandled.
- The command palette and other transient state leaked between window scenes.
- Global shortcuts fired ahead of a focused control that owned the key.
- The in-app language picker is now a dependency the interface observes, so every surface changes language at once instead of some waiting for a relaunch.
- Home, the browser and Settings had drifted from the design system, and Settings had an empty playback pane.

### Changed

- 0.7.0 offers this update by itself. The update key stays the same, so there is nothing to download by hand.
- Local builds are signed with a stable identity, so the keychain stops asking for the login password after every rebuild.
- The equalizer requires a signed and notarized build. Its helper is a LaunchDaemon, and macOS enforces a launch constraint that only a notarized Developer ID build satisfies, so there is no local-development path for it.
- The test suite no longer sleeps for a fixed duration anywhere; it waits for the condition it cares about. Local runs use CI's per-test timeout, view tests are hosted off screen so no remote view service attaches, the artwork tests no longer touch the real cache, and the audio driver's router is unit-tested in CI.
- Release packaging checks the Sparkle tools against a pinned checksum before running them, and stops when a given release notes file is missing.
- The unit test host stays in the background and opens no windows.


## [0.7.0] - 2026-08-16

### Added

- **Add to Queue** and **Pin** are menu bar items acting on the track table's selection (⌥⌘E, ⌥⌘P). They previously existed only in a right-click menu.
- The **Help** menu opens the documentation and the issue tracker. Its single item used to do nothing at all: the bundle declares no help book, so choosing it was a silent no-op.
- Plural rules in the string catalog, so counts are pluralized per language instead of by appending an English "s".
- A **diagnostics** section on errors, carrying the status codes, scope names and paths that used to sit inside the sentence.
- CI runs the dead-code detector the Makefile already had and never invoked, gating on new findings against a recorded baseline, plus a check for Swift files present in the repo but in no Xcode target.

### Fixed

- Tracks on Home, Artist and Search could not be activated from the keyboard, and a track selected with the arrow keys in the playlist table could not be played at all, because Return was not handled. Album cards and queue rows had the same gap.
- ⌘F opened nothing on any existing install. A command ID was renamed without migrating saved keymaps, so every upgraded install had a dead binding. Tests could not see it because they start from fresh settings.
- Rebinding "Open command palette" left ⌘K alive as a second, undisclosed trigger.
- VoiceOver could not change playback position, was never told the volume level, and heard the identical label "Band gain" from all ten equalizer faders. Explicit and Unavailable badges were not spoken. Breadcrumbs claimed to be buttons but exposed no action.
- The Spotify error vocabulary, browser empty states, the loading spinner, the artist header's "followers" and the equalizer's errors were hardcoded English and ignored the in-app language picker.
- The localization audit reported a clean bill of health while at least six leaks existed. It could not see prose returned from a message property, nor plural entries, which it reported as untranslated in every locale.
- Error copy exposed HTTP status codes, OAuth scopes and SDK names. An alert containing a raw HTTP request and response dump could open unprompted. The sidebar printed the reason phrase "Forbidden" verbatim.
- The Settings window was translucent, its sidebar painted a selection highlight that stayed bright when the window lost focus, and its search field had no clear button, no focus ring, no ⌘F, and announced itself as "Account".
- The pinned badge was drawn five different ways and Liked Songs artwork four. The queue row and the track row had drifted into two different copies of one design. The Recently played shelf cut its last card in half.
- The equalizer's Output device picker rendered blank when the saved device was not connected, and its gain readout would clip at larger text sizes.
- A failed profile fetch at launch silently emptied the pinned sidebar for the whole session, with no error and no retry.

### Changed

- The equalizer is described as a **graphic** equalizer. It exposes gain on ten fixed frequencies and no control over Q or centre frequency, so the previous "parametric" was wrong about the software.
- One concept is named one way per language across every surface.
- Track durations go through a formatter rather than being assembled by hand.
- Disconnecting asks for confirmation instead of acting on a single unlabelled click.

## [0.6.0] - 2026-08-12

### Added

- A dedicated **Search** surface for the Spotify catalog. A Search row sits above the library in the sidebar and opens a full-window view covering tracks, albums, artists, and playlists, with category filters and paged results.
- **Cmd+F** opens Search. It is registered as an ordinary editable command, so it appears in Settings → Keyboard, can be rebound, and takes part in conflict detection.
- Command palette catalog results end with a **Show all results** row that opens the Search view carrying the current query and category. Cmd+K is unchanged.
- `/v1/search` gained an offset-paged variant, since the endpoint caps `limit` at 10 per item type.

### Fixed

- Labels on accent-filled controls now derive their color from the fill they sit on. A selected filter pill previously drew a white label on a white capsule in a background window, hiding the active category.
- The swift-format configuration was invalid, so `make format` and `make lint` had never run successfully. Both work now, and the violations they surfaced are fixed.
- `SpotiglassComponentsViewTests` was never added to the test target, so its four tests had never compiled or run. They now execute with the rest of the suite.

## [0.5.0] - 2026-08-11

### Added

- A native **Playback** menu exposes transport, shuffle, repeat, and connection actions. View and File menus add queue, lyrics, refresh, and library-loading commands, with shortcuts sourced from the editable keymap.
- Icon-only controls across playback, queue, browsing, breadcrumbs, pinning, lyrics, and shortcut settings now have hover tooltips and VoiceOver labels.
- Developer ID signing and Apple notarization cover the app, nested Sparkle components, equalizer driver, and disk image.

### Changed

- Equalizer, Playback, Appearance, Keyboard, and Account settings use native grouped forms with consistent sections, label columns, insets, and scrolling.
- Playlist tracks use the native macOS table, providing system selection, Shift and Command multi-select, arrow-key navigation, double-click playback, and context-menu focus rings while retaining row virtualization.
- Custom accent controls become neutral when a window is inactive, matching macOS focus conventions.
- Command palette and queue section headers use locale-appropriate capitalization instead of all caps.
- Release tooling validates increasing build numbers and keeps historical Sparkle downloads pinned to their original release tags.

### Fixed

- Unit tests can no longer overwrite the real Spotify client ID, playback volume, or app-storage preferences.
- Release packaging refuses unsigned or unnotarized artifacts instead of producing downloads that Gatekeeper rejects.

## [0.4.0] - 2026-08-05

### Added

- Playlist owners can rename playlists from the detail header by double-clicking the title or choosing **Edit playlist name** from the context menu.
- Followed playlists that do not allow track access now show a clear locked state.

### Changed

- Settings panes now share one scroll container with consistent top padding and window width. The traffic lights align with the main window, raw settings JSON has one discoverable entry point, and the sidebar can be hidden and shown again.
- Library pin reordering now uses the native list interaction.
- Localization cleanup removes obsolete strings and checks catalogs for stale entries.

### Fixed

- The equalizer master enable and bypass state is restored correctly when the app launches.
- VoiceOver announces when a track is pinned.

### Removed

- The duplicate **Spotiglass** menu was removed.

## [0.3.0] - 2026-06-23

### Added

- A Home surface, reachable from the existing **Home** sidebar row, with a localized time-of-day greeting (English, Español, Deutsch), a quick-access grid (Liked Songs plus your playlists), a **Recently Played** carousel that opens albums, and a **Your Top Tracks** list with full playback, queue, and artist navigation.
- New Spotify scopes `user-top-read` and `user-read-recently-played`. Existing sessions must reconnect to grant them, and until then the Top Tracks and Recently Played sections show a reconnect hint. The greeting and quick access work without reconnecting.

### Changed

- The app now opens to Home by default after the library loads, instead of jumping to the first playlist.

### Fixed

- A failed detail load with no cached data now shows a clear error instead of leaving the previous screen visible behind a stale-content banner.
- ViewInspector view-host tests no longer crash the test run on the current toolchain.

## [0.2.1] - 2026-06-17

### Changed

- Command-palette song search is now local-first: matches from data already in memory (the open playlist's tracks and your library playlists) render instantly on every keystroke, and Spotify catalog results merge in when they arrive instead of blocking behind the network. Typing no longer shows a blank spinner while results load.
- Footer category pills (and Tab) re-filter the already-fetched result set client-side instead of issuing a new network search, so switching between All / Tracks / Artists / This playlist / My Playlists is instant.
- **All** now leads the footer as the default search mode, and its sections are ordered by how closely each one's best hit matches the query (e.g. typing an artist name floats Artists above Tracks).

## [0.2.0] - 2026-05-29

### Added

- 10-band graphic equalizer with audible end-to-end output via a custom CoreAudio HAL plugin (`SpotiglassEQDriver`). vDSP biquads process audio in-buffer; the `EQRouter` forwarder hands processed frames to the device of your choice.
- Forwarding-target picker in **Settings → Equalizer** to choose where EQ'd audio is sent (defaults to the previous system default output).
- System volume controls now follow the EQ output: `kAudioVolumeControl` on the virtual device mirrors the EQRouter target, so the volume keys and menu-bar slider work as expected.
- EQ presets: built-in and user-saved, persisted in `~/.config/spotiglass/settings.json`.
- Playlist track operations menu with shift-click multi-select for batch actions on selected tracks.
- Tap any synced lyric line to seek playback, with press/hover polish.
- Two-pane Raycast-style Settings layout.
- Full in-app language switcher (English, Español, Deutsch) covering Settings, browsing, command palette, breadcrumbs, playback state, lyrics artwork, hotkey recorder, EQ settings, and playlist menus. Routes through `SpotiglassL10n` + `.lproj` bundles so the picker actually swaps copy at runtime.
- `SPOTIGLASS_EQ_DEBUG` build opt-in for driver diagnostic logging.

### Changed

- macOS menu bar app name now goes through the localization layer.
- Settings window rebuilds itself on a language change so every visible string updates immediately.
- `forwardingTargetUID` is now persisted across enable/disable cycles of the equalizer.

### Fixed

- Playback no longer cuts off when the in-app language is changed.
- Lyric rows no longer show a press-glow on tappable lines or a horizontal seam between rows.
- EQ target-device volume IO runs on a worker thread instead of blocking the main thread.
- HAL driver registers as output-only, with no spurious microphone-permission prompt.
- Driver bundle installs with `cp -pR` so the kernel `cs_mtime != mtime` code-signing check passes.
- Driver factory symbol is exported so `coreaudiod` can `dlsym` it.

## [0.1.1] - 2026-05-28

### Added

- `.dmg` installer attached to GitHub Releases for one-click human downloads (drag-to-Applications).
- `CHANGELOG.md` and `scripts/changelog.sh` generator.
- `SUPPORT.md` with a Buy Me a Coffee link.

## [0.1.0] - 2026-05-26

Initial public release.
