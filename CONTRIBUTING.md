# Contributing to Ilum

Ilum is developed in a single integration line (`integration/ilum-v1`), with release promotion through [PR #1](https://github.com/Baterzhop/Ilum/pull/1). Until the first release gate passes, `main` is intentionally a small project overview. Please do not treat the integration branch as a stable release.

## Setup and check

- Use Swift 6 / Xcode Command Line Tools on macOS 13 or later. A local Ollama-compatible chat model is required for real-model acceptance.
- For a core-only Linux development environment, install SQLite development headers and Swift 6.
- Start from the integration branch; use a topic branch and keep changes focused.

```bash
# Linux or macOS: core regression tests
(cd Packages/IlumCore && swift test)

# macOS: application checks
(cd Apps/IlumMac && swift test && swift build)
bash Scripts/doctor.sh --chat
bash Scripts/build-app.sh
```

Run syntax validation for *each* helper script independently:

```bash
for script in Scripts/doctor.sh Scripts/run.sh Scripts/build-app.sh Scripts/acceptance.sh; do
  bash -n "$script" || exit $?
done
```

## What to include in a contribution

- A concise description of the behavior or bug, reproduction steps, and the affected platform.
- A focused regression test whenever possible. State what was tested and what remains unverified.
- No production credentials, personal conversation histories, private documents, local model data, or sensitive device logs. Use synthetic fixtures.
- Preserve the existing permission engine, explicit local-file boundary, durable state, and citation validation; do not make tool-call approval implicit.

For release changes, follow [the physical macOS acceptance guide](Docs/PHYSICAL_ACCEPTANCE.md). CI alone does not establish real-machine acceptance; do not claim a physical PASS or notarized distribution unless verified. A release must have matching commit SHA, CI evidence, and a real-machine report.

Review [the MIT license](LICENSE) and [third-party notices](THIRD_PARTY_NOTICES.md). Do not submit contributions containing code or material that you do not have the right to share.
