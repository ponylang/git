# Snapshots and trees

## Reading one local snapshot

Use `OpenRepository.snapshot(dir, "HEAD")` when the history exceeds the [reader limits](git-guide-limits.md#limits). Use a full branch name such as `refs/heads/main` to edit files on an existing branch. For a pinned commit or annotated tag, call `OpenRepository.at_id(dir, hex)` with the full lowercase ID. It skips ref discovery. Grant `FileRead`, `FileStat`, `FileLookup` and `FileSeek` for both calls.

Both calls read the complete selected tree into memory before returning. They read symlink blobs without following links and skip submodule targets. If any blob in the selected tree is missing, both calls return `MissingObject`. The snapshot omits parent history, including any parents that the reader used as delta bases. Operations such as `additions` can return `MissingObject`. Use [`OpenRepository.reachable_commits`](git-guide-ancestry.md#listing-reachable-commits) for the full list of commit IDs. Use `OpenRepository(dir)` to load the whole store. Reading runs synchronously on the calling actor.

The reader checks each pack’s header, trailer and matching index. It ignores indexes without a pack. It checks the CRC and object ID of each record it reads. It skips the checksum over the entire pack. Damage to an unused record can go undetected. The reader searches packs in filename order before loose objects. A failed check stops the read even when another copy exists.

Use up to 32 self-contained v2 packs smaller than 2 GiB each. Each pack needs a matching v2 index with ordinary offsets. The indexes can total 8 MiB. The selected records and delta bases share the usual object, byte and block limits. The reader counts up to 100,000 entries across distinct trees. It returns `Unsupported` for large offsets or unsupported version numbers and `InvalidData` for an unrecognized index signature, including a v1 index.

The update example writes one file to standard output. Reject arguments that start with `-pony` or `--pony` before launch. Check the exit status and verify the output before using it.

```sh
build/release/update indexed HEAD .git README.md
build/release/update indexed-pin "$COMMIT_ID" .git README.md
```

## Looking up one entry

Call `snapshot.lookup_entry("VERSION")` or `git.OpenRepository.lookup_entry(dir, "HEAD", "VERSION")` to check one literal path. The result is an `Entry` or a `GitError`. The entry gives the basename, mode and ID. The basename can retain the supplied path. The ID can be all zeros or name a missing object. The local reader uses the [local file rules](git-guide-files.md#reading-one-local-file) for targets, rights and indexed reads.

Supply a nonempty path relative to the repository root. The last component can name a file, directory, link or submodule. The lookup stops at the entry. An absent component gives `MissingPath`. A missing tree on the way gives `MissingObject`. An invalid path or traversal through a file, link or submodule gives `InvalidRequest`. The snapshot reader allows up to 100,000 entries per directory. The local reader shares that limit across the path.

On Unix, run `build/release/update entry HEAD .git path=VERSION` or use `entry-pin` with a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Check for exit 0 and a six-digit octal mode, one space, the full ID and a newline.

## Reading a tree by ID

To inspect a directory without a commit, pass its tree ID as `root`. For example, pass a directory entry’s `id` to read paths relative to that directory. Use a `Repository` that the caller can read in full. For a stable local Git directory, use the corresponding `git.OpenRepository` method with `dir` first.

| Call on a repository | Result on success |
| --- | --- |
| `repo.tree_entries(root)` | Immediate entries in Git order |
| `repo.tree_entries(root, "src")` | Immediate entries of `src` |
| `repo.tree_leaves(root)` | All files, links and submodules in path byte order |
| `repo.lookup_tree_entry(root, "src/main.pony")` | One entry with its basename, mode and ID |
| `repo.tree_file(root, "src/main.pony")` | Regular or executable file bytes |

Call `git.OpenRepository.tree_file(dir, root, path)` directly when you need local file bytes. A separate lookup repeats the index preparation and path traversal. The [local file rules](git-guide-files.md#reading-one-local-file) for rights and indexed reads apply. These methods skip ref discovery. Packed objects can need delta bases.

Each call can return a `GitError`. The reader checks the root kind before the path. A missing root gives `MissingObject`. A commit, tag or blob gives `Unsupported`. The reader checks the path before it parses tree entries. A missing component gives `MissingPath`. A missing tree on the path or a missing file body requested by `tree_file` gives `MissingObject`. A malformed tree on the path gives `InvalidData`.

The [entry lookup rules](#looking-up-one-entry) apply to paths and entry limits. Only `tree_entries` accepts an empty path. It lists the root. Only `tree_file` needs the file body. It rejects directories, links and submodules with `InvalidRequest`. The [recursive listing limits](git-guide-files.md#listing-all-leaf-paths) apply to `tree_leaves`.

On Unix, set `UPDATE` to the absolute path of the example and `TREE` to the full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Set `OUT` to the absolute path of a fresh private directory. For a [saved pack](git-guide-objects.md#reading-several-objects-from-a-saved-pack), put `objects.pack` there and run the last command in that directory. To use any of the other commands on the pack, prefix its name with `pack-` and omit the Git directory.

```sh
"$UPDATE" tree-entries "$TREE" .git dir=src >"$OUT/entries"
"$UPDATE" tree-leaves "$TREE" .git >"$OUT/leaves"
"$UPDATE" tree-entry "$TREE" .git path=src/main.pony
"$UPDATE" tree-file "$TREE" .git path=src/main.pony >"$OUT/file"
(cd "$OUT" && "$UPDATE" pack-tree-leaves "$TREE" >leaves.bin)
```

Check the exit status and verify the output before use. A failed write can truncate the output even at exit 0. The listings use the [NUL-terminated format](git-guide-files.md#listing-one-local-directory). After the tab, `tree-entries` writes a basename and `tree-leaves` writes a path relative to the supplied tree. The entry command prints the mode and ID. The file command writes raw bytes.

## Building a pack index

Use `git.IndexPack(pack)` to build a version 2 index for a self-contained version 2 SHA-1 pack. A pack index locates objects in the pack. The [staging index](git-guide-indexing.md#building-an-index-from-a-commit) lists files.

The result is a `PackIndex` or `InvalidData`. The call decodes the entire pack synchronously under the [pack limits](git-guide-limits.md#limits). It checks the checksum, rejects duplicate object IDs and resolves the deltas. It does not parse commit, tree or tag contents. Referenced objects such as parents can be absent. A malformed, unsupported or oversized pack gives `InvalidData`.

Git 2.56.1 can fail to report the size of an empty blob stored as a delta. In our four-byte delta test, `git index-pack` accepts the pack and `git cat-file blob` reads the blob, but `git cat-file -s` fails.

Use a fresh private directory with an `objects/pack` subdirectory. For a result named `index`, write the original pack as `index.basename + ".pack"` and `index.bytes` as `index.basename + ".idx"` in that subdirectory. The basename is `pack-` followed by the lowercase pack checksum. Check both writes before exposing the directory to readers. Rebuild the index and use the new basename whenever you replace the pack.

Supply that private directory and a known commit ID to `git.OpenRepository.at_id(dir, hex)`. The [local limits](#reading-one-local-snapshot) apply across the store. Use at most 32 packs and 8 MiB of indexes in total.

Run `update index-pack` in a directory with `objects.pack`. Redirect standard output to a new file. On success, the example writes the binary index to standard output and the basename with a newline to standard error. Check for exit 0 and verify the bytes before use. Output can be incomplete even at exit 0.

## Building one tree

Use `git.Entry(name, id, mode)?` to name one child. Supply a single component and a nonzero object ID. Use `100644` for a file, `100755` for an executable, `40000` for a directory, `120000` for a symbolic link or `160000` for a submodule. The constructor rejects empty names, slash, NUL, `.`, `..` and any ASCII case of `.git`.

Call `git.WriteTree(entries)` with an array of entries. You can reuse entries from [a directory listing](git-guide-files.md#listing-one-local-directory). The result is a [GitObject](git-guide-objects.md#reading-an-object-by-id) of kind `TreeKind` in Git order. The writer leaves the input order unchanged. Use the ID of a child tree to build its parent. An empty array gives the empty tree.

The writer returns `InvalidRequest` for duplicate names, zero IDs, more than 100,000 entries or a tree body over 64 MiB. Neither operation checks that the child exists or that its kind matches the mode. A caller can construct an entry for any nonzero ID. A successful `snapshot.blob(entry)` lookup does not prove that the entry belongs to the snapshot.

On Unix, put a single directory listing in a stable regular file named `tree.entries` in a fresh private directory. Run `"$UPDATE" make-tree >object.body`. Each record contains a six-digit mode, a space, the full lowercase ID, a tab, the raw name and a NUL byte. Use `040000` for a directory in this format. The example limits the input file to 64 MiB including the longer text IDs.

The command writes the raw tree body. It adds no header or newline. A failed write can truncate the input listing between records or truncate the output. After exit 0, run `"$UPDATE" hash-object tree` and compare the [object ID](git-guide-objects.md#computing-an-object-id) with the expected tree ID.

## Building trees from paths

Use `git.WriteTree.from_paths(leaves)` to build a complete directory hierarchy without a staging index. Supply an array of `TreeLeaf` values in any order. The writer leaves the array unchanged. It returns a [StagedTree](git-guide-indexing.md#building-the-staged-trees) or `InvalidRequest`. An empty array gives one empty root.

Create each leaf with `git.TreeLeaf("src/main.pony", id, "100644")?`. Supply a nonzero ID and a [mode](#building-one-tree) for a file, symbolic link or submodule. The constructor checks each component as an entry name. Separate components with slashes. Use up to 64 components and 4,096 bytes per path. The writer does not check whether the objects exist or have the expected kind.

You can also edit a copy of `snapshot.leaves()`. The writer rejects duplicate paths, zero IDs and paths that require the same name for a file and a directory. A leaf list omits empty directories. Rebuilding the trees can change the root ID. To preserve empty directories, build [one tree at a time](#building-one-tree).

Allow 100,000 leaves, 16 MiB of full leaf paths and 100,000 directories including the root. Count repeated directories before the writer combines identical trees. The [leaf reader](git-guide-files.md#listing-all-leaf-paths) counts directory entries and their paths as well. A pack can hold 100,000 objects in total. Count any commits and blobs that you add to the trees.

On Unix, set `UPDATE` and `GIT_DIR` to absolute paths for the executable and Git directory. Run `"$UPDATE" leaves HEAD "$GIT_DIR" >tree.paths` in a fresh private directory outside the worktree. Use a stable regular file for `tree.paths`. Each record contains a six-digit mode, a space, a full lowercase ID, a tab, the raw path and a NUL byte. Omit object kinds and stage numbers. Limit the file to 24 MiB.

Require exit 0 and check that the listing is complete before you run `"$UPDATE" make-trees >trees.pack`. A truncated listing can produce a valid pack. Check the exit status and verify the pack before use. Keep both files private. The pack contains only the distinct trees. It has no root marker. Use the library to get the root ID with the trees.
