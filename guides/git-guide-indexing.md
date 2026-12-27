# Staging indexes

## Building an index from a commit

Call `snapshot.index_bytes()` to build a fresh version 2 SHA-1 staging index in memory. For a stable local repository, use `git.OpenRepository.index_bytes(dir, target)`. A `String` selects `HEAD` or a full ref name. For a pin, pass an `ObjectId` such as `snapshot.commit` or `git.ObjectId.from_hex(hex)?`. The reader follows annotated tags to a commit. A raw tree ID gives `Unsupported`. The [local snapshot rules](git-guide-trees.md#reading-one-local-snapshot) apply to directory rights and indexed reads.

Both methods return a binary `String` or a `GitError`. They leave the saved index and working tree alone. Each leaf contributes its raw path, mode and ID at stage zero. The index omits empty directories. It has no extensions. The writer sets the timestamps and other stat fields apart from the mode to zero. A missing tree gives `MissingObject`. Links and submodules remain leaves. The reader does not need leaf objects except as delta bases.

Allow 128 MiB of tree data and 100,000 entries across all tree visits. Each visit counts, including repeated trees. Allow 16 MiB of paths including directory prefixes. Each path can contain up to 4,096 bytes and 64 components. A zero leaf ID or a result larger than 16 MiB gives `InvalidData`.

On Unix, set `UPDATE` and `GIT_DIR` to absolute paths for the executable and Git directory. Run `"$UPDATE" build-index HEAD "$GIT_DIR" >new.index` in a fresh private directory outside the worktree. Use `build-index-pin "$ID"` in place of `build-index HEAD` for a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Keep raw paths out of logs. Check the exit status and validate the checksum. A failed write can truncate the output even at exit 0.

## Building an index from paths

Call `git.WriteIndex.from_paths(leaves)` to build a fresh version 2 SHA-1 index without a commit. Supply a complete array of [TreeLeaf values](git-guide-trees.md#building-trees-from-paths) in any order. The writer leaves the input unchanged. It returns a binary `String` or `InvalidRequest`. It does not read the working tree, saved index or objects.

For example, to change the mode of the first file in a nonempty listing of regular files, replace the entry in a copy.

```pony
let original = snapshot.leaves() as Array[git.TreeLeaf] val
let edited: Array[git.TreeLeaf] = original.clone()
let first = edited(0)?
edited(0)? = git.TreeLeaf(first.path, first.entry.id, "100755")?
let bytes = git.WriteIndex.from_paths(edited) as String
```

An empty array gives an empty index. Each entry has stage zero and zero stat fields except for its mode. The index has no extensions. The writer rejects duplicate paths, zero IDs and file and directory conflicts such as `a` and `a/b`.

Call `git.WriteIndex.from_paths_v4(leaves)` to build a version 4 index. Each entry stores the suffix after the longest common byte prefix with the previous path in sorted order. This can save space when many paths share long prefixes. Short paths can take more space.

Both writers allow 100,000 leaves, 16 MiB of full paths and 16 MiB for the entire index including any padding and the checksum. Neither writer builds directories. A valid index can describe more directories than [the staged tree builder](#building-the-staged-trees) accepts.

On Unix, prepare `tree.paths` as a stable regular file in a fresh private directory outside the worktree as for [make-trees](git-guide-trees.md#building-trees-from-paths). Check the producer’s exit status and verify the complete list of expected paths independently. Run `"$UPDATE" make-index >new.index` for version 2 or `"$UPDATE" make-index-v4 >new.index` for version 4. Check for exit 0 and verify the index checksum. A truncated input can give a valid index with missing paths. Even an empty input succeeds.

## Reading the staging index

Use `git.OpenRepository.index(dir)` to read the saved index in a trusted, stable Git directory. Grant `FileRead`, `FileStat` and `FileLookup`. This reads the file named `index` in that directory. It ignores configuration and `GIT_INDEX_FILE`. It does not open the working tree, refs or objects. A missing index gives an empty array.

For a complete staging index in memory, call `git.ReadIndex(bytes)`. For example, pass the bytes from [WriteIndex.from_paths](#building-an-index-from-paths). A valid empty index has at least 32 bytes. An empty byte string gives `InvalidData`. For input within the size limits, the reader checks the `DIRC` signature before it checks the checksum. An all-zero checksum gives `Unsupported`.

The result is an immutable array of `IndexEntry` values or a `GitError`. Each entry has a repository-relative byte path, octal mode, object ID and stage. Entries appear in byte order by path, then by stage. A normal entry has stage 0. During a conflict, stages 1, 2 and 3 represent the base, our side and their side. Some stages can be absent.

Check `intent_to_add` before treating an entry as staged content. The reader also exposes `assume_valid` and `skip_worktree`. These flags describe the saved index. They do not tell you whether a file has changed.

The reader accepts [Git index versions 2 through 4](https://git-scm.com/docs/gitformat-index) with SHA-1 checksums. It skips optional extensions. Split indexes, sparse directory entries, required extensions and omitted checksums give `Unsupported`. An empty path also gives `Unsupported` because a split index can omit paths. Other malformed records and checksum mismatches give `InvalidData`.

Allow at most 250,000 names in the Git directory and 100,000 entries in the index. Both the input and the combined expanded paths have a 16 MiB limit. Each path can contain up to 4,096 bytes and 64 components.

On Unix, run `build/release/update index .git >index.bin` in a private workspace. Reject arguments starting with `-pony` or `--pony` before launch. The example writes the same fields as `git ls-files --stage -z` and omits the flags. Each record contains the mode, ID and stage separated by spaces, then a tab, the raw path and a NUL byte. Keep these bytes out of CI logs. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly for a complete listing.

To inspect saved bytes on Unix, put a stable regular file named `saved.index` in a fresh private directory outside the worktree. Set `UPDATE` to the absolute path of the example. In that private directory, run `"$UPDATE" read-index >index.bin`. The output format and precautions for the `index` command apply. Neither command checks that the entries can form a tree.

## Computing the staged tree ID

Call `git.OpenRepository.staged_tree_id(dir)` to get the root tree ID for the staging index. Compare it with `CommitInfo.tree` to check whether the staged tree matches a commit. The result is an `ObjectId` or a `GitError`. The method reads only the index. It does not write trees or check whether the staged objects exist.

The [index rules](#reading-the-staging-index) apply. A missing index gives the empty tree ID. Conflicts give `Unsupported`. The calculation skips intent-to-add entries. It includes entries marked assume-valid or skip-worktree, symbolic links and submodules. A file and a directory at the same included path give `InvalidData`. The same error applies if the index describes more than 100,000 trees including the root. Count each directory even if two directories have identical contents.

Empty directories have no index entries. Git can preserve their IDs through the optional tree cache. This method ignores that cache. If a commit includes an empty directory, its tree ID can differ even when `diff_staged` reports no changes.

Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `staged-tree-id .git`. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and one 40-digit lowercase hexadecimal ID followed by a newline.

## Building the staged trees

Use `git.OpenRepository.staged_tree(dir)` when you need the actual trees for a commit, comparison or pack. The method reads the index once. It returns a `StagedTree` or a `GitError`. The [staged tree ID rules](#computing-the-staged-tree-id) apply. A missing index gives one empty tree. The method leaves the index and object store unchanged.

- `staged.root` is the root tree object. Pass `staged.root.id` to [CommitTree](git-guide-commits.md#building-a-commit).
- `staged.objects` contains the root and all nested trees. It contains one object per distinct tree ID in unspecified order. Two directories with identical contents share a tree. Both count toward the limit of 100,000 trees, which includes the root.

Call `git.WritePack(staged.objects)` to [build a pack](git-guide-objects.md#writing-a-pack-of-selected-objects) or `git.OpenRepository.from_objects(staged.objects)` to [assemble a repository](git-guide-objects.md#assembling-a-repository-in-memory). The trees include names, modes and IDs. They omit file contents and submodule commits. Share them only with callers who can read the staged names and IDs.

In the resulting repository, call [`repo.tree_leaves(staged.root.id)`](git-guide-trees.md#reading-a-tree-by-id) to list the staged leaves. Use the same `StagedTree` for `from_objects` and `tree_leaves`. To see the leaves as additions, use `repo.diff_trees(None, staged.root.id)`. The [comparison limits](git-guide-changes.md#comparing-two-directories-by-tree-id) apply separately. A comparison counts directory entries and file entries on each visit, even for shared trees. To compare two staged results, combine their objects by ID before calling `from_objects`. It rejects duplicate IDs.

On Unix, set `UPDATE` and `GIT_DIR` to absolute paths for the executable and Git directory. Run `"$UPDATE" staged-tree-pack "$GIT_DIR" >staged.pack` in a fresh private directory outside the worktree. Reject arguments starting with `-pony` or `--pony` before launch. Check the exit status and verify the pack before use. A failed write can truncate the output even at exit 0. The pack does not identify the root. A separate `staged-tree-id` command can read a changed index. Use one `StagedTree` when you need a matching ID and pack.

## Comparing staged changes

Use `git.OpenRepository.diff_staged(dir, base)` to compare a commit with the saved index. Pass an `ObjectId` for a commit or an annotated tag that leads to a commit. Pass `None` to compare with an empty tree before the first commit. The reader skips refs and the working tree. A missing index means every base file appears as a deletion.

The result is an immutable array of [tree changes](git-guide-changes.md#comparing-two-commits) or a `GitError`. The reader compares paths, modes and object IDs. A conflict anywhere in the index gives `Unsupported`. The reader treats intent-to-add entries as absent. It includes entries marked with `assume_valid` or `skip_worktree`. It does not read leaf contents except as delta bases.

The [staging index rules](#reading-the-staging-index) apply. For a commit, also grant `FileSeek` and apply the [indexed read limits](git-guide-trees.md#reading-one-local-snapshot). The reader visits all base trees. Each visit counts toward the tree byte and entry limits, even for a repeated tree. Allow 128 MiB of tree data, 100,000 entries and 16 MiB of base paths including directory prefixes. Each path can contain up to 4,096 bytes and 64 components.

On Unix, run `build/release/update diff-staged "$BASE_ID" .git` with a full lowercase ID. Substitute `empty` for the ID to use an empty base. Follow the [output format and precautions for diff-pins](git-guide-changes.md#comparing-two-commits).
