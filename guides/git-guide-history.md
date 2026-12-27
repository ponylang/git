# Commit history

## Selecting an ancestor

Use `git.OpenRepository.resolve_ancestor(dir, "HEAD", "^2~1")` to select the first parent of a merge's second parent. Pass HEAD, a full ref name or an `ObjectId` as the target. The reader follows annotated tags at the start. Use the [directory rights and indexed read limits](git-guide-trees.md#reading-one-local-snapshot). The walk shares one read budget and skips the whole-pack checksum.

Use `snapshot.resolve_ancestor("^2~1")` to start at the snapshot commit. To start at another commit in the same store, pass its ID as the second argument. An explicit tag ID here gives `Unsupported`. Indexed snapshots from `OpenRepository.snapshot` and `at_id` omit parent history. Use `OpenRepository.resolve_ancestor` for local history.

Supply a nonempty suffix separately from the target. Use `^N` to select parent N in commit order, starting at 1. Use `~N` to take N first-parent steps. Both operators default to 1. Zero keeps the current commit. You can chain operators and use leading zeros. Allow 4,096 bytes, decimal numbers up to 100,000 and at most 1,000 steps in total. An invalid suffix gives `InvalidRequest`.

Both methods return an `ObjectId`, `None` or a `GitError`. A parent number beyond the parent list gives `None`. A recorded parent whose object is absent gives `MissingObject` if you select it. The reader [inspects each commit](git-guide-commits.md#inspecting-a-commit), including the final one. It follows stored parents even at a shallow boundary. More than 500,000 parent IDs across visited commits gives `InvalidData`.

On Unix, run `build/release/update ancestor HEAD .git 'suffix=^2~1'` or `build/release/update ancestor-pin "$ID" .git 'suffix=~3'` with a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Check the exit status. Expect one commit ID and a newline, or a single newline for `None`.

## Following the first parent

Use `snapshot.first_parent_log(limit)` to read the snapshot's commit and follow the first parent of each commit. A merge contributes one record with all its parent IDs. The walk skips the histories of the other parents. Commit dates do not affect the order.

On Unix, call `git.OpenRepository.first_parent_log(dir, target, limit)` to share the pack indexes across a page. Use a stable Git directory with the same [rights and indexed read limits](git-guide-trees.md#reading-one-local-snapshot) as for other indexed reads. The walk follows stored parent links and ignores shallow markers, grafts and replacement refs. A full ref name or `HEAD` can lead through annotated tags. An explicit `ObjectId` must name a commit in both APIs. A tag ID gives `Unsupported`. To start from a tag ID, use `git.OpenRepository.info(dir, id)` and pass the resulting commit ID.

Both methods return an immutable array of `CommitInfo` or a `GitError`. Choose a limit from 1 to 1,000. Other limits give `InvalidRequest`. A page with more than 500,000 parent IDs gives `InvalidData`. Each page stops at the root or the limit. If a required commit is absent, the entire call returns `MissingObject`. A page that ends before the absent commit can still succeed.

To continue, check the last record's parents. An empty array means you reached the root. Otherwise, pass the first parent ID to `snapshot.first_parent_log(limit, id)` or use it as the local target. Keep that ID instead of reading a branch name again. The branch can move between calls.

The [update example](https://github.com/ponylang/git/tree/main/examples/update/) accepts `first-parent HEAD .git 10` or `first-parent-pin ID .git 10`. It prints one commit ID per line. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and one to ten complete lines for these commands. Each line must contain 40 lowercase hexadecimal digits and a newline. A failed write can truncate the output on a line boundary even at exit 0. Use the library when you need the complete page or the parent IDs for the next page.

## Finding the nearest tags

To find the nearest tagged commit, call `repo.nearest_first_parent_tags("HEAD")` or `git.OpenRepository.nearest_first_parent_tags(dir, "HEAD")`. The walk checks the starting commit and follows first parents until a tag matches. It ignores dates and tags on merged branches outside that line. By default, any tag on that line ends the search.

If you publish tags such as `v1` and use `release-1` to trigger a job, call `repo.nearest_first_parent_tags("HEAD" where tag_prefix = "v")`. The walk skips the trigger. Both methods match the literal bytes of `tag_prefix` immediately after `refs/tags/` in the ref name. The name inside an annotation can differ. Matching is case sensitive. An empty prefix selects all tags. A prefix can include a slash or end in a dot. The search treats `*` literally. It does not remove `refs/tags/` from your prefix.

- A `TaggedCommit` gives the commit ID in `commit` and the number of first-parent links in `distance`. An exact match has distance zero. The `names` array contains all matching full tag ref names in byte order. Choose between aliases in your application. Treat names as untrusted bytes.
- `None` means no selected tag leads to a commit on the first-parent line. Check that the repository has the tags you expect. A saved pack alone has no refs. A symbolic ref with no target name in the local repository contributes no match.
- A `GitError` means the search failed. A missing ref name gives `MissingRef`. A missing object that the search needs gives `MissingObject`.

Use the same targets, directory and rights as for [first-parent history](#following-the-first-parent). A pinned ID must name a commit. A tag ID gives `Unsupported`. A pin fixes the start only. Each local call reads the refs again. A `Repository` keeps the names it had when you opened it.

The search checks the starting commit and all matching resolved tag refs, even for an exact match. The prefix does not restrict the starting name. Local calls still read the complete ref table. A partial pack can omit objects that only excluded tags need. The search applies the [annotation checks](git-guide-commits.md#following-annotated-tags) to every tag it follows, including a named start. A malformed annotation or wrong declared kind gives `InvalidData`. The search ignores tags that lead to blobs or trees after checking the target kinds. All local reads share one indexed budget. Any selected tag can cause an error or exhaust the budget.

Only visited commits need valid commit bodies. If no selected tag leads to a commit, the search stops at the start. Otherwise it stops at a match or the root. Allow 100,000 commits and 500,000 parent links. Count all parents of each visited commit, including the match. Exceeding either limit gives `InvalidData`.

Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `nearest-tags HEAD .git` or `nearest-tags-pin ID .git`. Append `prefix=v` to either command to select tags that start with `v`. Reject arguments starting with `-pony` or `--pony` before launch. On Unix, capture output as bytes. Keep untrusted names out of logs. A match prints the commit ID, a space and the distance on the first line. Each name follows on a separate line. No match gives empty output. Require exit 0. A failed write can truncate output even at exit 0. Use the library when you need a complete result.

## Finding changes to one path

To find changes to a manifest on a release branch, call `snapshot.path_history("bundle.json", 100)` or `git.OpenRepository.path_history(dir, "refs/heads/release", "bundle.json", 100)`. For local history, use `OpenRepository.path_history` directly. The snapshots from `OpenRepository.snapshot` and `at_id` omit parents. Both `path_history` methods use the [first-parent walk](#following-the-first-parent) and its rules for targets. The result is a `PathHistory` or a `GitError`.

For a repository in memory, call `repo.path_history(target, "bundle.json", 100)`. A ref name can lead through annotated tags. An `ObjectId` must name a commit. Include the commits and the trees along the path. You can omit blobs. The pack reader decodes all objects in the pack before the walk. Grant access to the repository only to callers who can read every object in it.

The limit counts commits examined. Choose 1 to 1,000. Read `page.changes` for the matching commit IDs in traversal order. If `page.next_commit` is an `ObjectId`, use it as the third argument to `snapshot.path_history` or as the target for the next repository call. Continue even when `changes` is empty. Stop at `None`.

A commit appears in `changes` if the mode or object ID at the literal path differs from its first parent. A root adds every path it contains. A missing component or a file above the path means absence. A directory change counts even if only a descendant changed. The walk includes links and submodules. It does not follow renames, expand wildcards or read file contents. Supply up to 64 nonempty components separated by `/`, at most 4,096 bytes in total. Exclude NUL, `.`, `..` and any case variant of `.git`. An invalid path or limit gives `InvalidRequest`.

The walk reads one extra parent when available to compare the last commit. The 500,000 parent ID limit includes this extra commit. A page allows 128 MiB of tree bodies and 1,000,000 entries across all trees, including repeated visits. A single tree can use all 1,000,000 entries. Local indexed reads also share a 128 MiB decoding limit across commits, trees, delta instructions and results, including delta bases. Excess gives `InvalidData`. A missing commit or required tree gives `MissingObject` for the whole page.

Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `path-history HEAD .git 100 bundle.json` or `path-history-pin ID .git 100 bundle.json`. For a saved pack, set `UPDATE` to the absolute path of the executable. Run `"$UPDATE" pack-path-history "$COMMIT_ID" 100 bundle.json` in a private directory with `objects.pack`. Check that the commit ID has 40 lowercase hexadecimal digits. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0. Each matching ID occupies one line. A final `next=ID` line gives the continuation when available. A failed write can truncate the output even at exit 0. Use the library when you need a complete page.

## Tracing line origins

To find the commit that introduced each line of a manifest, call `git.OpenRepository.line_origins(dir, "HEAD", "bundle.json", 100)`. In memory, use `repo.line_origins(target, "bundle.json", 100)` or `snapshot.line_origins("bundle.json", 100)`. Use the [path history](#finding-changes-to-one-path) rules for paths and targets. Include the history and the file contents. Local snapshots can lack parents.

The result is a `LineOrigins` or a `GitError`. Read the file at `page.tip` even if the ref moves. Check that read separately. The file reader permits 100,000 tree entries along the path. On a larger tree the file read can return `InvalidData` even when the line origin search succeeds. Each entry in `page.lines` corresponds to one line of that file in order. An `ObjectId` identifies the commit. A `None` entry needs more history. While `page.next` contains an `OriginCursor`, call `git.OpenRepository.resume_line_origins(dir, cursor, 100)` or `resume_line_origins(cursor, 100)` on the repository or snapshot. Use the same object history. Each page replaces the previous result.

Choose a limit of 1 to 1,000 first-parent steps per call. A page stops after comparing one pair of different blobs. Check `page.edges` for the number of steps taken, including changes to the executable bit alone. An empty file needs no steps. Give other actors time to run between pages.

The walk assigns inserted lines to the child commit. It ignores mode changes between regular and executable files. At a root, the remaining lines belong to the root. If the parent lacks a regular file at this path, the remaining lines belong to the child. Renames and copies start new histories at new paths. At a merge, lines from another branch can belong to the merge commit. Repeated or reordered lines can align differently from Git's blame output.

The tip must contain a regular file. An absent path gives `MissingPath`. A different file type gives `InvalidRequest`. A missing required object gives `MissingObject`. Each page has the tree and parent ID limits of path history. The local decoding limit includes blobs. The [line comparison limits](git-guide-lines.md#comparing-lines) apply to each comparison. The byte and line limits also apply to the tip. Exceeding a limit on data gives `InvalidData`.

Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `origins-pin ID .git 100 bundle.json`. Use a commit ID with 40 lowercase hexadecimal digits. Reject arguments starting with `-pony` or `--pony` before launch. The example spends up to 100 steps across pages. It prints one ID or `?` per line. Require exit 0. A failed write can truncate output even at exit 0. Use the library when you need every line.
