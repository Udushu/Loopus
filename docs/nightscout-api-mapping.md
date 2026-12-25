# Nightscout API mapping

This file holds what Loopus relies on from the Nightscout API. Each fact has a source. Facts that only the owner's real server can confirm are marked **to verify on device**. They were not checked against any real Nightscout site, record or token (specification §10). What the owner's own site actually sends is recorded, as shapes only, in `docs/capability-matrix.md`.

Sources, read in December 2026:
- **[swagger]** `lib/api3/swagger.yaml` in `nightscout/cgm-remote-monitor` (default branch).
- **[auth]** `lib/authorization/index.js`, `lib/authorization/endpoints.js`, `lib/server/enclave.js` and `lib/api3/doc/security.md` in the same repository.
- **[nskit]** `Sources/NightscoutKit/Models/*.swift` in `LoopKit/NightscoutKit`. These are the field names Loop writes when it uploads.
- **[loop]** `LoopKit/NightscoutService` (the uploader), with `LoopKit/LoopKit` and `LoopKit/Loop` for the values it reads. Source reading only: an older Loop version can differ.

## 1. Token exchange

| Fact | Value | Source |
|---|---|---|
| Request | `GET {base}/api/v2/authorization/request/{accessToken}` | [auth] `endpoints.js` |
| Success | HTTP 200, JSON `{ token, sub, permissionGroups, iat, exp }` | [auth] `authorize()` |
| `token` | A JWT signed by the server. Loopus sends it as `Authorization: Bearer <token>` | [auth], [swagger] `securitySchemes.jwtoken` |
| `iat`, `exp` | Unix epoch **seconds** (standard JWT claims, copied from the decoded JWT) | [auth] |
| Lifetime | 8 h by default (`signJWT` with `expiresIn: '8h'`) | [auth] `enclave.js` |
| Unknown token | HTTP 401 with a JSON status body | [auth] `endpoints.js` |
| Access-token format | `<subject-abbreviation>-<16 hex>`. Loopus accepts only RFC 3986 unreserved characters in the path segment | [auth] `security.md` example |

Loopus uses `exp` to refresh the JWT 60 s early. If `exp` is missing, it refreshes after a 401. It retries a failed authentication at most once (specification §4).

The access token is in the exchange URL's path. It is redacted from every description (`Redaction`), and the token itself is stored only in the Keychain.

## 2. Response envelope and errors (API v3)

| Fact | Value | Source |
|---|---|---|
| Search and history | `{ "status": 200, "result": [ ...documents ] }` | [swagger] `search200`, `history200` |
| Errors | `{ "status": <code>, "message"?: ... }` with the same HTTP status: 400, 401, 403, 404, 406 | [swagger] `responses` |
| `status` / `version` | `{ status, result: { version, apiVersion, srvDate, storage, apiPermissions? } }`. `apiPermissions` (per collection, e.g. `"r"` or `"crud"`) is only in `/status` | [swagger] `Status`, `Version` |
| `lastModified` | `{ status, result: { srvDate, collections: { entries, devicestatus, treatments, profile } } }`, each value epoch ms or `null` | [swagger] `LastModifiedResult` |
| Rate limits, `Retry-After` | Not in the swagger. Loopus honours `Retry-After` (seconds or HTTP date) on 429 and 503 if present | **to verify on device** (Nightscout Pro) |

The decoder also accepts a bare JSON array. That way a server that drops the envelope does not fail decoding (this is not documented).

## 3. Query syntax (SEARCH)

| Parameter | Meaning | Source |
|---|---|---|
| `limit` | Max documents; default `API3_MAX_LIMIT` (usually 1000) | [swagger] `limitParam` |
| `skip` | Offset for paging | [swagger] `skipParam` |
| `sort=<field>` / `sort$desc=<field>` | Ascending or descending sort, not both | [swagger] |
| `fields` | `_all` (default) or a comma-separated list | [swagger] `fieldsParam` |
| `<field>$<op>=<v>` | `eq ne gt gte lt lte in nin re` | [swagger] `filterParams` |
| Date filters | `date`, `created_at`, `srvModified`, `srvCreated` accept epoch ms, epoch s or ISO 8601 | [swagger] `filterParams` |

Paging (`Persistence/Sources/SyncEngine.swift`):
- **Windows:** each window is `date$gte` / `date$lt` (or `created_at` for the other collections) with `sort=<date field>` and `limit`.
- **Next page:** it starts at the newest time of the previous page, inclusive. Equal timestamps across a page boundary are therefore fetched again, not lost; upserts key on `identifier`, so the repeats are harmless.
- **Full page of ties:** only when a whole page shares one timestamp does `skip` move past it. That case relies on the server keeping a stable order among equal times (**to verify on device**). v3 has no secondary sort key.
- **Short pages:** a short page only ends the window. It is never evidence of a deletion.

## 4. Record identity and modification time

| Field | Meaning | Source |
|---|---|---|
| `identifier` | The main address of a document in API v3. Loopus uses it as the source ID | [swagger] `DocumentBase` |
| `_id` | Internal database ID. "clients communicate with API by using identifier field." Kept only in the raw payload | [swagger] |
| `srvModified` | Server modification time, epoch ms. **Present only for documents modified through API v3.** Older documents have none | [swagger] |
| `srvCreated` | Server creation time, epoch ms | [swagger] |
| `isValid` | `false` only for deleted documents, and only in HISTORY | [swagger] |
| `date` | Event time, epoch ms (entries); `created_at` ISO 8601 (other collections) | [swagger] |

Whether every document on a given site has `identifier` is **to verify on device**. Documents uploaded by v1 clients may get one assigned by the server. If it is missing, Loopus falls back to `_id`, and then to a content fingerprint flagged as such (specification §5).

## 5. HISTORY (incremental changes)

- `GET /api/v3/{collection}/history/{lastModified}` (epoch ms, exclusive "greater than") returns every insertion, update and deletion since that time. Deletions come back as `isValid: false`. [swagger]
- For documents not written through v3, `srvModified` is taken from `date` (entries) or `created_at` (other collections). [swagger]
- **Decision (PR 4): HISTORY is not used in Phase 1.** Incremental sync re-reads an overlap window (24 h for entries, 48 h for the others), which picks up late arrivals and edits. Deletions are therefore not mirrored: a record deleted on the server stays in the cache until the user deletes local data. HISTORY can be added later as its own allowlist entry, with its own matcher and tests.

- **Quick sync (ADR 0013):** when the app opens, on a manual refresh and in a background refresh, one SEARCH for entries since the newest cached reading (at most 24 h) and one for the newest device status. It does not change the sync checkpoints.

## 6. Entries (glucose)

| Field | Type | Notes | Source |
|---|---|---|---|
| `type` | string | `sgv`, `mbg`, `cal`, … Only `sgv` becomes a `GlucoseSample` | [swagger] `Entry` |
| `sgv` | number | Glucose. The unit is mg/dL in practice; `units` is optional and recommended | [swagger] |
| `units` | string | `"mg"` or `"mmol"`, optional | [swagger] |
| `direction` | string | `DoubleUp … DoubleDown`, `NOT COMPUTABLE`, `RATE OUT OF RANGE`; anything else becomes `unknown` | [swagger] |
| `noise`, `filtered`, `unfiltered`, `rssi` | number | Kept raw | [swagger] |
| `date` | number | Epoch ms | [swagger] `DocumentBase` |
| `device`, `app` | string | Source label | [swagger] |

Values Loopus rejects as invalid, without failing the page: a non-finite `sgv`, an `sgv` ≤ 0, or an `sgv` > 1000 mg/dL. If `units` is `mmol`, the value is converted with 18.018 and both the original value and the unit are kept in the raw record. Whether Dexcom-via-Loop uploads ever set `units` is **to verify on device**.

## 7. Devicestatus (Loop)

Top level, from [nskit] `DeviceStatus`: `device`, `created_at`, `identifier`, `loop`, `pump`, `uploader`, `override`, `radioAdapter`.

| Path | Meaning | Source |
|---|---|---|
| `loop.timestamp` | Loop cycle time (ISO 8601) | [nskit] `LoopStatus` |
| `loop.name`, `loop.version` | Uploader name and version | [nskit] |
| `loop.iob.iob`, `loop.iob.timestamp` | IOB in U (may be negative) | [nskit] `IOBStatus` |
| `loop.cob.cob`, `loop.cob.timestamp` | COB in g | [nskit] `COBStatus` |
| `loop.predicted.startDate`, `loop.predicted.values` | Forecast start and values; spacing **to verify on device** (5 min expected) | [nskit] `PredictedBG` |
| `loop.enacted.rate`, `.duration`, `.timestamp`, `.received`, `.bolusVolume` | Enacted temp basal or auto bolus. The duration unit is **to verify on device** | [nskit] `LoopEnacted` |
| `loop.recommendedBolus`, `loop.automaticDoseRecommendation` | Recommendations: **never shown or counted as delivered** | [nskit] |
| `loop.failureReason` | Loop error text | [nskit] |
| `pump.reservoir`, `pump.clock`, `pump.suspended`, `pump.bolusing` | Pump state | [nskit] `PumpStatus` |
| `pump.battery.percent` / `.voltage` / `.status` | Pump battery | [nskit] `BatteryStatus` |
| `pump.manufacturer`, `pump.model` | Pump type (Loop uploads no pod expiry; Live estimates it, ADR 0018) | [nskit] |
| `pump.reservoir_display_override` | Loop's pump message, not a reservoir level. Shown on Live while recent | [nskit] `PumpStatus` |

Since Phase 4 (ADR 0009) the forecast is also compared with later readings. Its issue time is `loop.timestamp`, else `created_at`. A wrong spacing would make that comparison wrong, so check the spacing first.

Eventual glucose is the last value of `loop.predicted.values`. Loop does not upload an `eventualBG` field; that field belongs to OpenAPS (**to verify on device**). Every field above is optional. Absent fields show as "not reported" and are never shown as zero.

## 8. Treatments and profile

Both are cached raw (`rawRecord`). Since the Phase 1 follow-up (ADR 0006) Live decodes recent treatments (`TreatmentDecoding`, NightscoutClient) and the newest profile (`ProfileDecoding`, PR C) when it reloads from the cache. The shapes below come from Loop's Nightscout uploader. All of them are **expected, to verify on device**: the owner describes in words what their site sends (`docs/capability-matrix.md`). Fixtures: `nightscout-v3-treatments-page.json`, `nightscout-v3-profile-page.json` (synthetic).

| `eventType` | Fields read | Becomes |
|---|---|---|
| "Correction Bolus", "Meal Bolus", "Bolus" and any other type with `insulin` | `insulin` (U; `amount` only for types containing "bolus"), `programmed` (U), `automatic` (true → automatic, false → manual, absent → type not reported), `syncIdentifier` | Bolus, "uploaded by Loop". Without a usable amount: a bolus of unknown amount, never 0 |
| "Carb Correction", "Meal Bolus" and any type with `carbs` | `carbs` (g), `absorptionTime` (min), `userEnteredAt` (when it was saved; `created_at` is the time the user gave) | Carbs |
| "Temp Basal" | `rate`, else `absolute` (U/h); `duration` (min; 0 cancels); `amount` (U); `syncIdentifier` | Temp basal, "set by Loop" |
| "Temp Basal" with `reason: "suspend"` | `duration` (min) | Pump suspension |
| "Suspend Pump" / "Resume Pump" | time only | Pump suspended / resumed |
| "Temporary Override" | `reason` (name), `duration` (min) or `durationType: "indefinite"`, `correctionRange` [low, high] with `units` | Override and its Loop target |

| "Sensor Change", "Sensor Start", "Site Change", "Insulin Change", "Exercise", "Note" and similar | type and time only, never the text | Logged event, shown as context in Analysis |

The profile store also gives `sens` (glucose per U, in the profile's units) and `carbratio` (g per U). They are shown only when settings are compared (ADR 0009).

Rules: the time is `created_at`, else `date`, else `timestamp`. Amounts must be numbers (strings are not coerced). Zero or missing insulin or carbs give no event, never a zero. A zero temp basal is a real value and is kept. Unknown types stay raw and are ignored. Units for overrides and profiles: "mg/dl" or "mmol"; when absent, values up to 30 are read as mmol/L.

### What Loop's uploader does (read for Phase 3, ADR 0008)

| Fact | Consequence in Loopus | Source |
|---|---|---|
| `insulin` is the amount given when Loop knows it, otherwise the programmed amount. Nothing says which | "Reported by Loop", never "confirmed" | [loop] |
| `programmed` is always sent with a bolus | `insulin` below `programmed`: the bolus stopped early | [loop], [nskit] |
| A temp basal carries `amount` (U) when Loop knows it | Used when the record ran uncut | [loop], [nskit] |
| A suspension is "Temp Basal", rate 0, `reason: "suspend"`. "Suspend Pump" and resume are not sent | Read as a suspension. "Suspend Pump" and "Resume Pump" are still read, for other uploaders | [loop] |
| Scheduled basal is not uploaded | Estimated from the profile | [loop] |
| Unfinished doses are not filtered out before upload | A running dose can be counted at its programmed amount for a while | [loop] |
| Repeated uploads of one dose share `syncIdentifier` | Counted once; the newest server version wins | [loop] |
| `automatic` is false when Loop does not know | "Manual" can include such boluses | [loop] |
| Carbs and bolus have no common ID. Loop saves the carbs (`userEnteredAt`) and then sends the bolus | Linked when the bolus starts within 2 minutes of it (ADR 0011) | [loop], [nskit] |
| A pod change is sent as "Site Change" (Loop 3.14.13 and later; to verify on the owner's site) | Start of a new site in `analysis.sites` (ADR 0012) | [loop] |
| `insulinType` (brand name) is sent with boluses and temp basals when known | Counted in Data check only | [loop] |
| The profile `timezone` is like `ETC/GMT+5` (POSIX sign: UTC−5) | Parsed as a fixed offset | [loop] |
| Recent versions upload a profile only when it changes | One extra GET finds the newest profile older than the sync window | [loop] |

Whether the owner's Loop version does the same is **to verify on device** (Insulin › Data check).

## 9. Retention

The swagger mentions `API3_AUTOPRUNE_<COLLECTION>`, which is off unless set and permanently deletes older records. Nightscout Pro retention per collection is **to verify on device**. Loopus never assumes 90 days exist: it reports coverage per collection.

## 10. Allowlist status

| Path | Allowlisted | Since |
|---|---|---|
| `/api/v3/entries`, `/treatments`, `/devicestatus`, `/profile` | yes | Phase 0 |
| `/api/v1/status` | yes | Phase 0 |
| `/api/v2/authorization/request/{token}` | yes (own matcher) | Phase 1 PR 1 |
| `/api/v3/version`, `/api/v3/status`, `/api/v3/lastModified` | yes | Phase 1 PR 2 |
| `/api/v3/{collection}/history/{ms}` | no (not used in Phase 1) | — |
