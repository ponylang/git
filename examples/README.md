# Examples

Each directory contains a Pony program that uses the Git library. Run `make build-examples` for `update` and [build the HTTPS examples](../guides/git-guide-https.md) for `fetch` and `retry`. For binary output, run the programs in a private directory on Unix. Reject arguments that start with `-pony` or `--pony` before launch.

## [fetch](fetch/)

Reads a file over [HTTPS](../guides/git-guide-https.md) with `Server.fetch` or `Server.fetch_commit`. It can also [save and refresh a pack or bundle](../guides/git-guide-offline.md) for offline use. Start here if you're new to the library.

## [update](update/)

Reads [local repositories](../guides/git-guide-local.md) and [saved packs](../guides/git-guide-objects.md) and compares revisions. It uses `MergeLeaves` to [pick independent changes](../guides/git-guide-merging.md#picking-independent-changes) and `MergeLines` to [merge file contents](../guides/git-guide-lines.md#merging-file-contents). Its `remove-symlink` command uses `Remove.symlink` to remove a link without changing its target. It also prepares [branch](../guides/git-guide-branches.md) and [tag](../guides/git-guide-publishing.md) updates for a separate HTTP client.

## [retry](retry/)

**This example pushes to a branch.** Use a test repository. It [retries edits](../guides/git-guide-retries.md) when another writer updates the branch. If it loses the reply, it checks the proposed commit with `Snapshot.includes` and stops.
