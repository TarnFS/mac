# TarnFS for Mac

Native Mac app for [TarnFS](https://github.com/TarnFS/tarnfs), a self-hosted drive.

## Prerequisites

- Xcode (macOS 15 SDK or newer)
- [xcodegen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Commands

```sh
xcodegen generate
xcodebuild -project TarnFS.xcodeproj -scheme TarnFS -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project TarnFS.xcodeproj -scheme TarnFS -destination 'platform=macOS' CODE_SIGN_IDENTITY=- test
```

`project.yml` is the source of truth; the generated `TarnFS.xcodeproj` is not committed.

## Builds from CI

Every push to `main` uploads `TarnFS-app` (universal, kept 14 days) on the run's page under Actions. It is ad-hoc signed, not notarized, so macOS blocks a downloaded copy until you clear the quarantine flag:

```sh
xattr -dr com.apple.quarantine TarnFS.app
```

## Status

App shell only; the File Provider extension comes later.

## Spec

See [`docs/spec.md`](https://github.com/TarnFS/tarnfs/blob/main/docs/spec.md) in TarnFS/tarnfs (section "Clients > Mac app").

## License

AGPL-3.0-only. See [`LICENSE`](LICENSE).
