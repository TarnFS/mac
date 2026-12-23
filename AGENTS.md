# TarnFS Mac - agent rules

Shared rules live in the meta repo `AGENTS.md` (`../AGENTS.md`, TarnFS/tarnfs) and MUST be followed. Read it first; it covers the repo map and general rules.

## Git rules (hard rules, no exceptions)

- Every project folder is a git repo. Any new project folder must be `git init -b main`ed, have `.githooks/` copied from the meta repo, and `git config core.hooksPath .githooks` set **before its first commit**.
- Commit as work is done, very granular: one logical change per commit.
- Message is exactly ONE line: `type(scope): summary` (Conventional Commits, scope optional but preferred).
  - Types: `feat fix refactor perf test docs build ci chore style revert`.
  - Lowercase imperative summary, no trailing period, whole line <= 72 chars.
  - Breaking change: `feat(api)!: summary`.
- NO body, NO trailers, NEVER a `Co-Authored-By` line or any AI attribution ("Generated with...").
- Use `git commit -m "type(scope): summary"` with a single `-m`. Never `--no-verify`.
- The `commit-msg` hook enforces all of this. The canonical hook is `.githooks/commit-msg` in the meta repo; copies in each repo must stay identical. Test it with `sh scripts/test-commit-msg.sh` (meta repo).

Scope examples:

| Repo | Scope = | Examples |
| --- | --- | --- |
| server | crate name without `tarnfs-` | `store`, `core`, `api-s3`, `cli` |
| web | area | `ui`, `api`, `upload`, `search` |
| mac | area | `sync`, `ui`, `auth`, `build` |
| meta | `docs`, `rules` | `docs: clarify share links`, `chore(rules): ...` |

## Mac rules

- `project.yml` is the source of truth. Run `xcodegen generate` after adding or removing files or targets. Never commit the generated `.xcodeproj`.
- Swift 6 language mode with strict concurrency. No `@unchecked Sendable` or `nonisolated(unsafe)` without a comment explaining why.
- SwiftUI for the app shell, settings and menu bar. AppKit (`NSTableView`, `NSCollectionView`) for any view that lists thousands of files.
- The sync engine comes from `drive-sync` via a UniFFI XCFramework (Swift Package). The API client is generated from the server OpenAPI spec. Do not hand-write either.
- English-only UI strings.
- Verify with: `xcodegen generate && xcodebuild -project TarnFS.xcodeproj -scheme TarnFS -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build`
- Keep `find TarnFS TarnFSTests TarnFSKit/Package.swift TarnFSKit/Sources TarnFSKit/Tests -name '*.swift' -not -path '*/Generated/*' -print0 | xargs -0 xcrun swift-format lint --strict` clean (config in `.swift-format`).
- This repo is public and CI runs on GitHub-hosted `macos-15-intel`. Never put a self-hosted runner behind it while it is public: a pull request could run code on that machine.
