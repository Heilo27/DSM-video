# FRD-001 — DSM Video (DS Reel): Retroactively Derived Functional Requirements

**Status:** Derived, not originally authored
**Date:** 2026-09-12
**Author:** Spock (Retroactive Test Oracle), Phase R1 of the test retrofit
**Companion artifacts:** `.claude/oracle/{progress,downloads,playback,library,auth,offline}-contract.json`

---

## 0. Provenance and how to read this document

This project shipped without a written functional spec. This FRD was reconstructed **blind** — that is,
without reading any application source, any server source, any existing test, or any diagnostic/QA
report. It was derived exclusively from **product surfaces**, which are promises already made to users:

| Source | Weight |
|---|---|
| App Store description + release notes (iOS and tvOS, `en-US`) | **Stated.** A shipped promise to users. Highest authority. |
| `docs/design-spec.md` (Lumen, DS Reel v1.0) | **Stated** where it describes user-visible behavior or data rules; treated as intent where it describes Swift tokens. |
| `docs/competitive-ux-research.md` — the "Patterns to Adopt" (P01–P12) and category analyses | **Intent / inference.** Establishes the product bar; not a shipped promise. |
| `CLAUDE.md` (product framing) | Context only. |
| Ticketmaster `dsvideo` open-ticket **titles** | Scope signal only; used to confirm which product areas exist, not to describe behavior. |

Every requirement below is tagged:

- **[STATED]** — the product surface literally says this. A violation is a broken promise to a paying user.
- **[INFERRED]** — not written anywhere, but logically entailed by a stated requirement (most often the
  negative case, the empty case, or the boundary of a stated behavior). A violation is a defect, but the
  wording of the requirement is mine, not the product's.

Deliberately **excluded** from derivation: `docs/accessibility-audit.md` (it audits a different app —
"Daily Mirror" — and contains nothing about this product), `docs/api/`, all `diagnostic-*`, `maxreview-*`,
`qa-*`, and reverse-engineering notes.

---

## 1. Scope

DSM Video ("DS Reel") is a client for a personal video library hosted on the user's own Synology NAS,
shipping on iOS/iPadOS and tvOS, backed by a Go server packaged as a DSM package. It browses a
movie/TV library, streams or transcodes it, downloads titles for offline viewing, and tracks watch
progress across devices.

Six functional areas are specified here, named from the user's point of view:
**Progress · Downloads · Playback · Library · Auth · Offline.**

---

## 2. Cross-cutting requirements

These bind every screen in the app and are the source of the most valuable assertions in the contract.

**FR-001 [STATED]** — *Empty and failed must be distinguishable.* A screen that has no content because
there genuinely is none must present an explanatory empty state. A screen that has no content because a
load failed must present a failure state naming the cause and offering retry. The two must never be
represented by the same UI.
*Derivation:* release notes (both platforms) — "consistent empty screens"; design-spec B6 requires a
search **error state "distinct from no results"**; competitive research P09/P10.

**FR-002 [STATED]** — *Error messages must name the real cause.* A failure caused by an unreachable
server must not be reported as bad credentials, an expired session, an unsupported video format, or an
empty library — and the converse for each. Distinguishable categories at minimum: server unreachable,
credentials rejected, account not permitted, session expired, media unplayable, insufficient storage.
*Derivation:* tvOS release notes — "Signing in no longer shows an old error message while a correct
password is working"; competitive research Error States — the named categories.
*Clarified 2026-10-18 (TASK-1040):* a server failure is never reported as a bare "Server error." or as a
code turned into a sentence. A profile change the server could not complete (it failed to generate an ID
or secure a PIN before writing anything) says the server failed, that nothing was saved, and to try
again and check the server logs on the NAS. A QuickConnect lookup the NAS could not complete says the
lookup service could not be reached from the NAS, points at the NAS's internet connection, and offers
signing in by address instead; it is never reported as an ID that was not found (that is its own message,
FR-115). A code the app has no copy for is still shown as a plain sentence, but only for malformed
requests the user cannot act on.

**FR-003 [STATED]** — *No indefinite spinner is an acceptable terminal state.* Any loading indicator must
resolve, within a bounded time, to either content or a named error with a retry affordance.
*Derivation:* both platforms' release notes — "a clear message and can retry, instead of an endless
loading spinner."

**FR-004 [INFERRED]** — *Stale error text must not survive a success.* When an operation succeeds, any
error message from a prior attempt must no longer be visible.
*Derivation:* generalized from the stated tvOS sign-in fix.

**FR-005 [INFERRED]** — *Truthful state over optimistic state.* The app must not display a state it cannot
honour (a resume point it will not resume from, a "downloaded" file it cannot play, a saved change it
will silently revert). Where a write cannot be completed, either persist it durably for later or tell the
user it failed.

**FR-006 [STATED]** — *tvOS reachability.* Every rendered interactive control on tvOS must be focusable
and activatable with the remote, and no content may be clipped by the display's safe area.
*Derivation:* tvOS release notes — player buttons "previously could not be selected at all"; "Long
descriptions no longer push the cast and Next Episode button off screen"; "Content sits properly inside
the safe area." Amended 2026-12-19: the tvOS player (FR-312) and its panel (FR-313) follow the same rule.

**FR-007 [STATED]** — *Accessibility floor.* Setup and diagnostics surfaces carry descriptive assistive
labels; text scales at larger accessibility sizes without controls becoming unreachable; the launch
animation is skipped when Reduce Motion is enabled.
*Derivation:* iOS release notes, ACCESSIBILITY section.

**FR-308 [STATED]** — *Readable diagnostics on the TV.* On Apple TV the diagnostic log opens full screen
from Settings, not inside the Settings panel. The title, the filter buttons and every message show in full:
nothing is cut off with an ellipsis, and a long message wraps. The remote can move through every entry, so
the oldest one can be read, and Back returns to Settings.
*Derivation:* Ryan, 2026-12-19, photo of the log on the TV: labels cut to "Er…" and one and a half errors
visible. Extends FR-006 and FR-007.

**FR-309 [STATED]** — *Settings on the TV, and one look for focus.* On Apple TV, Settings fills the screen.
One side lists every setting with its current value; the other explains the setting in focus in plain words,
and for subtitle settings shows a live sample that follows the option in focus. Choosing a setting lists its
values, opens on the current one, and Select saves it; Back returns without a change. Sign Out stands apart
and asks for confirmation. Across the TV app the control in focus is a white plate with dark text and icon
(artwork gets a white outline), and text on the TV is never smaller than 25 points. The list never shows a
sliced row or header at a screen edge: it fades out inside the 60 point top and bottom margins and the
focused row always rests fully inside them. Section headers are bright and about 31 points. The subtitle
setting that adds a dark band behind subtitles is named "Subtitle Background". "Connected to", "Signed in as"
and "Watching as" share one capitalization, and the Diagnostic Log row carries the same trailing chevron as the
other rows that open something. The explanation side centers its icon, title and description vertically at a
large size, and the live subtitle sample fills that side's width.
*Derivation:* Ryan, 2026-12-19: the settings view especially "can be cleaned up, and improved"; hill climb round 2,
fix 6. Extends FR-006, FR-007 and FR-308.

**FR-311 [STATED; AMENDED 2026-12-19, hill climb round 2]** — *One calm detail page on the TV.* On Apple TV an episode or movie opens on a left-aligned
page with 80 points of side margin and 60 top and bottom: the season and episode number beside the title (the
"S1 · E4" part in light gray, not red), one plain details line such as "2023 · 50m · TV-14 · Drama, Mystery"
(no capsules), a description of at most three lines in light text of about 30 points, then one row of actions,
each with an icon and a label and 24 points between neighbors so a focused button never touches the next, in
this order: Play (Resume when there is a saved position), Start Over (only when there is a saved position),
Next Episode (episodes only, never larger than Play), Watchlist, Watched. The row always fits the screen, and a
long description never pushes it or the cast off screen. Play has focus when the page opens and the remote
reaches every other action in the row. More Like This stays reachable with Down. The picture behind is the
episode's still, sharp and full screen; with no still it is the show's artwork, and with neither a plain
gradient. When the only artwork is a poster, the page shows it heavily blurred and darkened as the background
and the same poster sharp at the upper right inside the margins, clear of the text, so the poster's printed
title never shows behind the page text; the left and bottom of the screen are near black behind all text and
buttons. If the page cannot load, it says why and offers a Retry button that holds focus; Select reloads the
page. All text is at least 25 points in every theme. A profile's age ceiling withholds Play and Start Over as
FR-262 says.
*Derivation:* Ryan, 2026-12-19, hill climb round 1 fix 5; round 2 fixes 1, 4 and 5 (poster used as background,
metadata line, load failure with no way out). Extends FR-006, FR-018 and FR-151.

**FR-312 [STATED]** — *tvOS player controls.* The player shows nothing in the center and has no top bar.
Controls sit at the bottom over a strong scrim: the title (an episode's "S · E" line above it), a thick
scrubber with elapsed and remaining time (about 30 points), then one button row: Start Over, Back 15,
Play/Pause, Forward 15 and Skip to End on the left; Subtitles and Audio, Speed and Episodes (a list symbol)
on the right. The transport buttons share one fixed width with 24 points between them and large skip glyphs.
When the scrubber has focus it grows clearly taller and brighter and shows the current time on its knob. There is no
close chevron; Back does that. The scrubber is focusable and is the default when the controls appear: left
and right skip 15 seconds and Select toggles play/pause. Down moves to the button row, where left and right
only move focus; Up returns. Skip Intro has its own reachable place above the scrubber and focus moves to the
scrubber when it goes away. The controls hide after 5 seconds, restarted by any press, and never while
paused, while the panel is open or while VoiceOver runs. Menu closes one layer at a time (FR-066).
*Derivation:* Ryan, 2026-12-19, hill climb round 1, fix 6 (player screenshots against the Infuse and
Swiftfin references); round 2, fix 7. Extends FR-006, FR-064 and FR-066.

**FR-313 [STATED]** — *tvOS Subtitles and Audio panel.* The panel is a full-height panel about 700 pt wide on
the right, over the video, which stays visible. Its title is "Subtitles and Audio"; it has no Done button and
Back closes it. It always shows a Subtitles section (Off plus the tracks, or the line "No subtitles for this
video" when there are none) and an Audio section; Chapters appear only when the video has some. The title and
section headers use the Settings styles. A track with no language or title reads "Track 1", "Track 2" and so
on, never "Unknown language". While the panel is open the player controls, title and scrim are hidden
completely and they return when it closes. The panel is opaque, so nothing shows through it. A "Subtitle
Timing" row, adjusted with left and right, appears only when a subtitle track exists. A checkmark marks the
current track and focus starts on it.
*Derivation:* Ryan, 2026-12-19, hill climb round 1, fix 7; round 2, fix 8. Extends FR-061 and FR-312.

**FR-315 [STATED, Ryan, 2026-12-19]** — *One meaning for each color.* On iPhone, iPad and Apple TV, red means
danger only: an error, or an action that deletes or signs out. The theme's action color (blue in Classic and
Cinematic, amber in Nitrate) marks what a person can press and what is selected. The progress color (amber in
Classic and Cinematic, soft blue in Nitrate) marks how far a title was watched or downloaded. Green marks watched
or complete. No color carries its meaning alone: an icon, a label or a shape says the same thing. Text, the
quietest text included, reaches 4.5:1 contrast on its background in every theme. The app icon keeps its red play symbol.
Things that only decorate, such as the logo mark, eyebrow labels, step numbers and the star beside a rating,
are neutral: the action color is never spent on something that cannot be pressed, and amber is never both the
progress color and the rating color on one screen. Accent-colored text, icons and thin strokes use the lighter
accent-text shade so they reach 4.5:1 on dark; the app-wide tint (tab bar and every default-tinted button or link) is that shade. A button label sits on the action
fill in the theme's on-accent color. A sort or filter chip that is selected carries a checkmark as well as its fill.
Progress and storage bars use the progress color, and the Continue Watching widget, which cannot read the theme,
draws its bar in the Classic and Cinematic progress amber. A finished download shows a green check. Sign Out and
Change Server are red because they sign the person out. Where red text sits on the white tvOS focus platter it uses
a darker red that reaches 4.5:1 on white.

**FR-310 [STATED; AMENDED 2026-12-19, hill climb round 2]** — *The Apple TV show page.* A show's page on Apple TV fills the screen with the show's art
under a scrim, with no black band. A real backdrop is sharp and full screen. When the show has only a poster,
the page draws it heavily blurred and darkened as the background and shows the same poster sharp, in its own
shape, at the upper right inside the margins, clear of the text and the episodes, so the poster's printed
title never shows behind the page text. The left and bottom of the screen are near black behind all text,
buttons and episodes. The title, the year and season count in a lighter line, the show's synopsis when the
library has one (at most three lines; nothing and no gap when it has none, and it never runs under the
poster), and the Resume or Play row sit in the lower left. The row holds Resume or Play and a compact "More"
control that offers "Fix Show Info". Resume or Play holds focus when the page opens, even when its target
resolves late. Below it are season tabs, only when the show has more than one season: the selected season has a
lighter filled look with no red dash, labels are centered, and Up from the episodes lands on the selected
season's tab. Spacing is 24 points inside a group and 48 between groups. Then one row of large 16:9 episode
cards, each with its number, title, length (28 points or more, bright), a progress bar on the art for a
part-watched episode and a watched badge for a finished one. The focused card keeps its art and white outline
and turns its caption area white with dark text, like a focused button. The page opens on the remembered season,
or on the Resume season when none is remembered, with the Resume episode in view; a season the viewer chose is
never replaced when the Resume target arrives. Pressing Down from Resume lands on the Resume episode. A season's
episodes load when the season is shown, so a season with a hundred episodes stays responsive and still scrolls to
the Resume episode. Loading, error and empty states each offer a focusable action. "Fix Show Info" opens a
full-screen screen, and the synopsis reloads after a fix or a change of age ceiling. Margins are 80
points at the sides and 60 at the top and bottom, and the title, synopsis, Resume row, tabs and episodes fit on one screen.
*Derivation:* Ryan, 2026-12-19, hill-climb round 1 design decision for the show page; round 2 fixes 1 to 3 and
the show synopsis. Supersedes the Apple TV layout described under the Resume / Play button; extends FR-006.

**FR-317 [DESIGN, 2026-12-19, pre-release audit]** — *The Home hero waits for the person.* The hero does not change
titles on its own while Reduce Motion or VoiceOver is on. It stays on one title, and the other titles stay
reachable in the Just Added row.

**FR-318 [DESIGN, 2026-12-19, pre-release audit]** — *A downloaded title saves only its own place.* Each time a
downloaded title opens, its progress starts from nothing. Closing it before it plays saves nothing, and never
saves the position of a title watched earlier. When a profile is deleted, its places in downloaded titles leave
the device with the rest of its progress.

**FR-319 [STATED, Ryan, 2026-12-19]** — *The app has one name and one tag line everywhere.* The name is "DSM Video"
and the tag line is "Your videos, your way." Both show on the Apple TV home screen banner and, for a first sign-in,
on the iPhone and iPad sign-in screen. The Apple TV icon is a red play triangle in a true circle, never stretched,
and its triangle, circle and background move separately when the icon is selected. The banner is drawn from the same
name and tag line the app shows, so a change to either one means drawing the artwork again
(`scripts/render-tv-artwork.swift`).

**FR-316 [STATED, Ryan, 2026-12-19]** — *iPhone and iPad match the Apple TV design.* The three apps read as one
product while each stays native to touch. One name per action everywhere: "Sign Out" (never Logout or Log Out),
"Fix Show Info", "Fix Movie Info" and "Fix Episode Info". iPhone and iPad Settings use the same section names and
order as Apple TV Settings with plain text labels: Appearance, Playback, Subtitles, Profile (only when the
account has more than one profile or can manage them), Server, then the settings only a phone or tablet has
(Addresses, Downloads, Apple TV pairing, Help, Support, About), and Sign Out last. The Server section holds
Connected to, Signed in as, the Diagnostic Log and the server settings. The subtitle setting that adds a dark
band is named "Subtitle Background". Signing out asks "Sign out?" first, on every screen that offers it,
including the Apple TV "Unable to Load" screen.
A movie or episode page shows one plain details line under the title, year, length, rating and genres separated
by " · " (for example "2023 · 50m · TV-14 · Drama, Mystery"), with no capsules; a part missing from the title
is left out, and the line is spoken as one sentence by VoiceOver. The small label
above the title names its kind (EPISODE, SERIES or FEATURE), and on iPad the title, details and buttons share one
leading edge. A show page shows the show's synopsis under the
year and season line (nothing and no gap when the library has none); a synopsis longer than three lines is cut
there and a "More" button of at least 44 points opens the rest ("Less" closes it). Every episode shows 16:9 art
(a placeholder when it has none), its number, title and length, a progress bar on the art for a part-watched
episode and the watched badge for a finished one, all using the same progress rule as Apple TV. On iPhone and on
iPad at compact width the episodes are rows under a collapsible season heading, as before. On iPad at regular
width they are one horizontal shelf of 16:9 cards for the selected season, with season tabs of at least 44 points
only when the show has more than one season; the page opens on the remembered season, or on the Resume season
when none is remembered, and the viewer's choice is remembered. At the largest accessibility text size a row
stacks its art above its text and nothing is cut off.
*Derivation:* Ryan, 2026-12-19, approval to bring the new Apple TV design to iPhone and iPad. Extends FR-309, FR-310 and FR-311.

**FR-008 [AMENDED 2026-10-17, FRD-002]** — *Visibility is per profile.* Wherever this FRD says "the whole
library", "every title", "all titles" or a count of titles (FR-082, FR-089, FR-094 and the rest), it means the
titles visible to the **active profile** under its age ceiling (FRD-002 §6–§7). Titles hidden by the
ceiling are not "missing", and an empty view caused by the ceiling says so (FRD-002 FR-265).

---

## 3. Progress (watch position)

**FR-010 [STATED]** — Watching a title past a meaningful threshold creates a resume point for it and adds
it to Continue Watching.
**FR-011 [STATED]** — Reopening a title with a resume point resumes at that position, not at the start.
**FR-012 [INFERRED]** — Resume positions survive app termination and are correct after a cold start,
read from durable storage.
**FR-013 [STATED; AMENDED 2026-10-17, FRD-002]** — Progress is shared across devices **per profile**: a
position advanced on one device under a profile is the position offered on every other device under the
**same** profile, and it is never offered to a different profile. A request that names no profile (an app
build without profile support) reads and writes progress as the account's most restricted profile if one
exists, otherwise as the owner profile (FRD-002 FR-221). An account with only its owner profile behaves
exactly as before. FR-014–FR-025 apply per profile.
**FR-014 [INFERRED; DESTRUCTIVE rule stated 2026-10-17, TASK-960]** — Conflict resolution is
last-watch-wins, by when the viewer watched, not by when the save reached the server. A device must not
overwrite a newer position from elsewhere with its own older one, even when it was offline and its older
save arrives last. A device whose clock runs ahead is treated as watching when the server received the save,
so a wrong clock cannot pin a position forever. A device whose save loses re-fetches the position that
stands, so it never keeps showing its own stale one.
**FR-015 [INFERRED]** — A position recorded while the server is unreachable is retained locally and
reconciled to the server when connectivity returns; it is never discarded.
*Clarified 2026-10-18 (TASK-1012):* when this device cannot open its local store, nothing can be kept
locally, so this promise cannot hold and the user is told (FR-005). From launch, and for as long as it
lasts, a banner on iPhone, iPad and Apple TV says watch history can't be saved on this device and that
where you stop is saved only while the NAS is reachable. It never promises a later sync. A store that
opens shows no banner.
*Clarified 2026-10-18 (TASK-1034):* when this device's local store was found damaged and was rebuilt
empty, the store works but starts with no library, which would otherwise look like lost data. On the
launch where that happens, a notice on iPhone, iPad and Apple TV says the offline library was damaged and
rebuilt, and that videos reappear as they sync from the server. It is information, not a fault: it is
distinct from the unavailable-store banner above, clears itself after a few seconds (nothing to tap on
Apple TV), and does not return on later launches. A store that opened normally shows no notice.
**FR-016 [STATED]** — Continue Watching contains exactly the titles with progress strictly between zero
and complete, ordered most-recently-watched first. *Derivation:* design-spec B2 data requirements.
**Complete [DESIGN, 2026-10-17, TASK-962]** — "Complete" means one thing everywhere: the position is above
zero and either past 95% of the runtime or within the last 90 seconds of it. A title is "started" from 5%.
The Continue Watching and Recently Watched rails, the poster-card indicator and badge (FR-020), the show
page's Resume-or-next-episode choice (FR-011) and the restart-from-zero on reopening all read that one
rule (`PlaybackProgress.isFinished`; the rail SQL mirrors it). A 22-minute episode stopped 80 seconds from the
end is therefore complete: its show offers the next episode, not a resume.
**Thresholds, one set [DESIGN, 2026-10-18, TASK-1017]** — Three numbers, all in `PlaybackProgress`, and
nothing else in the app carries a threshold of its own. *Started* is 5% and up (inclusive): only a started
title is a resume point and belongs in Continue Watching. *Complete* is past 95%, or within the last 90
seconds. *Indicator* is any position above zero that is not complete. They are different questions with
different answers below 5%: a title at 3% is unwatched (not a resume point, not in Continue Watching, and
on a show page it is the next episode to play, not skipped), yet its card and its episode row still draw
a bar of 3%, because progress above zero is shown. Every surface reads them: the rails, poster cards, the
episode rows on the show page (check when complete, ring otherwise, nothing at zero), the downloaded-item
resume bar, and the show page's Resume-or-next-episode choice.
**Show page Resume / Play button [DESIGN, 2026-10-18, TASK-1060]** — A show's page, on iPhone, iPad and Apple TV,
has one primary button under the title that opens playback at the right episode: "Resume S2·E3" when an
episode is part-way through, otherwise "Play S2·E3" for the next episode to watch. When every episode is
complete, or nothing has been started, it is "Play S1·E1", so a show with episodes always offers something to
play. One routine decides this for all three (`ShowResumeResolver`); it reads the seasons in order, at most
five, and stops at the first season holding a part-watched episode. A season that fails to load is skipped;
a show with no episodes has no button. On Apple TV the button sits in the lower left under the title and year, and it takes focus
when the page opens, and again once the target is known (the episode list may have loaded first), unless the
viewer has already chosen a season (FR-310). Demo mode
has a resume point too: the demo library's second show resumes its part-watched first episode and the first
show offers "Play S1·E1". Before this, Apple TV had no such button, and in demo mode it had no resume point.
**FR-017 [INFERRED]** — With zero in-progress titles the rail is absent rather than rendered empty, and
its absence is not an error.
**FR-018 [STATED]** — Mark as Watched sets a title to fully watched, removes it from Continue Watching,
and clears its stray resume point. Mark as Unwatched reverses this.
**FR-019 [INFERRED]** — A cleared resume point must not be resurrected by a later sync from stale
server state. (Treated as **destructive**: the user deliberately destroyed state and it must stay
destroyed.) This includes an older save replayed from an offline device after the clear, or after a
title was marked watched: it never brings back the resume point or un-watches the title (TASK-960).
**FR-020 [STATED]** — Poster cards show a progress indicator only when progress is above zero and below
complete, and a watched badge when complete. *Derivation:* design-spec B3 §3–4.
**Card indicator [DESIGN, 2026-10-17, TASK-978]** — One function decides what a poster card draws
(`PlaybackProgress.cardIndicator`), and the iOS grid and rails and both tvOS cards use it. At position zero
the card draws nothing: no bar, no empty track, no percentage in its VoiceOver label. Complete (see FR-016)
draws the watched badge and no bar, on every card shape (the tvOS landscape card drew no badge until TASK-1018, and the iOS Continue Watching card none until TASK-1035). One view draws the badge on all of them (`CardWatchedBadge`). Anything between draws a bar whose width is exactly the fraction watched;
there is no minimum width and no upper cutoff (iOS used to hide the bar below 2% and above 98%).
**FR-021 [INFERRED]** — A TV show contributes at most one Continue Watching entry, identifying the
specific partially-watched episode.
**FR-022 [INFERRED]** — Progress reached while the screen is locked (background audio) is recorded.
**FR-023 [INFERRED]** — A deliberate backwards seek is honoured as the new resume point; it is not
overwritten by the furthest point previously reached.
**FR-024 [INFERRED]** — Failure to load Continue Watching presents as a load failure, never as an empty
watch history (instance of FR-001).
**FR-025 [DESIGN, 2026-10-17, TASK-941]** — When the server re-keys a title (for example after its file
moves or is converted to a new container), every profile's watch progress follows the title to its new
identity, and every device picks that up at its next sync: no device keeps offering the position under
the title's old identity, and none needs any other progress change to happen first. A re-key that
touches no progress causes no progress refetch.

---

## 4. Downloads (offline viewing)

**FR-030 [STATED]** — A title can be downloaded for offline viewing; the Downloads surface lists each
download with its state: completed, downloading (with progress and size), queued, or paused.
An in-flight row reads "Queued" until the first bytes arrive, then percent plus bytes received of the
total ("42% · 310 MB of 1.2 GB", bytes alone when the total is unknown); a paused row reads "Paused".
Queued never renders like downloading. *(TASK-979)* A paused row shows the percent it had reached when
it paused (its bar keeps that length), also after the app is relaunched; the percent and the byte count
are cleared when the download is cancelled, completes, fails, or the user signs out. *(TASK-1021)*
*Derivation:* design-spec B7 §2.
**FR-031 [STATED]** — **"Downloaded" means playable offline.** A title reported as completed must play
from local storage with the server unreachable. A transfer that did not fully complete must never be
reported as completed.
*Derivation:* iOS release notes — "Play is clearly unavailable for videos that aren't downloaded when
your NAS is offline"; this is only meaningful if the converse holds.
**FR-032 [STATED]** — A download failure is surfaced to the user. A failing download must not silently
vanish from the list. A transfer that finishes but whose file cannot be kept on the device leaves
Downloading for a retryable Failed row naming storage as the cause, leaves no orphaned bytes behind, and
never sits at 100% (TASK-971). A Failed row stays on the Downloads screen, across a relaunch, until the
user retries or dismisses it; every Failed row offers both, none is Dismiss-only (TASK-994).
*Derivation:* FR-005 plus the stated commitment to clear messages; corroborated as in-scope by ticket
TASK-782's title.
**FR-033 [INFERRED]** — A download failure message names the real cause (server unreachable, storage
full, server error) and never blames the video's format or the user's credentials (instance of FR-002).
*Clarified 2026-10-17 (TASK-961):* only a server answer that the session is gone says the session
expired. A download the server refuses for a title above the profile's age rating names the age rating;
a download refused because its profile no longer exists names that and returns to the profile picker
like any other request (FRD-002 FR-206). A refusal with no stated reason never claims the session expired.
**FR-034 [INFERRED]** — Completed downloads and their bookkeeping survive relaunch and are playable
after a cold start with no server contact.
**FR-035 [STATED]** — A download can be deleted, via swipe-to-delete among other paths. *Derivation:*
design-spec B7 §3.
**FR-036 [INFERRED, DESTRUCTIVE]** — Deleting a download removes exactly that item by identity, leaves
every other download intact, reclaims its storage, and never deletes media on the NAS. The deletion
survives relaunch.
**FR-037 [INFERRED, DESTRUCTIVE]** — Cancelling an in-progress download leaves no partial file counted
as used storage and never yields a completed state.
**FR-038 [STATED]** — The Downloads screen reports storage used against storage available.
*Derivation:* design-spec B7 §1.
**FR-039 [INFERRED]** — The reported storage figure corresponds to the actual bytes of the listed
downloads and changes by the deleted item's size after a deletion.
**FR-040 [INFERRED]** — A title already downloaded, already downloading, or paused (or failed and
awaiting retry), cannot be enqueued twice; exactly one entry per title identity exists. A request for
such a title opens no second transfer and hands back the playback session opened for the request. The
title page offers Resume (not Download) for a paused download.
**FR-041 [STATED]** — Downloaded titles are distinguishable in the library from non-downloaded ones, and
with the server offline, Play on a non-downloaded title is presented as unavailable **before** the tap.
A downloaded title carries a small "downloaded" mark in the top-left corner of its poster card (library
grid, home rails, collections, search results wide enough to hold it) and an inline mark in its episode
row; the mark is also spoken ("Downloaded"). With the server unreachable, a card for a title that is not
downloaded is dimmed (and spoken as "Not available offline") while its page still opens. The mark follows
the playable download (FR-043, FR-262: on disk and allowed for the active profile) and disappears the
moment the download is deleted, without a relaunch. iOS only: the Downloads surface does not exist on
tvOS, so tvOS cards carry no mark and are never dimmed for this.
**FR-042 [INFERRED]** — A download entry for an episode identifies the specific episode, not just the show.
An episode's download reads "Show · S1 · E2 · Episode title"; a missing part is left out (never an empty
segment or a repeat), so two "Pilot"s of different shows, and two episodes of one show, are told apart,
and the show name appears once. A blank episode title leaves "Show · S1 · E2". *(TASK-980)*
**FR-043 [INFERRED]** — A completed download whose file has been removed outside the app stops claiming
to be playable. *(OC-1054)* [DESIGN, 2026-10-18, TASK-1046]: this holds while the app is running, not
only after a relaunch. When the Downloads screen appears, and when the app returns to the foreground, the
list is checked against the files on disk and a title whose file is gone leaves it, with its neighbours
untouched. Reading the list does not itself check the disk (large libraries), so a file removed while
another screen is open is noticed at the next of those two moments.
**FR-044 [INFERRED, DESTRUCTIVE]** — Sign-out handles downloaded media in one consistent, stated way;
partial removal leaving orphaned bytes or entries pointing at missing files is a defect.
Unfinished downloads (in flight, paused or failed) and their records go with sign-out too; none comes back
as the next user's paused or failed row (TASK-947).
*Stated outcome, 2026-12-19 (pre-release audit):* sign-out and Change Server delete every download on the device.
The question that asks first says so, and says that progress the server has not received is lost if the server
cannot be reached. Before the account is cleared the app sends waiting progress for the active profile, for at
most 3 seconds, so a server that does not answer never holds up sign-out.
**FR-045 [INFERRED]** — **Downloads survive the app being closed.** The system may end the app while a
transfer continues in the background (TASK-947):
- A transfer that finishes while the app is closed lands as a completed download with the title and
  age level it started with, or as a Failed row stating the cause; it is never silently discarded.
- A transfer still running when the app comes back is shown downloading with its progress, and tapping
  Download for that title joins it; a second transfer for the same title never starts (FR-040).
- A transfer stopped with progress kept (paused, network lost, app force-quit) shows as paused and
  continues from where it stopped. If the server no longer holds the session it was cut from, it starts
  over on a fresh one rather than failing. A stop with nothing to continue shows as Failed, naming why
  (connection, storage, app closed, Background App Refresh off, system stopped it).
- A download that completes in a background relaunch, before the app can sign in to the server, is kept
  at once; releasing its playback session and fetching its poster wait for the app to be running with a
  session, and are not lost if the app closes in between (TASK-994).
- A pause that races a transfer finishing never drops the finished file.
- *Accepted limit:* a transfer resumed from saved data and cut again by a relaunch restarts on a fresh
  session only once the app is running with a server session; until then its Failed row says to start
  it again.
- An unfinished download whose transfer was lost with the app shows as Failed ("interrupted") and can be
  started again.

---

## 5. Playback

**FR-050 [STATED]** — Playing a title starts video and audio and advances the current time; titles the
server must transcode still play.
**FR-051 [STATED]** — Playback resumes at the title's recorded position, with an option to start over.
Amended 2026-12-19 (iPhone, iPad, Apple TV): Start Over opens at the beginning every time, the first time
included. If playback fails and recovers, or the user selects Retry, it continues from where the viewer
was in that session, also after Start Over. It does not go back to the beginning or to an older saved
position.

**FR-052 [STATED]** — If the NAS drops off the network mid-video, the user gets a clear message and can
retry — never an endless spinner. Retry resumes at the stall position.
*Clarified 2026-10-17 (TASK-991):* when the app moves between the home and away addresses
mid-video (M5), the video picks up again on the new address near where it was, with no tap. A video
that failed to load for lack of network retries itself when the network returns. If the new address
cannot play it either, the message names that failure, not the one that led to it.
*Clarified 2026-10-17 (TASK-1008):* a video that stopped mid-playback because the network dropped
also retries itself when the network returns at the same address, picking up near where it stopped.
A video that stopped for any other reason waits for the user's Retry.
*Clarified 2026-10-17 (TASK-1009):* a video or download requested just as the app moves between
addresses plays or downloads from the address the app is now using, never from the one it just left.
*Clarified 2026-10-18 (TASK-991):* when the video stops on a network failure before the app has
noticed the move, it does not wait for the app to notice: it shows "Reconnecting…" and checks once
for an address that answers (home first, then away). If one does, the video picks up near where it
stopped with no tap; if none does, the original failure message returns with Retry, and the video
still retries itself when the network comes back. One stop starts one reconnect, however many
signals arrive with it, and a video that stops again straight after reconnecting shows its message
rather than reconnecting in a loop. "Reconnecting…" never stays up longer than 20 seconds in total:
when that passes, the reconnect stops and the real failure message shows with Retry (or, if the old
video was already cleared, "Couldn't reconnect to the server…" with Retry), and the video still
retries itself when the network comes back. A video that fails to load shows Retry beside Dismiss,
except after an expired session, where only signing in again can help.
**FR-053 [STATED]** — Transient buffering and permanent disconnection are distinguishable; recoverable
buffering never raises the connection-lost error.
*Derivation:* competitive research explicitly frames this distinction as the requirement.
**FR-054 [INFERRED]** — The connection-lost message names the network/server and never the video
format, the file, or the credentials (instance of FR-002).
*Clarified 2026-10-17 (TASK-1007):* the reverse holds too: a failure that is not a connection
failure never blames the server. A video this device cannot decode says so, and a restart of the
system's media services says so and invites a retry, never "cancelled" or "cannot connect".
**FR-055 [STATED]** — An audio interruption (phone call, Siri, another app) leaves playback in a usable
state afterwards; audio resumes properly. The player is never left where the play control does nothing.
**FR-056 [STATED]** — Unplugging headphones or removing AirPods pauses cleanly and leaves playback
resumable.
**FR-307 [STATED]** — **Apple TV output changes:** on tvOS, when the audio output renegotiates under a
playing title (HDMI re-handshake that blanks the screen, eARC/receiver or AirPlay switch), playback keeps
going and the sound comes back on the new output without the user doing anything. Silent video after an
output change is a defect. (FR-056's pause-on-unplug is iOS-only; a TV has no headphones to pull.)
**FR-057 [STATED]** — **Background audio:** with the setting enabled, audio continues when the screen
locks; the setting can be turned off in Settings.
**FR-058 [INFERRED]** — While playing locked, the Now Playing surface shows this title's name, artwork,
duration and advancing elapsed time, and its controls actually affect playback. *(Stated as a pattern in
competitive research P05; inferred as a requirement from the stated background-audio promise — audio
that keeps playing with no lock-screen control is a half-feature.)*
*Clarified 2026-10-17 (TASK-965):* the artwork is the title's poster, or its backdrop when it has no
poster. A title with neither shows no picture, never the previous title's, and its name, duration and
time still show. When autoplay moves to the next episode, the artwork changes with it.
*Clarified 2026-10-17 (TASK-1011):* a title played from Downloads, or a downloaded copy played from its
own page, shows the same artwork. The poster saved with the download comes first, so the picture shows
offline; with no saved poster, the title's poster or backdrop from the catalog is used.
**FR-059 [STATED]** — Playback Speed lives in Settings, is easy to find, and is easy to set back to
normal. A user must never be stuck playing fast with no way to change it. On tvOS the player's speed button
cycles the speed with Select and shows the current speed as its label (FR-312).
**FR-060 [INFERRED]** — The persisted default playback rate is 1x; after a cold start with no explicit
change, playback is at normal speed.
**FR-061 [STATED]** — Subtitle and audio track selection is available in the player; where a language has
both full and forced subtitle variants they are presented as distinguishable, labelled choices.
Every audio track the source carries is offered, with no carve-out: a title with a second language
or a commentary track lists each one in the audio picker, labelled by its title, else its language,
else "Track N" (the server produces the label; the tvOS panel shows it as is, never "Audio N", and a track
that reaches the tvOS panel with no language and no title is named "Track N" there too, never "Unknown
language"), with the
source's default track preselected. A single-audio title plays exactly as
before and its picker shows one track. This holds in the iOS and tvOS apps whether they play the
file directly or the server converts it to HLS. The playback response lists the same tracks in its
`audioTracks` array, named and defaulted exactly as the HLS master playlist names them (one source,
the probe), whatever way the title is served. [TASK-1004] The web player never loses a track
either. A single served file gives a browser only one reachable track: the realtime remux it
uses for a file in a non-browser container carries one audio stream, and a file the browser
could play as is plays only its default track, with no way to switch outside Safari. So a web
request for a title with two or more audio tracks is always served as the HLS audio renditions,
the video copied rather than re-encoded when the browser could have played it directly.
[TASK-1003, TASK-1028] The web player then shows an Audio menu listing every track by the same
label, the default ticked, and switching keeps playing; a quality change keeps the chosen track.
A single-audio title is served exactly as before (direct or remux) and shows no Audio menu, since
there is nothing to choose. The apps are unaffected: they still direct play such a file and
offer its tracks themselves. [TASK-1028]
The web player's Quality menu (Auto, 1080p, 720p, 480p) must actually change what is served: it
sends the same quality values the apps send and the server accepts, the whole `p`-suffixed
set, so choosing 720p caps the picture at 720 lines instead of silently staying on Auto. The menu
and the server share one list of values, and a test fails if they drift apart. [TASK-1031]
The web player plays HEVC when the browser can [Ryan, 2026-12-22]. The web player asks the browser whether it
can decode HEVC. If it can, and the file is an MP4 or MOV with the `hvc1` tag and AAC or MP3 sound, the server sends
the file as it is: the whole film is on the timeline and every point can be reached at once. A browser that cannot
decode HEVC, or a file with the `hev1` tag, gets a conversion to H.264; the server never sends HEVC to such a
browser, in a remux or otherwise. A conversion starts at the viewer's saved position, and the web player adds that
start point to each position that it shows or saves. The web player always saves the film's real length, never
the length of the part that a conversion has made so far.
*Derivation:* design-spec B5 §2/§6 (captions button + picker); competitive research P03; forced/full
split corroborated in scope by TASK-827/828 titles.
**FR-062 [INFERRED]** — A title with no subtitle tracks says so (or disables the control) rather than
showing an unexplained empty list.
**FR-063 [INFERRED]** — Switching audio track continues from approximately the same position rather
than restarting.
Library normalization never costs a title an audio track: a converted file keeps every audio track
of the original, each with its language and title, and a conversion that would drop one is
rejected and the original kept.
Frames play in the correct order [Ryan, 2026-12-21]. Some MP4 files store wrong display times for their frames,
so an Apple device shows the picture with jumps forward and back ("North by Northwest"). The library scan reads
the first 72 frames of each new or changed MP4 or MOV file that has reordered frames. If the display times go
back more than 2 times, the server queues the file for repair. The repair calculates the times again and copies
the picture and the sound without a new encode. The original goes to the backup folder, as for a conversion. The
server also does this check on each file that it makes, and rejects a file with the fault.

Surround sound survives a conversion [Ryan, 2026-12-21]. When the server converts an audio track with more
than 2 channels, the result has 5.1 channels (AAC, 384 kbit/s). This applies to library normalization and to
conversion during playback. A track with 1 or 2 channels becomes stereo. A converted file whose surround track
became stereo fails the check, and the server keeps the original.

Library normalization never costs a title a text subtitle track either [TASK-1070]: a converted file
keeps every text subtitle track of the original (SRT, ASS/SSA, WebVTT, mov_text), as mov_text with its
language and title, and a conversion that would drop one is rejected and the original kept. MP4 cannot
hold image subtitles (PGS, VobSub), so a file that has any is never converted: it is left as it is,
original untouched, and keeps playing through the on-demand path with its tracks listed. The text
versus image split is the player's (the probe's), not a second list.
Track titles survive normalization too [TASK-1073]: every audio track and text subtitle track of a
converted file keeps its title next to its language, so two tracks in one language (two Spanish
subtitle tracks, two Chinese ones, a commentary beside the main audio) stay tell-apart-able. The NAS's
bundled ffmpeg writes MP4 tracks without their title unless it is also set as the track's handler
name, so the conversion sets both, and the probe reads a track's title from the title, then the name,
then the handler name, ignoring the generic labels muxers write when no title was set ("SubtitleHandler",
"SoundHandler").

Normalization judges a converted file by its picture and sound, not by its container [TASK-1073]. The
converted file's length must match the original's within 2%, where "length" is the longest video or
audio stream on each side. A subtitle track that runs past the end of the programme (a fansub release
whose last sign outlasts the episode) stretches the original's container, so measuring the container
rejected complete conversions as "truncated"; when no video or audio stream states its own length, the
container's is used. A conversion that really is cut short is still rejected and the original kept.
A converted file that fails this check (or any other check on the finished file) is not retried on later
library scans: the title is left as it is, with the reason recorded, until the server restarts. Retrying
is pointless, since the same source fails the same way, and each attempt costs a full conversion on the
NAS. A cancelled or crashed conversion is not a failed check and is retried.

A file with the same name does not stop a conversion [Ryan, 2026-12-20]. When "Film.mp4" already exists beside
"Film.mkv" and is a different version, the converted file is saved as "Film (2).mp4" (then "(3)", up to "(9)").
The server never overwrites the existing file. Two files are the same version when their lengths differ by
2 seconds or less and they have the same picture height and the same number of audio tracks. The server does
not convert a file whose same version is already there.

The server keeps a list of the files that it does not convert, each with a reason: a converted copy exists,
picture subtitles that MP4 cannot hold, an unreadable file, a failed check, or no free name. The list starts
again when the server restarts. On iPhone and iPad, Settings > Server > Files Not Converted shows the list to
an admin, in groups with a plain explanation of each reason. The row is hidden when the list is empty or when
the server does not give the list to this user.

Embedded text subtitles are ready before the first play [TASK-1071]. When a file is first scanned,
and again after library normalization swaps it, the server extracts all of its embedded text
subtitle tracks (SRT, ASS, mov_text) in the background in one pass over the file, through the
same ffmpeg admission budget as playback, so the first play already lists them. Each cached track
keeps its language and title exactly as the source declares them (never a generic "Subtitles"). A
file with no text subtitles is recorded as done and not re-examined each scan. The cache follows
the file: when a file is replaced or converted, tracks from the old version are never served and
are regenerated. Playing never waits on extraction: a title played before its extraction finishes
lists the image-based tracks and whatever text tracks are already ready, and the rest appear on
the next play; the play request itself is never held beyond its existing budget.
**FR-064 [AMENDED 2026-12-19, FR-312]** — Every player control — skip to start, back 15, play/pause, forward 15,
skip to end, subtitles and audio, speed, episodes — is reachable and activatable with the tvOS remote; on
tvOS the close chevron is gone and Menu does its job.
**FR-321 [STATED, Ryan, 2026-12-25]** — *Skip next moves by chapter.* On iPhone, iPad and Apple TV, when the title
has chapters, the skip-next button (`forward.end.fill`) moves to the start of the next chapter, and each more
press moves one chapter further. In the last chapter, or when the title has no chapters, it goes to 3 seconds
before the end. Its VoiceOver name is "Next chapter" or "Skip to end", whichever it will do. The skip-back
button still goes to the start of the title. On iPhone and iPad, the skip and 15-second buttons take a tap on
their full touch area, not only on the icon. *Derivation:* Ryan, 2026-12-25: "it should advance to the next
chapter marker". Amends the "Skip to End" button of FR-064 and FR-312.
**FR-065 [INFERRED]** — Back 15 / Forward 15 move the position by approximately 15 seconds and clamp
safely at both ends of the runtime.
**FR-066 [AMENDED 2026-12-19, FR-312, FR-313]** — On tvOS, Menu closes one layer at a time: the Subtitles and
Audio panel when it is open, then the controls overlay when it is visible, then it exits playback; Menu is
never trapped.
*Clarified 2026-10-18 (TASK-1047):* while the playback-failed screen is up, the player behind it is
inert. Play/Pause, skip, seek, the lock-screen and Control Center transport commands and the VoiceOver
transport actions do nothing; Select and the d-pad stay on Retry and Dismiss; and Menu is Dismiss, with
no earlier press spent on controls that are not on screen.
**FR-067 [STATED]** — Pressing Menu during the next-episode countdown cancels it and does **not** start
the next episode.
**FR-068 [INFERRED]** — A completed countdown starts the correct next episode by season/episode
identity and records the finished episode as watched; the final episode of a show offers no countdown.
**FR-069 [INFERRED]** — A user's own seeking — including repeated seeks on a transcoded stream — never
leaves them unable to continue playing the title.
**FR-320 [STATED, Ryan, 2026-12-20]** — *A scrub always moves the video.* On iPhone, iPad and Apple TV, a seek
(slider, swipe, skip, chapter, skip intro, lock screen) to any point of a title plays from that point, also
while the server is still converting the title. If the server has not converted that point yet, the player
keeps the last picture, shows that it is loading, and starts a new stream at the point. A paused title stays
paused. The time, the chapters and the saved position are always positions in the title, not in the stream.
A saved position (FR-051) opens the same way: the title starts there and does not start at 0:00 and jump later.
When the server copies the picture without a new encode, playback starts at the nearest keyframe before the
point, and picture and sound start together. The server reports that keyframe as the start position.
A server that does not support a start position keeps the old limit: only the converted part can be reached.
**FR-070 [INFERRED]** — Double-triggering Play yields exactly one playback session.
*Clarified (TASK-1010):* a shortcut that starts playback (FR-071's list) opens the player once, on
arrival at the title's detail screen. Coming back to that screen (closing the player, going back from
a screen opened from it, switching tabs back) never reopens the player. If playback was unavailable on
arrival, it stays a decision for that visit: the player does not open later when the NAS returns.
Opening the title again from a shortcut auto-plays again.
**FR-071 [STATED]** — With the NAS offline, Play on a non-downloaded title is unavailable up front rather
than failing after the tap. This includes shortcuts that start playback directly (the Home hero's Play,
a Continue Watching card, opening an episode to play): they land on the title's detail screen with Play
unavailable instead of opening the player.

---

## 6. Library (browse, shows, search, sort/filter, watchlist)

**FR-080 [STATED]** — The app lists every library the server exposes, with content organised using the
server's metadata — posters, episode guides, descriptions. The server exposes every library it is configured to scan — Movies, TV Shows and Home Videos — and no library whose folder is not configured. [TASK-985]
**FR-081 [INFERRED]** — Zero libraries, or an empty library, presents as an explanatory empty state;
failure to load presents as an error with retry (instance of FR-001).
**FR-082 [INFERRED]** — All titles in a library are reachable, each exactly once, across pagination
boundaries; the displayed item count matches the server's total. *(Item count display stated in
design-spec B3 §5.)* Identity is the server's id: the client applies no second rule, so distinct ids that
share title, year and runtime (two files of one film) are each a tile. The same id twice is one tile.
**FR-083 [STATED]** — TV content is organised as show → season → episode, with seasons and episodes
matching what the server reports.
**FR-322 [STATED, Ryan, 2026-12-28]** — *A TV Edit stands beside the original.* A file is a TV Edit when its name, or
the name of a folder that holds it, contains "TV Edit" ("Air TV Edit (2023).mp4", "Fargo TV Edit/Season 1/..."). It
is a title of its own: it has its own place in the lists, directly after the original by name, and its own watch
position, watchlist entry and download. It has the same description, artwork, cast, year and age rating as the
original. When the original is in the library, the TV Edit copies its details, also a match that a person corrected; a
correction to one version is applied to the other. When there is no original, the server looks the title up without
the words "TV Edit". The name always ends in "(TV Edit)", so search, the web player, Siri and older apps show which
version it is. On iPhone, iPad and Apple TV the poster shows a "TV Edit" badge. The age rating is not lowered for a
TV Edit.
A show folder that is named "TV Edit" is a separate show beside the original. A TV Edit file in the folder of the
original show is listed after the original episode. Autoplay and Next Episode stay in one version: a TV Edit is
never followed by an original episode, and an original is followed by a TV Edit only when no original of that
episode exists. Resume follows the version that was watched last. More Like This does not offer the other version of
the same title. *Derivation:* Ryan, 2026-12-28: "show the version of the movie or show with something showing it's
the TV edit, and allowing it to sit side by side with the original and share the metadata." Extends FR-011, FR-068,
FR-083 and FR-151.
**FR-323 [STATED, Ryan, 2026-12-29]** — *The detail page shows the whole picture.* On iPhone and iPad, a movie or
episode page shows its picture complete, at the full width of the screen, with the details directly under it. No part
of the picture is off the screen or behind the details. When the screen is too wide and low for that (an iPad
on its side), the picture is still complete but smaller, in the middle, with a blurred copy of it at the sides, so that
the buttons and the details stay on the screen. A show page shows the whole poster next to the show's name, over a
blurred copy of the poster. On iPhone, iPad and Apple TV, a wide Home card fills its whole width with the picture; a
title that has only a poster shows the whole poster over a blurred copy of it. *Derivation:* Ryan, 2026-12-29: "It's too blown up and not showing everything. It should
show the whole image. Adjusted to fit the width of the screen at least." Extends FR-316.
**FR-084 [INFERRED]** — A show whose episodes are split across multiple folders/paths on the NAS
appears exactly once, with its episodes merged. On a restricted profile the merge is decided from the episodes that profile can
see, in the show list and the show's seasons and episodes alike, so the detail lists the episodes the
header counted (FRD-002 FR-250). [TASK-924] The DS Video web plane (`TVShow` / `TVShowEpisode`
`list` and `getinfo`) follows the same rule, and its result never depends on database row order. [TASK-995]
The inverse holds too: a folder is ONE show. When a folder holds episodes of more than one show, the
folder takes the name most of its episodes carry, and all of its episodes list under that show, in the
apps and on the web plane alike (one grouping path, `groupEpisodesByShow`); a sequel's own folder is its
own show. Every episode appears in exactly one show. [TASK-999]
**FR-085 [STATED]** — The detail screen shows title, year, runtime, genre, rating, director, cast, and
description. *Derivation:* design-spec B4 §4/§6/§7.
**FR-086 [INFERRED]** — Missing optional metadata is omitted cleanly — never rendered as "null"/"nil" or
an orphaned separator — and **missing artwork must not prevent the detail screen from loading.**
**FR-087 [INFERRED]** — Failed artwork is visually distinguishable from still-loading artwork.
**FR-088 [DESIGN, 2026-09-16, Ryan; reconciled 2026-10-17, TASK-920]** — The server decides what is new.
Just Added shows the newest titles as the server reports them, newest first, at most **16**. A show with
new episodes appears once, as that show, not once per episode. On a restricted profile the rail holds only
titles that profile can see and is not trimmed short (FRD-002 FR-250). Offline, the device's own list of
its newest synced titles stands in, under the same rules. The rail has no watched filter: a title the
profile has started or finished is listed exactly while it is among the newest, online and offline alike
(TASK-986; it also appears in Continue Watching or Recently Watched). The demo library builds its Just Added rail with the same function as the offline list, so it has no watched filter either (TASK-1035). The device's own list is shown only until the server answers, or when the server cannot be reached: a server answer that is empty (a profile whose ceiling hides every new title, a library with nothing added) empties the rail, and the device's list is not put back (TASK-1020). *Derivation:* 0c9b4cd (Ryan: "the server decides
what is new, because it is the one that knows"), superseding design-spec B2's client-side "first 10". The
cap of 16 is what the iPhone and Apple TV apps already request and what the server defaults to. The /web
player sends no `limit` on Just Added or Suggested and takes the server's default for each, so its Just
Added rail is the same 16 as the native apps and the number lives only on the server. [TASK-920]
**FR-089 [STATED]** — Search is reachable from the Home screen on iPhone and searches the **whole**
library, not one section, across both movies and TV shows.
**FR-090 [STATED]** — Search distinguishes "no results for <query>" from a connection error, and the
error state offers retry. *Derivation:* design-spec B6 §3–4.
**FR-091 [STATED]** — Recent searches are offered as selectable chips when the field is empty.
*Derivation:* design-spec B6 §2.
**FR-092 [INFERRED, DESTRUCTIVE]** — Clearing recent searches empties them permanently, verified after
relaunch.
**FR-093 [STATED]** — The grid offers sort (All / A–Z / Year / Rating) and filtering.
*Derivation:* design-spec B3 §1.
**FR-094 [INFERRED]** — Sorting never changes the item count; filtering shows only matching items and
reports the matching count; a filter matching nothing presents a filter-attributable empty state with a
way to clear it.
**FR-095 [STATED; AMENDED 2026-10-17, FRD-002]** — A watchlist exists **per profile**, is reachable on iPad,
and appears on the tvOS Home screen; a profile's saved items must be viewable under that profile on every
supported platform. Entries above the profile's age ceiling are hidden, never deleted (FRD-002 FR-207).
**FR-096 [INFERRED]** — Adding to the watchlist increases its count by exactly one for that identity;
removal decreases it by exactly one and leaves other entries intact; both survive relaunch.
**FR-097 [INFERRED]** — An empty watchlist explains how to add titles.
**FR-098 [INFERRED]** — A failed refresh of an already-loaded library keeps the existing content visible
with a refresh-failed indication; it must not wipe the grid to empty. This covers the Libraries list (the
list stays, a "Couldn't refresh" notice with Retry sits above it; the full-screen error is only for a first
load with nothing to keep) and the library grid on iOS and tvOS. The kept grid must still answer what the user
asked for: if the failed load was for a different genre filter or library, the old grid is not shown as that
result, so the error screen applies instead. Offline, an unfiltered grid falls back to the on-device catalog.
**FR-099 [INFERRED]** — Home-video-type libraries are browsable with whatever metadata exists; they are
not hidden and do not break the library view.
**FR-100 [INFERRED]** — Titles with unusual names (quotes, ampersands, non-ASCII, very long) list, open,
and are findable by search. That includes one-character titles ("M", "Z", "1"): as-you-type search waits
for two characters, but an explicit search (the Search key, a recent search, or Siri) runs at any non-empty
length, and a lone character shows a "press Search" hint instead of a blank screen.

**FR-143 [DESIGN, DESTRUCTIVE, 2026-10-17, TASK-933/937]** — *A server scan resolves doubt toward keeping.*
A folder the server cannot read keeps every title already known under it, and the failure is logged with
the folder and the reason. A library whose folder shows no videos at all (for example an unmounted volume)
while titles are known for it deletes nothing; clearing such a library is done by removing it in settings.
One library that fails to scan does not stop the others, and every failed library is reported. Watch
progress for a title that really was removed is kept for 30 days before it is erased, so a folder that
comes back restores its positions. Of the original files kept after a video is converted, the newest 3 are
kept whatever their age; older ones follow the retention window. (Each change narrows a deletion path;
flagged to Ryan.)

**FR-144 [DESIGN, 2026-10-17, TASK-929]** — *Secrets never reach the server log.* Request logging never
records a body. A query string may be logged, but passwords, one-time codes, session ids, tokens and DSM's
trusted-device token are redacted from it, and from any URL, wherever a request is logged.
*Clarified 2026-10-18 (TASK-1048, widened by TASK-1052):* the other direction holds too: every 5xx the
server answers (`server_error`, `db_error`, `tmdb_error`, `ffmpeg_failed`, `image_fetch_failed`, 503s and
the rest) leaves a log line naming the request method and path (never the query string), the status, the
code, the step that failed and the error underneath it, so a failure that reached a device can be traced on
the NAS. That line carries no PIN, password, token, cookie value or PIN hash, including any a library
error echoes back from a request URL. One helper writes every 5xx, so a new failure site cannot forget the
line; a 5xx that still bypasses it (a DSM status passed straight through) leaves one fallback line saying
no cause was recorded. A failure that repeats is not allowed to flood a NAS log: one site writes at most 3
lines per 30 seconds, and the next failure after that window opens first reports how many were suppressed.
**FR-145 [DESIGN, 2026-09-15, TASK-920]** — *Suggested is decided by the server.* The Suggested rail
offers titles that share a genre with what the viewer watched most recently, from one server request, and
leaves out anything the viewer has already started. It never draws on another profile's history, and with
no history it is simply absent rather than filled with guesses. A show can lead to movies: a genre that only shows
use ("Sci-Fi & Fantasy", "Action & Adventure", "War & Politics") also stands for its movie genres. When the last
title watched gives no suggestion, the next genre and then the title watched before it are used, so the rail is
absent only when none of the last 20 titles watched gives one (Ryan, 2026-12-29). Every Home rail comes to rest with
a card at the left margin of the page. *Derivation:* 0a117a4; DSVideoBackendAPI.md
`/suggested`; FRD-002 FR-250 for the profile ceiling.
**FR-146 [DESIGN, 2026-09-16, TASK-920]** — *The Apple TV Top Shelf gets you back into what you were
watching.* It shows Continue Watching, with resume bars, as widescreen artwork, and falls back to Just Added
when nothing is in progress, so a caught-up viewer still sees content rather than a bare icon. It refreshes
when Continue Watching changes, so a title just finished does not linger. [DESIGN, 2026-10-17, TASK-992]
Refreshing means the app tells tvOS the shelf changed whenever it writes a different shelf or clears one;
tvOS reloads only when told. A rewrite that leaves the shelf as it was tells it nothing. On an account with a restricted
profile, FRD-002 FR-264 narrows this. *Derivation:* 38c6cb5.
**FR-147 [DESIGN, 2026-09-16, TASK-920]** — *Siri can find a title and open it.* App-scoped phrases
resolve against the library. "Play <title> in DSM Video" opens the title's detail page, with Play already
focused. If nothing matches, it opens search with the phrase filled in and says so, rather than failing silently.
"Find <title> in DSM Video" opens search results for the phrase, on iPhone and iPad as well as Apple TV
[DESIGN, 2026-10-17, TASK-993]: iPhone and iPad had no reader for the request, so the app opened and did
nothing. They now show search, over whatever tab is open, with the phrase filled in and the search already run.
The search is an explicit one, so a one-character title ("M") runs; it is not added to recent searches, which
hold only what the viewer typed. A request is acted on once. Neither phrase starts playback [DESIGN, 2026-10-18, TASK-1045, OC-2184]:
Ryan decided a Siri request takes the viewer to the title's detail page and leaves Play to them (resuming from a
voice command, with no position on screen, loses the viewer's place); earlier wording that Siri "plays or resumes"
the title is withdrawn. A bare "play <title>" without the app name is out of reach: that is
an Apple TV-app catalog partnership, not an API. Siri results obey the active profile's ceiling (FRD-002
FR-264). *Derivation:* 542d543.
**FR-148 [DESIGN, 2026-10-17, TASK-959]** — *Every control in the /web player shows when it is pressed,
focused from the keyboard, and disabled.* One shared style covers all buttons (primary, secondary, close,
player menu, next episode, filter chips, sidebar items): a pressed button visibly dips, a keyboard-focused
one draws a clear outline, a disabled one is dimmed with a not-allowed cursor and does not lift on hover.
There is one primary-button look; the Play button is that button, only larger. The sign-in error tint
follows the theme's danger colour in both light and dark. *Derivation:* TRUTHS S2 (every control works and
can be reached). The web player carries the apps' brand red, #D1262F, as its accent in both themes
(decided by Friday for Ryan, 2026-10-17, replacing the earlier blue). The colour is defined once, as
the page's `--brand-red` custom property; the accent tokens (normal, hover, tinted background) and the
logo and avatar gradients all derive from it, so it cannot drift between themes. [TASK-1000, TASK-959 AC4]

---

## 7. Auth (sign in, QuickConnect, pairing, session, sign out)

**FR-110 [STATED]** — Sign-in collects server address (IP **or** QuickConnect ID), username, and password;
successful sign-in reaches library content. *Derivation:* design-spec B1.
*Clarified 2026-10-18 (TASK-1015):* "localhost", with or without a port, is a server address, never a
QuickConnect ID: the app connects to it directly and does not look it up with QuickConnect. A name made
of letters, digits, hyphens and underscores with no dot or port is otherwise read as a QuickConnect ID.
**FR-111 [STATED]** — QuickConnect and direct HTTPS are both supported connection paths, including for
remote access.
*Clarified 2026-10-17 (TASK-1030):* a device that signed in with a QuickConnect ID, or that received one
through pairing, keeps that ID and tries it whenever it connects again: at launch, on reconnect and at
the next sign-in, alongside any home or away address it also knows. Connecting successfully through an
address QuickConnect returned does not replace the ID. The sign-in screen shows the ID, not the address
that answered. Signing in with a direct address instead stops the device from using the old ID.
*Clarified 2026-10-18 (TASK-1053):* looking up a QuickConnect ID through the server is limited like
signing in: ten lookups a minute from one device address, shared with the sign-in and pairing limit, after
which the answer is `rate_limit_exceeded` and the sign-in page says to wait a minute. An ID that is not
letters, digits, hyphens or underscores (at most 64, starting with a letter or digit) is refused as
`invalid_quickconnect_id` without contacting Synology, so the NAS cannot be used to look up arbitrary names.
*Clarified 2026-10-18 (TASK-1056):* the address a video plays from is the address the app is connected
through: on the home network, through the away address, or through QuickConnect, each gets stream links
on that same address, and QuickConnect links are always secure (`https`). The server needs no public
address configured for this, and does not warn that one is missing. A server owner may still pin every
stream link to one address, at the cost of the other connection paths.
**FR-112 [STATED]** — The NAS is discovered automatically on the local network; manual IP entry is not
required.
**FR-113 [INFERRED]** — When nothing is discovered, manual entry remains available and the absence of
discovered servers is not an error.
*Clarified 2026-10-17 (TASK-950):* the search for servers ends. If nothing is found within about eight
seconds, the "looking" indicator stops and the screen says no servers were found; on iPhone it points the
user to the address field, and on Apple TV it says so above the manual sign-in option. It is worded as
information, not as an error. A server that answers later still appears.
**FR-114 [STATED]** — A correct password never displays a stale error from a previous attempt.
**FR-115 [INFERRED]** — Failure causes are distinguished: wrong credentials; unreachable server;
unresolvable QuickConnect ID; account not permitted to use this application; malformed address;
certificate/secure-transport failure (instance of FR-002).
*Clarified 2026-10-17 (TASK-974):* a QuickConnect ID that yields nothing to connect to has three
separate messages, on sign-in and on pairing alike. An ID QuickConnect does not know is named as not
found. An ID that is registered but whose NAS publishes no address says so and points at the
QuickConnect setting in DSM. A lookup that never reached QuickConnect says QuickConnect couldn't be
reached. "Invalid server address" is reserved for input that is neither a parseable address nor
shaped like a QuickConnect ID (letters, digits, hyphens).
*Clarified 2026-10-18 (TASK-1049):* the /web sign-in page follows the same rule. When a QuickConnect ID
cannot be looked up, the page says which of these it is: the DSVideo server it came from could not be
reached, that server could not reach QuickConnect, QuickConnect has no address for the ID, or the answer
was something the page does not recognise (the server's own error code is shown). Each message says what
to do next, and the page never quietly signs in against a guessed "<id>.quickconnect.to" address: that
host is DSM's portal, not DSVideo, and a browser cannot call it from the page. If QuickConnect does return
an address the page cannot sign in to, it says so and points at that address's /dsvideo/ page.
*Clarified 2026-10-17 (TASK-949):* Local Network access turned off for the app is its own cause, named
as such wherever it stops something: the server search, sign-in, and a request mid-session (the banner).
It is never reported as "No network connection" or as the device being offline, because the device's
network works. On iPhone the message offers a way straight to the app's Settings. When the saved
remote address still works, the app keeps using it as for any unreachable local server.
*Clarified 2026-10-17 (TASK-1006):* "wherever it stops something" includes a video that fails to play,
the Apple TV connection indicator, and the message after a watchlist change that could not be saved.
Each names Local Network access, in the same words as iPhone's banner and permission message.
*Note on account permission:* this one is derived from operational project memory rather than from
product copy, and is flagged as such.
**FR-116 [INFERRED]** — Concurrent sign-in attempts yield exactly one session and one definite outcome.
**FR-117 [STATED]** — **Pairing:** a device signs in by entering a short on-screen code shown on an
already-signed-in device; the account and server connection carry over with no password or server
address re-entry. This works in both directions (iOS→tvOS and tvOS→iOS).
*Clarified 2026-10-17 (TASK-972):* the code works on a device that has never connected to any server.
The signed-in device's ways to reach the server (its home address, its away address, its QuickConnect
ID) travel with the code. The new device finds the server on its own local network, redeems the code
there, and keeps both the address that answered and the addresses that came with the code, so it can
reach the server away from home afterwards. First-time pairing therefore needs the new device on the
same network as the server; away from home, a never-connected device signs in with the server address
instead. A device that already has an address uses that address and does not search, so a mistyped
address fails as a mistyped address. If no server is found, the message says so; if Local Network
access is off, it says that (FR-115, TASK-949). A wrong code is reported as a wrong code, never as an
invalid server address (FR-118). On iPhone and iPad the code from a signed-in Apple TV is entered on the
sign-in screen under "Have a code from your Apple TV?"; on Apple TV the code from a signed-in phone is
entered on its sign-in screen. A code is single-use and short-lived, and once 20 wrong codes have been
tried against one code, each device address counting for at most 5 of them, that code stops working and a new one must be generated; one device address cannot revoke anyone else's code (FR-277). Codes and
session tokens never appear in logs (FR-144).
**FR-118 [INFERRED]** — A wrong, expired, or already-used code is rejected with a message naming the
code, leaves the device unpaired, creates no partial session, and allows a retry with a fresh code.
**FR-119 [INFERRED]** — A session established by sign-in or pairing survives relaunch; the user is not
asked to re-authenticate after a cold start.
**FR-120 [INFERRED; duration rule 2026-10-17, TASK-973]** — An unreachable server at launch does not sign
the user out and does not report a credentials failure, **however long the outage lasts**. The app keeps
trying to reach the server for as long as it stays unreachable (backing off to a slow cadence after the
first few minutes, and trying again at once whenever the app returns to the foreground). Giving up on
reaching the server never ends the session; only the server rejecting the session (FR-121) does.
**FR-121 [INFERRED]** — An expired or revoked session is reported as a session problem with a path to
re-authenticate — not as the server being offline or the media being unplayable. After re-authenticating,
progress and watchlist are intact.
*Clarified 2026-10-18 (TASK-1013):* the device never decides on its own that a session has expired. A
session that looks expired or close to expiring when the app opens is renewed with the server; if the
server cannot be reached, the user stays signed in with no sign-in message (FR-120). When the server
refuses the session and signing in again with the saved password does not work either, the session ends
with the session-expired message, rather than carrying on with a session the server will not accept.
**FR-122 [INFERRED, DESTRUCTIVE]** — Sign-out returns the app to the sign-in screen, makes library
content unreachable, persists across relaunch, and leaves **no usable session credential anywhere on the
device** — including data shared with companion extensions or widgets. Surfaces such as a TV top-shelf
row must not continue to show content fetched with the old credentials.
*Note:* corroborated as in-scope by ticket titles TASK-774/775, which is why this is authored at a
high bar; the requirement itself derives from "PRIVATE BY DESIGN".
**FR-123 [STATED]** — **Privacy:** the app connects directly to the user's NAS; media does not pass
through third-party servers. Credentials are not transmitted in cleartext over a path the app itself chose
when a secure path was available.
*Derivation:* "PRIVATE BY DESIGN" (stated); the cleartext clause is inferred from it.
**FR-124 [INFERRED]** — Signing out on one device does not sign out another.
**FR-314 [STATED, Ryan, 2026-12-19]** — *A show has its own synopsis.* The server keeps the text that describes
the show apart from the text of each episode, and sends it with the show's seasons. It comes from the same TMDb
lookup that already names the show, so a new show costs no extra request. Shows that were in the library
before this are filled in by the slow background job that already fills in age ratings: one show at a time, by the
show's name and first year, never during a library scan, and without a change to any episode. A show for which TMDb has
no text is asked about once. Correcting the show's match replaces the text. A profile that may not see the show
does not receive its synopsis (FR-250). When there is no synopsis the server says so, and the app shows none.

**FR-150 [DESIGN, 2026-10-18, TASK-747]** — *A title's cast shows their photos, and the server remembers who they are.*
On a title's detail page the cast list shows each actor's name, the character they play when it is known,
and their photo. An actor without a photo shows their name with a plain placeholder, never a broken image.
The server keeps each title's cast as an ordered list in billing order, taken from the same TMDb lookup
that supplies the rest of the title's details, so a re-scan or a metadata fix replaces the list rather than
adding to it. Cast from a title that is removed from the library is removed with it.
*Existing libraries:* titles scanned before this change have names only. An administrator can ask the server
to fill in the photos and characters for them (`POST /admin/metadata/refresh?scope=cast`). That run reads
each film's own TMDb record and each show's own TMDb record, and never changes a match, so a title whose match
was fixed by hand keeps it. A show with no saved TMDb record is found by its exact name and first year; when nothing
matches, its cast stays as it was. (Corrected 2026-12-19: an episode's record was read as if it were the
show's, which could save another show's cast. The run now also replaces a cast that shares no name with the
title's known cast.) It asks TMDb once per show or movie, not once per episode, goes slowly so it never competes with
playback or a scan, can be run again at any time, and changes nothing but the cast. A title for which TMDb
lists no usable cast is checked once and then left alone, so repeat runs do not keep asking about it; a
lookup that fails is retried on the next run. Until a title is filled in, its detail page shows the names it
already had, without photos.
*Photos:* a photo is fetched from TMDb by the server the first time someone views it and kept in the image
cache, so the app never contacts anyone but the user's own NAS (S4, A2). The cache has a size limit so
photos cannot fill the NAS disk: 1 GB by default, set with `DSVIDEO_IMAGE_CACHE_MAX_MB` (`0` means no
limit). When the cache is over its limit the least recently viewed images are removed first, down to 90% of
the limit, and an image fetched in the last two minutes is never removed. A removed image is simply fetched
again when next viewed.
*In the app (iOS and tvOS):* each cast entry shows the actor's photo when the server gives it a photo id, and
the actor's initials (first letters of the first and last names) on a plain circle when it does not. When
there is no photo id the app makes no photo request at all. In demo mode, or while the server is
unavailable, it asks for no photos and shows initials. A server that only sends names (an older server, or a
title not yet filled in) shows the same initials list; the app prefers the server's ordered cast list and
falls back to the names-only list when that list is missing or empty.
*Derivation:* P1 (the cast list shows who is actually in the film, not just names). Ryan, 2026-10-18: show
cast photos on the detail page. [TASK-747]
**FR-149 [DESIGN, 2026-10-18, TASK-1055]** — *The app suggests updating a server that is older than the app
expects.* Each app release names the newest server it is built for (the "recommended" server version, in
the server package's `MAJOR.MINOR.PATCH-BUILD` form, e.g. 0.3.9-0002). After sign-in, and again each time
the app returns to the foreground, while the server is reachable, the app asks the user's own server which
version it is running. If that version is **older** than the recommended one, a notice appears; if it is the
same, newer, or cannot be read (a development build of the server, an empty or missing version), nothing
appears. Versions are compared as numbers field by field, so 0.3.10-0001 is newer than 0.3.9-0002.
*What the notice says:* that a newer server is available; the version the server is on and the recommended
one; that the newer one has fixes and new features; and the steps: download the server package from
heiloprojects.com/dsmvideo, then on the NAS open Package Center, choose Manual Install, and pick the
downloaded file. The wording is for anyone who opens the app, because the app does not know whether the
account is an administrator on a server this old: it adds "if you don't manage the NAS, pass this on to
whoever does." On iPhone and iPad a **Download Update** button opens that page. Apple TV cannot open a
web page, so it shows the short address and a QR code to scan with a phone. Both have **Not Now**.
*Behavior:* the notice never blocks anything; the app keeps working underneath it. **Not Now** is
remembered on this device for the recommended version it was shown for, so it stays away until a later app
release recommends a newer server, and then returns. Signing out clears it. A failed or skipped check
(device offline, server unreachable, demo mode) neither shows nor hides the notice, because not being able
to ask says nothing about the server's version. The recommended version is kept equal to the version the
server package in this repository ships by an automated check, so a server release cannot go out while the
app still recommends the previous one.
*Derivation:* P1 and S2 (honest: the user is told the real reason a newer app and an older server may not
work well together, and given the way to fix it). S4 and A2 hold: the version is read from the user's own
NAS, nothing is sent to anyone else, and the download page is not in the media or credential path.
Ryan, 2026-10-18: "for anyone using the iOS/tvos app. If it detects that their server is not updated, it
suggests downloading the update and installing it." [TASK-1055]
**FR-151 [DESIGN, 2026-10-18, TASK-747]** — *More Like This: for any title, the server can name other titles
in the library that are like it.* The server computes the list from the user's own library alone; nothing
is sent to any outside service. A title counts as like the one being looked at when it shares at least one
genre with it, or belongs to the same collection (the same collections the Collections rails offer, one
definition). Among those, the best match comes first. A match is stronger for each genre shared and for each
collection shared, a shared collection counting a little more than a shared genre; being from the same
decade (or the next one over) and being the same kind of thing (movie with movie, show with show) add a
smaller nudge, which mostly settles the order between titles that already share a genre or collection and
never lets a title with nothing in common appear. Equal scores go to the better-rated title, then
alphabetically, so the same library gives the same answer every time.
*What is in the list:* a show appears once, however many of its episodes match, and its entry is the same
show entry the Collections rails show (named for the show, the earliest year, the newest added date), ranked
by its best-matching episode. The
title being looked at is never in its own list; looking at an episode, the rest of that episode's show is
left out too. A title with no genres and in no collection has nothing to be like, so its list is empty (a
normal, successful answer, not an error). The list is at most 12 titles unless the caller asks for a
different number, and never more than 30; a number below 1 is treated as 1 and an unreadable one as the
default. Each entry has exactly the fields a title in the library list has (FR-230 progress included), so
the app draws it with the same card.
*Age ceiling (FR-250):* the profile's ceiling is applied exactly as on every other list. A title above the
viewing profile's ceiling, and an unrated title when a ceiling is set, never appears in anyone's More Like
This for that profile. If the title being looked at is itself above the ceiling, the answer is the same
"content restricted" refusal that opening that title gives, not an empty list, so the app can say why.
An id the library does not have is "not found".
*Cost:* one lookup for the title, one for its collections, and one pass over the library to gather at most
2,000 candidates, scored in memory; fast enough for a NAS library of tens of thousands of titles, and the
server logs when a library is large enough to hit the 2,000 limit.
*In the app (iOS and tvOS):* a title's detail page shows a "More Like This" shelf of up to 12 posters below
the cast (on tvOS, below the full-screen hero, reached by moving down). Selecting a poster opens that
title, or the show for an episode. The shelf is shown only when the server returns at least one title. It
is hidden, with no placeholder and no error shown, when the list is empty, when the request fails for any
reason (including "not found" and "content restricted"), and in demo mode or while the server is
unavailable, where no request is made. Failures other than those two expected refusals are written to
the diagnostic log. The request is made once per visit to the page, with no retry, so an unreachable
server never delays the rest of the page. Every poster on tvOS can take focus.
*Derivation:* P1 and A2 (a pick of what to watch next, built from what the user already owns, with no data
leaving the NAS); S4. [TASK-747]
*One shape for every title list [TASK-1058, 2026-10-18]:* a title looks the same wherever the server lists
it. The library list, More Like This, search, the just-watched rail, playlists, downloads, the watchlist, a
show's episode list, Just Added, Suggested and the Collections rails all describe a title with the same
fields, built in one place, so a field added to one reaches all of them. The only differences are the ones
the API doc names: Just Added and Collections carry no watch progress (they are not per-profile), and
Just Added, the watchlist and Collections also say which library a title is in. Search, just-watched,
the watchlist and a show's episode list now also give an episode's show name, season, episode number and
show folder, and playlists and downloads also give the date added, rating and the profile's progress; the
apps can ignore what they do not use. A title the database cannot read now fails the request (a database
error) instead of being left out of the list without a word; Just Added recomputes its rail on the next
request instead of keeping the short one for up to 12 hours.

**FR-152 [DESIGN, 2026-10-18, TASK-748]** — *A person with no server is shown how to install one, and the
first connection to a server says what it found.* Three parts.
*(1) Install the server.* The help sheet on the sign-in screen has an **Install the server** topic, and
Settings > Help has the same steps; both read ONE list (download the package from heiloprojects.com/dsmvideo,
install it from Package Center > Manual Install, point it at the Movies and TV folders, note the NAS
address), so they cannot disagree.
*(2) When the install link appears.* A failed sign-in or pairing offers the install help **only when no
DSVideo server answered**: the network was unreachable or timed out, or a host answered but is not DSVideo
Server. It is never offered for a wrong password, a permission refusal (401/403), a Local Network
permission denial, a failed QuickConnect lookup, or a TLS/certificate failure, because in each of those a
server is there or the fix is elsewhere. A host that answers the sign-in request with a bodyless 404 (a
NAS with DSM but no DSVideo Server) says so honestly: "Something answered at this address, but it isn't
DSVideo Server. Is DSVideo Server installed on your NAS?", and it gets the install help. The link is
shown for the error on screen only; a later, different error does not inherit it. On iPhone and iPad the
link opens the download page; Apple TV (sign-in and pairing screens) shows the short address and a QR
code, with no new button.
*(3) First connection.* The first time the user signs in to a server, once the first sync has finished the
app shows "Found N libraries, M videos" (singular when 1; thousands separated) for a few seconds. It is
computed after the sync, so it never delays or blocks sign-in, and the count is only what the active
profile may see (a Teen profile is not told about hidden titles). It appears **once per server**: servers
are told apart by QuickConnect ID when one is used, else by address and port, and a server is marked
as welcomed only when the moment was shown. A server with nothing synced yet shows nothing and stays
pending. Only a sign-in the user started (the Sign In button, or a pairing code) triggers it; a silent
reconnect of an existing install does not. Signing out clears anything pending but not the memory of
servers already welcomed.
*Acceptance:* AC-1 the Install the server topic exists on both screens from one step list and the link is
`RecommendedServer.downloadURL`; AC-2 the link appears for unreachable and not-DSVideo and for nothing
else; AC-3 the moment shows once per server and never blocks sign-in; AC-4 Apple TV sign-in and pairing
show the address and QR code on a no-server-answered failure and every tvOS button keeps `.focused()`;
AC-5 this requirement.
*Derivation:* P1 and S2 (honest: the error names the real cause; a person with no server is shown the
way to get one). Ryan, 2026-10-18 (onboarding gaps found by walking a first-time user through the app).
[TASK-748]

**FR-153 [DESIGN, 2026-10-18, TASK-743]** — *Titles are findable from the iPhone's system search, and the
detail page is offered back to Siri.* Spotlight (iPhone and iPad; Apple TV has no equivalent) lists the
library: one result per movie and **one per show** (never one per episode), showing the title, the year,
and a small poster when one is available. Choosing a result opens that title's detail page, the same
destination as FR-147 and the Top Shelf link, and never starts playback. A show's result opens its first
episode's page. Opening a title's detail page also donates it to Siri, so it can be suggested again.
*What is shared:* title, year, show name and a small poster picture only. Never a stream address, a sign-in
token or the address of the poster.
*Whose library:* only what the **active profile** may see, by the same ceiling rule as every other list
(FRD-002 FR-242). An account with profiles where none has been chosen yet indexes nothing. The index is
emptied on sign-out and on every profile switch, then rebuilt for whoever is active, so a restricted
profile never finds a title that the previous profile could. Demo mode indexes nothing.
*Keeping it current:* after each library sync and each profile switch the app compares what it should
list with what it listed before and adds, updates or removes only the difference; it never rebuilds the
whole index just because something changed. Posters are fetched in limited batches (150 per pass) so a
large library does not hammer the NAS; titles listed without a poster get one on a later pass.
*Server change:* the app has no separate "change server" action; signing out is the path that discards
the library, and it empties the index. Switching between a server's LAN and remote addresses (a base-URL
change on the same server) is the same library, so it deliberately keeps the index; only sign-out clears it.
*Acceptance:* AC-1 a movie is one result and a show is one result; AC-2 a restricted profile's index
contains no title above its ceiling and an unchosen profile's is empty; AC-3 a profile switch and a sign-out
empty the index, then a profile switch refills it for the new profile; AC-4 a result opens the detail
page without playing; AC-5 nothing indexed carries a URL or token; AC-6 this requirement.
*Derivation:* P1 (every title is findable, here from the phone's own search), S4 (nothing shared that
could expose the account) and S5 (profiles keep their ceilings). TASK-743.

**FR-154 [DESIGN, 2026-10-18, TASK-743] — SHELVED [RYAN, 2026-10-18]** — *Not shipped: Ryan shelved the widget. It stays built for Debug simulator only and is never embedded in Release; the Release App Group switch and the profile migration's on-device check are not done. Reinstating it needs Ryan.* *A Continue Watching widget shows the active profile's
in-progress titles on the iPhone Home Screen, without ever contacting the server.* The widget lists at
most **4** titles, in the same order as the app's Continue Watching rail (most recent first). Each shows
the title (a show's name for an episode), a subtitle ("S2 · E4" for an episode, the year for a movie), how
far through it the person is, and a small poster when one is available. Tapping one opens that title's
detail page (`dsvideo://item/{id}`, the same destination as FR-147 and FR-153), and never starts playback.
*What is shared:* title, subtitle, a progress fraction, the poster's image id and a small poster picture
only. Never a stream address, a sign-in token or the address of a poster.
*The widget makes no network call.* It draws only what the app last wrote to a snapshot file in the app
group. Apple TV has no widget and writes no snapshot.
*What the widget shows (iPhone, small and medium):*
- **Small** shows the most recent title only: its poster, the title (up to two lines), the subtitle when
  there is one, and a progress bar when there is a usable fraction.
- **Medium** shows up to **4** posters side by side at 2:3, in rail order, each with its own progress bar.
  A title with no poster picture draws a plain tile carrying its title, so it is still identifiable.
- **A progress bar** appears only when the fraction is a real number, drawn clamped to 0-100%. No usable
  fraction means no bar at all, never an empty one.
- **Empty state:** a missing, unreadable, empty or other-profile snapshot (no app group, nothing in
  progress, no profile chosen) shows the calm line "Nothing in progress", never an error.
- **Tapping** a title opens `dsvideo://item/{id}`: the small widget opens its one title, and each medium
  poster opens its own. Tapping the empty state opens the app.
- **Where it ships:** the widget needs its own App ID and the App Group on both the app and the widget,
  and neither exists yet. Until they do, it is built and embedded **only in Debug simulator builds**;
  Release and device builds do not include it. Shipping it is a separate step that needs the signing
  resources first.
*Whose titles:* only the **active profile's**, by the same ceiling rule as every other list (FRD-002
FR-242). The snapshot records which profile it was written for, and the widget shows it only while that
profile is the active one, so profile B never sees profile A's titles even in the moment before the app
rewrites the file. An account with profiles where none is chosen yet, and a server without profiles,
get no snapshot. Demo mode writes none, and an empty Continue Watching rail removes it.
*When it is written and cleared:* the app writes the snapshot whenever Continue Watching changes and
whenever the profile list (and so the ceiling) changes, and asks the widget to refresh only when the file
really changed. The snapshot is deleted on sign-out and on every profile switch, before the new profile's
titles load. A failed write removes the old snapshot rather than leaving it advertised. Posters are fetched
once each and reused; a poster that arrives after a sign-out or profile switch is dropped.
*One-time profile migration (upgrade):* the widget needs the App Group, which the iPhone app does not hold
today. Without it, the profile list and the active profile live in the app's own preferences; with it,
they live in the group's, which starts empty. On first launch after the app gains the group, the app copies
the profile values across once, so a person is not sent back to the profile picker by the upgrade. It
copies only when the group holds none of those values (it never overwrites), never deletes the old copy,
and records that it has run: the record survives sign-out, so signing out is never undone by copying the
old values back. Without the group it does nothing.
*Known limit, device verification pending:* the location of the old preferences file is inferred from how
the system stores a named defaults suite (`Library/Preferences/group.HeiloProjects.DSReel.plist`), not
observed on a device. If the inference is wrong, the copy finds nothing and profiles reset once on the
upgrade (the person chooses a profile again; no data is lost). To be confirmed on a device with an
installed pre-upgrade build before the widget ships.
*Acceptance:* AC-1 the snapshot holds at most 4 titles in rail order and only the active profile's; AC-2 no
title above the profile's ceiling is in it, and an unchosen or no-profile scope has no snapshot; AC-3
a snapshot written for one profile is shown to no other; AC-4 sign-out and every profile switch delete it,
and an empty rail or demo mode leaves none; AC-5 an unchanged snapshot is not rewritten and does not refresh
the widget; AC-6 nothing in the snapshot carries a URL or token and the widget makes no network call;
AC-7 the profile migration copies once, never overwrites, never deletes the old copy, and its record
survives sign-out; AC-8 this requirement; AC-9 small shows only the first title and medium at most 4,
in rail order; AC-10 a missing, empty, unreadable or other-profile snapshot shows "Nothing in progress"
and no error; AC-11 a progress bar is drawn only for a finite fraction, clamped to 0-100%, and a title
with no poster still shows its title; AC-12 a tap opens `dsvideo://item/{id}` for that title; AC-13 a
Release or device build contains no widget until its signing resources exist.
*Derivation:* P1 (the title you were watching is one tap from the Home Screen), S4 (display data only; no
address or token leaves the app) and S5 (profiles keep their ceilings, and one never sees another's), A2
(no server of ours, and the widget itself reaches no server at all) and S3 (the upgrade must not lose the
person's profiles). TASK-743 (B1: snapshot and migration; B2: the widget itself).

**FR-277 [DESIGN, DESTRUCTIVE, 2026-11-03, TASK-1082]** — *One attacker cannot lock everyone out of pairing, and wrong codes are counted where they come from.* Wrong pairing codes are counted two ways. Per device address: 10 wrong codes in a window lock that address out of pairing for 15 minutes (429 with `Retry-After`); other addresses are unaffected. Per code: each address adds at most 5 failures toward any one code, and a code is revoked only at 20, so revoking a code takes at least four distinct addresses. The earlier rule (20 wrong codes from anywhere revoked every outstanding code) is removed, because one address could use it to stop every user pairing. The failure tables are bounded (10,000 entries) and swept; at the bound new entries are refused rather than evicting existing counts. The device address is the TCP peer, or the forwarded address only when the peer is loopback (FR-278). *Safety envelope:* this narrows, never widens, what an attacker can do; it does narrow the revoke-everything response, which is a deliberate change. *Acceptance:* AC-1 one address's failures never revoke another address's code; AC-2 an address past 10 failures is refused with 429 and `Retry-After`; AC-3 a code is revoked only when enough distinct addresses reach 20; AC-4 the tables stay bounded and expire. *Derivation:* P1-1/P2-4 of the TASK-1076 security review; TASK-1082.
**FR-278 [DESIGN, 2026-11-03, TASK-1082]** — *Every route that forwards a login to DSM is limited per device address.* Sign-in, QuickConnect lookup, DSM info and the other DSM passthrough forwards share per-address fixed-window limits (authentication forwards 60 a minute, metadata forwards 120 a minute); over the limit the answer is 407 with `Retry-After: 60`. The address is the TCP peer, or `X-Forwarded-For`/`X-Real-IP` only when the peer is loopback (the NAS reverse proxy), so a remote client cannot choose its own address. *Acceptance:* AC-1 every DSM-forwarding branch is counted; AC-2 a forged forwarding header from a non-loopback peer is ignored; AC-3 over the limit returns 407 with `Retry-After`. *Derivation:* P1-1; TASK-1082.
**FR-279 [DESIGN, 2026-11-03, TASK-1082]** — *An unknown session id costs the server at most one DSM check, and not many.* A session id the server has not seen is validated with DSM only after: a 256-character length cap; a 60-second negative cache of ids DSM definitively rejected (stored as a hash, capped at 4,096 entries, refusing rather than evicting at the cap); a per-address limit of 30 checks a minute; and a concurrency cap of 8 simultaneous checks, past which the request is refused rather than queued. Simultaneous requests carrying the *same* id share one check (the cap and the per-address limit count distinct ids, so a burst of one valid id from a freshly signed-in client is served, not refused); the shared answer is never kept except DSM's definitive "invalid". A transport failure is never cached as "invalid", so a DSM outage does not lock valid users out. *Acceptance:* AC-1 a repeated bad id reaches DSM once per cache window; AC-2 a transport error is retried, not cached; AC-3 a valid id passes; AC-4 the per-address limit and the concurrency cap fail closed; AC-5 the cache never exceeds its bound. AC-6 24 concurrent requests with one valid, not-yet-stored id are all served from one DSM check. *Derivation:* P1-3; TASK-1082.
**FR-280 [DESIGN, 2026-11-03, TASK-1082]** — *Login bindings do not grow without bound, and nothing validates sessions without DSM.* The short-lived record tying a DSM login to a device (2 minutes) is swept on expiry and capped at 4,096 entries, refusing new ones rather than evicting at the cap. The `DSVIDEO_ALLOW_UNVALIDATED_DSVIDEO` switch, which let a deployment accept session ids without validating them with DSM, is removed; setting it has no effect. *Acceptance:* AC-1 expired bindings are removed; AC-2 the count never exceeds the cap; AC-3 no configuration accepts an unvalidated session id. *Derivation:* P2-5, P2-7; TASK-1082.
**FR-281 [DESIGN, DESTRUCTIVE, 2026-11-03, TASK-1082]** — *A path is inside the media root only after symlinks are resolved.* Before the media-root containment check, both the path and the roots are resolved through symlinks (resolving the deepest existing ancestor and re-attaching any not-yet-existing tail). A path that escapes the root through a symlink is refused; a dangling symlink or any resolution error is a refusal. A `..` is applied after the symlinks before it are followed, as the operating system does (so `root/link/../x` is judged by where it really lands), and a `..` in a path that does not fully exist is refused. The path that passed the check is the path then opened, probed, streamed or given to ffmpeg, never the original string. A library that deliberately links a folder from outside its root no longer plays or reads sidecars from that folder through the contained-path checks; link it as a root instead. Subtitle sidecars are looked up beside the resolved (real) file, not beside the link that led to it, consistent with opening what was checked: a symlinked video whose real file lives in another folder takes its sidecars from that folder, and sidecars sitting next to the link alone are not found. (Decision 2026-11-03: the owner's library contains no symlinks.) Supersedes the earlier lexical-only check. *Acceptance:* AC-1 a symlink inside the root pointing outside is refused; AC-2 a dangling symlink is refused; AC-3 ordinary paths, including not-yet-existing ones under the root, are accepted; AC-4 `root/link/../secret` with `link` pointing outside the root is refused. *Derivation:* P3-2; TASK-1082.
**FR-282 [DESIGN, DESTRUCTIVE, 2026-11-03, TASK-1082]** — *Nobody becomes server admin by being first.* The server admin is the account named in `DSVIDEO_ADMIN_USER`, or, when that is unset, the owner already recorded by an earlier install (`owner_username`). The former fallback that made the first user to sign in the admin is removed. A fresh install with neither has no admin until `DSVIDEO_ADMIN_USER` is set, and global settings (such as the TMDb key) stay locked meanwhile. *Safety envelope:* this narrows who can change server-wide settings; existing installs with a recorded owner are unchanged. *Acceptance:* AC-1 with neither set, no account is admin; AC-2 the configured admin and a recorded owner remain admin. *Derivation:* P3-3; TASK-1082.
**FR-283 [DESIGN, 2026-11-03, TASK-1082]** — *The server counts requests that arrive from outside the NAS.* Requests whose TCP peer is not loopback (that is, that did not come through the local reverse proxy) are counted, exposed as `nonLoopbackRequests` in `/admin/status`, and logged once a day as a delta. The count is taken before the forwarded-address header is trusted, so it reflects the real peer. *Acceptance:* AC-1 loopback peers are not counted; AC-2 other peers are; AC-3 the figure is in `/admin/status`. *Derivation:* TASK-1082 acceptance criteria.
**FR-284 [DESIGN, 2026-11-03, TASK-1082] — DEFERRED** — *Item ids stay 32-bit for now.* Widening the item id (P2-8) was assessed and deferred: the ids are cached by the official DS Video app and by this app's clients, so a widening needs a compatibility lookup and an on-device check that cannot be made safely here, and a half-migration would orphan progress and watchlist rows. Until it lands, the server logs when two titles produce the same id (collision detection). Reinstating needs a migration plan with backup. *Derivation:* P2-8; TASK-1082.

---

## 8. Offline (no server reachable)

**FR-130 [STATED]** — With the NAS unreachable, the app states that the server is offline. It does not sign
the user out and does not report a credentials error.
*Clarified 2026-10-17 (TASK-973, TASK-953):* the server-offline indicator appears as soon as any request
fails to reach the server, from any screen, including a cold start onto cached content. It is not
deferred until a background check notices. It clears as soon as the server answers again. A cancelled
request (for example, the user navigating away) is not an outage and changes nothing.
**FR-131 [STATED]** — An unreachable server never renders as an empty library. "We could not load" and
"there is nothing here" are distinct states on every surface (instance of FR-001, and the single
highest-value requirement in this FRD).
**FR-132 [INFERRED]** — Where library metadata has been cached, it is shown with a visible server-offline
indicator rather than presented as a freshly confirmed live list.
*Derivation:* competitive research P10 states the pattern; treating it as a requirement is inference.
**FR-133 [STATED]** — Offline, Play is unavailable up front on non-downloaded titles, and available and
functional on downloaded ones.
**FR-134 [INFERRED]** — Downloaded titles are visually distinguishable offline so the user can see what is
playable now.
(Realised by the FR-041 mark and dimming; one rule, `DownloadManager.badgeState`, drives every card.)
**FR-135 [INFERRED]** — The Downloads list is truthful offline — it does not require the server to render,
and zero downloads reads as "nothing downloaded", not as a server failure.
**FR-136 [STATED]** — Search offline is a connection error with retry, not "no results".
**FR-137 [INFERRED]** — Offline progress and offline watched/watchlist changes are retained and
reconciled on reconnection, or the user is told at the time that they could not be saved.
Watchlist changes take the second path: a change the NAS does not receive is undone (a removed title
returns to its old place) and a brief message says so, naming the cause (no internet connection, or the
NAS can't be reached).
**FR-138 [INFERRED]** — Cached content, the downloads list, and the signed-in session all survive a cold
start while offline.
**FR-139 [INFERRED]** — On reconnection, retry (or foregrounding) restores live content, clears the
offline indicator, and requires no re-sign-in; items removed from the NAS stop being offered.
**FR-140 [INFERRED]** — A download cannot be started offline; the attempt is refused with the real reason
and leaves no entry claiming to be playable. A transfer interrupted by connectivity loss reports an
interrupted state, never completed.
**FR-141 [INFERRED]** — Every surface reports the offline condition consistently; no screen shows a
success-looking or blank state while another reports offline.
*Clarified 2026-10-17 (TASK-988):* Apple TV shows the same indicator, in the same words as iPhone, over
the top of every screen including detail screens. It never takes focus, and it clears when the server
answers again with no re-sign-in.
**FR-142 [STATED]** — The offline error screen on tvOS is focus-navigable; its retry control can be
reached and activated (instance of FR-006).

---

## 9. Requirements the product surfaces could not settle

Recorded honestly rather than guessed:

1. **Thresholds.** No product surface states the elapsed fraction at which a title becomes "in progress",
   nor the fraction at which it becomes "watched", nor the stall duration before the connection-lost error
   fires. The contract therefore asserts the *existence and consistency* of thresholds and resumption
   "within 2 seconds of where the viewer left off", not specific numbers. **These need Ryan's numbers.**
2. **Track-selection memory.** Whether a chosen subtitle/audio track is remembered per title, per show,
   or not at all is unstated. OC-PLY-024 asserts only that behavior is consistent and that an explicitly
   disabled track is never silently re-enabled.
3. **Sign-out and downloads.** Answered 2026-12-19: sign-out deletes them and says so first (FR-044).
4. **Season expansion memory.** OC-LIB-014 is the one assertion in the whole set marked
   `must_verify: false`, because no surface states whether expansion persists.
5. **Download quality selection and wifi-only** appear in the competitive research as patterns Plex has;
   nothing in DSM Video's own copy promises them. **Not specified here.** If they exist, they are
   unspecified features.

---

## 10. Module coverage summary

| Module | Assertions | Notes on derivation strength |
|---|---:|---|
| progress | 28 | Strong. "Continue Watching" and mark watched/unwatched are explicit App Store promises; design-spec supplies the exact membership rules. |
| downloads | 26 | Medium-strong. The *existence* and cell states are stated (design-spec B7); the "downloaded means playable" contract is inferred from one release-note sentence and is the most important inference in this document. |
| playback | 40 | Strongest. The iOS and tvOS release notes enumerate playback behaviors in unusual detail. |
| library | 42 | Strong for browse/search/watchlist; sort/filter specifics come from the design spec rather than shipped copy. |
| auth | 36 | Medium-strong. Pairing, QuickConnect, Bonjour and privacy are stated; the failure-cause taxonomy is largely inferred. |
| offline | 23 | Medium. Two release-note sentences plus a privacy promise carry it; the cached-content behavior (FR-132) is the weakest link and is the one area where the contract may be asserting a product decision that was never made. |

---

*This FRD is a reconstruction. Where it and the shipped app disagree, that is the point: this document
says what was promised, and the retrofit's job is to find out which promises hold.*
