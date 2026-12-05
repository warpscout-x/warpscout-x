# Contributing

Run the Go checks from the repository root before opening a pull request.

```sh
go -C core/warp test -mod=readonly -race ./...
go -C core/warp vet -mod=readonly ./...
```

The network tests use local fixtures. Use synthetic data for new fixtures. Keep WARP account
data, exported profiles, signing materials, and generated build outputs out of commits.
For Swift or packaging changes, follow the [README build instructions](README.md#build-on-linux)
and describe the checks you ran, including any device checks.

Report security issues through the process in [SECURITY.md](SECURITY.md).
