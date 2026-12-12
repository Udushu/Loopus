# ADR 0002: Signing with fastlane match in a separate private repository

Status: accepted (owner, 2026-12-11)

## Context
No Mac is available. The owner already builds Loop through GitHub Actions with fastlane match. The spec forbids reusing Loop's signing secrets or bundle ID.

## Decision
- Use fastlane match, type `appstore`, git storage in a **new** private repository `Loopus-Match-Secrets`, encrypted with a new `MATCH_PASSWORD`, accessed with a token scoped to that repository.
- Authenticate to Apple with an App Store Connect API key (App Manager). The key is not a signing identity; match creates the Apple Distribution certificate and App Store profile.
- `certs` lane (one-time, writes to match repo) and `beta` lane (read-only match) run only from `testflight.yml`: `workflow_dispatch`, `main` only, protected `testflight` environment, ephemeral keychain deleted at the end.
- Signing settings are applied to the app target only with `update_code_signing_settings`, not with global xcargs, so SwiftPM targets are untouched.

## Consequences
Certificates renew yearly by rerunning `certs`. If the team's distribution-certificate limit is reached, the owner must revoke an unused one manually.
