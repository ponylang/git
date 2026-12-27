"""
Read SHA-1 Git repositories and prepare updates in pure Pony.

## Open a repository

* For a [local repository](git-guide-local.md), give `OpenRepository` a
  stable, trusted Git directory. Use `OpenRepository.refs` if you only need
  names and IDs.
* For a [saved pack](git-guide-offline.md), use `ReadPack` with a commit ID.
  Use `ReadBundle` if you saved the refs with the pack.
* For a remote repository, start with [git/https](git-https--index.md).
  To use your own HTTP client, start with
  [Discover.upload](git-guide-publishing.md#using-another-http-client).

## Read a revision

Use `Repository.snapshot` for a branch or tag and `Repository.at_id` for
a pinned commit. A [snapshot](git-guide-trees.md) lets you
[read files](git-guide-files.md) at that revision. Use a repository to
[inspect objects](git-guide-objects.md) or compare revisions.

* [Read commits and tags](git-guide-commits.md)
* [Trace changes to a file](git-guide-history.md)
* [Find merge bases and list commit ranges](git-guide-ancestry.md)
* [Compare trees and detect renames](git-guide-changes.md)
* [Compare lines and apply patches](git-guide-lines.md)

## Prepare changes

Preparing an update leaves the working tree and staging index unchanged.
You can [build an index](git-guide-indexing.md),
[combine independent changes](git-guide-merging.md) or
[prepare a branch update](git-guide-branches.md).
For a push, check the server's reply before you report success.
See [retries and concurrent edits](git-guide-retries.md) for a lost reply.

Read the [limits](git-guide-limits.md) before you choose a repository
or set response sizes for a transport.
"""
