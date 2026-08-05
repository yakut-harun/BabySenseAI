# Privacy-first and KVKK design

## Data flow

| Data | Default location | Purpose | Retention | Sharing |
|---|---|---|---|---|
| Raw cry audio | Device memory only | Local inference | Deleted immediately after inference | Never by default |
| Analysis result | Encrypted local store | User-visible history | Until user deletes it | Never by default |
| Parent feedback | Encrypted local store | Improve local experience | Until user deletes it | Never by default |
| Research sample | Disabled by default | Validated model research | Explicitly stated at consent time | Only after separate opt-in |
| Operational telemetry | Not implemented in MVP | Reliability | Define before enabling | No audio or identifiers |

## Consent rules

1. Show an in-app privacy notice before microphone permission.
2. Do not preselect research sharing, analytics, or marketing permissions.
3. Keep microphone access separate from optional research consent.
4. A refusal to share research data must not block cry analysis.
5. Provide a settings path to withdraw consent and erase local data.
6. Before a server is enabled, add a data controller identity, transfer
   assessment, processor agreements, retention period, and an access/deletion
   request channel.

## Current MVP privacy posture

The app source intentionally does not request microphone access, make network
calls, persist results, or upload audio. It is a safe UI and integration
baseline. Production must add encrypted local storage and a concrete
on-device inference adapter before claiming offline analysis.

## Release gate

Obtain counsel review of the Turkish notice, explicit-consent wording, retention
policy, and cross-border transfer posture before a public beta.
