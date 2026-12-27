# Ancestry and commit ranges

## Finding merge bases

Use `git.MergeBases(left, right)` for two snapshots or `git.OpenRepository.merge_bases(dir, left_id, right_id)` for two local IDs. The local reader uses the same [directory rights and indexed read limits](git-guide-trees.md#reading-one-local-snapshot) as `OpenRepository.diff`. It skips ref discovery and peels annotated tags.

The result is an immutable array of commit IDs or a `GitError`. A commit counts as its own ancestor. A common ancestor is best if no other common ancestor descends from it. The result contains each best ancestor once in unspecified order. Unrelated histories give an empty array. After a criss-cross merge, several bases can qualify. To compare a branch against its common history, pass a base ID and the branch commit ID to `OpenRepository.diff`. If several bases qualify, decide how to handle them before computing the comparison.

The reader compares commit IDs after peeling tags. Equal commit IDs give one ID without a parent walk. For different commit IDs, supply the complete history on each side. The reader follows stored parent links and ignores shallow markers, grafts and replacement refs. A missing commit gives `MissingObject`, even above a common ancestor. A snapshot from `OpenRepository.snapshot` can lack parent commits. Use the indexed merge-base operation for local history. Each side can visit up to 100,000 commits and follow up to 500,000 parent links. Repeated links count toward this limit. Exceeding a limit gives `InvalidData`.

On Unix, run `build/release/update merge-bases "$LEFT_ID" "$RIGHT_ID" .git` with full lowercase IDs. Reject arguments starting with `-pony` or `--pony` before launch. The example prints one ID per line. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly when you need the complete set.

## Counting commits ahead and behind

Use `git.CompareHistory(local, upstream)` for two snapshots. For two local IDs, use `git.OpenRepository.compare_history(dir, local_id, upstream_id)`. Both return a `HistoryComparison` or a `GitError`. The [merge-base rules](#finding-merge-bases) apply to history, tags and read limits.

The `ahead` field counts commits reachable only from the first commit. The `behind` field counts commits reachable only from the second. Each side includes its starting commit. Each commit counts at most once, even when several paths lead to it. The `bases` field contains all best common ancestors. For example, if each branch has one new commit since a shared base, the result has one commit ahead and one behind.

On Unix, run `build/release/update ahead-behind "$LOCAL_ID" "$UPSTREAM_ID" .git` with full lowercase IDs. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and exactly two decimal counts separated by one space and followed by a newline. The first count is ahead. The second is behind.

## Listing reachable commits

To list the full history of a branch, call `git.OpenRepository.reachable_commits(dir, "HEAD")` or `repo.reachable_commits("refs/heads/main")`. Supply an exact ref name or an `ObjectId`. The reader follows up to 32 tag object headers. It ignores the declared target type. A tree or blob target gives `Unsupported`. A missing name gives `MissingRef`.

For a snapshot with complete history, call `snapshot.reachable_commits()`. A snapshot from `OpenRepository.snapshot` can omit parents. For local history, call `OpenRepository.reachable_commits`.

Each call returns an immutable array of commit IDs or a `GitError`. The starting commit comes first. The walk follows all stored parents through merges. Each ID occurs once. Children precede their parents. Independent commits can appear in any order. The [merge-base limits](#finding-merge-bases) apply. A missing parent gives `MissingObject` even at a shallow boundary. The walk checks the tree ID and consecutive parent headers. It does not need tree contents or valid author fields.

On Unix, run `build/release/update reachable HEAD .git` or `build/release/update reachable-pin "$ID" .git`. For a [saved pack](git-guide-objects.md#reading-several-objects-from-a-saved-pack), run `"$UPDATE" pack-reachable "$ID"` in the private directory. Use a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. The example prints one ID per line. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly for a complete list.

## Listing commits in a range

To list the commits since a release, use the release as the base and the new revision as the tip. Call `git.CommitRange(base, tip)` with two snapshots or `git.OpenRepository.commit_range(dir, base_id, tip_id)` with two local IDs. The result is an immutable array of commit IDs or a `GitError`.

The range `base..tip` includes each commit reachable from the tip unless it is also reachable from the base. The walk follows all parents through merges. Each ID occurs once. Children precede their parents. The order between independent commits can vary. Unrelated histories give the full tip history.

The [merge-base rules](#finding-merge-bases) apply to stored links, tags and read limits. Equal commit IDs give an empty range without a parent walk. Otherwise supply the complete base history. The tip walk stops at any commit in that history. The tip store can omit those shared commits. A missing required commit gives `MissingObject`.

On Unix, run `build/release/update commit-range "$BASE_ID" "$TIP_ID" .git` with full lowercase IDs. Reject arguments starting with `-pony` or `--pony` before launch. The example prints one ID per line. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly when you need the complete list.

## Checking local history

Use `OpenRepository.includes(dir, "HEAD", proposal)` to check a saved commit ID against a local tip. Pass a commit `ObjectId` for `proposal`. The search follows every parent until it finds the commit or exhausts the available history. It checks the matching commit itself. A parent ID alone does not establish a match. The search can succeed without the trees. It returns `false` only after a complete search. If the search finishes without a match and any parent is missing, it returns `MissingObject`. Other read errors stop the search.

Use `OpenRepository.additions(dir, "HEAD", ".release-notes")` to list [new paths](git-guide-https.md#finding-paths-added-by-a-commit) relative to the first parent. Omit the last argument for the whole tree. The comparison checks both root trees and reads the directory listings it needs. It can skip unchanged subtrees. It needs no file contents. A missing first parent or required tree gives `MissingObject`.

Both methods use the same trusted local directory, permissions and target selection as [one file](git-guide-files.md#reading-one-local-file). The [pack limits](git-guide-trees.md#reading-one-local-snapshot) apply across each operation, including delta bases. The [listing and path limits](git-guide-limits.md#limits) also apply to additions. The reader follows the parent IDs stored in commits. It ignores replace refs, grafts and the shallow boundary file. In a shallow repository it can reach older commits if their objects are present. To check a [pending push](git-guide-retries.md#checking-a-saved-commit-id), fetch updates separately and use the ref that the fetch updates. Your local HEAD can still point to an older commit.

```sh
build/release/update includes refs/remotes/origin/main .git "$PROPOSAL"
build/release/update added HEAD .git dir=.release-notes
```

For a pinned tip use `includes-pin` or `added-pin` and replace the ref name with the full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Check for exit 0. The ancestry commands print `included` or `absent`. A pending push can still complete after a negative result. Never repeat an append on that evidence alone. On Unix the additions commands write each repository-relative path followed by a zero byte. Keep raw paths out of CI logs. Keep the `dir=` prefix. Use `dir=` alone for the whole tree. A failed write can truncate output even at exit 0. Use the library directly when you need a complete list.
