# Examples

See the [library README](../README.md) for the HTTPS build commands and use `make build-examples` for `update`. Run `fetch` and `update` in a private directory on Unix for binary output. Both examples write bundles to `saved/repo.bundle` and fail to save if `saved` already exists.

## [fetch](fetch/)

Reads one file over HTTPS at depth one with `Server.fetch` for a ref or `Server.fetch_commit` for `--commit HEX`. Use `--bundle` to save a Git version 2 bundle with `Server.fetch_bundle` or check a trusted `repo.bundle` with `--refresh` or [`--refresh-private`](../README.md#reusing-objects-in-a-private-cache). Use [`--added`](../README.md#fetching-several-commits) to list added paths for several commits with `Server.fetch_commits`. Start here if you're new to the library.

## [update](update/)

Reads a local repository with `OpenRepository`, [one tree](../README.md#reading-one-local-snapshot) with `OpenRepository.snapshot` or `OpenRepository.at_id`, or just the refs with `OpenRepository.refs` in [`local-id`](../README.md#local-repositories). Prepare requests for [pins](../README.md#fetching-an-exact-commit) and [bundle refresh](../README.md#refreshing-a-saved-bundle) or use [`bundle-export-dir`](../README.md#exporting-one-directory) to export one directory at a pinned commit. For [site publication](../README.md#publishing-a-generated-site), reject arguments that start with `--pony` before launch and handle exit 2 for an unchanged site. Use [`rotate`](../README.md#archiving-release-notes) to archive release notes with `Snapshot.edit`, or [`atomic`](../README.md#publishing-a-version-tag) to prepare a version tag and trigger deletion together.

## [retry](retry/)

Appends one entry and pushes the commit over HTTPS to a [test repository](../README.md#concurrent-edits-to-one-file). With [`--push-notes`](../README.md#collecting-release-notes) it appends selected notes and deletes their files in one commit. After a rejection it reads all inputs again and recomputes the change with `Snapshot.edit`. After a lost reply it checks the proposed commit with `Snapshot.includes` and stops.
