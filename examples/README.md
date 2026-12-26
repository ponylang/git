# Examples

See the [library README](../README.md) for the HTTPS build commands and use `make build-examples` for `update`. Run `fetch` and `update` in a private directory on Unix for binary output. Both examples write bundles to `saved/repo.bundle` and fail to save if `saved` already exists.

## [fetch](fetch/)

Reads one file over HTTPS at depth one with `Server.fetch` for a ref or `Server.fetch_commit` for `--commit HEX`. With `--bundle` in place of the ref and path, the example saves a Git version 2 bundle with `Server.fetch_bundle`. With `--refresh`, it checks a trusted `repo.bundle` and prints `unchanged` or the new file path. Start here if you're new to the library.

## [update](update/)

Reads local repositories with `OpenRepository` and prepares requests for [pins](../README.md#fetching-an-exact-commit), [bundle refresh](../README.md#refreshing-a-saved-bundle) and [offline use](../README.md#saving-a-dependency-for-offline-use). For [site publication](../README.md#publishing-a-generated-site), reject arguments that start with `--pony` before launch and give `create`, `replace` or `shallow-replace` a full branch name followed by repository paths paired with local filenames. Both replacement commands exit with status 2 for an unchanged site. Use [`atomic`](../README.md#publishing-a-version-tag) to prepare a version tag and trigger deletion together and `check-atomic` to check the reply.

## [retry](retry/)

Appends one entry and pushes the commit over HTTPS to a [test repository](../README.md#concurrent-edits-to-one-file). After a rejection it reads the file again and recomputes the change with `Snapshot.edit`. After a lost reply it checks the proposed commit with `Snapshot.includes` and stops.
