# Examples

See the [library README](../README.md) for the HTTPS build commands and use `make build-examples` for `update`. Run `fetch` and `update` in a private directory on Unix for binary output and reject arguments starting with `-pony` or `--pony` before launch. Both examples write bundles to `saved/repo.bundle` and fail to save if `saved` already exists.

## [fetch](fetch/)

Reads one file over HTTPS at depth one with `Server.fetch` for a ref or `Server.fetch_commit` for `--commit HEX`. Use [`--pack`](../README.md#saving-one-pinned-snapshot) with `ref=NAME` or `id=HEX` or [`--select`](../README.md#choosing-a-tag-from-one-listing) with tags in preference order to save `saved/objects.pack`, then use [`--refresh-pack`](../README.md#refreshing-one-saved-pack) to check one ref against it. Use [`--includes`](../README.md#checking-a-saved-commit-id) for ancestry, `--bundle` to save refs and history, `--refresh` or [`--refresh-private`](../README.md#reusing-objects-in-a-private-cache) to check the cache, or [`--added`](../README.md#fetching-several-commits) to list added paths for several commits with `Server.fetch_commits`. Start here if you're new to the library.

## [update](update/)

Reads [HEAD](../README.md#reading-head) and [local repositories](../README.md#local-repositories) with `OpenRepository`, matches [ID prefixes](../README.md#matching-an-object-id-prefix), lists [path history](../README.md#finding-changes-to-one-path) and exports [saved data](../README.md#exporting-one-directory). Builds an [index from a commit](../README.md#building-an-index-from-a-commit) with `OpenRepository.index_bytes`, computes the [staged tree ID](../README.md#computing-the-staged-tree-id) and compares [staged changes](../README.md#comparing-staged-changes) with `diff-staged`. Sets [file modes](../README.md#setting-the-executable-bit) with `Put.with_executable` and prepares [branch creation](../README.md#creating-a-branch-from-a-snapshot), [branch deletion](../README.md#deleting-a-temporary-branch) and [tag updates](../README.md#publishing-a-version-tag) for a [separate HTTP client](../README.md#using-another-http-client). During preparation, exit 2 means the IDs already match for [`Snapshot.fast_forward`](../README.md#advancing-a-branch) or `replace-tag-if`, or the tree is unchanged for `edit-mode`, `edit-new-branch` or `replace`.

## [retry](retry/)

Appends one entry and pushes the commit over HTTPS to a [test repository](../README.md#concurrent-edits-to-one-file). With [`--push-notes`](../README.md#collecting-release-notes) it appends selected notes and deletes their files in one commit, and with [`--push-remove-notes`](../README.md#removing-unneeded-release-notes) it removes selected files only if they still match the event commit. With [`--push-rotate`](../README.md#checking-the-announced-draft) it checks the announced draft before each attempt to archive and clear it. After a lost reply it checks the proposed commit with `Snapshot.includes` and stops.
