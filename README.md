# TarnFS for Mac

Native Mac app for [TarnFS](https://github.com/TarnFS/tarnfs), a self-hosted drive.

## Prerequisites

- Xcode (macOS 15 SDK or newer)
- [xcodegen](https://github.com/yonaskolb/XcodeGen): `brew install xcodegen`

## Commands

```sh
xcodegen generate
xcodebuild -project TarnFS.xcodeproj -scheme TarnFS -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

`project.yml` is the source of truth; the generated `TarnFS.xcodeproj` is not committed.

## Status

App shell only; the File Provider extension comes later.

## Spec

See [`docs/spec.md`](https://github.com/TarnFS/tarnfs/blob/main/docs/spec.md) in TarnFS/tarnfs (section "Clients > Mac app").

## License

AGPL-3.0-only. See [`LICENSE`](LICENSE).
