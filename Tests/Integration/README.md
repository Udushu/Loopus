# Integration tests

Tests of the Nightscout client against a scripted HTTP transport live with the package, in `Packages/NightscoutClient/Tests` (S02, S03), so they run on Linux in `core-test`. They use the synthetic fixtures in `Tests/Fixtures`. There is no real server and there are no credentials.

Sync tests (S01) live in `Persistence/Tests/SyncEngineTests.swift`. They run against an in-memory fake v3 server with synthetic records, and run on macOS in `ios-ci`.
