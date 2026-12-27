# Examples

See the [library README](../README.md) for the HTTPS build commands and use `make build-examples` for `update`. Run `fetch` and `update` in a private directory on Unix for binary output. Both examples write bundles to `saved/repo.bundle` and fail to save if `saved` already exists.

## [fetch](fetch/)

Reads one file over HTTPS at depth one with `Server.fetch` for a ref or `Server.fetch_commit` for `--commit HEX`. Use [`--pack`](../README.md#saving-one-pinned-snapshot) with `ref=NAME` or `id=HEX` or [`--select`](../README.md#choosing-a-tag-from-one-listing) with tags in preference order to save `saved/objects.pack`, then use [`--refresh-pack`](../README.md#refreshing-one-saved-pack) to check one ref against it. Use [`--includes`](../README.md#checking-a-saved-commit-id) for ancestry, `--bundle` to save refs and history, `--refresh` or [`--refresh-private`](../README.md#reusing-objects-in-a-private-cache) to check the cache, or [`--added`](../README.md#fetching-several-commits) to list added paths for several commits with `Server.fetch_commits`. Start here if you're new to the library.

## [update](update/)

Uses `OpenRepository` to read [commit metadata](../README.md#inspecting-a-commit), [local history](../README.md#checking-local-history), [refs](../README.md#local-repositories), [files](../README.md#reading-one-local-file) and [trees](../README.md#reading-one-local-snapshot) or [export one directory](../README.md#exporting-one-local-directory). Prepare requests for [pins](../README.md#fetching-an-exact-commit) and [bundle refresh](../README.md#refreshing-a-saved-bundle), read a [saved pack](../README.md#saving-one-pinned-snapshot) with `ReadPack` or export a directory with [`bundle-export-dir`](../README.md#exporting-one-directory). For [site publication](../README.md#publishing-a-generated-site), reject arguments that start with `-pony` or `--pony` before launch and handle exit 2 for an unchanged site. Use [`rotate`](../README.md#archiving-release-notes) to archive release notes, [`atomic`](../README.md#publishing-a-version-tag) to prepare a version tag and trigger deletion together, and [`delete-if` or `atomic-if`](../README.md#checking-the-tag-from-a-ci-event) to check the direct tag ID from a CI event before proposing a deletion.

## [retry](retry/)

Appends one entry and pushes the commit over HTTPS to a [test repository](../README.md#concurrent-edits-to-one-file). With [`--push-notes`](../README.md#collecting-release-notes) it appends selected notes and deletes their files in one commit, and with [`--push-remove-notes`](../README.md#removing-unneeded-release-notes) it removes selected files only if they still match the event commit. With [`--push-rotate`](../README.md#checking-the-announced-draft) it checks the announced draft before each attempt to archive and clear it. After a lost reply it checks the proposed commit with `Snapshot.includes` and stops.
