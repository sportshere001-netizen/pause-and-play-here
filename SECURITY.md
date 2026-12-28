# Security Policy — Pause&PlayHere

## Supported Versions

| Version | Supported |
|---|---|
| `1.2.x` | Yes (Active security & OS updates) |
| `1.1.x` | Upgrade to `1.2.x` |
| `< 1.1.0` | No |

## Security Architecture
- **Offline-First & Zero Telemetry:** Zero analytics, ads, trackers, or remote crash uploads.
- **Fail-Closed Input Validation:** All stream URLs and CLI launch arguments pass a strict allowlist (`https`, `http`, `rtsp`, `rtsps`, or verified local files). Control characters, CRLF injection, cloud metadata endpoints, and unsafe `libmpv` pseudo-protocols (`edl:`, `lavfi:`, `lua:`) are blocked.
- **Hardened Native Engine:** `libmpv` runs with `load-scripts=no`, `load-unsafe-playlists=no`, `ytdl=no`, and bounded network timeouts.
- **Verifiable Releases:** Every automated GitHub Release includes `SHA256SUMS.txt` and a CycloneDX SBOM (`PauseAndPlayHere-sbom.cdx.json`).

## Verify Downloaded Installers
- **Windows PowerShell:** `Get-FileHash .\PauseAndPlayHere-windows-x64.zip -Algorithm SHA256`
- **Linux / macOS:** `sha256sum -c SHA256SUMS.txt --ignore-missing`

## Reporting a Vulnerability
Do **not** open public GitHub Issues for undisclosed vulnerabilities. Report privately via **GitHub Security Advisories**:
`https://github.com/sportshere001-netizen/pause-and-play-here/security/advisories/new`
