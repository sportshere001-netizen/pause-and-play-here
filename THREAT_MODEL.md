# Threat Model — Pause&PlayHere (v1.2.1)

**Architecture:** 100% offline-first, open-source cross-platform media player (Flutter/Dart + dynamically linked `libmpv` / `FFmpeg`) targeting Windows, Android, iOS, macOS, and Linux. Zero backend servers, zero databases, zero telemetry, and zero AI/LLM components.

## 1. Critical Assets
1. **Local User Filesystem & Media:** User-selected audio, video, subtitle files, and saved PNG snapshots.
2. **Offline Playback State:** `resume_history.json` stored in private OS application-support storage.
3. **Release & Binary Integrity:** GitHub Releases installers (`.apk`, `.zip`), Microsoft Store `.msix`, `SHA256SUMS.txt`, CycloneDX SBOM, and private developer signing keys (`.jks`, `key.properties`).
4. **CI/CD Supply Chain:** GitHub Actions workflows, `GITHUB_TOKEN`, and committed `pubspec.lock`.

## 2. Trust Boundaries
- **TB-1 (CLI & OS File-Association Arguments):** Untrusted paths/URIs passed into `main(List<String> args)` from external shells, browsers, or file managers.
- **TB-2 (User-Entered Network Stream URLs):** Arbitrary strings entered in the *Open Network Stream* dialog.
- **TB-3 (Untrusted Media Containers, Subtitles & Playlists):** Crafted `.mkv`, `.mp4`, `.m3u`, or `.srt` files parsed natively by `libmpv` / `FFmpeg`.
- **TB-4 (Local Persistence Read):** `resume_history.json` deserialized on app launch.
- **TB-5 (CI/CD Build & Release Pipeline):** Ephemeral GitHub Actions runners compiling binaries and publishing public release assets.

## 3. Realistic Abuse Cases & Mitigations
| Abuse Case | Attack Vector | Enforced Mitigation |
|---|---|---|
| **Protocol Smuggling / Unsafe Playlist Chaining** | Crafted `.m3u` or CLI URI using `edl://`, `lavfi://`, `lua://`, `file://`, or `smb://` to probe local files or spawn external tools (`yt-dlp`). | `SecurityValidator` enforces a strict scheme allowlist (`https`, `http`, `rtsp`, `rtsps`) and `EnhancerEngine` locks `libmpv` with `load-scripts=no`, `load-unsafe-playlists=no`, `ytdl=no`, and `network-timeout=15`. |
| **Cloud Metadata SSRF & Header Injection** | Stream URL containing CRLF (`\r\n`), null bytes, or cloud metadata hosts (`169.254.169.254`, `metadata.google.internal`). | `SecurityValidator.validateStreamUrl()` rejects control chars, whitespace, URLs > 2048 chars, and metadata hosts while preserving legitimate local LAN NAS streams. |
| **Path Traversal via Snapshot Filenames** | Malicious media/stream title (`../../Startup/evil`) attempts to escape `Snapshots` on `Shift+S`. | `SecurityValidator.buildSafeSnapshotFile()` strips non-alphanumeric chars and verifies canonical parent-directory containment before writing bytes. |
| **Startup DoS via Bloated History JSON** | Oversized or tampered `resume_history.json` exhausts RAM on startup. | `PlaybackStore.load()` enforces a hard 2 MiB ceiling, 120-entry cap, and strict field validation per record. |
| **CI/CD Supply-Chain Poisoning** | Hijacked floating GitHub Action tag (`@main` / `@v4`) injects malware into release binaries. | Least-privilege `permissions`, full 40-char commit SHA pinning, Dependabot updates, Trivy SBOMs, and `SHA256SUMS.txt`. |

## 4. Fail-Closed Behavior
- Invalid stream URLs or CLI URIs are denied before reaching `libmpv`; only generic, safe errors are shown to the user.
- Snapshot writes return `null` and write nothing if canonical path verification fails.
- CI releases fail closed if secret scanning, SAST, `flutter analyze`, `flutter test`, or artifact verification fails.
- GPU video enhancers fail safe back to **Eco Safe** when the dropped-frame watchdog detects overload.

## 5. Non-Applicable Controls (Documented)
- **Server Auth / RBAC / SQL / Docker / OWASP ZAP DAST:** N/A — no backend server, HTTP API, or database exists.
- **AI / LLM Guardrails:** N/A — no LLM or RAG component exists. Any future AI feature requires a threat model update prior to coding.
## 6. v1.3.0 Additions — Credentials, Android MediaStore & Build Attestations
- **New Critical Assets:** Stream URLs containing embedded RTSP/HTTP credentials or signed tokens (`user:pass@`, `?token=`, `?sig=`); Android `MediaStore` read access (`READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO`).
- **New Trust Boundaries:**
  - **TB-6 (Android `ACTION_VIEW` Intents):** Untrusted `content://` or `file://` URIs launched from third-party apps (browsers, messaging apps).
  - **TB-7 (Android MediaStore Metadata):** Untrusted video filenames containing traversal characters or malformed series patterns.
- **Enforced Mitigations (Fail-Closed):**
  - URLs with credentials or auth query parameters are **never** written to `resume_history.json` and are masked (`scheme://host/path`) in UI titles and Media Inspector.
  - Android uses Play-Store-compliant scoped permissions (`READ_MEDIA_VIDEO`, `READ_MEDIA_AUDIO`) instead of `MANAGE_EXTERNAL_STORAGE`; denying permission fails closed to the system SAF file picker.
  - Release binaries are cryptographically attested via GitHub OIDC + Sigstore (`actions/attest`) binding both SLSA v1 provenance and the CycloneDX SBOM to exact binary digests.
