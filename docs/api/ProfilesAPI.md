# DS Video Clone — Profiles, Age Ratings & Collections API (draft v1)

**Status:** Specified 2026-10-17 (TASK-914). **Not implemented yet.** This file describes the contract the
server and both apps build to. `DSVideoBackendAPI.md` stays the description of the live wire until this
ships, and then these sections move into it.
**Spec:** `docs/frd/FRD-002-profiles.md` (FR numbers below refer to it). **Architecture:** `docs/decisions/ADR-001-profile-visibility.md`.

## Conventions

Everything in `DSVideoBackendAPI.md` § Conventions applies (base URL `/api/v1`, Bearer auth, JSON, opaque
string IDs, ISO-8601 UTC). In addition:

- **Request header `X-DSVideo-Profile: <profileId>`** names the active profile on every authenticated
  request (FR-220).
  - Valid id for this account → served for that profile.
  - Unknown id, or an id from another account → `403 unknown_profile`. The client returns to the profile
    picker.
  - **Header absent** (FR-221) → the account's **most restricted** profile if it has any restricted profile
    (lowest `maxAgeLevel`, ties to the earliest created), otherwise the **owner** profile.
- **Response header `X-DSVideo-Profile: <profileId>`** on every authenticated response, naming the profile
  the server actually used (FR-222).
- **Errors** keep the server's existing shape: `{ "error": "<code>" }`, with the extra fields noted per code.
  **No profile or PIN error is ever 401.** 401 keeps its one meaning, "your session is invalid" (FR-217).
- **PINs** are strings of exactly 4 ASCII digits (`"0420"`, not `420`).
- `/profiles*` routes are exempt from `unknown_profile`: an unknown or deleted id falls back to FR-221 so a
  device holding a deleted profile id can still load the picker; the response header names the profile
  actually used.

## Item fields (added to every item payload)

Every object that represents a title (`/items` in every mode, `/items/{id}`, `/search`, `/just-added`, `/suggested`,
`/shows*`, `/tv/shows*` including `/tv/shows/{showId}/episodes`, `/watchlist`, `/downloads`, `/playlists/{id}`,
`/collections/{id}/items`, and **`/sync/items`**) gains:

```json
{
  "contentRating": "PG-13",
  "ageLevel": 3
}
```

- `contentRating`: the stored US certification string, or `null` for unrated (FR-240). Display only.
  Clients never derive anything from it.
- `ageLevel`: integer 1–4 computed by the server (FR-241). **Unrated titles are `4`** (FR-242). A movie rated PG released in 1984 or earlier is `3`, not 2 (FR-241a); a PG movie with no year stays `2`. A client's
  entire visibility check is `item.ageLevel <= activeProfile.maxAgeLevel`.
- A **show** object (`/shows`, `/tv/shows`, the show itself in `/shows/{showName}`) carries the rating of its
  representative episode, the first with a poster, the same episode that supplies its artwork. Its episodes
  carry their own. Progress maps (`/progress`, `/progress/all`) and season summaries are not title objects and
  carry neither field.

## Profile object

```json
{
  "id": "pf_7Qm2x",
  "name": "Maya",
  "avatar": "fox",
  "maxAgeLevel": 2,
  "kids": true,
  "hasPin": false,
  "isOwner": false,
  "createdAt": "2026-10-17T19:00:00Z"
}
```

`kids` is computed by the server on every Profile object (list, create, update) and never stored or
accepted on input: `true` when the profile counts as a kids' profile (FR-270, today `maxAgeLevel ≤ 2`).
It decides browse mode: kids' profiles get collections in place of the genre list (FR-274). Clients
read this field and hold no threshold of their own, so moving the threshold needs no client release.

`offersCollections` is computed the same way (never stored or accepted on input): `true` for kids' and Teens
profiles, `false` for Adult (the unrestricted ceiling), and `true` exactly when `GET /collections` can list
anything for the profile (FR-274). Apps show no collections row for a profile whose flag is `false`. An app
talking to a server that omits it treats kids as `true` and everyone else as `false`.

`avatar` is an opaque key from the apps' built-in set: 1–32 characters, letters, digits, `-` and `_` only
(anything else is `400 invalid_avatar`); `null` clears it. The server stores it as given. The
PIN is never returned, only `hasPin`.

## Profiles

### GET `/profiles`
Lists the account's profiles. Works whatever the active profile is (the picker needs it).

Response:
```json
{
  "maxProfiles": 4,
  "activeProfileId": "pf_owner1",
  "unrestrictedLevel": 4,
  "profiles": [
    { "id": "pf_owner1", "name": "Ryan", "avatar": "owl", "maxAgeLevel": 4, "kids": false, "hasPin": true, "isOwner": true, "createdAt": "2026-10-17T19:00:00Z" },
    { "id": "pf_7Qm2x", "name": "Maya", "avatar": "fox", "maxAgeLevel": 2, "kids": true, "hasPin": false, "isOwner": false, "createdAt": "2026-10-17T19:05:00Z" }
  ]
}
```

`unrestrictedLevel` is the top of the age ladder: a profile whose `maxAgeLevel` equals it is
unrestricted (nothing is filtered); any lower ceiling is restricted. Clients compare against this
value instead of a literal, so adding a tier changes the server only (ADR-001). The level an
unrated title carries is a separate value, `unratedLevel` on `GET /profiles/age-levels` (equal
today, both 4).

### POST `/profiles`
Create a profile. **Requires the owner PIN** (FR-211), and the owner must already have a PIN (FR-212).

Request:
```json
{ "ownerPin": "0420", "name": "Maya", "avatar": "fox", "maxAgeLevel": 2, "pin": null }
```

Response `201`: the new profile object.

Errors: `owner_pin_required`, `pin_incorrect`, `pin_locked`, `owner_pin_not_set`, `profile_limit_reached`,
`invalid_profile_name` (the trimmed name is empty or over 20 Unicode code points, not graphemes: a family emoji is 7), `duplicate_profile_name`, `invalid_avatar`, `invalid_age_level`, `invalid_pin_format`.

### PATCH `/profiles/{id}`
Edit any profile, the owner's included. **Requires the owner PIN.** Only the fields present change.
`"pin": "1234"` sets or changes the PIN; `"pin": null` clears it.

Request:
```json
{ "ownerPin": "0420", "maxAgeLevel": 3 }
```

Response: the updated profile object.

Errors: as POST, plus `unknown_profile`, and `owner_profile_immutable` (lowering the owner's level, or
clearing the owner's PIN while other profiles exist).

To set the owner's **first** PIN, send `PATCH /profiles/{ownerId}` with `{ "pin": "0420" }` and no
`ownerPin`. That is only allowed while the owner has no PIN (FR-212).

### DELETE `/profiles/{id}`
Delete a profile **and permanently delete its progress, history and watchlist** (FR-206, destructive).
**Requires the owner PIN** in the JSON body.

Request:
```json
{ "ownerPin": "0420" }
```

Response:
```json
{ "ok": true }
```

Errors: `owner_pin_required`, `pin_incorrect`, `pin_locked`, `unknown_profile`, `owner_profile_immutable`
(the owner profile cannot be deleted).

### POST `/profiles/{id}/pin/verify`
Check a profile's PIN before the app enters it (FR-213). For a profile with no PIN this returns `ok`
immediately. Rate-limited per profile (FR-215); the owner-PIN checks on management calls share this
counter.

Request:
```json
{ "pin": "0420" }
```

Response:
```json
{ "ok": true }
```

Errors:
- `403 pin_incorrect`: `{ "error": "pin_incorrect", "attemptsRemaining": 3 }`
- `429 pin_locked`: `{ "error": "pin_locked", "retryAfterSeconds": 300 }` (5 minutes after 5 failures,
  doubling per further lockout, capped at 3600)
- `400 invalid_pin_format`, `403 unknown_profile`

### POST `/profiles/owner/pin/reset`
Reset a forgotten owner PIN by re-entering the **DSM password** (FR-216). Checked against DSM exactly like
`/auth/login`, and subject to the same sign-in rate limit.

Request:
```json
{ "password": "••••••••", "otp": "123456", "newPin": "0420" }
```

Response:
```json
{ "ok": true }
```

Errors: `403 password_incorrect` (wrong password or OTP; deliberately not 401), `403 otp_required` (the
DSM account has two-factor sign-in and no `otp` was sent; ask for the code), `403 permission_denied`
(DSM account no longer allowed to use the app, as at login), `503 dsm_unavailable` (DSM could not be
reached or gave no usable answer; the password is never blamed for that), `400 invalid_pin_format`.

### GET `/profiles/age-levels`
The ladder, for display on the profile editor ("Older Kids: PG, TV-Y7, TV-PG"). Clients display this and
never re-implement it (FR-241).

Response:
```json
{
  "unratedLevel": 4,
  "levels": [
    { "level": 1, "key": "littleKids", "label": "Little Kids", "movie": ["G"], "tv": ["TV-Y", "TV-G"] },
    { "level": 2, "key": "olderKids", "label": "Older Kids", "movie": ["PG"], "tv": ["TV-Y7", "TV-Y7-FV", "TV-PG"] },
    { "level": 3, "key": "teens", "label": "Teens", "movie": ["PG-13"], "tv": ["TV-14"] },
    { "level": 4, "key": "adult", "label": "Adult", "movie": ["R", "NC-17"], "tv": ["TV-MA"] }
  ]
}
```

## Collections

### GET `/collections`
The active profile's browse collections (FR-270–FR-276). Only collections with at least one title visible
to this profile are returned, in definition order. Kids' profiles (Profile `kids: true`, `maxAgeLevel ≤ 2`) get every
collection. Teens profiles get only `audience: all` (studio and theme) collections, as an extra row beside
their genres. Adult profiles (`offersCollections: false`) get an empty `collections` array.

Response:
```json
{
  "collections": [
    { "id": "pixar", "title": "Pixar", "kind": "studio", "itemCount": 14, "posterImageId": "img_p_88" },
    { "id": "holiday", "title": "Holiday", "kind": "theme", "itemCount": 6, "posterImageId": "img_p_12" },
    { "id": "animation", "title": "Animation", "kind": "genre", "itemCount": 41, "posterImageId": "img_p_3" }
  ]
}
```

- `itemCount` counts titles visible to the active profile. A show counts once.
- `posterImageId` is a representative visible member's poster (most recently added), or `null`.
- An empty `collections` array means "no collections yet for this profile", not an error (FR-276).

### GET `/collections/{id}/items`
The titles in one collection, with the rating filter applied. Movies and shows appear once each; episodes
are never listed individually.

Query:
- `sort`: `title` (default) | `year` | `addedAt` | `rating`. `title` sorts ascending; the other three default
  to descending (newest / highest first). Titles with no year or rating sort last in either direction.
- `order`: `asc` | `desc`, overriding the key's default. Unrecognised `sort` / `order` values fall back to the
  defaults rather than erroring. Ties break on title, then id, so paging is stable.
- `offset` / `limit`: as `/items` (`limit` default and maximum 10000).

Response: `{ "total": <visible total>, "items": [...] }`, the same envelope as `GET /items`, with the item
fields above (`contentRating`, `ageLevel`) and `libraryId`. `progress` is not included. The ceiling is applied
in the query before paging, so `total` and every page describe only what the profile may see.

A **show is one entry**, represented the way `/just-added` represents it: an `episode`-typed item whose `id`
and artwork are one of the show's episodes (the first with a poster), `title` and `showName` the show's name,
`year` the earliest and `addedAt` the newest across its episodes. Open it by `showName`. Its episodes are never
listed individually (AC-002-63).

Errors: `404 unknown_collection` (not defined, or not offered to this profile: a Teens profile asking
for `animation` or `family`, or an Adult profile asking for any id). A collection the profile *is* offered but that currently has no visible titles
answers `200` with `total: 0` and `items: []`; clients get the list of what to show from `GET /collections`.

Membership is defined once, in `backend/cmd/dsvideo-backend/collections.go` (`collectionDefs`). A title is a
member if it has any of the rule's `(kind, id)` company entries, any of its keyword ids, or any of its genre
names. `kind` is `company` or `network`; TMDb numbers them separately (company 2 is Walt Disney Pictures, network
2 is ABC), so a network never matches a company rule.

## Enforcement by route

How every client-facing route in the `DSVideoBackendAPI.md` inventory treats the active profile (FR-250).
**F** = filtered listing (hidden titles left out, totals and counts reflect only the visible set).
**R** = refused above the ceiling with `403 content_restricted`. **P** = data is per profile.
**U** = refused on restricted profiles with `403 profile_restricted`. **A** = account-scoped (not
filtered). **X** = exempt.

| Route | Class | Notes |
|---|---|---|
| `GET /items` | F | `continueWatching` / `recentlyPlayed` sections also P |
| `GET /items/{id}` | R | |
| `GET /items/{id}/similar` | F, R | More Like This (FR-151): the seed above the ceiling is refused; the matches above it are left out |
| `GET /items/{id}/playback` | R | gate is at session creation (FR-252) |
| `POST /items/{id}/progress` | P | accepted at any level (FR-231) |
| `GET /items/{id}/tmdb-search`, `POST /items/{id}/tmdb-fix` | U | administrator only (`admin_required`) when the server knows its administrator |
| `GET /search` | F | |
| `GET /just-added` | F | |
| `GET /suggested` | F, P | built from this profile's history |
| `GET /genres` | F | counts are visible counts |
| `GET /libraries` | A | the library list itself; an empty-for-this-profile library shows FR-265's message |
| `GET /libraries/summary` | F | counts are visible counts |
| `GET /shows`, `GET /tv/shows` | F | a show is visible iff its rating is |
| `GET /shows/{showName}`, `GET /tv/shows/{showId}/seasons`, `GET /tv/shows/{showId}/episodes` | R | |
| `GET /tv/shows/{showId}/tmdb-search`, `POST /tv/shows/{showId}/tmdb-fix` | U | administrator only (`admin_required`) when the server knows its administrator |
| `GET /progress`, `GET /progress/all` | F, P | |
| `GET /watchlist` | F, P | entries above the ceiling hidden, not deleted (FR-207) |
| `GET /watchlist/{itemId}` | P | answers for this profile |
| `POST /watchlist/{itemId}` | R, P | |
| `DELETE /watchlist/{itemId}` | P | allowed at any level (removing is never harmful) |
| `GET /playlists`, `GET /playlists/{id}` | F | playlists stay per account (FR-230) |
| `POST /playlists`, `DELETE /playlists/{id}`, `DELETE /playlists/{id}/items/{itemId}` | A | |
| `POST /playlists/{id}/items` | R | |
| `GET /downloads` | F | download marks stay per account |
| `POST /downloads/{itemId}` | R | |
| `DELETE /downloads/{itemId}` | A | |
| `GET /trickplay/{itemId}/*` | R | |
| `GET /collections`, `GET /collections/{id}/items` | F | |
| `GET /profiles*`, `POST/PATCH/DELETE /profiles*` | — | rules in their own sections above |
| `GET /sync/items`, `/sync/deleted`, `/sync/status`, `/sync/heartbeat` | A | carries `ageLevel`; device filters every read (FR-262, ADR-001 §4) |
| `GET /settings`, `PUT /settings` | A | |
| `/admin/*` | U | plus the existing server-admin rule |
| `/auth/*`, `/version` | A | |
| `GET /images/{id}`, `GET /tmdb/image` | X | public artwork |
| `/playback/{sessionId}/*` | X, bound | session id is the capability; gated at creation. Bound to the minting profile: a request whose `X-DSVideo-Profile` names a different profile gets `403 content_restricted` (header-less player requests are served on the id alone). Same check after a restart rehydrate; pre-upgrade sessions count as owner-minted. `POST …/stop` is not checked (serves no bytes) |
| `/webapi/*` (Synology compatibility) | F / R, P | no header possible → FR-221 fallback, same filter (FR-251); R answers WebAPI error 105 (the envelope has no string code); WatchStatus writes to the fallback profile; a stream id minted for any other profile answers error 105 |

## Error codes (added)

| Code | HTTP | Extra fields |
|---|---:|---|
| `unknown_profile` | 403 | — |
| `content_restricted` | 403 | — |
| `profile_restricted` | 403 | — |
| `owner_pin_required` | 403 | — |
| `pin_incorrect` | 403 | `attemptsRemaining` |
| `pin_locked` | 429 | `retryAfterSeconds` |
| `password_incorrect` | 403 | — |
| `otp_required` | 403 | — |
| `invalid_pin_format` | 400 | — |
| `invalid_profile_name` | 400 | — |
| `duplicate_profile_name` | 409 | — |
| `invalid_age_level` | 400 | — |
| `profile_limit_reached` | 409 | — |
| `owner_pin_not_set` | 409 | — |
| `owner_profile_immutable` | 409 | — |
| `invalid_avatar` | 400 | — |
| `dsm_unavailable` | 503 | — |
| `server_error` | 500 | — |
| `unknown_collection` | 404 | — |
