# Examples

See the [library README](../README.md) for the HTTPS build commands and use `make build-examples` for `update`. Run `fetch` and `update` in a private directory on Unix for binary output and reject arguments starting with `-pony` or `--pony` before launch. Both examples write bundles to `saved/repo.bundle` and fail to save if `saved` already exists.

## [fetch](fetch/)

Reads one file over HTTPS at depth one with `Server.fetch` for a ref or `Server.fetch_commit` for `--commit HEX`. Use [`--pack`](../README.md#saving-one-pinned-snapshot) with `ref=NAME` or `id=HEX` or [`--select`](../README.md#choosing-a-tag-from-one-listing) with [`default-branch`](../README.md#selecting-the-default-branch) or tags in preference order to save `saved/objects.pack`, then use [`--refresh-pack`](../README.md#refreshing-one-saved-pack) to check one ref against it. Use [`--includes`](../README.md#checking-a-saved-commit-id) for ancestry, `--bundle` to save refs and history, `--refresh` or [`--refresh-private`](../README.md#reusing-objects-in-a-private-cache) to check the cache, or [`--added`](../README.md#fetching-several-commits) to list added paths for several commits with `Server.fetch_commits`. Start here if you're new to the library.

## [update](update/)

Finds [the nearest tags](../README.md#finding-the-nearest-tags) with an optional literal prefix in a [local repository](../README.md#local-repositories) or a [saved pack](../README.md#supplying-names-for-stored-objects) with names from `Repository.with_refs`. Reads [trees](../README.md#reading-a-tree-by-id), [history](../README.md#finding-changes-to-one-path) and [staged changes](../README.md#comparing-staged-changes), and builds [trees](../README.md#building-trees-from-paths), [indexes](../README.md#building-an-index-from-paths) and [packs](../README.md#writing-a-pack-of-selected-objects). Writes [one snapshot](../README.md#packing-one-commit-and-its-tree) with `Snapshot.pack_bytes` and prepares branch and tag updates for a [separate HTTP client](../README.md#using-another-http-client). During preparation, exit 2 means the IDs already match for [`Snapshot.fast_forward`](../README.md#advancing-a-branch) or `replace-tag-if`, or the tree is unchanged for `edit-mode`, `edit-new-branch` or `replace`.

## [retry](retry/)

Pushes an [entry](../README.md#concurrent-edits-to-one-file) or a [guarded VERSION update](../README.md#updating-version) over HTTPS to a test repository. With [`--push-notes`](../README.md#collecting-release-notes) it appends selected notes and deletes their files in one commit, and with [`--push-remove-notes`](../README.md#removing-unneeded-release-notes) it removes selected files only if they still match the event commit. With [`--push-rotate`](../README.md#checking-the-announced-draft) it checks the announced draft before each attempt to archive and clear it. After a lost reply it checks the proposed commit with `Snapshot.includes` and stops.
