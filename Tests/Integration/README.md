# Integration tests

Tests of the Nightscout client against a scripted HTTP transport live with the package, in `Packages/NightscoutClient/Tests` (S02, S03), so they run on Linux in `core-test`. They use the synthetic fixtures in `Tests/Fixtures`. There is no real server and there are no credentials.

Sync tests (S01) arrive with the persistence package in Phase 1.
