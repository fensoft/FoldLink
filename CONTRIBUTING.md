# Contributing

Build with Xcode 26+ on macOS 26+. Run `make test`, `make build-unsigned`, and `make smoke` before proposing a change. The Xcode project is checked in; no project generator is required.

Keep the CLI and app on the shared mounting/validation path. Add behavioral regression tests for filesystem errors and safety checks. Avoid automatic privilege escalation, forced unmounts, shell interpolation, or modification of source/target content during preflight.

Changes to filesystem behavior also need `scripts/integration.sh` on a real Mac with a signed, enabled extension. Report OS/Xcode versions, signing/extension state, and whether the failure occurs through the source, one mounted view, or multiple views. Redact personal paths from logs. Compile tests and direct protocol tests are not a substitute for real mounts.

Also run `scripts/fidelity.sh` and `scripts/workflows.sh` with `FOLDLINK_INTEGRATION=1` and `FOLDLINK_CLI` pointing at the installed candidate. Fidelity diagnostics distinguish measured limits from unexpected failures; workflow failures always fail the run. Never replace a failed mounted check with a direct-handler result. Cleanup must retain unknown files and refuse deletion while mounts remain. Release work uses [the release checklist](docs/release-checklist.md).

Original FoldLink code is licensed under the [MIT License](LICENSE). Preserve Apple's license and attribution for adapted sample code.
