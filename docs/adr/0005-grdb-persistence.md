# ADR 0005: GRDB cache in a separate Persistence package

Status: proposed (agent, 2026-12-14; owner to accept on merge)

## Context
Phase 1 must cache Nightscout data locally (specification §3, §5). The cache holds raw records, glucose samples, device snapshots, predictions and sync state. It needs migrations, uniqueness scoped to the site, transactional batches, iOS file protection, backup exclusion and a local delete. The specification names GRDB/SQLite. Until now the repository has had no third-party dependencies: `Packages/` is pure Swift and tests on Linux in `core-test`.

## Decision
- **Dependency:** use [GRDB.swift](https://github.com/groue/GRDB.swift), pinned with `exact: "7.12.1"` (latest release, 2026-11-30). It is MIT-licensed, has no further dependencies, and uses the SQLite that ships with iOS. It has no network code and no telemetry.
- **Why GRDB:**
  - It is what the specification names.
  - It gives us mature migrations, WAL-mode `DatabasePool` (reads during a sync), Swift 6 concurrency annotations and plain SQL when we want it.
  - Core Data and SwiftData cannot easily express "unique per (site, collection, source ID)" with `ON CONFLICT` upserts, and they hide SQL. Raw SQLite C calls would mean writing our own migration and threading layer.
- **Location:** a second SwiftPM package, `Persistence/Package.swift`.
  - It has one library, `Persistence`, which depends on `Domain` and `NightscoutClient` (through `../Packages`) and on GRDB.
  - `Packages/` stays free of third-party dependencies and keeps building on Linux.
  - `AnalyticsCore` never sees GRDB.
- **Tests:** `swift test --package-path Persistence` runs in `ios-ci` on macOS. It does not run in the Linux `core-test` job:
  - the app ships only on iOS;
  - GRDB on Linux needs the system SQLite headers and has disabled features;
  - fingerprints use CryptoKit.
- **Schema:** plain SQL migrations (`v1`).
  - Every row carries `site`, a hash of the normalised origin and base path. The URL itself is never stored in the database.
  - Unique keys: `rawRecord(site, collection, sourceID)`, `glucoseSample(site, sourceID)`, `deviceSnapshot(site, sourceID)` and `syncState(site, collection)`.
  - Times are stored as UTC epoch seconds (`REAL`); glucose as mg/dL (`REAL`). A missing value is SQL `NULL`, never 0.
- **File protection:** `completeUntilFirstUserAuthentication` on the database directory and files, not `complete`. Foreground polling resumes as soon as the app opens after a reboot and unlock. With `complete`, WAL writes could fail while the device locks during a refresh, and SQLite would report the database as unreadable. The data stays encrypted at rest until the first unlock after boot.
- **Backups:** the database directory (Application Support/`LoopusCache`) has `isExcludedFromBackup` set, so the cache never reaches iCloud or computer backups. It can always be rebuilt from Nightscout.
- **Delete:** "Disconnect and delete local data" deletes every row of the site in one transaction. "Delete everything" empties every table and runs `VACUUM`, so the deleted pages are not left in the file.

## Consequences
- This is the first third-party code in the app. Updating GRDB is a deliberate PR that changes the exact pin and passes `ios-ci`.
- Persistence tests run only on macOS runners, so a Persistence change needs a green `ios-ci`, not just `core-test`.
- `project.yml` adds the `Persistence` local package. Xcode resolves GRDB from GitHub during CI and TestFlight builds.
