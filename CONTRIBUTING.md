# Contributing

Thank you for considering a contribution.

## Before you start

- Open an issue for bugs or feature proposals.
- Do not include personal data: no real machine names, user paths, logs, browser data, credentials, tokens, registry exports or `UninstallAudit`/`Backups` content.
- Keep changes compatible with PowerShell 7.2+ on Windows; preserve Windows PowerShell 5.1 parsing for shared files where practical (UTF-8 with BOM).
- Do not add paid services or large vendored dependencies.

## Development workflow

1. Fork/branch locally.
2. Make focused changes; keep the main profile entry point lightweight and lazy-load heavy engines.
3. Add or update Pester tests under `tests\` (Pester 3.4-compatible syntax).
4. Run validation:

```powershell
pwsh -NoLogo -NoProfile -File .\tests\Run-Tests.ps1
powershell.exe -NoLogo -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1
pwsh -NoLogo -NoProfile -File .\Modules\N13.CDriveManager\Tests\Run-N13Tests.ps1
pwsh -NoLogo -NoProfile -File .\Modules\tests\smart-cd.tests.ps1
```

5. For destructive commands, use isolation: temporary directories and mocked commands. Never test deletions or network resets against the real system.
6. If you add parameters/commands, update `Modules\help.ps1`, `docs\COMMANDS.md` and `CHANGELOG.md`.
7. Verify no secrets or machine-specific files are staged before committing (`git status`, `git diff --cached --stat`).

## Style

- Approved PowerShell verbs for new public functions; preserve existing command names for compatibility.
- Comment-based help for public commands.
- `[CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]` for destructive commands.
- Use `-LiteralPath` for filesystem access; validate user-supplied paths and avoid wildcard expansion.
- Keep runtime modules ASCII/UTF-8-BOM; no hardcoded personal paths in shared code (use environment variables or config).
- Keep tests deterministic and clean up temporary fixtures.
