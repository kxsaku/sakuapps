# SakuApps release notes

## Dec 10 2026 (afternoon)
- All 7 apps are full 1:1 ports of their web apps (SakuLearn included: submit, discussions, quizzes, AI writer, humanizer, knowledge base, mail, settings).
- Fixes from a client-vs-server contract audit in every app (sign-in error handling, search encoding, SakuLaunch Face ID races, quiz stream handling, and more).
- Notification taps open the exact SakuTunnel chat or SakuLearn assignment.
- Repository history cleaned of personal names (code unchanged).
- Motion videos recorded in CI for frame-by-frame review.

## Dec 10 2026 (evening)
- Apps open instantly: saved last screens, apps stay alive between switches, all apps preload at launch.
- New home motion: tiles glide between List/Cards/Icons/Deck, better Deck, unlock glides into home, apps zoom from their tile.
- Native SakuLaunch Home Screen and Lock Screen widget.
- SakuLearn CAPTCHA screen works with the new login protection.
- Deck swipes: every swipe moves exactly one card from the card you are on (fixes stuck-on-SakuTunnel and jump-to-start); tiny swipes snap back.

## Dec 11 2026
- New app: SakuSpoof. A full-screen map sets where the iPhone says it is: drop or drag a pin, search, favourites, recents, a time limit with a live countdown, and one tap back to the real location.
- SakuSpoof Home Screen and Lock Screen widgets, with a Real location button on the medium size.
- SakuSpoof: the eighth app, plus its home and lock screen widgets.
- SakuSpoof trips: drive, bike or walk Apple's route at a believable speed, with a review before starting, a live map, and Add time.
- SakuSpoof keeps a private activity log on your own server, so a trip or hold can be checked afterwards.
- SakuSpoof: drive, bike and walk trips, an activity log, and a fix for the map freezing while a place is chosen.

## Dec 13 2026
- SakuMusic: "Make playlist in Plexamp" on every album page. Builds a Plex playlist in album order; songs you don't have yet download and join it as they land. If that album already has a playlist, it opens that one.

## Dec 18 2026
- SakuLaunch: sessions show the name you gave the chat in the Claude app (it follows renames); the tmux name moves to the small line under it. Same in the widget.
- New app: SakuWoL, the ninth app. Turn the home machines on and off: a live state for every machine, All on / All off with a plan you can adjust, hold-to-confirm and Face ID for anything that powers down, typed confirmation for core machines, shutdown timers, virtual machines, schedules, the UPS, history and an activity log.
- SakuWoL keeps working through bad connections: actions wait in an outbox and send by themselves when the server answers (wakes for 15 minutes, shutdowns for 2), a retry can never run an action twice, and wakes fall back to a backup path on the Pi when the server itself is off.
- SakuWoL Home Screen and Lock Screen widgets (read only).
- SakuWoL first-time setup: after choosing a PIN, a one-time setup code arrives as a notification (stops anyone else on the network from claiming the app first).

## Dec 20 2026
- New app: SakuTexts, the tenth app. The phone side of Saku Texts, the assistant that texts your IT clients: every conversation with its mode, pause state and waiting drafts; a status header (paused banner with Resume, carrier-registration notice, Twilio / Mac / assistant health).
- Conversations: client texts shown as plain text only, delivery status and guard reasons on every text you or Claude sent, waiting drafts with Approve, Edit and Reject, sending by hand with the guard's warnings and a Send anyway, the mode (Draft / Handle routine / Delegated task), pause and resume, and the task brief with every price in digits and Confirm or Stop.
- Drafts and Tasks lists, and a new-number screen.
- Pairing once with an 8-digit code from saku-texts pair. A Face ID key on this phone signs every approval, send, mode change, resume and new number; reading and pausing never need Face ID.
- Notifications from Saku Texts (topic saku-texts) show in the inbox under SakuTexts, and tapping one opens the conversation, draft or task.
- Bills: jobs waiting to be billed, with every line and the total in dollars; Confirm and send invoice (Face ID), Mark paid with how it was paid (Face ID) and Void (Face ID); invoiced and paid lists. A notification can open a bill directly.
- Unknown numbers: texts from numbers that aren't contacts, shown as plain text, with Add as contact (Face ID) to start a conversation.
- SakuTexts follows the final server contract: confirming a task sends the version of the brief you read inside the Face ID signature, and if the brief changed in between nothing starts and the new brief is shown; Unpair revokes this phone on the server before deleting its key (and still unpairs locally when the server can't be reached).
- SakuTexts: every refused approve or send now explains itself in plain words (already handled, expired, client wrote again, guard reasons, number not approved, wrong channel, and whether a failed send is being retried so you don't resend); drafts marked Face ID only say so; voicemail transcripts carry a "Caller ID unverified" label; canceled and expired drafts never show.
