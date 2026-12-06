# Contributing

Run the following checks before opening a pull request. Build the Linux Go
library first so the Flutter tests can load it. Run the commands from the
repository root in a Linux environment with local loopback available.

```sh
flutter pub get --enforce-lockfile
sh scripts/build-go-shared.sh linux-x64
dart format --output=none --set-exit-if-changed lib hook test
flutter analyze --no-pub
flutter test --no-pub
go -C core/warp test -mod=readonly -race ./...
go -C core/warp vet -mod=readonly ./...
```

The network tests use local fixtures. Use synthetic data for new fixtures.
Keep WARP account data, exported profiles, signing materials and generated
outputs out of commits. Follow the [build instructions](README.md#build-from-source)
for platform changes and report the device checks you ran.

Report security issues through [SECURITY.md](SECURITY.md).
