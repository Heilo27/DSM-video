# FRD-002 — Profiles, Age Ratings and Kids' Collections

**Status:** Specified 2026-10-17 (TASK-914). Server part A in progress (TASK-916).
**Authority:** Ryan's decisions of 2026-10-17 are tagged **[RYAN]** and are binding. Design calls made to
carry them out are tagged **[DESIGN]**; those can be revised without going back to Ryan.
**Truths:** `docs/TRUTHS.md` (draft). **Mission:** `docs/frd/FRD-000-mission.md`.
**API contract:** `docs/api/ProfilesAPI.md`. **Architecture:** `docs/decisions/ADR-001-profile-visibility.md`.
**Depends on:** TASK-915 (fetch and store US certification, production companies and keywords).
**Amends:** FRD-001 FR-008 (new), FR-013, FR-095.

## Truth Test
- Serves: **S5** "Optional profiles inside one account" (Ryan, 2026-10-17).
- Supports: S1 (each viewer's position is one server-held truth on every device), S2 (Continue Watching
  stops showing someone else's position), S3 (migration keeps every existing position).
- Violates: none. Checked against A4 "not a second login system": a profile PIN works only inside a session
  DSM already authenticated and never grants server access by itself, so it is a lock, not a login.
- Verdict: **KEEP.** Ryan ruled on 2026-10-17 and added S5, in narrowed form: the product is still one
  account per DSM user (the product is already multi-user). Profiles are an optional subdivision of one
  account.

---

## 1. Terms

| Term | Meaning |
|---|---|
| **Account** | One DSM user signed in to DSVideo (server identity `u_<dsm username>`). Each account has its own profiles. A NAS with three DSM users has three independent sets of profiles. |
| **Profile** | A viewer within an account, with its own watch history, progress, watchlist, age ceiling and optional PIN. |
| **Owner profile** | The profile created automatically for every account. It manages the others. Not to be confused with the **server admin** (`DSVIDEO_ADMIN_USER` / `owner_username`), which is a DSM account with rights over server-wide settings. Nobody becomes admin by being first to sign in (FRD-001 FR-282). |
| **Age level** | An integer 1–4 from the rating ladder (§6). Every title has one; every profile has a maximum. |
| **Restricted profile** | Maximum age level below 4 (Adult). Unrated titles are hidden from it. |
| **Kids' profile** | Maximum age level 2 (Older Kids) or below. Browses by collections instead of genres (§9). |
| **Active profile** | The profile a request is served for (§4). |

## 2. Profiles

**FR-200 [RYAN]** An account has at most **4 profiles, the owner profile included**. Creating a fifth is
refused with `profile_limit_reached`.

**FR-201 [RYAN]** Each profile has its own watch history, progress and watchlist. Another profile in the
same account never sees, resumes from or changes them.

**FR-202 [RYAN]** Each profile has a maximum age level (§6). A profile sees only titles at or below it.

**FR-203 [DESIGN]** A profile has: a name (1–20 characters after trimming, unique within the account
regardless of case; **[DESIGN, 2026-10-17, TASK-952]** a character is a Unicode code point, counted the same by the server
and by the apps' editor, so an emoji sequence such as a family counts as several and "Grandma 👨‍👩‍👧‍👦 Smith" is 21; the editor shows the count as n/20 and says why Save is off; **[DESIGN, 2026-10-17, TASK-1023]** "trimming" removes, from both ends only, exactly the Unicode White_Space characters: U+0009–U+000D, U+0020, U+0085, U+00A0, U+1680, U+2000–U+200A, U+2028, U+2029, U+202F, U+205F and U+3000, on the server and in the apps alike. Other invisible characters, such as U+200B zero-width space, U+FEFF and U+180E, are not trimmed and count as characters. One shared test vector, `docs/test-vectors/profile-name.json`, is asserted by both the server and the apps), an avatar key chosen from a fixed set built into the apps (no image uploads), a
maximum age level, and whether a PIN is set. The PIN itself is never returned by any endpoint. An avatar
key is 1–32 characters of letters, digits, `-` and `_`; anything else is refused with `invalid_avatar`.

**FR-204 [DESIGN]** Every account has exactly one owner profile, created automatically: at migration for
existing accounts (§5) and at first sign-in for new ones. Its name defaults to the DSM display name. The
migration runs without a DSM session, so it uses the DSM username the server already holds for the account
(else the account id), and the next sign-in replaces that name with the DSM display name unless the owner
has renamed the profile. Its
maximum age level is fixed at 4 (Adult) and cannot be lowered, because the owner manages profiles and must
be able to see every title it manages. It cannot be deleted (`owner_profile_immutable`).

**FR-205 [DESIGN]** An account with only its owner profile behaves exactly as DSVideo does today: no
picker, no PIN prompt, nothing filtered.

**FR-206 [DESIGN, DESTRUCTIVE]** Deleting a profile permanently deletes that profile's progress, watch
history and watchlist. Nothing else is touched: no media, no other profile's data, no downloads. Before
deleting, the app confirms with wording that names what is lost. A device whose active profile was deleted
returns to the profile picker on its next request (`unknown_profile`). Every other device removes its own
local copy of the deleted profile's positions and pending uploads the next time it loads the profile list;
downloads are never touched (they belong to the account). [2026-10-17, TASK-935, destructive: device-local
copy only, the server copy is already gone]

**FR-207 [DESIGN]** Lowering a profile's maximum age level **hides** progress and watchlist entries that are
now above it. It never deletes them, and raising the level brings them back.

## 3. PINs and profile management

**FR-210 [RYAN]** Any profile may have an optional PIN of exactly 4 ASCII digits. Anything else is refused
with `invalid_pin_format`.

**FR-211 [RYAN]** Creating, editing (name, avatar, age level, setting or clearing a PIN) or deleting **any**
profile, the owner's included, requires the owner profile's PIN. A missing PIN is refused with
`owner_pin_required`; a wrong one with `pin_incorrect`.

**FR-212 [DESIGN]** The owner profile must have a PIN before a second profile can be created
(`owner_pin_not_set`), and its PIN cannot be cleared while any other profile exists. Without this, FR-211
would protect nothing. The owner may set a first PIN with no prior PIN, because only the account holder
has a session at that point.

**FR-213 [DESIGN]** Selecting a PIN-protected profile requires its PIN, verified **by the server** every time
the profile is entered. The app never stores or checks PINs itself. **[DESIGN, 2026-10-17, TASK-958]** While the
server is checking, the keypad is disabled and every key is drawn dimmed, so it never looks tappable while taps do nothing.

**FR-214 [DESIGN]** PINs are stored only as a salted, deliberately slow hash; the cost is tuned so one check
stays well under a second on the slowest supported NAS CPU. A PIN is never stored in plain text, logged or
returned.

**FR-215 [DESIGN]** PIN checks are rate-limited per profile. Every endpoint that accepts a PIN, owner-PIN
management calls included, shares one failure counter for that profile. After 5 consecutive failures the
profile's PIN checks are refused for 5 minutes with `pin_locked` and a `retryAfterSeconds`. Each further
lockout doubles the wait, up to 1 hour. A success resets the counter. The counter, the lockout count and
any running lockout survive a server restart: restarting never hands back a fresh set of guesses or a
shorter wait. Setting, changing or clearing a profile's PIN, or deleting the profile, clears its counter.
[2026-10-17, TASK-932]

**FR-216 [DESIGN]** A forgotten owner PIN is reset by re-entering the **DSM password** (and OTP, if the
account has one), checked against DSM exactly as at sign-in and subject to the sign-in rate limit. This
keeps DSM as the only identity (A4). If DSM cannot be reached or gives no usable answer, the reset is
refused with `dsm_unavailable` (503), never `password_incorrect`: an unreachable NAS service is not a wrong
password. The password must belong to the DSM user who owns the account (FR-224), not merely to a DSM user
whose name maps to it. If the account has two-factor sign-in and no OTP was sent, the reset is refused with
`otp_required` (403), never `password_incorrect`: the password may be right, and the app must ask for the
code. The app says the account uses two-factor sign-in and asks for the DSM verification code with the
password, never the raw code name. [2026-10-17, TASK-961] When the reset is refused with
`dsm_unavailable`, the app says it couldn't reach DSM on the NAS to check the password, that nothing
was changed, and to try again, never that the password is wrong and never the raw code name; the
user stays signed in. [2026-10-18, TASK-1014] On iOS/iPadOS and tvOS, the owner's PIN pad offers
"Forgot PIN?", including while it is locked out. It asks for the DSM password, an optional DSM
verification code and a new PIN entered twice. The password is sent exactly as typed. A blank code is
not sent. Any refusal is shown on that screen in the words above, keeps what was typed, changes nothing
and never signs the user out. A reset that succeeds opens profile management under the new PIN.
[2026-10-18, TASK-1016] A forgotten PIN on any other profile is cleared or changed by the owner under FR-211.

**FR-217 [DESIGN]** PIN and profile errors are **never** HTTP 401. The apps treat 401 as an expired session
and sign out (APIClient, DownloadManager), so a wrong PIN answered with 401 would sign the user out and
blame the session (FRD-001 FR-002, FR-121). Wrong DSM password during a PIN reset is `password_incorrect`
(403), not the sign-in endpoint's `invalid_credentials` (401).

## 4. Which profile a request is for

**FR-220 [DESIGN]** A client names the active profile with the request header `X-DSVideo-Profile:
<profileId>`. The server checks that the profile belongs to the token's account. An unknown id, or an id
from another account, is refused with `unknown_profile` (403). Both cases get the same answer, so the error
reveals nothing about other accounts. The profile management routes (`/profiles*`) are the exception: an
unknown or deleted id falls back to FR-221, so a device holding a deleted profile can still load the picker,
and the response names the profile actually used.

**FR-221 [RYAN]** A request **without** the header (shipped app builds, the `/web` player before FR-269, the Synology
WebAPI compatibility layer, any client that predates profiles) resolves as follows:
- If the account has **any restricted profile**, the request is served for the **most restricted** profile:
  the lowest maximum age level, ties going to the earliest-created.
- Otherwise it is served for the owner profile.

This shuts the "use an old build" bypass. The consequence is deliberate: in a family account, a shipped
iPhone build sees the kids' library, and its progress and watchlist changes are written to that kids'
profile. FR-267 is what keeps the owner whole: both platforms ship the picker in the same release.

**FR-222 [DESIGN]** Every authenticated response carries `X-DSVideo-Profile` naming the profile it was
served for, so a client and a test can see what the server resolved.

**FR-223 [DESIGN]** The server does not ask for proof of PIN entry on each request. The PIN gates the
**apps'** profile selection (FR-213). §11 sets out what that does and does not protect.

**FR-224 [DESIGN] One DSM user, one account.** Two DSM users are always two DSVideo accounts, even when
their names differ only by punctuation or letter case (`john.smith` and `john_smith`). An existing account
belongs to the first DSM user to sign in to it after this rule shipped; a later, different DSM user whose
name maps to the same account gets a new, empty account of their own. No existing data is moved or deleted.
A sign-in issued before the rule to a DSM user who turns out not to own the account stops working and must
sign in again; the owner's own sign-ins keep working. [2026-10-17, TASK-931]

## 5. Per-profile data and migration

**FR-230 [RYAN/DESIGN]** Progress, watch history (which drives Suggested and Continue Watching) and the
watchlist are kept per profile. Playlists, server-side download marks and settings stay per account.
Playlists and download marks are not used by any shipped app, and settings are device and server
preferences, not viewing history. Their contents are still filtered by the active profile's ceiling when
listed (§7).

**FR-231 [DESIGN]** Progress writes are accepted for any title, even one above the active profile's ceiling.
History is the viewer's own data, filtering applies when reading, and refusing a write would silently lose
a position (S3). Watchlist **adds** above the ceiling are refused (`content_restricted`), because the app
never offers them.

**FR-232 [DESIGN, DESTRUCTIVE: production migration]** On upgrade, every existing account gets an owner
profile, and every existing progress and watchlist row is assigned to it. No row is deleted, and no position
or watchlist entry changes value. Safety envelope, all required:
1. Before migrating, the server writes a full copy of the database file next to the original and logs its
   path. The copy holds every account's history, so only the server's own user can read it. If that copy cannot be written, the migration does not run and the server does not start. It
   logs the real cause (for example, "Profiles migration needs N MB free next to the database; X MB
   available") so DSM shows the package as failed to start. There is no dual-schema serving mode (Friday,
   2026-10-17: running both schemas would double every progress and watchlist query, to cover a disk-full
   case that breaks the NAS anyway).
2. Rows are copied, never moved in place. The migration counts rows before and after, per table and per
   account. On any mismatch it rolls back, and the old tables stay authoritative.
3. The pre-migration tables are kept under a renamed name. Dropping them is a separate, deliberate change
   in a later release, flagged to Ryan when it happens.

**FR-233 [DESIGN]** After the app upgrades, positions already stored on the device belong to the owner
profile. The device's local progress is kept per profile, and its progress sync cursor is per profile, so
switching profiles never mixes or overwrites another profile's positions (FRD-001 FR-014, FR-015, FR-019
apply per profile).
Until the device knows which profile it is acting for (an offline launch, a profile list that failed to
load, or a sync that started before the list loaded), it neither uploads nor downloads positions, nor reads
or changes the watchlist: that traffic waits, and positions stay on the device, until a profile is active
or the server proves it has no profiles. Stored positions reach the owner only by that explicit hand-over,
never by a request without a profile, which FR-221 would serve for the most restricted profile.
On an account with profiles where no profile is chosen (the picker is pending, or the active profile was
deleted on another device), the device shows only titles allowed to the most restricted profile and saves
no progress: there is nobody to file it under, and it never goes to the owner. A position saved by a
player belongs to the profile that started playback; if that profile is no longer active when the save
happens, the save is dropped. Offline resume positions on downloaded files are per profile too; the single
position stored before profiles becomes the owner's. A device never learns of a position change before the
server has saved it. [2026-10-17, TASK-936]

## 6. Age ratings

### 6.1 Storage (contract for TASK-915)

**FR-240 [RYAN/DESIGN]** The server fetches each title's **US certification** along with its other TMDb
metadata and stores the **raw certification string**, trimmed, exactly as TMDb reports it (`PG-13`,
`TV-MA`, `NR`, …) in `items.content_rating`. It stores no derived level:
- **Movies:** the `US` entry of `/movie/{id}/release_dates`. Take the first non-empty certification in this
  release-type order: theatrical (3), theatrical limited (2), premiere (1), digital (4),
  physical (5), TV (6).
- **TV:** the `US` entry of `/tv/{id}/content_ratings`. Every episode row of a show stores **its show's**
  string, and inherits the show's companies and keywords too. A show is rated as a whole, never episode by
  episode.
- **Unrated is `NULL`.** No US certification, empty, `NR`, `Not Rated` and `Unrated` are all normalized to
  `NULL` when stored. These placeholders count as empty in the release-type order, so a theatrical `NR`
  falls through to the next release type that has a real certification (for example, a digital `PG`). This
  is intended: an unrated theatrical run followed by a rated home release is common, and the real rating
  carries more information than the placeholder. Whether a title has been fetched yet is tracked by the existing metadata-fetch marker,
  not by the rating column.
- Writing or changing `content_rating` bumps the item's change sequence, so delta sync delivers it to
  every device. The first backfill will bump every rated item, and that is expected.
- A metadata fix (`tmdb-fix`) re-fetches the certification with the rest of the metadata.

### 6.2 The ladder, defined once

**FR-241 [RYAN/DESIGN]** A certification maps to an age level by this table and nowhere else. The server
keeps it in one place (ADR-001), and **no client parses certification strings**.

| Level | Key | Label | Movie | TV |
|---:|---|---|---|---|
| 1 | `littleKids` | Little Kids | G | TV-Y, TV-G |
| 2 | `olderKids` | Older Kids | PG | TV-Y7, TV-Y7-FV, TV-PG |
| 3 | `teens` | Teens | PG-13 | TV-14 |
| 4 | `adult` | Adult | R, NC-17 | TV-MA |

Matching ignores case and surrounding whitespace.

When the profile editor offers a level, it names the level by its label and lists the certifications it
allows (plus "Unrated" on the unrated level, FR-242), all taken from `GET /profiles/age-levels`. A level
shown without its label is not a choice a parent can make. [2026-10-17]

**[RYAN, 2026-10-18]** Each tier also carries an age range, shown first in its subtitle so a parent can
choose by their child's age: Little Kids **Under 8**, Older Kids **8–12**, Teens **13–16**, Adult **17+**
(en dash). The subtitle reads "Under 8 · G · TV-Y, TV-G", "8–12 · PG · TV-Y7, TV-Y7-FV, TV-PG",
"13–16 · PG-13 · TV-14" and "17+ · R, NC-17 · TV-MA · Unrated". The age range is a display label only: it
never changes which certification maps to which level, which is the table above. The apps keep it with the
tier, in one place (`AgeLevelsResponse.Level.ageRange`, keyed by the tier's `key`), and every surface that
shows a tier's subtitle (the iOS list, the tvOS line under the level row) reads it from there. A tier whose
key the app does not know shows its certifications with no age, never a guessed one. At the largest
accessibility text sizes the subtitle wraps between words.

**FR-241a [RYAN] Pre-PG-13 films gate at Teens.** A **movie** rated **PG** whose release year is **1984 or
earlier** has age level **3** (Teens), not 2. PG-13 only arrived in August 1984, so an older PG film carries
content the ladder now rates PG-13 (Jaws, Raiders of the Lost Ark, the Connery and Moore Bonds). Ryan,
2026-10-18. The rule is exactly this and no wider:
- It reads the title's own release year (`year`). A PG movie with **no year** keeps level 2: the server
  does not guess a year, and an unknown year never matches the rule.
- It applies to movies only. TV ratings, and every episode and show (whose rating is a TV rating on its
  episodes), are unaffected; so are G, PG-13, R, NC-17 and every unrated title.
- It is part of the ladder (FR-241): one server home, one function decides every level (a title's stored
  rating, type and year in, a level out), and the SQL expression the read filters use is generated from
  the same rule. The detail, playback, list, search, rail and sync paths therefore agree, and the sync feed
  sends the level the server gates on. Clients keep reading `ageLevel` and never derive it.
- **Display:** the Older Kids card in the profile editor keeps its copy and still lists "PG" (it is the
  ladder row, FR-241). A parent should know that PG films from 1984 or earlier gate at Teens; the editor
  does not repeat that per title. [2026-10-18, TASK-1068]

**FR-242 [RYAN] The unrated rule.** A title whose certification is `NULL` (FR-240 stores every "not rated"
spelling as `NULL`), or **any string not in the table above**, is **unrated**. Its age level is **4**: hidden on every restricted profile, visible on
Adult profiles. Unknown strings fail closed. The server sends unrated titles as `ageLevel: 4` with
`contentRating: null`, so a client's whole visibility check is `item.ageLevel <= profile.maxAgeLevel`. That
one comparison is all a client may do, and the unrated rule lives only on the server. The server also
tells clients the top level (`unrestrictedLevel` on `GET /profiles`: a profile below it is restricted) and
the level of an unrated title (`unratedLevel` on `GET /profiles/age-levels`); apps store both for offline
use and hard-code neither, so adding a tier needs no app release (ADR-001). An older server that sends
neither is treated as 4 for both. [2026-10-17, TASK-922]

*Why this ladder:* it is Friday's proposal, kept because it matches the US maturity tiers Netflix uses
(Little Kids / Older Kids / Teens / Mature), which most parents already know. Refinements: TV-G sits with G
because both mean suitable for all ages. TV-Y7-FV, the fantasy-violence variant TMDb data carries, is named
explicitly with TV-Y7 rather than left to fail closed. Four tiers is the smallest set that separates the
three common child stages from adult, and the unrated rule needs nothing more than "restricted vs not".

**FR-244 [DESIGN]** Changing the ladder is a server migration. It must bump the change sequence of every
item whose level changes, or devices keep the old levels in their cache. The server remembers which
ladder it last served; when it starts on a different one, it gives every title whose level moved a new
change sequence, so the next sync re-sends exactly those titles with their new levels. Titles whose
level did not move are not re-sent, and a ladder change that moves no title re-sends nothing. If the
server cannot tell which ladder it served before, it re-sends every title once. A server upgrading
from a release that recorded no ladder treats its current ladder as the one devices hold (the ladder
has not changed since levels first shipped). The pre-PG-13 rule (FR-241a) is part of what the server remembers: shipping it is such a change, so the first start of the release that adds it gives every pre-1985 PG movie a new change sequence, once, and no other title. A database whose recorded ladder predates the rule is treated as having served the ladder without it, including a database with no record at all. This runs independently of the FR-246 heal (each keeps its own record, so each runs once); on a first start where both run, the heal goes first and this follows, giving only the moved titles a sequence above the heal's, so a stale device ends with the new levels. [2026-10-17, TASK-939; 2026-10-18, TASK-1068]

**FR-245 [DESIGN]** The delta feed delivers every changed title, whatever page size the device asks
for. A page's cursor describes only the titles on that page: the next request resumes immediately
after the last title delivered, so no title is skipped at a page boundary, and titles that share one
change sequence (a ladder change gives every moved title the same value, FR-244) are never split
across pages or lost when they outnumber a page. A device that misses a re-rated title keeps its old
level, which for a title raised to a higher level is the one case where a restricted profile could be
shown a title above its ceiling. [2026-10-18, TASK-1065]

**FR-246 [DESIGN]** A device that already lost titles to the FR-245 skip recovers on its own once
the server is upgraded: the first start of the upgraded server marks every title as changed, so each
device receives the whole library once, with no app update and no action from the user. The pass is
recorded, so it happens once; a later restart changes nothing, and titles added afterwards are not
re-sent. It changes only the order in which titles are announced. Watch progress, watchlists,
profiles, PINs, ratings, deletions and every other piece of user data are untouched. The cost is one
full library download per device, after which the device is in step. If the pass is interrupted it
leaves nothing half-applied and runs again from the start at the next server start. [2026-10-18, TASK-1067]

**Known consequence [RYAN rule, flagged]:** home videos, and anything TMDb has no US certification for, are
hidden on restricted profiles. Until a manual rating override exists (deferred, §13), a family's own home
videos are invisible to the kids.

## 7. Enforcement: the server is the gate

**FR-250 [DESIGN]** The server applies the active profile's ceiling to **every** client-facing route. Each
route's class is listed in `docs/api/ProfilesAPI.md` §"Enforcement by route". The classes are:
- **Filtered listing.** Titles above the ceiling are left out. Totals, counts, genre counts and pagination
  reflect only the visible set (FRD-001 FR-082). Covers: items, search, Just Added, Suggested, shows, TV
  shows, genres, library summary, watchlist, progress, playlists, downloads, collections. A listing
  never lags a rating change: after a re-match or a finished scan, the next request (Just Added included)
  reflects the new levels, and a re-match changes the title's sequence so devices pick up the new level.
  Ryan, 2026-10-17: "new arrivals needs to have the extra filter so adult movies or shows are not let
  through just cause they are the newest additions." The filter is applied before the newest titles are
  chosen, so a kids' rail is full of kids' titles, not a trimmed adult one. [TASK-934]
- **Refused if above.** Opening a title above the ceiling directly (detail, playback, seasons and episodes
  of a hidden show, trickplay, watchlist add, playlist add, download mark) is refused with
  `content_restricted` (403). A title the viewer reached by deep link, Siri or a stale cache gets an error
  naming the real cause, never a "not found" that blames the library (S2, FRD-001 FR-002).
- **Unrestricted only.** Metadata fixes (`tmdb-search` and `tmdb-fix` for items and shows), `/admin/*` and
  writing a server-wide setting (such as the TMDb key) are refused on restricted profiles with
  `profile_restricted`. Otherwise a viewer could re-match a hidden
  title to a child-rated one and unhide the file. `/admin/*` and server-wide settings stay under
  the existing server-admin rule as well. A metadata fix changes the title for every account, so when the server
  knows its administrator (the configured one or a recorded owner) only that account can search or fix; other
  accounts get `admin_required`. A server that knows no administrator allows any unrestricted profile.
- **Account-scoped replication.** `/sync/items`, `/sync/deleted`, `/sync/status` and `/sync/heartbeat`
  replicate the account's catalog to the device, with `ageLevel` on every item, and are **not** filtered.
  The device filters every read (FR-262). Reason in ADR-001: filtering a delta stream per profile breaks
  the delta semantics, because switching profiles changes what is visible without changing any item, so
  every switch would force a full re-sync, which is ~100x slower over WAN.
- **Exempt.** `/images/{id}` and `/tmdb/image` serve artwork only, never video, subtitles or metadata.
  They are not filtered by ceiling, and an image id is not a secret. It is derived from the file's path,
  and `/sync/items` sends every account item's ids unfiltered. So a restricted profile can fetch the
  poster of a title above its ceiling if it has the id. Accepted (SEC-8, TASK-932): the poster is
  public artwork, and the title itself stays unplayable and unlisted. And `/playback/{sessionId}/*` (the session id is the capability, and the session was
  gated when it was created).
- **Session bound to its profile.** A play session belongs to the profile it was started for, and it
  survives a server restart with that profile. A request on `/playback/{sessionId}/*` that names a
  different profile is refused with `content_restricted` (403), whatever the title's rating, so a session
  started under an adult profile cannot be replayed after switching to a kid profile. A request that names
  no profile (the system player fetching segments, the `/web` player, older builds) is still served on the
  session id alone. The WebAPI layer speaks for its FR-221 profile, so it refuses (error 105) a stream
  started for any other profile. Sessions started before this rule existed are treated as started by the
  owner profile. Stopping a session is never refused: it serves nothing.
  Accepted residual risk (Friday, 2026-10-17): a request that names no profile is served on the session id
  alone. The id is a 128-bit random secret, held only by the device that started the session, and the app
  drops it when switching profile (FR-261). Reaching an adult's stream would take a leaked id. For a family
  TV that is acceptable. Putting a profile-bound token in playback URLs would close it, and is the remedy if
  that ever changes.

**FR-251 [DESIGN]** The Synology WebAPI compatibility layer has no way to send the header. It resolves the
profile by FR-221 and applies the same filter to its library, list and stream calls. If it skipped the
filter, it would be a bypass of FR-221.

**FR-252 [DESIGN]** Playback is checked when the session is created. A ceiling lowered mid-stream takes
effect at the next session, not mid-segment.

## 8. The apps

**FR-260 [RYAN, 2026-10-17]** If the account has more than one profile:
- **tvOS** asks every time the app starts: the picker shows after pairing, at every cold launch, and when
  the app returns from the background after more than **30 minutes** (one named constant). The flow is
  pairing → picker → home.
- **iOS/iPadOS** shows the picker after sign-in, then **remembers the selection** across launches, so the
  user does not pick every time. "Switch profile" is always available. A remembered profile that requires a
  PIN is not re-prompted at launch on the same device. A remembered profile that was deleted, or that is no
  longer valid, falls back to showing the picker.

**FR-261 [DESIGN]** Switching profile reloads Continue Watching, the watchlist, the rails and the library
grids. Nothing from the previous profile stays visible, not even briefly (FRD-001 FR-004, FR-005).

**FR-262 [RYAN/DESIGN]** The app's offline and local fallback (the on-device catalog) applies the same
ceiling on **every** read, using each item's server-sent `ageLevel`. A local query that skips the filter is
a defect, even though the server would still refuse playback. This includes the Downloads tab: a
downloaded title above the ceiling is not listed (including downloads still in progress, paused or failed)
and cannot be played offline, and on the title's page it shows as not downloaded. A download with no
known level is treated as unrated until the device learns its level. Switching profiles never deletes a
download. Devices upgraded from before age levels fill in levels for titles they already hold without any
action from the user. [2026-10-17, TASK-927, TASK-935]

Changing the **active** profile's age ceiling (on this device or from another) applies at once, with no
profile switch and no relaunch: home rails, library and collection grids, the library cards' artwork and
counts, search results, the watchlist, the Apple TV library rail, a show's seasons and episodes, and the
Spotlight index are rebuilt for the new ceiling, a title the new ceiling no longer allows leaves the screen
immediately (it is never kept on screen because a reload failed), and a title the new ceiling newly allows
appears. An answer that was in flight when the ceiling changed is discarded, never shown.

A title's page offers **Play and Start Over only for a title the active profile may start**: when the
title's level is above the ceiling (an unrated title counts as the unrated level), when the server refuses
the page as above the ceiling (403), or when the page could not be loaded and the title is not downloaded,
neither is offered. The page is rechecked the moment the ceiling changes, and a player opened by it closes
if the title is then restricted. While the page is still loading, Play is offered (the server refuses the
stream regardless). A downloaded title whose page cannot load offline still plays, since downloads above the
ceiling are already unlisted and not downloaded as far as the page knows. [2026-10-18, TASK-1065]

A **new** download takes its level from the server's title details when the server sent one, since that is
the freshest answer and the device's catalog may not have synced the title yet or may predate a re-rating.
Without one it takes the on-device catalog's level, and if neither knows it, the level is unknown, which is
hidden on every restricted profile (FR-242). The device never invents a default level. When the device
later refreshes the levels of titles it already holds, a level it knows is never erased or replaced by
"unknown": if the catalog has no entry for the title, or no level, the stored level stays. A newer level
from the catalog (the title was re-rated) does replace it. [2026-10-17, TASK-942]

**FR-263 [DESIGN]** Offline: the cached profile list is shown. Profiles without a PIN can be entered. A
PIN-protected profile cannot be entered offline, and the picker says why ("Your NAS needs to be reachable
to check this PIN"). A profile already active stays active through a connection loss.

**FR-264 [DESIGN]** The Top Shelf extension, widgets and Siri/App Intents (PlayVideoIntent,
ShowInAppSearchResultsIntent) act for the active profile, shared through the app group, and never surface a
title above its ceiling. With no known active profile they show nothing profile-specific. Siri acts under
the active profile and never starts playback itself (FRD-001 FR-147).
**Top Shelf on an account with any restricted profile** shows only Just Added titles allowed to the most
restricted profile, with no Continue Watching and no resume bars, at all times: the Apple TV home screen
is shared and has no chosen viewer between sessions. An account with no restricted profile keeps the
active profile's Continue Watching. [Friday, 2026-10-17, TASK-923/928; Ryan may revise]

**FR-265 [DESIGN]** On a restricted profile, an empty grid, rail or collection caused by the ceiling says
so, naming the profile's level ("No Little Kids titles in Movies yet"). That message is distinct from
"this library is empty" and from "couldn't load" (FRD-001 FR-001, FR-131).
Home is covered too: a restricted profile whose Home rails are empty sees the level-named message
("No Little Kids titles in your library yet."), never "Add videos to your NAS" or "No Libraries", on
iOS and tvOS, and a tvOS library rail with nothing in it names the level instead of "No videos yet".
The level is named even with the NAS unreachable on a cold launch: the device keeps the last age ladder
the server sent. Only a device that has never received the ladder falls back to wording without the
level name. [2026-10-17, TASK-968]

**FR-266 [DESIGN]** Profile management in the app asks for the owner PIN first, and confirms deletion under
FR-206. A failed PIN shows the real cause: wrong PIN, locked (with time remaining), or NAS unreachable.

**FR-267 [RYAN, 2026-10-17] Both platforms in one release.** iOS/iPadOS and tvOS both ship the
picker and send `X-DSVideo-Profile` in the same release that turns on server enforcement (FRD-000 standard
of done 3). Under FR-221 an iPhone build without the header is held to the most restricted profile in any
family account, so a tvOS-only release would lock owners out of their own library on the phone.

**FR-268 [DESIGN] Manage Profiles is reachable with only the owner profile.** Settings, on iOS/iPadOS and
tvOS, always offers "Manage Profiles" once the account's owner profile is known, whatever the number of
profiles. A single-profile account has no picker (FR-205), so Settings is its only way in; without it a
second profile could never be created in the app. The entry opens the same management screen as the
picker's "Manage Profiles" and "Add Profile", with the same owner-PIN rule (FR-266), including setting the
owner's first PIN when none exists (FR-212). Home stays as FR-205 says: no picker, no profile badge, no PIN
prompt. "Switch Profile" in Settings still appears only when there is more than one profile to switch
between. With no known profile list (an older server, or offline with nothing cached) there is nothing to
manage and Settings shows no entry.

**FR-269 [DESIGN, 2026-12-25] The web player has the profile picker.** If the account has more than one
profile, the `/web` player asks "Who's watching?" after sign-in, and also when the remembered profile no longer
exists. A profile with a PIN opens only after the server accepts the PIN; a wrong PIN, a lockout (with the
time remaining) and an unreachable NAS each say so. The browser remembers the choice until sign-out, as
iOS/iPadOS does (FR-260). "Switch Profile" is in the user menu, and in the bottom bar on a phone. Every
request, artwork included, names the chosen profile (FR-220). A switch loads the page again, so nothing from
the previous profile stays visible (FR-261). When a search on a restricted profile finds nothing, the page
says that only titles allowed for that profile are shown (FR-265). An account with one profile sees no
picker. *Reason:* Ryan searched the web player for "Die Hard" (R) and got no results, because FR-221 served
the page for the most restricted profile and the page had no way to choose another.

## 9. Kids' collections

**FR-270 [RYAN]** Kids' profiles (maximum age level ≤ 2) browse by **collections** (studio and theme
groupings plus kid-friendly genres) **instead of** the adult genre list. The server marks each profile
`kids` from its one threshold; apps read the flag and hold no threshold of their own. [2026-10-17, TASK-921]
Teens keep genres and get an extra collections row; Adult profiles get no collections (FR-274). The server
marks that with `offersCollections` beside `kids`.

**FR-271 [RYAN/DESIGN]** Collections are defined **once, server-side, as data**: id, title, kind
(`studio` | `theme` | `genre`), membership rule, audience. A title is a member if it has **any** of the
rule's company entries, **or any** of its TMDb keyword ids, **or any** of its genre names (genres are stored
as names, not ids). **A company entry always names its kind, `company` or `network`, as well as its id.**
TMDb numbers the two separately (company 2 is Walt Disney Pictures, network 2 is ABC), so an id without its
kind is ambiguous and is a defect in the definition. A show is judged at show level and listed once, never
per episode. Membership reads the `item_companies(item_id, kind, company_id, name)` and
`item_keywords(item_id, keyword_id, name)` tables that TASK-915 stores.

**FR-272 [RYAN/DESIGN]** The initial set. Every TMDb id below was checked against themoviedb.org on
2026-10-17. `company:N` means `kind = 'company'`, id N:

| Id | Title | Kind | Rule | Audience |
|---|---|---|---|---|
| `pixar` | Pixar | studio | company:3 (Pixar) | all |
| `disney` | Disney | studio | company:2 (Walt Disney Pictures), company:6125 (Walt Disney Animation Studios), company:3166 (Walt Disney Productions, the pre-1986 classics: *Snow White*, *Cinderella*, *Peter Pan*) | all |
| `dreamworks` | DreamWorks | studio | company:521 (DreamWorks Animation) | all |
| `illumination` | Illumination | studio | company:6704 (Illumination) | all |
| `holiday` | Holiday | theme | keyword 207317 (`christmas`) | all |
| `halloween` | Halloween | theme | keyword 3335 (`halloween`) | all |
| `animation` | Animation | genre | genre "Animation" | kids |
| `family` | Family | genre | genres "Family", "Kids" (TMDb's TV-only kids genre) | kids |

Keyword 65 (`holiday`) is deliberately **not** used. On TMDb it mostly tags vacation films, not seasonal
ones. Walt Disney Productions (3166) is added beyond Ryan's examples, because without it the Disney
collection would miss nearly every classic. Adding a collection is a data change in that one definition.

**FR-273 [RYAN]** The rating filter applies inside every collection. A collection with **no visible titles
for the active profile is hidden**: not listed, not shown empty.

**FR-274 [RYAN] Who sees which collections.** [2026-10-18, TASK-1054]
- **Kids' profiles (≤ Older Kids):** every collection, `kids` and `all` audiences, in definition order, as
  their browse categories **in place of the genre filter**. A kids' profile sees no genre filter on any
  surface (Home, library grids, search, iOS or tvOS).
- **Teens profiles:** the genre list stays their primary browse, and the `all`-audience studio and theme
  collections are offered as an extra browse row. The `kids` genre-kind collections are left out because
  they would duplicate the Animation and Family genres Teens already have.
- **Adult profiles (the unrestricted ceiling):** genres only. No collections row, `GET /collections`
  returns an empty list, and every collection id is `unknown_collection`. The cutoff is one server rule
  (the profile's ceiling is below the ladder's top), sent to apps as the profile's `offersCollections`
  flag; apps hold no level of their own, and an app hides collections for a profile whose flag is false
  whatever an older server sends.
- *Reason (Ryan, in product terms):* kids' films share too few genres to tell apart, so the studios do the
  filtering: Disney, Pixar, DreamWorks sort a child's library better than "Animation" and "Family" can.
  Teens keep collections as an extra row, but Adult profiles do not need them.

**FR-275 [DESIGN]** The server returns a profile's visible collections, with visible counts, from one
endpoint, and each collection's titles from a second, paged in the same shape as the item listing
(ProfilesAPI.md). A collection the profile is offered but that has no visible titles at the moment of the
second call answers an empty page, not an error; only an undefined id, or one not offered to the profile
(every id, for an Adult profile; the `kids` ones, for Teens), is `unknown_collection`. Collection titles are data from the server definition. Studio names are proper nouns;
the two theme names are the only copy, and they have one home in the definition.

**FR-276 [DESIGN]** If no collection has a visible title (for example, no TMDb key is configured, so no
companies or keywords are stored), a kids' profile's browse area says there are no collections yet. That
message is distinct from a load failure, and the per-library grids are still reachable.

## 10. Error codes

All JSON errors use the server's existing `{"error": "<code>"}` shape. None is 401 (FR-217).

| Code | HTTP | When |
|---|---:|---|
| `unknown_profile` | 403 | Header names a profile that does not exist in this account (deleted, or another account's). |
| `content_restricted` | 403 | A title above the active profile's ceiling was opened directly, or added to the watchlist, a playlist or downloads. |
| `profile_restricted` | 403 | A restricted profile called a metadata-fix or admin route. |
| `owner_pin_required` | 403 | Profile management without `ownerPin`. |
| `pin_incorrect` | 403 | Wrong PIN (profile verify or owner PIN). Body includes `attemptsRemaining`. |
| `pin_locked` | 429 | Too many failures (FR-215). Body includes `retryAfterSeconds`. |
| `password_incorrect` | 403 | Owner PIN reset with a wrong DSM password or OTP. |
| `otp_required` | 403 | Owner PIN reset on a two-factor DSM account without an OTP (FR-216). |
| `invalid_pin_format` | 400 | PIN is not exactly 4 ASCII digits. |
| `invalid_profile_name` | 400 | Name empty or longer than 20 Unicode code points after trimming (an emoji sequence counts as several). |
| `duplicate_profile_name` | 409 | Another profile in the account already has the name (ignoring case). |
| `invalid_age_level` | 400 | `maxAgeLevel` not an integer 1–4. |
| `profile_limit_reached` | 409 | The account already has 4 profiles. |
| `owner_pin_not_set` | 409 | Creating a second profile before the owner has a PIN. |
| `owner_profile_immutable` | 409 | Deleting the owner profile, lowering its age level, or clearing its PIN while other profiles exist. |
| `unknown_collection` | 404 | Collection id not defined, or not offered to this profile (every id, for an Adult profile). An offered collection with no visible titles is an empty page, not this error (FR-275). |
| `invalid_avatar` | 400 | Avatar key outside 1–32 letters, digits, `-` and `_` (FR-203). |
| `dsm_unavailable` | 503 | Owner PIN reset when DSM cannot be reached or gives no usable answer (FR-216). |
| `server_error` | 500 | The server failed to generate a profile ID or secure a PIN, before anything was written. The apps say nothing was saved and to try again (FRD-001 FR-002). The server logs the request method and path, the failing step and the underlying error for every `server_error` (and, since TASK-1052, for every other 5xx too, under FRD-001 FR-144), and never a PIN, password, token or PIN hash (TASK-1048). Repeats of one failure site are throttled to 3 lines per 30 seconds, then one count of the suppressed ones. |

## 11. Threat model (what this does and does not protect)

- **Protects:** a viewer using the DSVideo apps (and, through FR-221, any older build, the web player and the
  WebAPI layer) from seeing or playing titles above their profile's ceiling, and from entering or managing
  profiles without the right PIN.
- **Does not protect against:** anyone with the DSM password, because they *are* the account (A4); or anyone
  who can write their own HTTP requests with the account's token, who can name any profile in the header,
  since the server asks for no per-request PIN proof (FR-223). A 4-digit PIN is a household lock: the slow
  hash only stops a casual read of the database on the owner's own NAS, and offline brute force of 10,000
  values is trivial.
- **If that ever needs closing:** selecting a profile would issue a profile-scoped token, so the server
  enforces the PIN. That change is to ADR-001 and the API, not to this FRD's behaviour.
- **Accepted residual (2026-10-17):** a device upgraded from a build without profiles, launched offline
  before it has ever loaded the profile list, does not yet know the account has profiles, so its offline
  catalog is unfiltered until it first reaches the server. It cannot be closed on the device, because the
  device has never been told profiles exist.

## 12. Truth Test per FR

"S5" means the proposed amendment pending Ryan's ruling (TRUTHS.md).

| FRs | Serves | Supports | Violates | Verdict |
|---|---|---|---|---|
| FR-200–207 profiles | S5 | S1, S2 | none | KEEP |
| FR-210–215 PINs, management | S5 | S4 | none (A4: lock, not login) | KEEP |
| FR-216 owner PIN reset via DSM | S5 | A4 holds (DSM stays the identity) | none | KEEP |
| FR-217 no 401 for PIN errors | S2 (errors name the real cause) | — | none | KEEP |
| FR-220–223 active profile | S5 | S1 | none | KEEP |
| FR-224 one DSM user, one account | S5 (each DSM user already has their own account) | A4 (DSM stays the identity) | none | KEEP |
| FR-230, 231, 233 per-profile data | S5 | S1, S3 | none | KEEP |
| FR-232 migration envelope | S3 (data survives) | — | none | KEEP (required if the feature ships) |
| FR-240 certification storage | P1 (enriched detail: the existing FR-085 "rating" field gets a real value) | S1 | none | KEEP |
| FR-241, 241a, 242, 244 ladder, pre-1985 PG rule, unrated rule | S5 | S1 (one server home) | none | KEEP |
| FR-250–252 enforcement | S5 | S2 (`content_restricted` names the cause) | none | KEEP |
| FR-260–266, FR-268 apps | S5 | S2 | none | KEEP |
| FR-267 both platforms | FRD-000 standard 3 | S1 | none | KEEP (if the feature ships) |
| FR-270, 273 (kids' scope), 276 kids' collections in place of genres | S5 | S2 | none | KEEP |
| FR-271, 272, 274 (Teens row), 275 collections for Teens | P1 (findable: browse that reflects what the user is looking for, M2) | S1 | A1/A3: none (reads TMDb metadata only) | KEEP |
| FR-274 (Adult: no collections, `offersCollections` flag) | P1 (Adult browses by genre, which already separates adult titles; a studio row adds nothing) | S1 (one server rule, apps hold no level) | A1/A3: none | KEEP. Ryan 2026-10-18 removed the earlier Adult row: "Teen accounts it's fine. But not older and adult accounts. It's not needed." |

No CUTs. Nothing proposed during this work serves nothing or violates an anti-truth.

## 13. Deferred and open

- **DEFER: manual rating override in the metadata fixer.** It would let the owner rate home videos so the
  kids can see them. It serves M2 ("metadata the scanner got wrong must be fixable"). Post-launch ticket.
- **DEFER: network-based kids' collections** (Disney Junior, Nick Jr., PBS Kids). Kids' TV is grouped by
  network rather than production company. TASK-915 already stores networks (`kind = 'network'`), so this is
  only a definition change, but the network ids have not been checked yet. Post-launch ticket.
- **Open (Friday):** the profile-scoped token (§11) is not specified; FR-223 accepts the gap.

## Acceptance Criteria

Storage (TASK-915)
- **AC-002-01** Given a movie whose TMDb `US` release dates carry a theatrical certification, when it is enriched, then `content_rating` holds that string, trimmed. (FR-240)
- **AC-002-02** Given a movie whose `US` theatrical certification is empty or `NR` and whose digital certification is `PG`, when it is enriched, then `content_rating` is `PG`. (FR-240)
- **AC-002-03** Given a show whose `US` content rating is `TV-14`, when it is enriched, then every episode row stores `TV-14` and the show's companies and keywords. (FR-240, FR-271)
- **AC-002-04** Given a title with no `US` certification, or only `NR`, `Not Rated`, `Unrated` or empty, when it is enriched, then `content_rating` is `NULL`. (FR-240)
- **AC-002-05** Given an item whose `content_rating` is written or changed, then its change sequence increases, and `/sync/items?since=<previous cursor>` returns it. (FR-240)
- **AC-002-06** Given a title with a production company and a network that share a numeric id, then `item_companies` holds both rows, told apart by `kind`. (FR-271)

Server (TASK-916)
- **AC-002-10** Given each certification in the FR-241 table, in any letter case and with surrounding whitespace, then the API returns that row's `ageLevel`. Given `NULL`, then `ageLevel` is 4 and `contentRating` is `null`. Given an unknown string (`X`, `M`, `18`), then `ageLevel` is 4. (FR-241, FR-242)
- **AC-002-11** Given an account with 4 profiles, when a fifth is created, then the response is `409 profile_limit_reached` and no profile is created. (FR-200)
- **AC-002-12** Given profiles A and B in one account, when progress and watchlist entries are written under A, then none of them appear under B in `/progress`, `/progress/all`, `/items?filter=justWatched`, `/watchlist` or `/suggested`. (FR-201, FR-230)
- **AC-002-13** Given a restricted profile at level L and a library with titles at every level plus unrated ones, then every route marked F in ProfilesAPI.md returns no title with `ageLevel` > L, with totals equal to the visible count, and every route marked R returns `403 content_restricted` for a title above L. (FR-250)
- **AC-002-14** Given an Adult profile, then unrated titles appear in listings and search and start playback. (FR-242)
- **AC-002-15** Given a request without `X-DSVideo-Profile`: with no restricted profile in the account it is served for the owner; with restricted profiles at levels 3 and 1 it is served for the level-1 profile; with two level-1 profiles, the earlier-created one. In every case the response header names the profile used. (FR-221, FR-222)
- **AC-002-16** Given `X-DSVideo-Profile` naming another account's profile, or a deleted profile, then both requests get `403 unknown_profile` with identical bodies. (FR-220)
- **AC-002-17** Given a create, edit or delete request without `ownerPin`, then `403 owner_pin_required`. With a wrong `ownerPin`, then `403 pin_incorrect` with `attemptsRemaining`. No profile or PIN error anywhere returns 401. (FR-211, FR-217)
- **AC-002-18** Given an owner with no PIN, creating a second profile returns `409 owner_pin_not_set`. Given other profiles exist, clearing the owner's PIN, lowering the owner's level or deleting the owner returns `409 owner_profile_immutable`. (FR-204, FR-212)
- **AC-002-19** Given 5 consecutive wrong PINs on a profile, the sixth attempt, even with the correct PIN, returns `429 pin_locked` with `retryAfterSeconds` of about 300. After the wait, the correct PIN succeeds and resets the counter. (FR-215)
- **AC-002-20** Given a profile with PIN `0420`, then neither the database nor any response contains `0420`, and `GET /profiles` shows only `hasPin: true`. (FR-203, FR-214)
- **AC-002-21** Given the correct DSM password, `POST /profiles/owner/pin/reset` sets the new owner PIN. Given a wrong password, it returns `403 password_incorrect`, not 401. (FR-216, FR-217)
- **AC-002-22** Given a copy of a live database, after migration every account has exactly one owner profile; progress and watchlist row counts per account match before and after, with identical values; a full pre-migration database copy exists; and the pre-migration tables are kept. (FR-232)
- **AC-002-23** Given the pre-migration copy cannot be written, then the migration does not run, the database is unchanged, and the server exits at startup with a log line naming the cause. (FR-232)
- **AC-002-24** Given a restricted profile, `tmdb-search`, `tmdb-fix` (items and shows) and `/admin/*` return `403 profile_restricted`. (FR-250)
- **AC-002-25** Given a restricted profile and a title above its level, a progress write is accepted and stored, and a watchlist add returns `403 content_restricted`. (FR-231)
- **AC-002-26** Given a profile with progress and watchlist entries at level 3, lowering it to level 1 hides them, and raising it back shows them unchanged. (FR-207)
- **AC-002-27** Given profile B is deleted, then B's progress and watchlist rows are gone, and every other profile's rows, every download mark and every media file are unchanged. (FR-206)
- **AC-002-28** Given an account with a restricted profile, then WebAPI compatibility listings leave out titles above that profile's level. (FR-251)
- **AC-002-29** Given any profile, `/sync/items` returns every account item, those above the ceiling included, each with `ageLevel`. (FR-250)

tvOS (TASK-917)
- **AC-002-40** Given an account with more than one profile, on tvOS the picker appears after pairing, at every cold launch, and on return from more than 30 minutes in the background. Given a single-profile account, the app goes straight to home. (FR-205, FR-260)
- **AC-002-40a** Given an account with more than one profile on iOS, the picker appears after sign-in. A relaunch opens straight into the remembered profile without asking again. "Switch profile" opens the picker. A remembered profile that has been deleted brings back the picker. (FR-260)
- **AC-002-40b** Given an account with only its owner profile, on iOS/iPadOS and tvOS, Settings offers "Manage Profiles", which asks for the owner's PIN (or to set one) and then offers "Add Profile"; home shows no picker and no profile badge. Once a second profile exists, the picker appears at the next picker moment and Settings also offers "Switch Profile". (FR-205, FR-212, FR-266, FR-268)
- **AC-002-41** Given a PIN-protected profile, entering it requires a PIN the server accepts. A wrong PIN says so, a lockout shows the time remaining, and an unreachable NAS is named as the cause. (FR-213, FR-266)
- **AC-002-42** Given a switch from profile A to profile B, no rail, grid or watchlist entry from A is visible at any point after the switch. (FR-261)
- **AC-002-43** Given a restricted profile offline, no local read shows a title above its level. Given a PIN-protected profile offline, it cannot be entered, and the picker explains why. (FR-262, FR-263) Given the active profile's ceiling is lowered while its screens are open, then a title above the new ceiling is gone from every rail, grid, search result and the watchlist without a switch or relaunch, and Spotlight no longer indexes it. Given the ceiling is raised, then newly allowed titles appear without a switch or relaunch. Given the ceiling is unchanged by a refresh, the screens are left alone. Given a Teens profile opens a TV-MA title (from Just Added, search, a link, or a page opened before the ceiling was lowered), then the page offers no Play and no Start Over, on iOS and tvOS; the same holds when the page fails to load and the title is not downloaded, and a downloaded title still plays offline. (FR-262)
- **AC-002-44** Given an active profile, every request from the app, the Top Shelf extension and App Intents carries its `X-DSVideo-Profile`, and Top Shelf shows no title above its level. (FR-220, FR-264)
- **AC-002-45** Given a device upgraded with stored positions, those positions appear under the owner profile, and local progress written later is kept per profile. (FR-233)
- **AC-002-45a** Given an upgraded device in a family account holding unsent positions, launched offline, or whose profile list fails to load, or which syncs before the list loads: no position is lost and none appears under a restricted profile; they appear under the owner once the list loads. (FR-233, FR-221)
- **AC-002-46** Given a profile deletion, the confirmation says that the profile's history and watchlist will be permanently deleted. (FR-206, FR-266)
- **AC-002-47** Given a restricted profile and a library with no titles at its level, the empty state names the level, and it differs from both the empty-library state and the load-failure state. Given a restricted profile whose Home rails are all empty, Home shows that same level-named state on iOS and tvOS, not "Add videos to your NAS" or "No Libraries", and an adult profile's truly empty library still shows the generic state with no level named. Given a restricted profile on a cold launch with the NAS unreachable, the level is still named. (FR-265)
- **AC-002-48** Given the release that enables server enforcement, the iOS/iPadOS app also offers the picker and sends `X-DSVideo-Profile`. (FR-267)
- **AC-002-49** Given an owner who has forgotten the owner PIN, on iOS/iPadOS and tvOS, the owner PIN pad offers "Forgot PIN?". It takes the DSM password, an optional verification code and a new PIN, and on success opens management under the new PIN. A wrong password, a missing code, an unreachable DSM or an unreachable NAS is each named on that screen; nothing changes and the user stays signed in. (FR-216, FR-217)

Collections (TASK-918)
- **AC-002-60** Given a kids' profile, `GET /collections` returns only collections with at least one visible title, in definition order, genre-kind ones included. Given a Teens profile, it returns only `audience: all` collections. Given an Adult profile, it returns an empty list, even when titles exist that every collection could show. (FR-273, FR-274)
- **AC-002-61** Given titles tagged company 3, network 2, keyword 207317, keyword 3335 and genre "Kids", then they fall in `pixar`, no collection (network 2 is not Disney), `holiday`, `halloween` and `family` respectively. (FR-271, FR-272)
- **AC-002-62** Given an R-rated Walt Disney Pictures title, it is neither returned nor counted in `disney` for a kids' profile. (FR-273)
- **AC-002-63** Given a show in a collection, it is listed once, and none of its episodes is listed individually. (FR-271)
- **AC-002-64** Given an undefined collection id, or one not offered to the profile (any id, for an Adult profile; `animation` and `family`, for Teens), `/collections/{id}/items` returns `404 unknown_collection`; given an offered collection with no visible titles, it returns `200` with an empty page. (FR-275)
- **AC-002-65** Given a kids' profile on tvOS, browse shows collections in place of genres. With none visible, it says there are no collections yet, distinct from a load failure. (FR-270, FR-276)
- **AC-002-66** Given the server source, collection ids, rules and titles are defined in exactly one place. (FR-271)
- **AC-002-67** Given a new download of a title the server rates 4 and the device's catalog has no row for, then the download is stored at level 4 and is neither listed nor playable on a level-1 profile offline. Given the server sends no level, then the catalog's level is used, else unknown (hidden on restricted profiles). Given a refresh of stored levels, then a known level is never replaced by "unknown" and a newer catalog level replaces it. (FR-262, FR-242)
- **AC-002-68** Given every profile object the server returns (list, create, update), it carries a boolean `offersCollections`: true for kids and Teens, false for Adult, and true exactly when `/collections` can list anything for that profile. Given the app and a profile whose `offersCollections` is false, no collections row is shown on Home or elsewhere, even if the server sent collections (an older server). Given a server that omits the flag, kids' profiles still show collections and no other profile does. (FR-274)
- **AC-002-69** Given a kids' profile, then collections replace the genre filter and no genre filter appears on Home, in any library grid, or in search, on iOS or tvOS. Given a Teens profile, then it has the genre filter and a collections row. Given an Adult profile, then it has the genre filter and no collections row. (FR-270, FR-274)
- **AC-002-70** Given a library of titles each with its own change sequence, when a device walks `/sync/items` from `since=0` in pages of any size (1, 2, 3, 200, 500, more than the library), then every title is delivered and the walk ends. Given titles sharing one change sequence, including a run longer than a page and a run that straddles a page boundary, then every title is still delivered and the walk ends. (FR-245, FR-244)
- **AC-002-71** Given a device whose sync position equals the server's, and which is missing titles the server holds, when the upgraded server starts for the first time, then the device's next sync reports the server ahead and delivers every title, at any page size, including from a device that does not send `afterRowid`. Given a second start, then no title's change sequence and no sync position moves. Given a title added after the pass, then a later start does not re-send it. Given a pass that fails part way, then the sync position and the record are unchanged and the next start completes it. Given progress, watchlist, profile and deletion records, then they are identical before and after. (FR-246)
- **AC-002-72** Given a movie rated PG released in 1984, then `ageLevel` is 3 on the sync feed, the detail answer and every list, and an Older Kids profile cannot list or open it while a Teens profile can. Given a movie rated PG released in 1985, or rated PG with no year, then `ageLevel` is 2. Given G, PG-13, R and unrated titles of any year, TV-PG and every episode, then `ageLevel` is unchanged. (FR-241a)
- **AC-002-73** Given a server upgraded to the release that adds FR-241a, then on its first start exactly the PG movies released in 1984 or earlier get a new change sequence (one value, published), so a device at its previous cursor receives them with `ageLevel` 3 and nothing else; a second start changes no sequence. Given the FR-246 heal also runs on that first start, then both complete once and a stale device ends with the new levels. (FR-244, FR-246)
