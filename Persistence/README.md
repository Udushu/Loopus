# Persistence

The local GRDB cache of Nightscout data (ADR 0005). It is a separate SwiftPM package, so the core package in `Packages/` keeps no third-party dependencies and still builds on Linux.

- `LoopusDatabase`: SQL migrations, `ingest` (raw record plus derived rows plus the optional sync checkpoint, in one transaction), queries and delete.
- Every row is scoped to a `SiteID`, which is a hash of the site origin and base path. The URL is not stored.
- A missing value is stored as `NULL` and read back as nil, never as 0.
- On disk the cache lives in Application Support/LoopusCache. It is excluded from backups and protected with `completeUntilFirstUserAuthentication` on iOS.

Tests run on macOS in `ios-ci`: `swift test --package-path Persistence`.
