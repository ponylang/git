# Tree changes and renames

## Comparing two commits

Use `git.DiffTrees(base, tip)` to compare two snapshots. They can come from different repositories. To compare two object IDs in one stable Git directory, use `git.OpenRepository.diff(dir, base_id, tip_id)`. Both IDs can name commits or annotated tags that lead to commits. Use `OpenRepository.refs` to look up IDs by name.

Use `repo.diff(base_id, tip_id)` for two commits in one `Repository`. Authorize access to the whole store. The reader follows up to 32 tags per side using only their `object` headers. It reads the `tree` header of each commit. A raw tree ID gives `Unsupported`. If both commits name the same tree, the result is empty even when the tree is missing. Two all-zero tree IDs also give an empty result. Different roots can have the same leaves. For example, adding an empty directory changes the root ID and produces no changed paths.

All three calls return an immutable array of `TreeChange` or a `GitError`. Each change gives a repository-relative path and the entries before and after the change. For an addition, `before` is `None`. For a deletion, `after` is `None`. When both entries exist, compare their modes and IDs to see what changed. The comparison does not detect renames. Moving a file to a previously absent path gives a deletion and an addition. Replacing a file with a directory deletes the file and adds each leaf under the directory. Links and submodules count as leaves.

Changes come in path byte order. The comparison skips equal trees. It needs no file contents. A missing tree on a changed path gives `MissingObject`. The [indexed reader](git-guide-trees.md#reading-one-local-snapshot) uses the same rights and shares one read budget across both commits and any required delta bases.

Each side can visit up to 100,000 entries and 128 MiB of tree data. Each visit counts, even when several paths share one tree. Constructed paths, including directory prefixes, can total up to 16 MiB across both sides. Each path can have up to 64 components and 4096 bytes. Exceeding a limit gives `InvalidData`.

On Unix, run `build/release/update diff-pins "$BASE_ID" "$TIP_ID" .git` for a local repository. For a saved pack, set `UPDATE` to the absolute path of the executable. Put `objects.pack` in a fresh private directory. From that directory, run `"$UPDATE" pack-diff "$BASE_ID" "$TIP_ID" >changes.bin`. Before launch, check that each ID has 40 lowercase hexadecimal digits and is nonzero. Reject arguments starting with `-pony` or `--pony`. The example writes three NUL-terminated fields per change. The first two give the old and new entries. Each contains the mode, a space and the ID, or an empty field for an absent entry. The third contains the raw path. Keep these bytes out of CI logs. Check the exit status and verify the output. A failed write can truncate the output even at exit 0. Use the library when you need every change.

## Identifying exact renames

Pass one complete [tree comparison](#comparing-two-commits) or [staged comparison](git-guide-indexing.md#comparing-staged-changes) to `git.ExactRenames(changes)`. Do this before you filter by path. If two deleted files have the same contents, filtering one out can make the remaining file look like the only possible source. `ExactRenames` cannot verify the origin or completeness of a list.

The result is an immutable `Array[(git.TreeChange | git.ExactRename)] val` or `InvalidRequest`. Each `ExactRename` holds two original changes. Read the old path from `deletion.path` and the new path from `addition.path`. The pair takes the position of the addition. The deletion no longer appears separately. All other changes stay in order. The input stays unchanged.

By default, a match requires exactly one deletion and one addition with the same nonzero object ID and file type. A regular file can gain or lose the executable bit. Links match links and submodules match submodules. A change at a single path stays intact even when the file type changes. No file contents are necessary.

Use `git.ExactRenames.prefer_basename(changes)` if you want to pair ambiguous matches. For each addition in path byte order, the method considers the first 100 unused deletions with the same nonzero object ID and file type in path byte order. It selects the first whose final path component matches byte for byte. If none has that name, it selects the first candidate.

For example, delete `a/x` and `b/y` and add `c/z` and `d/x`, all with the same ID and type. The first addition, `c/z`, takes `a/x`. This leaves `b/y` for `d/x`. Reverse the comparison and `a/x` takes `d/x` because their names match. To trace a new path to its source, find the pair by `addition.path` in the original comparison and read `deletion.path`.

A pair indicates a possible file move within the compared roots. It does not establish that a whole directory moved. Both methods leave edited moves unpaired. Git can use similarity to find these moves with `git diff -M`. Account for that difference when a CI rule makes exceptions for renamed files.

Supply up to 200,000 changes in strictly increasing path byte order with at most 32 MiB of paths. Duplicate paths, out-of-order paths and excess input give `InvalidRequest`.

On Unix, run `build/release/update exact-renames "$BASE_ID" "$TIP_ID" .git >changes` with the same inputs as `diff-pins`. Substitute `match-renames` for `exact-renames` to use the basename preference. Both commands report pairs as `R100`. The output of `match-renames` does not distinguish ambiguous pairs from unique pairs. Use a new private file and check the exit status. A failed write can truncate the listing even at exit 0. Use the library when you need every change. Each field ends with a NUL byte. A rename has three fields in order, `R100`, old path and new path. Other records contain a status and one path. The status is `A` for addition, `D` for deletion, `M` for modification or `T` for type change. Paths can contain control bytes. Keep the file out of logs.

## Scoring file similarity

Use `git.BlobSimilarity(before, after)` to rank possible moves after an edit. For a deletion and an addition, read the deleted file from the old snapshot and the added file from the new snapshot. Supply the raw bytes of both files. Handle a missing file or a read error separately. An empty string represents an empty file.

```pony
match \exhaustive\ git.BlobSimilarity(before, after)
| let score: git.SimilarityScore => env.out.print(score.percent().string())
| git.InvalidData => env.err.print("Each file must fit in 16 MiB.")
end
```

The result gives `points` from 0 through 60,000. Use points for ranking. The `percent()` method rounds down to a whole percentage. Equal files score 60,000 points. Different files can also score 60,000. For example, reordering complete LF-terminated lines can preserve the score. Compare bytes for equality. Use [exact renames](#identifying-exact-renames) to pair changes by object ID and type.

For different bodies, the estimate follows [Git 2.56.1 span counting](https://github.com/git/git/blob/v2.56.1/diffcore-delta.c) with default file classification. A span ends at LF, 64 counted bytes or the end of the file. The scorer classifies each file separately. If the first 8,000 bytes contain no NUL, the scorer skips CR immediately before LF. The scorer ignores attributes. Each span contributes its counted length to a bucket. Different spans can share a bucket. The score uses the smaller total in each bucket and divides the sum by the larger original file size.

Each file can contain up to 16 MiB. Larger inputs give `InvalidData`. Each comparison of different nonempty files allocates about 512 KiB for counters. Limit the number of comparisons in one actor behavior.

On Unix, put two stable regular files named `before` and `after` in a private directory. Set `UPDATE` to the absolute path of the update example and run `"$UPDATE" similarity`. Check the exit status and read the whole percentage as a decimal number.

## Detecting edited renames

Use `repo.detect_renames(changes)` in memory or `git.OpenRepository.detect_renames(dir, changes)` for a local Git directory. Pass a complete commit, tree or staged comparison before filtering. `detect_renames` cannot verify that all changes came from that comparison or that you included every change. Keep the directory stable across both calls. Use the same file rights as for `git.OpenRepository.diff`. Detection has a separate indexed read budget.

The result is an immutable `Array[git.RenameChange] val` or a `git.GitError`. Each row is a `git.TreeChange`, a `git.ExactRename` or a `git.EditedRename`. Both kinds of pairs hold the original `deletion` and `addition`. An edited pair also has a `score`. Its IDs differ even when `score.percent()` returns 100. Each pair takes the place of the addition. The paired deletion disappears. All other changes stay in order.

Detection starts with [exact moves](#identifying-exact-renames) using `prefer_basename`. It compares the remaining regular file additions and deletions with nonzero IDs. A mode change between regular and executable is allowed. Changes at one path stay intact.

The selection follows the default thresholds in [Git 2.56.1 rename detection](https://github.com/git/git/blob/v2.56.1/diffcore-rename.c).

1. Reserve pairs that share a basename unique on each side and score at least 45,000 [similarity points](#scoring-file-similarity) (75%).
2. For each remaining addition, consider the remaining sources in path byte order. Keep up to four candidates. Prefer higher points, then equal basenames. A better candidate replaces the first of the weakest entries.
3. Take pairs in descending score order down to 30,000 points (50%). Break ties by matching basename, then addition order, then position in the four entries. Skip a pair if either path already has a match.

A pair suggests a file move. It cannot establish that a directory moved. Results can differ from `git diff -M`, especially with attributes, type changes, path filters or different rename limits.

The [exact rename limits](#identifying-exact-renames) apply. Multiply the remaining regular additions by the remaining regular deletions. A product above 4,096 gives `InvalidRequest`. A zero product needs no blob or directory access. Otherwise detection reads every candidate blob. A missing blob gives `MissingObject`. A different object kind or any of these excesses gives `InvalidData`.

- More than 16 MiB in one body.
- More than 32 MiB in distinct bodies counted by ID.
- More than 64 MiB of scoring work. Count both body sizes for every pair, including repeated IDs. If the smaller size is less than half the larger, count no bytes for that pair. It still enters ranking with zero points.

Detection returns a read error without partial results. On Unix, use the [exact rename example](#identifying-exact-renames) with `detect-renames`. The status ranges from `R050` through `R100`. The output cannot distinguish an exact match from an edited pair at 100%. A failed write can truncate it even at exit 0. Use the library API when a CI decision requires complete results.

## Comparing two directories by tree ID

Use `repo.diff_trees(base, tip)` to compare two directories without opening commits. Pass two tree IDs from the same store. For example, compare the `Entry.id` values of two directories with mode `40000`. To list additions in a new directory, use `repo.diff_trees(None, tip)`. For deletions, pass `None` as the tip. Authorize access to the whole store.

Use `git.OpenRepository.diff_trees(dir, base, tip)` for indexed reads. The same [directory rights and indexed read limits](git-guide-trees.md#reading-one-local-snapshot) apply. This call opens the store and checks pack indexes even when both sides are `None`.

Both methods use the same [change format, order and traversal limits](#comparing-two-commits) as `DiffTrees`. Paths start at the compared directories. If the base and tip represent `src`, a change to `src/a` has path `a`. To read a changed file in memory, pass the ID from its `before` or `after` entry to `repo.read_object`. Check for `BlobKind` before using the body. A pack can omit the blobs.

The reader checks each supplied root, base first. An absent tree gives `MissingObject`. A commit, blob or tag gives `Unsupported`, even for a tag that points to a tree. A malformed tree or a directory entry (mode `40000`) that points to a non-tree object gives `InvalidData` when visited. Equal root IDs require one valid root. Equal subtrees can be absent. An empty result means the leaves match. Adding an empty directory can change the root ID without changing any leaves.

Only `None` selects an empty side. Even Git's empty tree ID needs a stored tree. The reader also looks up an all-zero ID from a parsed entry. Include the result of `WriteTree` in the store before comparing it. Computing `staged_tree_id` leaves the store unchanged. Use [staged_tree](git-guide-indexing.md#building-the-staged-trees) to get the objects in memory. Use [diff_staged](git-guide-indexing.md#comparing-staged-changes) if the staged tree has no stored object.

On Unix, run `build/release/update diff-trees "$BASE" "$TIP" .git >changes.bin` for a local repository. For a saved pack, set `UPDATE` to the absolute path of the executable. Put `objects.pack` in a fresh private directory and run `"$UPDATE" pack-diff-trees empty "$TIP" >changes.bin` there. Before launch, check that each operand is `empty` or a nonzero ID of 40 lowercase hexadecimal digits. Follow the [binary output precautions](#comparing-two-commits).
