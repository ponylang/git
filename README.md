# git

Read Git snapshots and prepare branch and tag updates in pure Pony. Fetch over HTTPS, open a local repository or read a saved pack.

## Status

Unreleased. The API can change. Use this package for SHA-1 repositories that fit the limits below. The package uses the Pony standard library. It does not run Git or link to libgit2 or zlib.

## Installation

Add the repository root to the module search path with `ponyc -p /path/to/git`. Import the package with `use git = "git"`. To use the optional HTTPS client, also import `use https = "git/https"`. Use a toolchain that includes [ponyc#6528](https://github.com/ponylang/ponyc/pull/6528) for TLS hostname checks. The HTTPS tests use nightly. The client uses the Pony standard library's HTTP and TLS support. Compile with the flag for your installed TLS library, such as `-Dopenssl_3.0.x` or `-Dlibressl`. The core package requires neither.

## Usage

To read a file from a self-contained version 2 pack, pass the pack bytes and the full lowercase commit ID.

```pony
use git = "git"

primitive Version
  fun apply(pack: String, revision: String): (String | git.GitError) =>
    match git.ReadPack(pack, revision)
    | let snapshot: git.Snapshot => snapshot.file("VERSION")
    | let err: git.GitError => err
    end
```

Build both HTTPS examples with `make https-example ssl=openssl_3.0.x` for OpenSSL 3. Run `build/release/openssl_3.0.x/fetch github.com /ponylang/msgpack.git refs/heads/main VERSION`. For LibreSSL, replace `openssl_3.0.x` with `libressl` in both commands.

### Local repositories

Use a filesystem that can reliably list the repository directories. On [affected Pony versions](https://github.com/ponylang/ponyc/issues/9034), a directory read error can hide a loose ref. A lookup can then return an older packed ID without reporting an error. An incomplete listing can also hide the index and make the staging area appear empty.

For a local checkout, pass the `.git` directory to `OpenRepository`. For a bare repository, pass its root. Use `Repository.snapshot("HEAD")` or supply a full ref name. Use `Repository.at_id` to read a locked revision. To edit files on an existing branch, select it by its full name. A pinned or tagged snapshot can supply the parent for a [new branch](#creating-a-branch-from-a-snapshot).

If you only need names and IDs, call `OpenRepository.refs(dir)`. It returns the same immutable map as `Repository.refs` without reading the object database. For example, filter the keys by the prefix `refs/tags/` to list tags. The map contains the target ID for each resolved symbolic ref. It omits symbolic refs with missing targets, such as an unborn HEAD. The method returns `InvalidRequest` for a NUL in the path and `ReadFailed` for a read or permission failure. It returns `InvalidData` when it detects a format error or exceeds a limit. This includes symbolic ref cycles and chains longer than 16 links.

A direct ID can name a missing object. For an annotated tag, it names the tag object. Use `Repository.snapshot` when you need the commit. The [update example](examples/update/) prints one direct ID with `update local-id HEAD .git`. Replace `HEAD` with a full ref name to read another ID. Reject arguments starting with `-pony` or `--pony` before launch. Check for exit 0 and a full 40-digit lowercase hexadecimal ID followed by a newline.

Use a trusted, stable Git directory with loose or packed refs. `OpenRepository(dir)` scans loose objects and self-contained packs with matching index filenames. It does not use the index contents or run hooks. All object files share the pack limits below. You can still use `OpenRepository.refs(dir)` when the objects exceed these limits. Both methods reject misplaced headers in `packed-refs`. Each peeled ID must immediately follow a ref record. The reader limits metadata to 8 MiB and checks the total of 250,000 directory entries after each directory listing. Linked worktrees, alternates, reftable and concurrent changes are outside this contract. Reopen the directory after changes.

#### Reading HEAD

Use `git.OpenRepository.head(dir)` to find out which ref a checkout selected. A `String` gives the immediate full ref name. A detached HEAD gives an `ObjectId`. Check for a `GitError` before using either value. Two branches can share a commit, so the resolved ID alone cannot tell you which branch is current.

The reader does not follow symbolic refs. For an unborn branch it returns the name even though the branch has no commit yet. An alias or a cycle can also give a name. Use `OpenRepository.refs(dir)` to resolve HEAD. The two reads need a stable directory.

Use a trusted SHA-1 Git directory with reliable listings, at most 250,000 directory entries and the rights `FileRead`, `FileStat` and `FileLookup`. Only the HEAD file supplies data. Use a full ref name of up to 1,024 bytes after `ref:` and one space, or a full lowercase ID, with at most one trailing LF. A missing or malformed HEAD gives `InvalidData`. If the Git directory or its HEAD file is a symlink, the reader returns `ReadFailed`.

Run the [update example](examples/update/) with `local-head .git`. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and a complete line. The output starts with `refs/` for a symbolic name. Otherwise expect a 40-digit lowercase hexadecimal ID. Treat ref names as untrusted bytes.

#### Building an index from a commit

Call `snapshot.index_bytes()` to build a fresh version 2 SHA-1 staging index in memory. For a stable local repository, use `git.OpenRepository.index_bytes(dir, target)`. A `String` selects `HEAD` or a full ref name. For a pin, pass an `ObjectId` such as `snapshot.commit` or `git.ObjectId.from_hex(hex)?`. The reader follows annotated tags to a commit. A raw tree ID gives `Unsupported`. The [local snapshot rules](#reading-one-local-snapshot) apply to directory rights and indexed reads.

Both methods return a binary `String` or a `GitError`. They leave the saved index and working tree alone. Each leaf contributes its raw path, mode and ID at stage zero. The index omits empty directories. It has no extensions. The writer sets the timestamps and other stat fields apart from the mode to zero. A missing tree gives `MissingObject`. Links and submodules remain leaves. The reader does not need leaf objects except as delta bases.

Allow 128 MiB of tree data and 100,000 entries across all tree visits. Each visit counts, including repeated trees. Allow 16 MiB of paths including directory prefixes. Each path can contain up to 4,096 bytes and 64 components. A zero leaf ID or a result larger than 16 MiB gives `InvalidData`.

On Unix, set `UPDATE` and `GIT_DIR` to absolute paths for the executable and Git directory. Run `"$UPDATE" build-index HEAD "$GIT_DIR" >new.index` in a fresh private directory outside the worktree. Use `build-index-pin "$ID"` in place of `build-index HEAD` for a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Keep raw paths out of logs. Check the exit status and validate the checksum. A failed write can truncate the output even at exit 0.

#### Building an index from paths

Call `git.WriteIndex.from_paths(leaves)` to build a fresh version 2 SHA-1 index without a commit. Supply a complete array of [TreeLeaf values](#building-trees-from-paths) in any order. The writer leaves the input unchanged. It returns a binary `String` or `InvalidRequest`. It does not read the working tree, saved index or objects.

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

On Unix, prepare `tree.paths` as a stable regular file in a fresh private directory outside the worktree as for [make-trees](#building-trees-from-paths). Check the producer’s exit status and verify the complete list of expected paths independently. Run `"$UPDATE" make-index >new.index` for version 2 or `"$UPDATE" make-index-v4 >new.index` for version 4. Check for exit 0 and verify the index checksum. A truncated input can give a valid index with missing paths. Even an empty input succeeds.

#### Reading the staging index

Use `git.OpenRepository.index(dir)` to read the saved index in a trusted, stable Git directory. Grant `FileRead`, `FileStat` and `FileLookup`. This reads the file named `index` in that directory. It ignores configuration and `GIT_INDEX_FILE`. It does not open the working tree, refs or objects. A missing index gives an empty array.

For a complete staging index in memory, call `git.ReadIndex(bytes)`. For example, pass the bytes from [WriteIndex.from_paths](#building-an-index-from-paths). A valid empty index has at least 32 bytes. An empty byte string gives `InvalidData`. For input within the size limits, the reader checks the `DIRC` signature before it checks the checksum. An all-zero checksum gives `Unsupported`.

The result is an immutable array of `IndexEntry` values or a `GitError`. Each entry has a repository-relative byte path, octal mode, object ID and stage. Entries appear in byte order by path, then by stage. A normal entry has stage 0. During a conflict, stages 1, 2 and 3 represent the base, our side and their side. Some stages can be absent.

Check `intent_to_add` before treating an entry as staged content. The reader also exposes `assume_valid` and `skip_worktree`. These flags describe the saved index. They do not tell you whether a file has changed.

The reader accepts [Git index versions 2 through 4](https://git-scm.com/docs/gitformat-index) with SHA-1 checksums. It skips optional extensions. Split indexes, sparse directory entries, required extensions and omitted checksums give `Unsupported`. An empty path also gives `Unsupported` because a split index can omit paths. Other malformed records and checksum mismatches give `InvalidData`.

Allow at most 250,000 names in the Git directory and 100,000 entries in the index. Both the input and the combined expanded paths have a 16 MiB limit. Each path can contain up to 4,096 bytes and 64 components.

On Unix, run `build/release/update index .git >index.bin` in a private workspace. Reject arguments starting with `-pony` or `--pony` before launch. The example writes the same fields as `git ls-files --stage -z` and omits the flags. Each record contains the mode, ID and stage separated by spaces, then a tab, the raw path and a NUL byte. Keep these bytes out of CI logs. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly for a complete listing.

To inspect saved bytes on Unix, put a stable regular file named `saved.index` in a fresh private directory outside the worktree. Set `UPDATE` to the absolute path of the example. In that private directory, run `"$UPDATE" read-index >index.bin`. The output format and precautions for the `index` command apply. Neither command checks that the entries can form a tree.

#### Computing the staged tree ID

Call `git.OpenRepository.staged_tree_id(dir)` to get the root tree ID for the staging index. Compare it with `CommitInfo.tree` to check whether the staged tree matches a commit. The result is an `ObjectId` or a `GitError`. The method reads only the index. It does not write trees or check whether the staged objects exist.

The [index rules](#reading-the-staging-index) apply. A missing index gives the empty tree ID. Conflicts give `Unsupported`. The calculation skips intent-to-add entries. It includes entries marked assume-valid or skip-worktree, symbolic links and submodules. A file and a directory at the same included path give `InvalidData`. The same error applies if the index describes more than 100,000 trees including the root. Count each directory even if two directories have identical contents.

Empty directories have no index entries. Git can preserve their IDs through the optional tree cache. This method ignores that cache. If a commit includes an empty directory, its tree ID can differ even when `diff_staged` reports no changes.

Run the [update example](examples/update/) with `staged-tree-id .git`. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and one 40-digit lowercase hexadecimal ID followed by a newline.

#### Building the staged trees

Use `git.OpenRepository.staged_tree(dir)` when you need the actual trees for a commit, comparison or pack. The method reads the index once. It returns a `StagedTree` or a `GitError`. The [staged tree ID rules](#computing-the-staged-tree-id) apply. A missing index gives one empty tree. The method leaves the index and object store unchanged.

- `staged.root` is the root tree object. Pass `staged.root.id` to [CommitTree](#building-a-commit).
- `staged.objects` contains the root and all nested trees. It contains one object per distinct tree ID in unspecified order. Two directories with identical contents share a tree. Both count toward the limit of 100,000 trees, which includes the root.

Call `git.WritePack(staged.objects)` to [build a pack](#writing-a-pack-of-selected-objects) or `git.OpenRepository.from_objects(staged.objects)` to [assemble a repository](#assembling-a-repository-in-memory). The trees include names, modes and IDs. They omit file contents and submodule commits. Share them only with callers who can read the staged names and IDs.

In the resulting repository, call [`repo.tree_leaves(staged.root.id)`](#reading-a-tree-by-id) to list the staged leaves. Use the same `StagedTree` for `from_objects` and `tree_leaves`. To see the leaves as additions, use `repo.diff_trees(None, staged.root.id)`. The [comparison limits](#comparing-two-directories-by-tree-id) apply separately. A comparison counts directory entries and file entries on each visit, even for shared trees. To compare two staged results, combine their objects by ID before calling `from_objects`. It rejects duplicate IDs.

On Unix, set `UPDATE` and `GIT_DIR` to absolute paths for the executable and Git directory. Run `"$UPDATE" staged-tree-pack "$GIT_DIR" >staged.pack` in a fresh private directory outside the worktree. Reject arguments starting with `-pony` or `--pony` before launch. Check the exit status and verify the pack before use. A failed write can truncate the output even at exit 0. The pack does not identify the root. A separate `staged-tree-id` command can read a changed index. Use one `StagedTree` when you need a matching ID and pack.

#### Comparing staged changes

Use `git.OpenRepository.diff_staged(dir, base)` to compare a commit with the saved index. Pass an `ObjectId` for a commit or an annotated tag that leads to a commit. Pass `None` to compare with an empty tree before the first commit. The reader skips refs and the working tree. A missing index means every base file appears as a deletion.

The result is an immutable array of [tree changes](#comparing-two-commits) or a `GitError`. The reader compares paths, modes and object IDs. A conflict anywhere in the index gives `Unsupported`. The reader treats intent-to-add entries as absent. It includes entries marked with `assume_valid` or `skip_worktree`. It does not read leaf contents except as delta bases.

The [staging index rules](#reading-the-staging-index) apply. For a commit, also grant `FileSeek` and apply the [indexed read limits](#reading-one-local-snapshot). The reader visits all base trees. Each visit counts toward the tree byte and entry limits, even for a repeated tree. Allow 128 MiB of tree data, 100,000 entries and 16 MiB of base paths including directory prefixes. Each path can contain up to 4,096 bytes and 64 components.

On Unix, run `build/release/update diff-staged "$BASE_ID" .git` with a full lowercase ID. Substitute `empty` for the ID to use an empty base. Follow the [output format and precautions for diff-pins](#comparing-two-commits).

#### Reading one local snapshot

Use `OpenRepository.snapshot(dir, "HEAD")` when the history exceeds the [reader limits](#limits). Use a full branch name such as `refs/heads/main` to edit files on an existing branch. For a pinned commit or annotated tag, call `OpenRepository.at_id(dir, hex)` with the full lowercase ID. It skips ref discovery. Grant `FileRead`, `FileStat`, `FileLookup` and `FileSeek` for both calls.

Both calls read the complete selected tree into memory before returning. They read symlink blobs without following links and skip submodule targets. If any blob in the selected tree is missing, both calls return `MissingObject`. The snapshot omits parent history, including any parents that the reader used as delta bases. Operations such as `additions` can return `MissingObject`. Use [`OpenRepository.reachable_commits`](#listing-reachable-commits) for the full list of commit IDs. Use `OpenRepository(dir)` to load the whole store. Reading runs synchronously on the calling actor.

The reader checks each pack’s header, trailer and matching index. It ignores indexes without a pack. It checks the CRC and object ID of each record it reads. It skips the checksum over the entire pack. Damage to an unused record can go undetected. The reader searches packs in filename order before loose objects. A failed check stops the read even when another copy exists.

Use up to 32 self-contained v2 packs smaller than 2 GiB each. Each pack needs a matching v2 index with ordinary offsets. The indexes can total 8 MiB. The selected records and delta bases share the usual object, byte and block limits. The reader counts up to 100,000 entries across distinct trees. It returns `Unsupported` for large offsets or unsupported version numbers and `InvalidData` for an unrecognized index signature, including a v1 index.

The update example writes one file to standard output. Reject arguments that start with `-pony` or `--pony` before launch. Check the exit status and verify the output before using it.

```sh
build/release/update indexed HEAD .git README.md
build/release/update indexed-pin "$COMMIT_ID" .git README.md
```

#### Looking up one entry

Call `snapshot.lookup_entry("VERSION")` or `git.OpenRepository.lookup_entry(dir, "HEAD", "VERSION")` to check one literal path. The result is an `Entry` or a `GitError`. The entry gives the basename, mode and ID. The basename can retain the supplied path. The ID can be all zeros or name a missing object. The local reader uses the [local file rules](#reading-one-local-file) for targets, rights and indexed reads.

Supply a nonempty path relative to the repository root. The last component can name a file, directory, link or submodule. The lookup stops at the entry. An absent component gives `MissingPath`. A missing tree on the way gives `MissingObject`. An invalid path or traversal through a file, link or submodule gives `InvalidRequest`. The snapshot reader allows up to 100,000 entries per directory. The local reader shares that limit across the path.

On Unix, run `build/release/update entry HEAD .git path=VERSION` or use `entry-pin` with a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Check for exit 0 and a six-digit octal mode, one space, the full ID and a newline.

#### Reading a tree by ID

To inspect a directory without a commit, pass its tree ID as `root`. For example, pass a directory entry’s `id` to read paths relative to that directory. Use a `Repository` that the caller can read in full. For a stable local Git directory, use the corresponding `git.OpenRepository` method with `dir` first.

| Call on a repository | Result on success |
| --- | --- |
| `repo.tree_entries(root)` | Immediate entries in Git order |
| `repo.tree_entries(root, "src")` | Immediate entries of `src` |
| `repo.tree_leaves(root)` | All files, links and submodules in path byte order |
| `repo.lookup_tree_entry(root, "src/main.pony")` | One entry with its basename, mode and ID |
| `repo.tree_file(root, "src/main.pony")` | Regular or executable file bytes |

Call `git.OpenRepository.tree_file(dir, root, path)` directly when you need local file bytes. A separate lookup repeats the index preparation and path traversal. The [local file rules](#reading-one-local-file) for rights and indexed reads apply. These methods skip ref discovery. Packed objects can need delta bases.

Each call can return a `GitError`. The reader checks the root kind before the path. A missing root gives `MissingObject`. A commit, tag or blob gives `Unsupported`. The reader checks the path before it parses tree entries. A missing component gives `MissingPath`. A missing tree on the path or a missing file body requested by `tree_file` gives `MissingObject`. A malformed tree on the path gives `InvalidData`.

The [entry lookup rules](#looking-up-one-entry) apply to paths and entry limits. Only `tree_entries` accepts an empty path. It lists the root. Only `tree_file` needs the file body. It rejects directories, links and submodules with `InvalidRequest`. The [recursive listing limits](#listing-all-leaf-paths) apply to `tree_leaves`.

On Unix, set `UPDATE` to the absolute path of the example and `TREE` to the full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Set `OUT` to the absolute path of a fresh private directory. For a [saved pack](#reading-several-objects-from-a-saved-pack), put `objects.pack` there and run the last command in that directory. To use any of the other commands on the pack, prefix its name with `pack-` and omit the Git directory.

```sh
"$UPDATE" tree-entries "$TREE" .git dir=src >"$OUT/entries"
"$UPDATE" tree-leaves "$TREE" .git >"$OUT/leaves"
"$UPDATE" tree-entry "$TREE" .git path=src/main.pony
"$UPDATE" tree-file "$TREE" .git path=src/main.pony >"$OUT/file"
(cd "$OUT" && "$UPDATE" pack-tree-leaves "$TREE" >leaves.bin)
```

Check the exit status and verify the output before use. A failed write can truncate the output even at exit 0. The listings use the [NUL-terminated format](#listing-one-local-directory). After the tab, `tree-entries` writes a basename and `tree-leaves` writes a path relative to the supplied tree. The entry command prints the mode and ID. The file command writes raw bytes.

#### Building a pack index

Use `git.IndexPack(pack)` to build a version 2 index for a self-contained version 2 SHA-1 pack. A pack index locates objects in the pack. The [staging index](#building-an-index-from-a-commit) lists files.

The result is a `PackIndex` or `InvalidData`. The call decodes the entire pack synchronously under the [pack limits](#limits). It checks the checksum, rejects duplicate object IDs and resolves the deltas. It does not parse commit, tree or tag contents. Referenced objects such as parents can be absent. A malformed, unsupported or oversized pack gives `InvalidData`.

Git 2.56.1 can fail to report the size of an empty blob stored as a delta. In our four-byte delta test, `git index-pack` accepts the pack and `git cat-file blob` reads the blob, but `git cat-file -s` fails.

Use a fresh private directory with an `objects/pack` subdirectory. For a result named `index`, write the original pack as `index.basename + ".pack"` and `index.bytes` as `index.basename + ".idx"` in that subdirectory. The basename is `pack-` followed by the lowercase pack checksum. Check both writes before exposing the directory to readers. Rebuild the index and use the new basename whenever you replace the pack.

Supply that private directory and a known commit ID to `git.OpenRepository.at_id(dir, hex)`. The [local limits](#reading-one-local-snapshot) apply across the store. Use at most 32 packs and 8 MiB of indexes in total.

Run `update index-pack` in a directory with `objects.pack`. Redirect standard output to a new file. On success, the example writes the binary index to standard output and the basename with a newline to standard error. Check for exit 0 and verify the bytes before use. Output can be incomplete even at exit 0.

#### Building one tree

Use `git.Entry(name, id, mode)?` to name one child. Supply a single component and a nonzero object ID. Use `100644` for a file, `100755` for an executable, `40000` for a directory, `120000` for a symbolic link or `160000` for a submodule. The constructor rejects empty names, slash, NUL, `.`, `..` and any ASCII case of `.git`.

Call `git.WriteTree(entries)` with an array of entries. You can reuse entries from [a directory listing](#listing-one-local-directory). The result is a [GitObject](#reading-an-object-by-id) of kind `TreeKind` in Git order. The writer leaves the input order unchanged. Use the ID of a child tree to build its parent. An empty array gives the empty tree.

The writer returns `InvalidRequest` for duplicate names, zero IDs, more than 100,000 entries or a tree body over 64 MiB. Neither operation checks that the child exists or that its kind matches the mode. A caller can construct an entry for any nonzero ID. A successful `snapshot.blob(entry)` lookup does not prove that the entry belongs to the snapshot.

On Unix, put a single directory listing in a stable regular file named `tree.entries` in a fresh private directory. Run `"$UPDATE" make-tree >object.body`. Each record contains a six-digit mode, a space, the full lowercase ID, a tab, the raw name and a NUL byte. Use `040000` for a directory in this format. The example limits the input file to 64 MiB including the longer text IDs.

The command writes the raw tree body. It adds no header or newline. A failed write can truncate the input listing between records or truncate the output. After exit 0, run `"$UPDATE" hash-object tree` and compare the [object ID](#computing-an-object-id) with the expected tree ID.

#### Building trees from paths

Use `git.WriteTree.from_paths(leaves)` to build a complete directory hierarchy without a staging index. Supply an array of `TreeLeaf` values in any order. The writer leaves the array unchanged. It returns a [StagedTree](#building-the-staged-trees) or `InvalidRequest`. An empty array gives one empty root.

Create each leaf with `git.TreeLeaf("src/main.pony", id, "100644")?`. Supply a nonzero ID and a [mode](#building-one-tree) for a file, symbolic link or submodule. The constructor checks each component as an entry name. Separate components with slashes. Use up to 64 components and 4,096 bytes per path. The writer does not check whether the objects exist or have the expected kind.

You can also edit a copy of `snapshot.leaves()`. The writer rejects duplicate paths, zero IDs and paths that require the same name for a file and a directory. A leaf list omits empty directories. Rebuilding the trees can change the root ID. To preserve empty directories, build [one tree at a time](#building-one-tree).

Allow 100,000 leaves, 16 MiB of full leaf paths and 100,000 directories including the root. Count repeated directories before the writer combines identical trees. The [leaf reader](#listing-all-leaf-paths) counts directory entries and their paths as well. A pack can hold 100,000 objects in total. Count any commits and blobs that you add to the trees.

On Unix, set `UPDATE` and `GIT_DIR` to absolute paths for the executable and Git directory. Run `"$UPDATE" leaves HEAD "$GIT_DIR" >tree.paths` in a fresh private directory outside the worktree. Use a stable regular file for `tree.paths`. Each record contains a six-digit mode, a space, a full lowercase ID, a tab, the raw path and a NUL byte. Omit object kinds and stage numbers. Limit the file to 24 MiB.

Require exit 0 and check that the listing is complete before you run `"$UPDATE" make-trees >trees.pack`. A truncated listing can produce a valid pack. Check the exit status and verify the pack before use. Keep both files private. The pack contains only the distinct trees. It has no root marker. Use the library to get the root ID with the trees.

#### Merging tree changes

Use `git.MergeLeaves` when two jobs change files in the same tree. Supply complete leaf lists for a common ancestor and both revisions. If you [find several merge bases](#finding-merge-bases), resolve them first. Picking an arbitrary base can change the result even when the merge reports no conflict. Select the same root in all three. Check each listing before use. A missing path means deletion. Leaf lists omit empty directories.

```pony
match \exhaustive\ git.MergeLeaves(where base = original, left = draft, right = latest)
| let leaves: Array[git.TreeLeaf] val =>
  match \exhaustive\ git.WriteTree.from_paths(leaves)
  | let trees: git.StagedTree => env.out.print(trees.root.id.hex)
  | git.InvalidRequest => env.err.print("Cannot build the merged tree.")
  end
| let conflict: git.PathConflict => env.err.print(conflict.string())
| git.InvalidRequest => env.err.print("Check the three input lists.")
end
```

The merge compares the mode and ID together at each path. If the sides agree, it keeps their choice. If one side matches the base, it takes the other side. Otherwise it reports a conflict. Changing the mode on one side and the contents on the other causes a conflict. The merge does not read objects or infer renames. Two different renames can leave two copies. A rename and a deletion keep the renamed file.

Use `git.MergeLeaves.merge_modes(original, draft, latest)` to merge the executable bit separately from the blob ID. This rule applies only when all three files at a path have mode `100644` or `100755`. Keep a mode change from either side. Keep a content change from either side if the other side kept the original contents or made the same edit. Two different content changes still conflict. All other paths use the rules of `MergeLeaves`.

For example, one branch can mark a script executable while the other edits it. The result contains the edited script with its executable bit set. Review the merged contents before running the script.

`PathConflict.path` gives the first disputed path in raw byte order. If no individual path conflicts, the merge checks whether a selected file also serves as a directory. In that case `path` gives the first such file and `descendant` gives the first path below it. Otherwise `descendant` is `None`. Both paths can contain sensitive data and control bytes. Use `string()` for a diagnostic without paths.

Supply each array in any order. The merge checks all inputs before it reports a conflict. It returns `InvalidRequest` for duplicate paths, zero IDs or a file that also serves as a directory in one input. Each input can contain up to 100,000 leaves and 16 MiB of full paths. The merge preserves the input arrays. It returns the selected leaves in raw path order. They can retain input buffers. The result can exceed the limits of another merge, [tree writer](#building-trees-from-paths) or [index writer](#building-an-index-from-paths).

On Unix, set `UPDATE` to the absolute path of the example executable. Prepare three stable regular files named `base.leaves`, `left.leaves` and `right.leaves` in a fresh private directory outside the worktree. Use the [tree.paths format](#building-trees-from-paths) and its 24 MiB file limit for each listing. Check producer exit codes and verify completeness independently. Run `"$UPDATE" merge-leaves >tree.paths` with a new output file. Exit 0 gives the merged listing. Exit 2 means a conflict. Exit 1 means invalid input, a read failure or a usage error. A truncated listing can still be valid. Verify the complete output before use. Keep it out of logs.

Use `merge-modes` in place of `merge-leaves` to merge executable bits separately. Both commands use the same files and exit codes.

#### Picking independent changes

The [update example](examples/update/) can apply one commit to a different parent in the same stable local repository. It prepares a pack for review. It leaves the refs, index and working tree alone.

On Unix, run `"$UPDATE" pick-commit SOURCE ONTO "$SOURCE_GIT_DIR" >pick.pack` in a fresh private directory. Supply two nonzero commit IDs of 40 lowercase hexadecimal digits. Reject runtime options before launch. Use a trusted repository. Check the source author and your authority to reuse that identity. Inspect the message, encoding, file modes and changes before you publish the result. The pack can contain personal data and untrusted bytes.

The source must have one parent. The example reads that parent, the source and the destination with `OpenRepository.info` and `OpenRepository.tree_leaves`. The [local read limits](#reading-one-local-snapshot) apply to each call. The example rebuilds each tree with `WriteTree.from_paths` and checks its ID. This rejects empty subdirectories that would disappear from the leaf lists.

The example uses [MergeLeaves](#merging-tree-changes) with the source parent as the base. It compares the mode and object ID together. It treats a move as a removal and an addition. It does not merge file contents, follow renames or consult attributes or merge drivers. Check the result for changes that depend on other paths.

On success, `CommitTree` records the destination as the only parent. It keeps the source message bytes and [author header](#reusing-an-identity-header). The committer is `CI Bot <ci@example.org> 1700000000 +0000`. The example omits optional headers, including signatures and encoding declarations. It does not run hooks.

| Exit | Meaning |
| --- | --- |
| 0 | A pack with the commit and each distinct result tree |
| 1 | Invalid arguments, unsupported data, missing objects or a limit failure |
| 2 | The leaf changes conflict |
| 3 | The result tree matches the destination |

The example checks for conflicts before it validates the author and message for writing. It checks for an unchanged tree after that validation. Discard output on any failure. Even at exit 0 a failed write can truncate the pack. Clear inherited Git settings before you verify the pack in an isolated repository. Verify its checksum, objects, expected commit and complete tree before use. The [pack limits](#writing-a-pack-of-selected-objects) include a maximum of 100,000 objects. Allow one for the commit and up to 99,999 distinct trees. The pack omits the parent, blobs and submodule commits. The example does not check that leaf objects exist.

#### Listing one local directory

Call `git.OpenRepository.entries(dir, "HEAD", "docs")` to list the immediate children of `docs`. Omit the path to list the root. The [local file rules](#reading-one-local-file) apply to targets, permissions, path syntax and indexed reads. The limit of 100,000 entries includes the selected listing and all its ancestor listings.

The result is an immutable array of `Entry` values in Git order or a `GitError`. Each entry has a raw byte name, a mode and an object ID. The directory mode is `"40000"`. A listing can include symlinks and submodules. The reader does not follow them. It checks the trees along the path. It can list an entry even when the object it names is missing, unless the reader needs that object as a delta base.

On Unix, run the [update example](examples/update/) with `dir=` for the root or `dir=PATH` for a directory. Use a full lowercase ID for `entries-pin`. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
build/release/update entries HEAD .git dir= >root.bin
build/release/update entries-pin "$COMMIT_ID" .git dir=docs >docs.bin
```

Each record contains a six-digit octal mode, a space, the 40-digit lowercase ID, a tab, the raw name and a NUL byte. The example pads the directory mode to `040000`. Capture the output as bytes and keep it out of CI logs. Names can include tabs and newlines. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly when you need the complete listing.

#### Listing all leaf paths

Call `snapshot.leaves()` or `git.OpenRepository.leaves(dir, "HEAD")` to list files, links and submodules recursively. The local reader follows the [local file rules](#reading-one-local-file) for targets, rights and indexed reads. It follows annotated tags to a commit and walks its trees. It does not follow leaf entries.

The result is an immutable array of `TreeLeaf` values in path byte order or a `GitError`. Each leaf has a repository-relative `path` and an `entry` with a basename, mode and ID. The list omits directories. A missing tree gives `MissingObject`. A leaf ID can be all zeros or name a missing object. Check for a regular or executable file before using `snapshot.blob(leaf.entry)`.

The walk allows up to 100,000 entries and 128 MiB of tree data. Each visit counts, including repeated subtrees. Paths can total up to 16 MiB including directory prefixes. Each path can have up to 64 components and 4,096 bytes. Exceeding a limit gives `InvalidData`.

On Unix, run `build/release/update leaves HEAD .git` or `build/release/update leaves-pin "$COMMIT_ID" .git`. Use the [directory listing precautions and output format](#listing-one-local-directory). The last field contains the full repository-relative path.

#### Reading one local file

Call `git.OpenRepository.file(dir, "HEAD", "VERSION")` when you need only one file. For a branch or tag, use its full ref name. For a pin, pass `git.ObjectId.from_hex(hex)?` as the second argument. A string always means a ref name. An ID skips ref discovery. The reader peels annotated tags to commits.

Use the same trusted, stable Git directory, permissions and [pack limits](#reading-one-local-snapshot) as for a local snapshot. The reader checks the indexes, the objects along the selected path and any delta bases it needs. It reads up to 100,000 entries across those directory listings. A missing sibling blob does not prevent a read. A malformed listing, a missing object on the path or a damaged delta base can still stop it.

Supply a repository path with forward slashes. The result contains the raw bytes of a regular or executable file or a `GitError`. The reader rejects symlinks and submodules. It never follows them. Use `OpenRepository.snapshot` to read many files from the same tree.

On Unix, the [update example](examples/update/) writes file bytes to standard output. Reject arguments that start with `-pony` or `--pony` before launch. Use the library directly for paths with these prefixes. The `file-pin` command requires 40 lowercase hexadecimal digits and rejects the all-zero ID. Check the exit status and verify the output before using it. A failed write can truncate the output even when the command exits with status 0.

```sh
build/release/update file HEAD .git VERSION
build/release/update file-pin "$COMMIT_ID" .git VERSION
```

#### Exporting one local directory

On case-sensitive Linux, use `OpenRepository.export_directory(dir, target, path, destination)` to extract a package without opening the whole snapshot. Use the same stable Git directory, file permissions and target as for [one local file](#reading-one-local-file). Supply a nonempty path relative to the repository root. The [directory export rules](#exporting-one-directory) apply. Use a fresh destination outside the repository under a private, trusted parent.

The reader checks the target commit and reads the trees along the path. It loads the selected files and any required delta bases. A missing sibling blob outside the selection does not prevent export unless a selected object needs that blob as a delta base. The [pack, index and object limits](#reading-one-local-snapshot) apply across the operation. The reader allows 100,000 entries in the ancestor listings and another 100,000 in the selected tree. A link or submodule inside the selection gives `Unsupported`.

The reader closes the packs before writing. A read failure leaves the destination untouched. If writing fails, `ExportFailed` can leave a partial directory. Discard it and start with a new destination.

```sh
build/release/update indexed-export-dir HEAD ../project/.git dir=packages out=source
build/release/update indexed-export-dir-pin "$PIN" ../project/.git dir=packages out=pinned
```

Use a full lowercase object ID for `PIN`. Reject arguments starting with `-pony` or `--pony` before launch. Check the exit status before using the files.

#### Matching an object ID prefix

To look up an abbreviated object name from a build log, call `git.OpenRepository.matching_ids(dir, "abcd8")`. For a loaded store, use `repository.matching_ids("abcd8")` or `snapshot.matching_ids("abcd8")`. Supply 4 to 40 lowercase hexadecimal digits. Other input gives `InvalidRequest`. An all-zero prefix is valid. The result never includes the all-zero ID.

The result is an immutable array of distinct `ObjectId` values in ascending order or a `GitError`. An empty array means no match. More than one ID means the prefix is ambiguous. More than 100,000 matches gives `InvalidData`. The search includes every object type and can include names unrelated to the current refs. Share a `Snapshot` or `Repository` only with callers who can read the entire store. Give other callers only the bytes or entries they need.

A unique match applies only to this store at this time. A snapshot can omit objects from the repository. New objects can make the prefix ambiguous. Keep full IDs for pins. Use a trusted, stable Git directory with complete listings and the [indexed read rights and limits](#reading-one-local-snapshot). The local method checks names in the pack indexes and one loose object directory. It skips refs and object contents. Even a malformed file can supply a name. Use [read_object](#reading-an-object-by-id) to check the object itself.

Run the [update example](examples/update/) with `matching-ids abcd8 .git`. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0. The command prints one full ID per line. A failed write can truncate output even at exit 0. Use the library to check uniqueness.

#### Abbreviating an object ID

To display a short ID in a build report, call `git.OpenRepository.short_id(dir, id)`, `repository.short_id(id)` or `snapshot.short_id(id)`. Pass an `ObjectId`. The result is the shortest unique lowercase prefix with at least seven digits or a `GitError`. To change the minimum, pass a final argument from 4 through 40. Other values give `InvalidRequest`. The library ignores Git configuration.

The [prefix search](#matching-an-object-id-prefix) rules and limits apply. After a successful search, an absent full name gives `MissingObject` even if another name matches the prefix. The search ignores refs. A branch or tag can have the same name as the result. Use the prefix for display only. Keep the full ID for Git commands and pins.

The length can reveal that other object names share a prefix. Show it only to callers who can see all object names in that store. Each call with a minimum below 40 scans all names in a loaded store. A local search prepares the pack indexes and lists at most one loose object directory.

On Unix, run `build/release/update short-id "$ID" 7 .git` or run `"$UPDATE" pack-short-id "$ID" 7` in the private directory with a [saved pack](#reading-several-objects-from-a-saved-pack). Supply a full lowercase ID and a decimal minimum without leading zeros. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and one complete line ending in a newline. A failed write can truncate the prefix even at exit 0.

#### Computing an object ID

Use `git.ObjectId.from_body(git.BlobKind, data)?` to compare generated bytes with a blob ID before an edit. Supply the exact bytes that Git would store. The constructor adds the object header and applies no filters. The total size of the header and body must fit in `USize`.

You can also pass `git.CommitKind`, `git.TreeKind` or `git.TagKind`. For a [GitObject](#reading-an-object-by-id), `git.ObjectId.from_body(item.kind, item.body)?` gives the same ID as `item.id`. The constructor does not check the body format or access a repository.

To try it, put the body in a stable file named `object.body` in a private directory. Run the [update example](examples/update/) there with `hash-object blob`. Use `commit`, `tree` or `tag` for other kinds. The example accepts up to 64 MiB and prints the full ID with a newline. Check for exit 0 and a complete ID before using the output.

#### Converting loose objects

Use `git.GitObject.from_body(kind, body)?` to inspect raw bytes without a repository. Supply the body without a Git header. Call `item.loose_bytes()` to get the compressed bytes for a loose object or `InvalidData` if the object exceeds a limit.

Use `git.GitObject.from_loose(bytes)?` to read one compressed object. The constructor checks the stream and header and computes the ID. Compare `item.id` with the ID you expect. Neither constructor checks the structure of the body. Use [parse](#parsing-one-object) for that.

Both conversions between a GitObject and compressed bytes allow 64 MiB of compressed data and 128 MiB of uncompressed data including the header. The decoder accepts at most 200,000 DEFLATE blocks. Two encoders can produce different bytes for the same object.

On Unix, run `"$UPDATE" encode-loose blob >object.zlib` with the [same inputs as hash-object](#computing-an-object-id). Run `"$UPDATE" decode-loose >object.bin` to read `object.zlib`. The [object-pin output format and precautions](#reading-an-object-by-id) apply.

#### Reading an object by ID

Use `git.OpenRepository.read_object(dir, id)` for a local object. In memory, use `Repository.read_object(id)` or `Snapshot.read_object(id)`. For example, a bundle can contain a blob and a tag ref that names it, with no commit to open. Supply an `ObjectId`. For example, pass the ID of a regular file from `snapshot.entries()` to read its blob. Check for `BlobKind` before using the body as file contents. The result is a `GitObject` or a `GitError`.

Authorize the ID before reading. A local object can be unreachable from any ref. A snapshot can share its store with unrelated commits. The reader does not check paths, file modes or reachability. Use `Snapshot.file` to read a regular or executable file by path.

The `id` field identifies the object. The `kind` field is `CommitKind`, `TreeKind`, `BlobKind` or `TagKind`. A tag ID selects the tag itself. The `body` field contains the exact uncompressed bytes without the type and size header. The reader does not parse the body or follow links. Treat the body as untrusted bytes.

The [local snapshot rules](#reading-one-local-snapshot) apply to directory rights and indexed reads. This call skips refs. An object absent from the selected store gives `MissingObject`. A missing delta base inside a pack gives `InvalidData`. A snapshot can omit objects that the reader used only to decode pack deltas.

On Unix, set `UPDATE` and `GIT_DIR` to the absolute paths of the executable and the Git directory. In a fresh private directory outside the worktree, run `"$UPDATE" object-pin "$ID" "$GIT_DIR" >object.bin` with a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Keep the output out of CI logs. The example writes the type, one space, the decimal body size, a newline and the body. It adds no final newline. Check the exit status and byte count. A failed write can truncate the output even at exit 0.

For a saved bundle, put `repo.bundle` in the private directory. Run `"$UPDATE" bundle-object "$ID" >object.bin` with the same precautions and output format. The ID can name any object in the bundle.

#### Reading a batch of objects

Call `git.OpenRepository.read_objects(dir, ids)` to read several objects with one set of pack indexes. In memory, use `repo.read_objects(ids)` or `snapshot.read_objects(ids)`. Supply an array of `ObjectId` values. Authorize each ID before reading. The [single object rules](#reading-an-object-by-id) apply to each request.

The result is an immutable array of `GitObject` values in request order, including duplicates. An empty request returns an empty array without accessing the directory. On failure the operation returns a single `GitError` and no objects. A missing object gives `MissingObject` even when earlier reads succeeded.

More than 1,000 IDs gives `InvalidRequest`. More than 128 MiB of uncompressed bodies gives `InvalidData`. Each occurrence counts. Local reads also share the [indexed read limits](#reading-one-local-snapshot) across the batch. Repeated IDs reuse decoded objects. A batch runs synchronously. Process one batch per actor behavior to give other actors a chance to run.

On Unix, run `"$UPDATE" objects-pin "$GIT_DIR" "$FIRST_ID" "$SECOND_ID" >objects.bin` with the same precautions as for `object-pin`. Supply 1 to 1,000 full lowercase IDs. Use a new private output file. Each record starts with the ID, type and decimal body size separated by spaces, followed by LF. Read exactly that many body bytes and one more LF. The output can contain sensitive data. Check the exit status, IDs, record count and lengths. A failed write can truncate the output even at exit 0.

#### Assembling a repository in memory

Call `git.OpenRepository.from_objects([blob; tree; commit; annotation])` with an array of [GitObject](#reading-an-object-by-id) values. You can mix objects you built, decoded from [loose bytes](#converting-loose-objects) or read from different repositories. The result is a `Repository` with no refs. You can clear or reuse the input array. The repository shares the immutable bodies. A string slice can retain a larger allocation.

Supply each object once. An empty selection is valid. Duplicate IDs or more than 100,000 objects give `InvalidRequest`. More than 128 MiB of body bytes gives `InvalidData`. Assembly skips compression, body parsing and link traversal. Treat the bytes as untrusted. Share the repository and its snapshots only with callers who can read all selected objects, including unrelated objects.

For example, `repo.at_id(annotation.id.hex)` can open a snapshot through an annotated tag. A missing commit or root tree gives `MissingObject` here. If the file's blob is missing, the snapshot can open and `view.file("VERSION")` gives `MissingObject` later. You can [compare two snapshots](#comparing-two-commits) that share objects.

On Unix, save each loose object in a stable regular file named with its full lowercase ID followed by `.zlib` in a private directory. Run `"$UPDATE" loose-file TIP path=PATH [OTHER_ID ...] >file.bin`. Supply the commit or tag ID once as `TIP`. List each other required object, including any intervening tags, the commit if needed, the trees on the path and the blob. Before launch, validate each ID as 40 lowercase hexadecimal digits and prefix the repository path with `path=`. Use `path=--ponyhelp` for a file named `--ponyhelp`. Reject arguments starting with `-pony` or `--pony` because the runtime can remove them before `Main` reads the arguments. Use a fresh output file. The example checks each ID against the decoded object and writes the raw file bytes. Require exit 0 and verify the output against the expected blob ID. A failed write can truncate the output.

Use this example for small selections. It decodes all files in one actor message, so temporary storage can accumulate. The example accepts up to 1,024 objects including the tip and 64 MiB of compressed input in total. The [loose object limits](#converting-loose-objects) apply to each file. The example checks the total body size after each decode. It can inflate another 128 MiB before rejecting a selection over the limit.

#### Supplying names for stored objects

Use `repo.with_refs(names)` to pair a saved pack or object selection with a set of direct IDs. For example, if you saved the names from an advertisement along with the objects, you can [find the nearest tags](#finding-the-nearest-tags) offline.

```pony
match repo.with_refs(names)
| let named: git.Repository => named.nearest_first_parent_tags("HEAD")
| git.InvalidRequest => git.InvalidRequest
end
```

Supply a mutable or immutable `Map[String, git.ObjectId]` from `collections`. The result has only the supplied names. An empty map clears them all. The original repository keeps its refs. The call copies the map and keys and shares the objects. You can reuse the result after changing the input map.

Use up to 100,000 full ref names of at most 1,024 bytes each, plus an optional `HEAD`. The keys alone can take 102,400,004 bytes before allocation overhead. Invalid names, zero IDs or too many entries give `InvalidRequest`. Reject duplicates before inserting them into your map. The names are independent. For example, `refs/x` and `refs/x/y` can coexist in memory. There is no symbolic resolution.

Use the tag object ID for an annotated tag. Any object kind is valid. The call does not look up objects or check their contents. A later query can return `MissingRef` for an omitted name or `MissingObject` for an absent object.

**Verify the names and direct IDs independently before any update.** A supplied branch can enable `Snapshot.edit`. A supplied tag can produce a `TagRef` for replacement or deletion. Neither proves what a server advertised. Matching names and IDs can give `RefsUnchanged` from `refresh_bundle` even when objects are missing. Use a verified complete bundle for refresh. Removing names leaves every stored object accessible by ID.

For the [update example](examples/update/), put `objects.pack` in a private directory on Unix. Include the annotation and its target. Supply the commit ID as `TIP` and the direct tag object ID as `TAG`. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" pack-nearest-tags HEAD "HEAD=$TIP" "refs/tags/v1=$TAG"
```

Pass the starting name and one or more `NAME=ID` assignments. To select tags by prefix, put `prefix=v` between the start and the first assignment. Supply all the names you need, including the start even if it falls outside the prefix. The final equals sign separates the name from its full lowercase ID. The operating system can limit the argument list. Use the [nearest tag output rules](#finding-the-nearest-tags).

#### Reading several objects from a saved pack

Use `git.ReadPack.repository(pack)` to decode a self-contained pack once. The result is a `Repository` with no refs or `InvalidData`. Empty packs and packs without commits are valid. The [pack limits](#limits) apply. Only share the repository with callers who can read every object in the pack.

Call `repo.read_object(id)` for an exact object or `repo.at_id(hex)` for a snapshot at a commit or an annotated tag that resolves to a commit. Only the snapshot needs the root tree. Use `repo.peel_object(id)` for tags that point to blobs or trees. You can select several commits from the same repository. A lookup can fail if an object is missing. Named lookups such as `repo.snapshot("HEAD")` give `MissingRef`.

Call `repo.object_ids()` to list every nonzero ID in the store in ascending hexadecimal order. The list can include objects that no ref reaches. The store can omit objects from the original repository. Run `"$UPDATE" pack-ids` with `objects.pack` in the private directory for one full ID per line. Require exit 0. A failed write can truncate output even at exit 0. Use `repo.object_ids()` when you need the complete list. Share the list only with callers who can see every object ID in the store.

To inspect one object, put `objects.pack` in the private directory. Run `"$UPDATE" pack-object "$ID" >object.bin` with the [same precautions and output format](#reading-an-object-by-id) as `object-pin`.

#### Reading history without trees

Use a `Repository` to read history even when the store contains no trees. Grant access only to callers who can read the whole store. Pass an `ObjectId` or an exact key from `repo.refs` as the target. A string always selects a ref. Use `git.ObjectId.from_hex` for a saved ID. A missing name gives `MissingRef`. A missing object gives `MissingObject` when a walk needs it.

- `repo.info(target)` follows annotated tags and [reads the commit](#inspecting-a-commit). The tree and parent objects can be absent.
- `repo.tag_info(target)` [reads one annotation](#inspecting-an-annotated-tag) without following it. A non-tag object gives `None`.
- `repo.resolve_ancestor(target, "^2")` follows tags at the start and selects the second parent. It uses the same [suffix rules](#selecting-an-ancestor) as a snapshot.
- `repo.first_parent_log(target, 10)` returns [one page of history](#following-the-first-parent). To resume, use the first parent ID of the last record. Stop at a record with no parents.

A named tag can start a log. A saved pack has no refs unless you [supply names](#supplying-names-for-stored-objects). If you saved the tag ID, call `repo.info(tag_id)` and pass the resulting `CommitInfo.id` to `repo.first_parent_log`. A tag ID passed directly to the log gives `Unsupported`. This rule keeps the log from following a tag in place of a parent commit.

When `info`, `resolve_ancestor` and `first_parent_log` follow tags, they use only the `object` header of each tag. They can follow up to 32 tags. A history read can succeed when `tag_info` rejects the same tag. To check the tag headers and declared target types, call [`repo.peel_object(tag_id)`](#following-annotated-tags) and check for `CommitKind`.

With `objects.pack` in the private directory, run `"$UPDATE" pack-log "$COMMIT_ID" 10`. Before launch, check that the commit ID has 40 lowercase hexadecimal digits. Check the exit status and [output format](#following-the-first-parent). Use the library when you need the complete page.

#### Comparing histories without trees

With a `Repository`, you can check whether a build includes a fix or list the commits since the previous build. The [same access and tag rules](#reading-history-without-trees) apply. The walks use the stored parent links.

Use `repo.reachable_commits(target)` to [list the full history](#listing-reachable-commits) of one ref or ID. The walk requires a nonzero tree ID in each commit.

Use `repo.includes(target, ancestor)` to check whether the selected commit equals or descends from `ancestor`. The target can be a ref name or an ID. Pass a commit ID for the ancestor. The walk follows tags only for the target. A match gives `true` even if a parent on another line is absent. Without a match, a missing parent gives `MissingObject`. Only a complete search can give `false`. Use this method for reachability. It accepts an all-zero tree ID in a commit header. The three methods below reject that ID with `InvalidData`.

For these methods, pass two object IDs. Both can name annotated tags.

- `repo.compare_history(local, upstream)` returns the [ahead and behind counts](#counting-commits-ahead-and-behind) and all best common ancestors.
- `repo.merge_bases(left, right)` returns all [best common ancestors](#finding-merge-bases) in unspecified order.
- `repo.commit_range(base, tip)` lists the [commits in the range](#listing-commits-in-a-range) `base..tip`. Children precede their parents.

Equal commit IDs need no parent walk. Otherwise supply both histories for counts and merge bases. For a range, supply the base history and the tip history up to the shared commits. A missing required commit gives `MissingObject`. Each side allows 100,000 commits and 500,000 parent links.

With `objects.pack` in the private directory, run `"$UPDATE" pack-ahead-behind "$LOCAL" "$UPSTREAM"` for two decimal counts separated by a space. Run `"$UPDATE" pack-range "$BASE" "$TIP"` for one commit ID per line. Before launch, check that each ID has 40 lowercase hexadecimal digits. The runtime can consume options before the example checks the arguments. Check the exit status. A failed write can truncate the output even at exit 0. Use the library when you need the complete result.

#### Writing a pack of selected objects

Call `git.WritePack(objects)` with an array of [GitObject](#reading-an-object-by-id) values to keep only the objects you choose. For example, a build can save two blobs for an offline comparison. The writer preserves order and writes a full record for each object. An empty array gives a 32-byte pack.

The result is a binary `String`, `InvalidRequest` for repeated IDs or more than 100,000 objects, or `InvalidData` for a size or block limit. The [pack limits](#limits) apply. Compression runs synchronously. A selection can produce a larger pack than the original because the writer does not use deltas.

The writer copies raw bodies without parsing them or following links. Use [ReadPack.repository](#reading-several-objects-from-a-saved-pack) to reopen the pack. Selecting a commit and its root tree can let you open a snapshot even when a later file lookup gives `MissingObject`. Keep this pack separate from the [refresh cache](#refreshing-one-saved-pack). Share the new pack only with callers who can read every selected object.

On Unix, put `objects.pack` in a private directory. Run `"$UPDATE" select-pack "$ID1" "$ID2" >selected.pack` with one or more distinct full lowercase IDs. Use a fresh output file. Redirecting to `objects.pack` would truncate the input. Validate each ID before launch so the runtime cannot consume an argument as an option. Check for exit 0. Reopen the result and compare its IDs with the requested selection. A failed write can truncate output even at exit 0.

#### Parsing one object

Call `item.parse()` on a [GitObject](#reading-an-object-by-id) to inspect the body you already have. The call needs no access to the repository. For example, you can read the tree ID from a commit even when the tree is missing.

| Object kind | Result | `parse-pin` output |
| --- | --- | --- |
| `CommitKind` | `CommitInfo` for this commit | Root tree ID and newline |
| `TagKind` | `TagInfo` for this tag | Immediate target ID and newline |
| `TreeKind` | `Array[Entry] val` with the immediate children in tree order | NUL-terminated records as in [`entries-pin`](#listing-one-local-directory) |
| `BlobKind` | The original body as a `String` | Decimal byte count and newline |

The parser returns `InvalidData` if the corresponding reader rejects the format. A tree can have up to 100,000 entries. The reader rejects names such as `..` and `.git`. A tree entry can contain the all-zero ID, which `ObjectId.from_hex` rejects.

Parsing leaves the raw body available. The result can retain the entire body. Treat all fields as untrusted. Parsing checks neither signatures nor linked objects.

On Unix, use `"$UPDATE" parse-pin "$ID" "$GIT_DIR"` with the same precautions as `object-pin`. Keep raw names out of logs. The output omits the object kind. Check `GitObject.kind` or use `object-pin` if you need it.

#### Following annotated tags

Use `git.OpenRepository.peel_object(dir, id)`, `repo.peel_object(id)` or `snapshot.peel_object(id)` to get the first commit, tree or blob. For example, a tag can point to another tag that names a release file. Check for `BlobKind` before using the result as file contents. For a non-tag ID the result is the same as [read_object](#reading-an-object-by-id).

Authorize access to the entire chain. Each tag can name an object outside the history you selected. The local reader skips refs and shares one indexed read budget across the chain. A missing target gives `MissingObject`.

The reader checks each tag as in [tag_info](#inspecting-an-annotated-tag). It also checks the declared type against the next object. A mismatch, an invalid tag or more than 32 tags gives `InvalidData`. The reader does not verify signatures or parse the final body.

On Unix, use `"$UPDATE" peel-pin "$ID" "$GIT_DIR"` with the same precautions as `object-pin`. Check for exit 0 and a full lowercase ID followed by a newline.

#### Building a commit

Call `git.CommitTree(tree, parents, author, message)` to create one [GitObject](#reading-an-object-by-id) of kind `CommitKind`. Supply the ID of the result tree. Use `[]` for a root or an array of parent IDs in the order you want. For a merge, compute the result tree first. This call records the parents and tree you supply. It does not merge files, write a ref or check the linked objects.

For example, with a [CommitInfo](#inspecting-a-commit) named `tip`, call `git.CommitTree(tip.tree, [tip.id], author, message where committer = bot)` to record a child with the same tree. Use a `git.Signature` for each identity. The committer defaults to the author. If you [write a pack](#writing-a-pack-of-selected-objects), include any linked objects the recipient needs. To include the [staged trees](#building-the-staged-trees), use `staged.root.id` for the commit and add `staged.objects` to the pack selection.

The writer preserves the message bytes, including any final newline. It returns `InvalidRequest` for a zero ID, duplicate parents, more than 100,000 parents, an empty message, a NUL byte in the message or a commit body over 64 MiB. Git's `commit-tree` can drop duplicate parents, accept empty messages or recode invalid UTF-8. Loose objects and packs have separate size limits.

On Unix, save the message in a stable regular file named `commit.message` in a fresh private directory. Run `"$UPDATE" commit-tree TREE [PARENT ...] >object.body` with full lowercase IDs. Before launch, check that each ID contains exactly 40 lowercase hexadecimal digits. The runtime can consume an option in place of a parent. The example uses `CI Bot <ci@example.org> 1700000000 +0000` for both identities. It writes the raw commit body. Require exit 0. A failed write can still truncate `object.body`. The expected length in bytes is 146 plus 48 per parent plus the message length. Verify the tree, ordered parents, identities, blank line and exact message bytes before you run `"$UPDATE" hash-object commit` to compute the ID.

#### Reusing an identity header

To keep the original author when you record a change with a different committer, call `git.Signature.from_header(tip.author)?`. Pass the result to [CommitTree](#building-a-commit) with an explicit committer. You can also supply `tip.committer` or the string from `TagInfo.tagger`. The constructor preserves the bytes, including `-0000`. It checks syntax only. Verify the source and your authority to use the identity before you attribute a change.

Supply `Name <email> seconds ±HHMM` without a header name or final LF. The constructor raises an error for an invalid [date](#reading-commit-dates) or identity. Each of the name and email fields must contain 1 to 1,024 bytes. Exclude leading and trailing spaces, ASCII control bytes, DEL and angle brackets. The readers can return header values that the constructor rejects.

On Unix, follow the [commit example](#building-a-commit) and save the author value in a second stable regular file named `commit.author`. Omit the final LF. Run `"$UPDATE" commit-tree-author TREE [PARENT ...] >object.body`. The example uses the supplied author and the same CI bot as committer. Expect 106 bytes plus the author length, 48 bytes per parent and the message length. Apply the same argument and output checks. Keep the files private. They can contain personal data.

#### Inspecting a commit

Use `OpenRepository.info(dir, "HEAD")` to read a commit from a stable local repository. Supply the same rights as for `OpenRepository.file`. A string selects HEAD or a full ref name. An `ObjectId` skips ref discovery. Both forms follow annotated tags. The reader uses pack indexes and skips tree and parent traversal. It can still need other objects as delta bases.

Use `snapshot.info()` for the commit of an open snapshot. Pass an explicit commit ID to inspect another commit in the same store. An explicit tag ID here returns `Unsupported`. A missing parent returns `MissingObject` when you try to read it. Shallow fetches and indexed snapshots can omit history.

```pony
use git = "git"

primitive FirstParent
  fun apply(view: git.Snapshot): (git.CommitInfo | None | git.GitError) =>
    match view.info()
    | let tip: git.CommitInfo =>
      try view.info(tip.parents(0)?) else None end
    | let err: git.GitError => err
    end
```

`CommitInfo` gives the commit ID, tree ID and parent IDs in commit order. A root has no parents. The reader expects a tree, up to 100,000 parents, an author and a committer in that order. It skips optional headers such as signatures. It returns `InvalidData` for missing required headers or a missing blank line before the message. The reader preserves the raw author and committer values, including any dates, and all message bytes. It does not verify identities or signatures.

Call `(let subject, let body) = info.message_parts()` to split the message. The subject is the first nonblank paragraph. LF ends a line. The method removes trailing spaces, tabs and carriage returns from each subject line. It joins the lines with one space. A line that contains only those whitespace bytes or no bytes is blank. The body starts at the first nonblank line after the paragraph and keeps all remaining bytes. A blank message gives two empty strings. The original `message` stays unchanged.

The method preserves embedded NUL bytes and does not convert encodings. Git can store a message with NUL through `git hash-object --literally`, but `git show` can stop at the first NUL. Treat both parts as untrusted bytes. They can contain control characters.

On Unix, pass `local-message-pin ID .git` to the [update example](examples/update/) to print the subject, one LF and the body. An annotated tag ID selects the commit it names. Use `local-info HEAD .git` or `local-info-pin ID .git` to print the commit, tree and parent IDs on one line, then the author and committer on separate lines, then the original message.

For either pinned command, supply a nonzero ID of 40 lowercase hexadecimal digits. For all three commands, treat the output as untrusted bytes. Keep it out of CI logs. Reject arguments that start with `-pony` or `--pony` before launch. Check the exit status. A failed write can truncate the message even at exit 0. Use the library directly when you need the complete message.

#### Writing a UTC offset

Use `git.Signature.with_offset_minutes(name, email, seconds, offset_minutes)?` for an author, committer or tagger. Supply the same Unix seconds as for `git.Signature(name, email, seconds)?`. The offset changes the local time shown for that instant. It leaves the seconds unchanged. Supply signed minutes east of UTC from -1,439 to 1,439. For example, -210 minutes gives `-0330` and -330 minutes gives `-0530`. The constructor rejects offsets outside this range.

You can reuse `seconds` and `offset_minutes` from a [GitTime](#reading-commit-dates). Both constructors write zero as `+0000`. Rebuilding an identity that used `-0000` changes the bytes and can change the object ID. To preserve the original spelling, [reuse the header](#reusing-an-identity-header). Keep the original object for an exact copy.

Try `commit-tree-offsets` in place of [commit-tree](#building-a-commit). The example uses -210 minutes for the author and 345 minutes for the committer. The headers contain `1700000000 -0330` and `1700000000 +0545`. The same input checks and body length calculation apply.

#### Reading commit dates

Use `info.committer_time()` to read the date from the committer header. Use `info.author_time()` for the author header. A rebase can preserve the author date and change the committer date. Neither date proves when a change occurred. Clocks can disagree and a parent can have a later date than its child.

Each method returns a `GitTime` or `InvalidData` independently. Compare `seconds` directly with a Unix timestamp. The signed `offset_minutes` gives the local offset east of UTC. For example, `-0330` gives -210 minutes. Both zero offsets give 0.

The reader expects a space after the first `>`, an unsigned decimal `U64` without leading zeros, a space and a signed four-digit offset. It accepts hours from 00 to 23 and minutes from 00 to 59. Git can store other values. Use the raw fields on `CommitInfo` to inspect them.

On Unix, run the [update example](examples/update/) with `local-times HEAD .git` or `local-times-pin ID .git`. It prints seconds and offset minutes on one line for the author, then one for the committer. It checks both dates before printing. Reject arguments that start with `-pony` or `--pony` before launch. Require exit 0 and exactly two newline-terminated lines. Each line must contain two decimal integers separated by one space.

#### Selecting an ancestor

Use `git.OpenRepository.resolve_ancestor(dir, "HEAD", "^2~1")` to select the first parent of a merge's second parent. Pass HEAD, a full ref name or an `ObjectId` as the target. The reader follows annotated tags at the start. Use the [directory rights and indexed read limits](#reading-one-local-snapshot). The walk shares one read budget and skips the whole-pack checksum.

Use `snapshot.resolve_ancestor("^2~1")` to start at the snapshot commit. To start at another commit in the same store, pass its ID as the second argument. An explicit tag ID here gives `Unsupported`. Indexed snapshots from `OpenRepository.snapshot` and `at_id` omit parent history. Use `OpenRepository.resolve_ancestor` for local history.

Supply a nonempty suffix separately from the target. Use `^N` to select parent N in commit order, starting at 1. Use `~N` to take N first-parent steps. Both operators default to 1. Zero keeps the current commit. You can chain operators and use leading zeros. Allow 4,096 bytes, decimal numbers up to 100,000 and at most 1,000 steps in total. An invalid suffix gives `InvalidRequest`.

Both methods return an `ObjectId`, `None` or a `GitError`. A parent number beyond the parent list gives `None`. A recorded parent whose object is absent gives `MissingObject` if you select it. The reader [inspects each commit](#inspecting-a-commit), including the final one. It follows stored parents even at a shallow boundary. More than 500,000 parent IDs across visited commits gives `InvalidData`.

On Unix, run `build/release/update ancestor HEAD .git 'suffix=^2~1'` or `build/release/update ancestor-pin "$ID" .git 'suffix=~3'` with a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Check the exit status. Expect one commit ID and a newline, or a single newline for `None`.

#### Following the first parent

Use `snapshot.first_parent_log(limit)` to read the snapshot's commit and follow the first parent of each commit. A merge contributes one record with all its parent IDs. The walk skips the histories of the other parents. Commit dates do not affect the order.

On Unix, call `git.OpenRepository.first_parent_log(dir, target, limit)` to share the pack indexes across a page. Use a stable Git directory with the same [rights and indexed read limits](#reading-one-local-snapshot) as for other indexed reads. The walk follows stored parent links and ignores shallow markers, grafts and replacement refs. A full ref name or `HEAD` can lead through annotated tags. An explicit `ObjectId` must name a commit in both APIs. A tag ID gives `Unsupported`. To start from a tag ID, use `git.OpenRepository.info(dir, id)` and pass the resulting commit ID.

Both methods return an immutable array of `CommitInfo` or a `GitError`. Choose a limit from 1 to 1,000. Other limits give `InvalidRequest`. A page with more than 500,000 parent IDs gives `InvalidData`. Each page stops at the root or the limit. If a required commit is absent, the entire call returns `MissingObject`. A page that ends before the absent commit can still succeed.

To continue, check the last record's parents. An empty array means you reached the root. Otherwise, pass the first parent ID to `snapshot.first_parent_log(limit, id)` or use it as the local target. Keep that ID instead of reading a branch name again. The branch can move between calls.

The [update example](examples/update/) accepts `first-parent HEAD .git 10` or `first-parent-pin ID .git 10`. It prints one commit ID per line. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and one to ten complete lines for these commands. Each line must contain 40 lowercase hexadecimal digits and a newline. A failed write can truncate the output on a line boundary even at exit 0. Use the library when you need the complete page or the parent IDs for the next page.

#### Finding the nearest tags

To find the nearest tagged commit, call `repo.nearest_first_parent_tags("HEAD")` or `git.OpenRepository.nearest_first_parent_tags(dir, "HEAD")`. The walk checks the starting commit and follows first parents until a tag matches. It ignores dates and tags on merged branches outside that line. By default, any tag on that line ends the search.

If you publish tags such as `v1` and use `release-1` to trigger a job, call `repo.nearest_first_parent_tags("HEAD" where tag_prefix = "v")`. The walk skips the trigger. Both methods match the literal bytes of `tag_prefix` immediately after `refs/tags/` in the ref name. The name inside an annotation can differ. Matching is case sensitive. An empty prefix selects all tags. A prefix can include a slash or end in a dot. The search treats `*` literally. It does not remove `refs/tags/` from your prefix.

- A `TaggedCommit` gives the commit ID in `commit` and the number of first-parent links in `distance`. An exact match has distance zero. The `names` array contains all matching full tag ref names in byte order. Choose between aliases in your application. Treat names as untrusted bytes.
- `None` means no selected tag leads to a commit on the first-parent line. Check that the repository has the tags you expect. A saved pack alone has no refs. A symbolic ref with no target name in the local repository contributes no match.
- A `GitError` means the search failed. A missing ref name gives `MissingRef`. A missing object that the search needs gives `MissingObject`.

Use the same targets, directory and rights as for [first-parent history](#following-the-first-parent). A pinned ID must name a commit. A tag ID gives `Unsupported`. A pin fixes the start only. Each local call reads the refs again. A `Repository` keeps the names it had when you opened it.

The search checks the starting commit and all matching resolved tag refs, even for an exact match. The prefix does not restrict the starting name. Local calls still read the complete ref table. A partial pack can omit objects that only excluded tags need. The search applies the [annotation checks](#following-annotated-tags) to every tag it follows, including a named start. A malformed annotation or wrong declared kind gives `InvalidData`. The search ignores tags that lead to blobs or trees after checking the target kinds. All local reads share one indexed budget. Any selected tag can cause an error or exhaust the budget.

Only visited commits need valid commit bodies. If no selected tag leads to a commit, the search stops at the start. Otherwise it stops at a match or the root. Allow 100,000 commits and 500,000 parent links. Count all parents of each visited commit, including the match. Exceeding either limit gives `InvalidData`.

Run the [update example](examples/update/) with `nearest-tags HEAD .git` or `nearest-tags-pin ID .git`. Append `prefix=v` to either command to select tags that start with `v`. Reject arguments starting with `-pony` or `--pony` before launch. On Unix, capture output as bytes. Keep untrusted names out of logs. A match prints the commit ID, a space and the distance on the first line. Each name follows on a separate line. No match gives empty output. Require exit 0. A failed write can truncate output even at exit 0. Use the library when you need a complete result.

#### Finding changes to one path

To find changes to a manifest on a release branch, call `snapshot.path_history("bundle.json", 100)` or `git.OpenRepository.path_history(dir, "refs/heads/release", "bundle.json", 100)`. For local history, use `OpenRepository.path_history` directly. The snapshots from `OpenRepository.snapshot` and `at_id` omit parents. Both `path_history` methods use the [first-parent walk](#following-the-first-parent) and its rules for targets. The result is a `PathHistory` or a `GitError`.

For a repository in memory, call `repo.path_history(target, "bundle.json", 100)`. A ref name can lead through annotated tags. An `ObjectId` must name a commit. Include the commits and the trees along the path. You can omit blobs. The pack reader decodes all objects in the pack before the walk. Grant access to the repository only to callers who can read every object in it.

The limit counts commits examined. Choose 1 to 1,000. Read `page.changes` for the matching commit IDs in traversal order. If `page.next_commit` is an `ObjectId`, use it as the third argument to `snapshot.path_history` or as the target for the next repository call. Continue even when `changes` is empty. Stop at `None`.

A commit appears in `changes` if the mode or object ID at the literal path differs from its first parent. A root adds every path it contains. A missing component or a file above the path means absence. A directory change counts even if only a descendant changed. The walk includes links and submodules. It does not follow renames, expand wildcards or read file contents. Supply up to 64 nonempty components separated by `/`, at most 4,096 bytes in total. Exclude NUL, `.`, `..` and any case variant of `.git`. An invalid path or limit gives `InvalidRequest`.

The walk reads one extra parent when available to compare the last commit. The 500,000 parent ID limit includes this extra commit. A page allows 128 MiB of tree bodies and 1,000,000 entries across all trees, including repeated visits. A single tree can use all 1,000,000 entries. Local indexed reads also share a 128 MiB decoding limit across commits, trees, delta instructions and results, including delta bases. Excess gives `InvalidData`. A missing commit or required tree gives `MissingObject` for the whole page.

Run the [update example](examples/update/) with `path-history HEAD .git 100 bundle.json` or `path-history-pin ID .git 100 bundle.json`. For a saved pack, set `UPDATE` to the absolute path of the executable. Run `"$UPDATE" pack-path-history "$COMMIT_ID" 100 bundle.json` in a private directory with `objects.pack`. Check that the commit ID has 40 lowercase hexadecimal digits. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0. Each matching ID occupies one line. A final `next=ID` line gives the continuation when available. A failed write can truncate the output even at exit 0. Use the library when you need a complete page.

#### Tracing line origins

To find the commit that introduced each line of a manifest, call `git.OpenRepository.line_origins(dir, "HEAD", "bundle.json", 100)`. In memory, use `repo.line_origins(target, "bundle.json", 100)` or `snapshot.line_origins("bundle.json", 100)`. Use the [path history](#finding-changes-to-one-path) rules for paths and targets. Include the history and the file contents. Local snapshots can lack parents.

The result is a `LineOrigins` or a `GitError`. Read the file at `page.tip` even if the ref moves. Check that read separately. The file reader permits 100,000 tree entries along the path. On a larger tree the file read can return `InvalidData` even when the line origin search succeeds. Each entry in `page.lines` corresponds to one line of that file in order. An `ObjectId` identifies the commit. A `None` entry needs more history. While `page.next` contains an `OriginCursor`, call `git.OpenRepository.resume_line_origins(dir, cursor, 100)` or `resume_line_origins(cursor, 100)` on the repository or snapshot. Use the same object history. Each page replaces the previous result.

Choose a limit of 1 to 1,000 first-parent steps per call. A page stops after comparing one pair of different blobs. Check `page.edges` for the number of steps taken, including changes to the executable bit alone. An empty file needs no steps. Give other actors time to run between pages.

The walk assigns inserted lines to the child commit. It ignores mode changes between regular and executable files. At a root, the remaining lines belong to the root. If the parent lacks a regular file at this path, the remaining lines belong to the child. Renames and copies start new histories at new paths. At a merge, lines from another branch can belong to the merge commit. Repeated or reordered lines can align differently from Git's blame output.

The tip must contain a regular file. An absent path gives `MissingPath`. A different file type gives `InvalidRequest`. A missing required object gives `MissingObject`. Each page has the tree and parent ID limits of path history. The local decoding limit includes blobs. The [line comparison limits](#comparing-lines) apply to each comparison. The byte and line limits also apply to the tip. Exceeding a limit on data gives `InvalidData`.

Run the [update example](examples/update/) with `origins-pin ID .git 100 bundle.json`. Use a commit ID with 40 lowercase hexadecimal digits. Reject arguments starting with `-pony` or `--pony` before launch. The example spends up to 100 steps across pages. It prints one ID or `?` per line. Require exit 0. A failed write can truncate output even at exit 0. Use the library when you need every line.

#### Building an annotated tag

Use `git.WriteTag(obj.id, obj.kind, "refs/tags/releases/v1", tagger, message)` to build a tag without creating a ref. Supply a `git.Signature` for the tagger. If you have only the direct target ID and kind, you can supply them without reading the object. Check that the target exists and matches the kind. For a nested tag, use the ID of the inner tag and `git.TagKind`.

Use a full tag ref. The writer removes one `refs/tags/` prefix for the internal name. It uses the library's ref rules. For example, it accepts `refs/tags/-release` even though Git's `tag` command rejects the short name `-release`. The result is a [GitObject](#reading-an-object-by-id) of kind `TagKind`. The writer returns `InvalidRequest` for a zero target ID, an invalid tag ref, a ref over 1,024 bytes or a tag body over 64 MiB. Handle `InvalidData` separately if the [loose encoding](#converting-loose-objects) or [pack](#writing-a-pack-of-selected-objects) exceeds its limits.

The standalone writer keeps every message byte. It accepts empty messages and NUL bytes. [Snapshot.annotate](#publishing-a-version-tag) rejects both. A [TagInfo](#inspecting-an-annotated-tag) message can contain a signature. Changing the headers can invalidate it. Keep the original object for an exact copy.

On Unix, save the message in a stable regular file named `tag.message` in a fresh private directory. Run `"$UPDATE" make-tag KIND ID REF >object.body`. Before launch, check that the kind is `blob`, `tree`, `commit` or `tag`, the ID has 40 lowercase hexadecimal digits and the ref is a full tag ref. The Pony runtime can remove options such as `--ponymaxthreads` before `Main` reads the arguments. The example uses `CI Bot <ci@example.org> 1700000000 +0000` as the tagger. Require exit 0. A failed write can still truncate the body. Verify the direct target, kind, internal name, tagger, blank line and message bytes before running `"$UPDATE" hash-object tag`.

#### Inspecting an annotated tag

Use `git.OpenRepository.tag_info(dir, target)` to inspect a tag. A `String` always selects a ref. Pass `HEAD` or a full ref name. For a direct ID, pass an `ObjectId` such as `git.ObjectId.from_hex(hex)?`. `OpenRepository.tag_info` uses the same [directory rights and indexed read limits](#reading-one-local-snapshot) as `OpenRepository.info`. In memory, use `snapshot.tag_info()` for the direct tip or `snapshot.tag_info(id)` for another object in its store.

The result is a `TagInfo`, `None` for a non-tag object such as the commit at a lightweight tag, or a `GitError`. A missing object gives `MissingObject`. The reader expects object, type and tag headers, an optional tagger header and a blank line before the message. Other layouts give `InvalidData`.

Use `info.id` for the tag object ID and `info.target` for the ID recorded in the object. The reader does not follow the target. The declared `target_kind` can be `CommitKind`, `TreeKind`, `BlobKind` or `TagKind`. For a nested tag, pass the target ID to the same method to inspect the next object. Limit the number of calls. Each local call opens the pack indexes again. The 32-level limit on peeling does not apply to a sequence of separate reads. The declared kind can be wrong. The internal name can differ from the ref name.

Treat the name, tagger and message as untrusted bytes. The message includes any signature. The library does not verify it. Use `info.tagger_time()` for the [date](#reading-commit-dates). It gives `None` for an absent tagger and `InvalidData` for a malformed date.

On Unix, the [update example](examples/update/) accepts `local-tag refs/tags/v1 .git` or `local-tag-pin ID .git`. Reject arguments that start with `-pony` or `--pony` before launch. Check the exit status. The example writes the raw tag body for an annotated tag and nothing for other objects. Keep this output out of logs. A failed write can truncate the output even at exit 0. Use the library to distinguish a non-tag from missing output.

#### Comparing two commits

Use `git.DiffTrees(base, tip)` to compare two snapshots. They can come from different repositories. To compare two object IDs in one stable Git directory, use `git.OpenRepository.diff(dir, base_id, tip_id)`. Both IDs can name commits or annotated tags that lead to commits. Use `OpenRepository.refs` to look up IDs by name.

Use `repo.diff(base_id, tip_id)` for two commits in one `Repository`. Authorize access to the whole store. The reader follows up to 32 tags per side using only their `object` headers. It reads the `tree` header of each commit. A raw tree ID gives `Unsupported`. If both commits name the same tree, the result is empty even when the tree is missing. Two all-zero tree IDs also give an empty result. Different roots can have the same leaves. For example, adding an empty directory changes the root ID and produces no changed paths.

All three calls return an immutable array of `TreeChange` or a `GitError`. Each change gives a repository-relative path and the entries before and after the change. For an addition, `before` is `None`. For a deletion, `after` is `None`. When both entries exist, compare their modes and IDs to see what changed. The comparison does not detect renames. Moving a file to a previously absent path gives a deletion and an addition. Replacing a file with a directory deletes the file and adds each leaf under the directory. Links and submodules count as leaves.

Changes come in path byte order. The comparison skips equal trees. It needs no file contents. A missing tree on a changed path gives `MissingObject`. The [indexed reader](#reading-one-local-snapshot) uses the same rights and shares one read budget across both commits and any required delta bases.

Each side can visit up to 100,000 entries and 128 MiB of tree data. Each visit counts, even when several paths share one tree. Constructed paths, including directory prefixes, can total up to 16 MiB across both sides. Each path can have up to 64 components and 4096 bytes. Exceeding a limit gives `InvalidData`.

On Unix, run `build/release/update diff-pins "$BASE_ID" "$TIP_ID" .git` for a local repository. For a saved pack, set `UPDATE` to the absolute path of the executable. Put `objects.pack` in a fresh private directory. From that directory, run `"$UPDATE" pack-diff "$BASE_ID" "$TIP_ID" >changes.bin`. Before launch, check that each ID has 40 lowercase hexadecimal digits and is nonzero. Reject arguments starting with `-pony` or `--pony`. The example writes three NUL-terminated fields per change. The first two give the old and new entries. Each contains the mode, a space and the ID, or an empty field for an absent entry. The third contains the raw path. Keep these bytes out of CI logs. Check the exit status and verify the output. A failed write can truncate the output even at exit 0. Use the library when you need every change.

#### Identifying exact renames

Pass one complete [tree comparison](#comparing-two-commits) or [staged comparison](#comparing-staged-changes) to `git.ExactRenames(changes)`. Do this before you filter by path. If two deleted files have the same contents, filtering one out can make the remaining file look like the only possible source. The library cannot verify the origin or completeness of a list.

The result is an immutable `Array[(git.TreeChange | git.ExactRename)] val` or `InvalidRequest`. Each `ExactRename` holds two original changes. Read the old path from `deletion.path` and the new path from `addition.path`. The pair takes the position of the addition. The deletion no longer appears separately. All other changes stay in order. The input stays unchanged.

By default, a match requires exactly one deletion and one addition with the same nonzero object ID and file type. A regular file can gain or lose the executable bit. Links match links and submodules match submodules. A change at a single path stays intact even when the file type changes. No file contents are necessary.

Use `git.ExactRenames.prefer_basename(changes)` if you want to pair ambiguous matches. For each addition in path byte order, the method considers the first 100 unused deletions with the same nonzero object ID and file type in path byte order. It selects the first whose final path component matches byte for byte. If none has that name, it selects the first candidate.

For example, delete `a/x` and `b/y` and add `c/z` and `d/x`, all with the same ID and type. The first addition, `c/z`, takes `a/x`. This leaves `b/y` for `d/x`. Reverse the comparison and `a/x` takes `d/x` because their names match. To trace a new path to its source, find the pair by `addition.path` in the original comparison and read `deletion.path`.

A pair indicates a possible file move within the compared roots. It does not establish that a whole directory moved. Both methods leave edited moves unpaired. Git can use similarity to find these moves with `git diff -M`. Account for that difference when a CI rule makes exceptions for renamed files.

Supply up to 200,000 changes in strictly increasing path byte order with at most 32 MiB of paths. Duplicate paths, out-of-order paths and excess input give `InvalidRequest`.

On Unix, run `build/release/update exact-renames "$BASE_ID" "$TIP_ID" .git >changes` with the same inputs as `diff-pins`. Substitute `match-renames` for `exact-renames` to use the basename preference. Both commands report pairs as `R100`. The output of `match-renames` does not distinguish ambiguous pairs from unique pairs. Use a new private file and check the exit status. A failed write can truncate the listing even at exit 0. Use the library when you need every change. Each field ends with a NUL byte. A rename has three fields in order, `R100`, old path and new path. Other records contain a status and one path. The status is `A` for addition, `D` for deletion, `M` for modification or `T` for type change. Paths can contain control bytes. Keep the file out of logs.

#### Scoring file similarity

Use `git.BlobSimilarity(before, after)` to rank possible moves after an edit. For a deletion and an addition, read the deleted file from the old snapshot and the added file from the new snapshot. Supply the raw bytes of both files. Handle a missing file or a read error separately. An empty string represents an empty file.

```pony
match \exhaustive\ git.BlobSimilarity(before, after)
| let score: git.SimilarityScore => env.out.print(score.percent().string())
| git.InvalidData => env.err.print("Each file must fit in 16 MiB.")
end
```

The result gives `points` from 0 through 60,000. Use points for ranking. The `percent()` method rounds down to a whole percentage. Equal files score 60,000 points. Different files can also score 60,000. For example, reordering complete LF-terminated lines can preserve the score. Compare bytes for equality. Use [exact renames](#identifying-exact-renames) to pair changes by object ID and type.

For different bodies, the estimate follows [Git 2.56.1 span counting](https://github.com/git/git/blob/v2.56.1/diffcore-delta.c) with default file classification. A span ends at LF, 64 counted bytes or the end of the file. The scorer classifies each file separately. If the first 8,000 bytes contain no NUL, the scorer skips CR immediately before LF. The library ignores attributes. Each span contributes its counted length to a bucket. Different spans can share a bucket. The score uses the smaller total in each bucket and divides the sum by the larger original file size.

Each file can contain up to 16 MiB. Larger inputs give `InvalidData`. Each comparison of different nonempty files allocates about 512 KiB for counters. Limit the number of comparisons in one actor behavior.

On Unix, put two stable regular files named `before` and `after` in a private directory. Set `UPDATE` to the absolute path of the update example and run `"$UPDATE" similarity`. Check the exit status and read the whole percentage as a decimal number.

#### Detecting edited renames

Use `repo.detect_renames(changes)` in memory or `git.OpenRepository.detect_renames(dir, changes)` for a local Git directory. Pass a complete commit, tree or staged comparison before filtering. The library cannot verify that all changes came from that comparison or that you included every change. Keep the directory stable across both calls. Use the same file rights as for `git.OpenRepository.diff`. Detection has a separate indexed read budget.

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

#### Comparing two directories by tree ID

Use `repo.diff_trees(base, tip)` to compare two directories without opening commits. Pass two tree IDs from the same store. For example, compare the `Entry.id` values of two directories with mode `40000`. To list additions in a new directory, use `repo.diff_trees(None, tip)`. For deletions, pass `None` as the tip. Authorize access to the whole store.

Use `git.OpenRepository.diff_trees(dir, base, tip)` for indexed reads. The same [directory rights and indexed read limits](#reading-one-local-snapshot) apply. This call opens the store and checks pack indexes even when both sides are `None`.

Both methods use the same [change format, order and traversal limits](#comparing-two-commits) as `DiffTrees`. Paths start at the compared directories. If the base and tip represent `src`, a change to `src/a` has path `a`. To read a changed file in memory, pass the ID from its `before` or `after` entry to `repo.read_object`. Check for `BlobKind` before using the body. A pack can omit the blobs.

The reader checks each supplied root, base first. An absent tree gives `MissingObject`. A commit, blob or tag gives `Unsupported`, even for a tag that points to a tree. A malformed tree or a directory entry (mode `40000`) that points to a non-tree object gives `InvalidData` when visited. Equal root IDs require one valid root. Equal subtrees can be absent. An empty result means the leaves match. Adding an empty directory can change the root ID without changing any leaves.

Only `None` selects an empty side. Even Git's empty tree ID needs a stored tree. The reader also looks up an all-zero ID from a parsed entry. Include the result of `WriteTree` in the store before comparing it. Computing `staged_tree_id` leaves the store unchanged. Use [staged_tree](#building-the-staged-trees) to get the objects in memory. Use [diff_staged](#comparing-staged-changes) if the staged tree has no stored object.

On Unix, run `build/release/update diff-trees "$BASE" "$TIP" .git >changes.bin` for a local repository. For a saved pack, set `UPDATE` to the absolute path of the executable. Put `objects.pack` in a fresh private directory and run `"$UPDATE" pack-diff-trees empty "$TIP" >changes.bin` there. Before launch, check that each operand is `empty` or a nonzero ID of 40 lowercase hexadecimal digits. Follow the [binary output precautions](#comparing-two-commits).

#### Comparing lines

Call `git.DiffLines(where before = old, after = fresh)` with two file bodies. To use a [tree change](#comparing-two-commits), read each regular or executable entry with `blob` on the corresponding snapshot. Pass the blob bytes even for an empty file. Substitute `""` for an absent entry. Handle read failures separately. The blob reader rejects links and submodules. Keep the tree change for file status. A mode change or an added empty file can give zero line changes.

The result is an immutable array of `LineChange` values or `InvalidData`. Each change has two `LineRange` values, `before` and `after`. The `offset` counts preceding lines. A `count` of zero marks a gap. For example, an insertion at the start has a `before` offset and count of zero. For a nonempty range, add one to its offset to get the first line number. Sum the counts on each side to get the numbers of deleted and inserted lines.

The `bytes` field contains the exact lines in the range. LF ends a line and belongs to it. A nonempty tail adds a line. The comparison treats all data as text and preserves every byte. A range can retain its entire input. Treat the contents as untrusted.

The comparison minimizes the total number of inserted and deleted lines. Each pair of consecutive changes has at least one unchanged line between them. Several alignments can give the same minimum. Git can choose different lines.

Allow up to 16 MiB and 100,000 lines per input. After removing common lines at both ends, the search allows up to 2,048 insertions plus deletions if both sides still have lines. The comparison allows 16,777,216 line comparisons in total. Each equal-length comparison also charges the length of one line against a 128 MiB budget. Exceeding a limit gives `InvalidData` without partial results.

The call runs synchronously. Even a pair of small files can require several MiB of temporary storage. When comparing many files, process one pair per actor behavior so the runtime can collect temporary data between calls.

In a private directory, save the two bodies as stable files named `before` and `after`. Run the [update example](examples/update/) with `diff-lines`. For each change it prints the old offset, old count, new offset and new count on one line, separated by spaces. Check for exit 0. A failed write can truncate the output even at exit 0. Use the library when you need every change.

#### Counting line changes

Use `git.DiffLines.stats(before, after)` to count inserted and deleted lines. The result is a `git.LineStats` with `insertions` and `deletions`, or `InvalidData`. Replacing one line with another counts as one deletion and one insertion. Equal inputs within the limits give two zeros.

The [line comparison rules and limits](#comparing-lines) apply. The search counts changes without storing the full edit history. The counts do not retain the file bodies. All bytes count as text, including NUL. Git can report different counts with its default heuristics or binary file handling.

Save the two bodies as `before` and `after` in a private directory. Run the [update example](examples/update/) with `diff-stat` and check the exit status. Require one complete line with two decimal counts separated by a tab, insertions first. Check for the final newline. A failed write can truncate the output even at exit 0.

Use `git.DiffLines.numstat(before, after)` to distinguish binary changes from line counts. The method compares the contents of two files. It ignores paths, modes, attributes and Git configuration. It cannot distinguish an absent file from an empty one if you pass an empty string for both.

The first matching rule determines the result.

| Condition | Result |
| --- | --- |
| Either body exceeds 16 MiB | `InvalidData` |
| The bytes match | `None` |
| Either body contains NUL in its first 8,000 bytes | `BinaryDiff` |
| All other inputs | The result of `DiffLines.stats`, including its limits |

With the same files, run `diff-numstat` in the update example. It writes nothing for equal bodies. For binary changes it writes two dashes separated by a tab and ends the line with LF. For text changes it uses the same format as `diff-stat`. Check the exit status. A failed write can also give empty output at exit 0. Use the library to determine whether the bodies match.

#### Checking line changes

Use `git.DiffLines.check(before, after)` to check a proposed change in CI. The result is an immutable array of `LineIssue` values or `InvalidData`. The [line comparison rules and limits](#comparing-lines) apply. Each affected line appears once in file order. Its `offset` counts the lines before it in `after`. A line can have several findings. The result retains no file contents.

Three checks apply to inserted lines only.

- `trailing_whitespace` flags a space, tab or CR immediately before LF or the end of the file. This includes the CR in CRLF.
- `space_before_tab` flags a space before a tab in the initial run of spaces and tabs on a nonblank line.
- `conflict_marker` checks the start of the line. It flags seven identical `<` or `>` bytes followed by a space. It also flags seven identical `=` or `|` bytes followed by a space, tab, CR or the end of the line.

The fourth check compares the number of trailing blank lines. A blank line has no content or contains only spaces, tabs and CR before its optional LF. If the count grows, `new_blank_at_end` flags the first line of the trailing run. This can be an unchanged line. For example, deleting the last line of `one\n\ntwo\n` exposes the blank line at offset 1.

The rules apply to all bytes, including NUL. They ignore Git configuration and attributes. Results can differ from `git diff --check` for binary data, files containing only blank lines, unlabeled conflict markers or different alignments.

Save the inputs as `before` and `after` in a private directory. Run the [update example](examples/update/) with `diff-check`. Each output line gives the offset followed by the applicable words `trailing`, `indent`, `marker` and `blank` in that order, separated by spaces. Exit 0 means the check ran, even when it found issues. A failed write can truncate the output. Use the library for a CI decision.

#### Rendering unified diff hunks

Use `git.DiffLines.unified(old, fresh)` to show edits with three unchanged lines on each side where available. To show only the edits, use `git.DiffLines.unified(old, fresh where context = 0)`. The method joins hunks when the context overlaps or touches. It uses the [same comparison and limits](#comparing-lines) and holds the output in memory.

The result is a binary `String` or `InvalidData`. Equal inputs within the limits give an empty string. A hunk starts with a line such as `@@ -1,2 +1,2 @@`. A space marks context, `-` marks a deletion and `+` marks an insertion. For a line without a final LF, the formatter adds LF and a separate `\ No newline at end of file` line. The output omits file headers and function names.

Run `update diff-hunks` with the same `before` and `after` files. Redirect the output to a file. It can include secrets, terminal control codes and other raw bytes. Check the exit status and use the library when you need complete output.

#### Applying unified diff hunks

Use `git.ApplyHunks` to apply [unified diff hunks](#rendering-unified-diff-hunks) to one file in memory. Supply the original bytes first. The second argument contains only the hunks. Omit file headers and function names.

```pony
match \exhaustive\ git.ApplyHunks(before where hunks = patch)
| let after: String => env.out.write(after)
| git.InvalidData => env.err.print("Check the hunks, original file and limits.")
end
```

To undo the patch, call `git.ApplyHunks.reverse(after, patch)`. Supply the patched bytes and the same forward hunks. The operation checks the context and inserted lines against the patched bytes. It restores the deleted lines. Both directions use the same format and limits.

Before each hunk, skip the same number of unchanged lines on each side. The two start numbers can differ after an insertion or deletion. When you apply the patch, context and deleted lines must match the original bytes at those positions, including line endings. Each hunk must contain an addition or deletion. The parser accepts adjacent hunks and explicit counts of one. Use decimal numbers without leading zeros. Preserve LF after each record, including the marker for a missing final newline.

The result contains all unchanged lines outside the hunks. The operation does not verify those lines. An empty patch returns the input bytes in either direction. Dropping a complete hunk or a final newline marker can leave valid input with a different result. Check both object IDs against trusted values when you need to verify the original and the result.

Allow 16 MiB and 100,000 lines each for the input file and the result. Allow 40 MiB for the hunks. The operation returns `InvalidData` if a limit, a format check or a comparison fails.

On Unix, set `UPDATE` to the absolute path of the update example. In a fresh private directory, prepare stable regular files named `before` and `after`. Use new output files. The commands write raw bytes that can include sensitive data and terminal controls.

```sh
"$UPDATE" diff-hunks >hunks && "$UPDATE" apply-hunks >result && cmp after result &&
"$UPDATE" reverse-hunks >restored && cmp before restored
```

Check the exit status. The example exits with 1 on bad arguments, a read error or invalid data. A write failure can truncate the output even at exit 0.

#### Merging file contents

Use `git.MergeLines` for two edits of the same file. Supply the original body as `base`. Put the edited bodies in either order. The file must exist in all three revisions. Handle deletion, creation and mode changes separately. An empty file is a valid input. This example writes raw bytes. Redirect standard output to a new file in a private directory.

```pony
match \exhaustive\ git.MergeLines(where base = original, left = draft, right = latest)
| let body: String => env.out.write(body)
| git.LineConflict => env.err.print("Review the conflicting edits.")
| git.InvalidData => env.err.print("Line merge exceeded a limit.")
end
```

The merge [compares lines](#comparing-lines) on each side against the base. It applies identical replacements of the same base range once. This includes identical insertions in the same gap. Different edits from opposite sides need at least one unchanged base line between them. Adjacent changes conflict. So does an insertion at either end of a range that the other side replaces or deletes.

A successful result contains the exact merged bytes. The merge adds no line endings or conflict markers. A conflict gives `LineConflict` without a partial file. Review the result before committing it. Repeated lines can align in several ways. The merge uses the alignment from `DiffLines`, which can differ from Git’s. If both sides move a line to different places, the result can contain two copies. The call does not update a branch or change how `Snapshot.replay` handles conflicts.

Each comparison has its own [limits](#comparing-lines). Exceeding a limit gives `InvalidData` even when two inputs are identical. The result can retain an input. Its size and line count cannot exceed the sums for the two sides. A result can be too large to use as input to another merge. Allow memory for both comparisons, the line indexes and the output in one actor behavior.

On Unix, set `UPDATE` to the absolute path of the example executable. In a private directory, save three stable files named `base`, `left` and `right`. Run the [update example](examples/update/) with `"$UPDATE" merge-lines >merged`. Use a new output file. Redirecting to an input file truncates it before the command starts. Exit 0 gives the merged bytes on standard output. Exit 2 means a conflict. Exit 1 means a usage error, read failure or comparison limit. The output can include secrets and terminal control codes. Keep it out of logs. A failed write can truncate output even at exit 0. Use the library when you need the complete file.

#### Finding merge bases

Use `git.MergeBases(left, right)` for two snapshots or `git.OpenRepository.merge_bases(dir, left_id, right_id)` for two local IDs. The local reader uses the same [directory rights and indexed read limits](#reading-one-local-snapshot) as `OpenRepository.diff`. It skips ref discovery and peels annotated tags.

The result is an immutable array of commit IDs or a `GitError`. A commit counts as its own ancestor. A common ancestor is best if no other common ancestor descends from it. The result contains each best ancestor once in unspecified order. Unrelated histories give an empty array. After a criss-cross merge, several bases can qualify. To compare a branch against its common history, pass a base ID and the branch commit ID to `OpenRepository.diff`. If several bases qualify, decide how to handle them before computing the comparison.

The reader compares commit IDs after peeling tags. Equal commit IDs give one ID without a parent walk. For different commit IDs, supply the complete history on each side. The reader follows stored parent links and ignores shallow markers, grafts and replacement refs. A missing commit gives `MissingObject`, even above a common ancestor. A snapshot from `OpenRepository.snapshot` can lack parent commits. Use the indexed merge-base operation for local history. Each side can visit up to 100,000 commits and follow up to 500,000 parent links. Repeated links count toward this limit. Exceeding a limit gives `InvalidData`.

On Unix, run `build/release/update merge-bases "$LEFT_ID" "$RIGHT_ID" .git` with full lowercase IDs. Reject arguments starting with `-pony` or `--pony` before launch. The example prints one ID per line. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly when you need the complete set.

#### Counting commits ahead and behind

Use `git.CompareHistory(local, upstream)` for two snapshots. For two local IDs, use `git.OpenRepository.compare_history(dir, local_id, upstream_id)`. Both return a `HistoryComparison` or a `GitError`. The [merge-base rules](#finding-merge-bases) apply to history, tags and read limits.

The `ahead` field counts commits reachable only from the first commit. The `behind` field counts commits reachable only from the second. Each side includes its starting commit. Each commit counts at most once, even when several paths lead to it. The `bases` field contains all best common ancestors. For example, if each branch has one new commit since a shared base, the result has one commit ahead and one behind.

On Unix, run `build/release/update ahead-behind "$LOCAL_ID" "$UPSTREAM_ID" .git` with full lowercase IDs. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and exactly two decimal counts separated by one space and followed by a newline. The first count is ahead. The second is behind.

#### Listing reachable commits

To list the full history of a branch, call `git.OpenRepository.reachable_commits(dir, "HEAD")` or `repo.reachable_commits("refs/heads/main")`. Supply an exact ref name or an `ObjectId`. The reader follows up to 32 tag object headers. It ignores the declared target type. A tree or blob target gives `Unsupported`. A missing name gives `MissingRef`.

For a snapshot with complete history, call `snapshot.reachable_commits()`. A snapshot from `OpenRepository.snapshot` can omit parents. For local history, call `OpenRepository.reachable_commits`.

Each call returns an immutable array of commit IDs or a `GitError`. The starting commit comes first. The walk follows all stored parents through merges. Each ID occurs once. Children precede their parents. Independent commits can appear in any order. The [merge-base limits](#finding-merge-bases) apply. A missing parent gives `MissingObject` even at a shallow boundary. The walk checks the tree ID and consecutive parent headers. It does not need tree contents or valid author fields.

On Unix, run `build/release/update reachable HEAD .git` or `build/release/update reachable-pin "$ID" .git`. For a [saved pack](#reading-several-objects-from-a-saved-pack), run `"$UPDATE" pack-reachable "$ID"` in the private directory. Use a full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. The example prints one ID per line. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly for a complete list.

#### Listing commits in a range

To list the commits since a release, use the release as the base and the new revision as the tip. Call `git.CommitRange(base, tip)` with two snapshots or `git.OpenRepository.commit_range(dir, base_id, tip_id)` with two local IDs. The result is an immutable array of commit IDs or a `GitError`.

The range `base..tip` includes each commit reachable from the tip unless it is also reachable from the base. The walk follows all parents through merges. Each ID occurs once. Children precede their parents. The order between independent commits can vary. Unrelated histories give the full tip history.

The [merge-base rules](#finding-merge-bases) apply to stored links, tags and read limits. Equal commit IDs give an empty range without a parent walk. Otherwise supply the complete base history. The tip walk stops at any commit in that history. The tip store can omit those shared commits. A missing required commit gives `MissingObject`.

On Unix, run `build/release/update commit-range "$BASE_ID" "$TIP_ID" .git` with full lowercase IDs. Reject arguments starting with `-pony` or `--pony` before launch. The example prints one ID per line. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly when you need the complete list.

#### Checking local history

Use `OpenRepository.includes(dir, "HEAD", proposal)` to check a saved commit ID against a local tip. Pass a commit `ObjectId` for `proposal`. The search follows every parent until it finds the commit or exhausts the available history. It checks the matching commit itself. A parent ID alone does not establish a match. The search can succeed without the trees. It returns `false` only after a complete search. If the search finishes without a match and any parent is missing, it returns `MissingObject`. Other read errors stop the search.

Use `OpenRepository.additions(dir, "HEAD", ".release-notes")` to list [new paths](#finding-paths-added-by-a-commit) relative to the first parent. Omit the last argument for the whole tree. The comparison checks both root trees and reads the directory listings it needs. It can skip unchanged subtrees. It needs no file contents. A missing first parent or required tree gives `MissingObject`.

Both methods use the same trusted local directory, permissions and target selection as [one file](#reading-one-local-file). The [pack limits](#reading-one-local-snapshot) apply across each operation, including delta bases. The [listing and path limits](#limits) also apply to additions. The reader follows the parent IDs stored in commits. It ignores replace refs, grafts and the shallow boundary file. In a shallow repository it can reach older commits if their objects are present. To check a [pending push](#checking-a-saved-commit-id), fetch updates separately and use the ref that the fetch updates. Your local HEAD can still point to an older commit.

```sh
build/release/update includes refs/remotes/origin/main .git "$PROPOSAL"
build/release/update added HEAD .git dir=.release-notes
```

For a pinned tip use `includes-pin` or `added-pin` and replace the ref name with the full lowercase ID. Reject arguments starting with `-pony` or `--pony` before launch. Check for exit 0. The ancestry commands print `included` or `absent`. A pending push can still complete after a negative result. Never repeat an append on that evidence alone. On Unix the additions commands write each repository-relative path followed by a zero byte. Keep raw paths out of CI logs. Keep the `dir=` prefix. Use `dir=` alone for the whole tree. A failed write can truncate output even at exit 0. Use the library directly when you need a complete list.

### HTTPS

Create an `https.Server` with a trusted host and repository path. Use `discover` to list refs, `fetch` to read a snapshot and `push` to send an update. The [fetch example](examples/fetch/) reads one file. For private repositories, supply `https.Basic(username, token)?` as the optional `credentials` argument. Only share the server with code that can use those credentials. The client checks the certificate and host name. For a private server you can specify a trusted PEM file of certificate authorities with the `roots` argument. It rejects redirects.

Use `Server.fetch_all` to read a small repository in one upload-pack request after discovery. It requests the advertised HEAD, branches and tags. It skips other namespaces such as `refs/pull/`. Each distinct tip appears once in the request. Use the resulting `Repository` to list tags, open a branch or read a locked commit by ID. Fetch again to refresh the repository. Each `fetch_all` requests a self-contained pack.

For every branch push, ensure the destination is never a symbolic ref. Git can follow a symbolic branch and change another ref. The advertised ID alone cannot tell you whether the branch is symbolic.

Choose an explicit branch such as `refs/heads/main` to update that branch. The default fetch requests all history. Pass `where depth = 1` for a shallow snapshot. If `Snapshot.includes` or `Snapshot.replay` needs more history, it can return `MissingObject`. Fetch again with a larger depth.

Call `Snapshot.edit` with an array of `Put` and `Remove` operations, a `Signature` and a message. For tags use [`Snapshot.replace_tag_with_commit`](#moving-a-release-tag), `Snapshot.tag_commit`, `Snapshot.annotate` or `Remote.delete_tag`. To [branch from a snapshot](#creating-a-branch-from-a-snapshot), call `Snapshot.create_branch` or `Snapshot.edit_new_branch`. To start an independent history, call `CreateBranch` with the full branch name, a complete array of `Put` operations, a signature and a message. This proposes a commit with no parents. The push requires the branch to be absent. Send the resulting `Update` to the same repository. Only the callback receiving `None` confirms success.

### Reading the remote HEAD target

Use `Server.discover` over HTTPS or pass the upload-pack advertisement to `Discover.upload`. On success, call `remote.head_target()` to read the full name the server advertises for symbolic HEAD. Two branches can point to the same commit. Use the advertised name to distinguish them.

A missing mapping gives `None`. The server can omit the mapping even when HEAD names a branch. A malformed target or conflicting HEAD mappings give `InvalidData`. Treat the name as untrusted. The server can hide the target ref. If you need a branch, require the `refs/heads/` prefix. Check `remote.refs` and your access rules before selecting it. A later `Server.fetch` requests a new listing. The refs can change between calls.

Run the [update example](examples/update/) with `remote-head` in a private directory that contains the upload-pack advertisement in `upload.refs`. The command prints the name and a newline for a mapping. It prints nothing for `None`. Check the exit status first. A failed write can also give empty output at exit 0. Use the library when you need to distinguish these cases.

### Fetching an exact commit

For a CI event or a locked dependency, call `server.fetch_commit(hex, done)`. Give it the full 40-character lowercase commit ID. With an annotated tag, use `snapshot.commit.hex`. If you request the tag object's own ID and the server sends it, `Fetch.finish` returns `Unsupported`. The [fetch example](examples/fetch/) takes `--commit HEX VERSION` after the host and repository path.

The default depth is one. Use `where depth = 0` for all available history. Positive depths require the server's `shallow` capability. The snapshot has an empty name. Both `tip` and `commit` identify the requested commit. You can read files, export the tree or propose a tag. Fetch a branch by name to edit it.

The client discovers refs first. `Remote.fetch_commit` returns `InvalidRequest` for a malformed or all-zero ID. For an ID absent from the advertised refs and peeled tag targets, the client requires `allow-reachable-sha1-in-want`. If a required capability is missing, `Remote.fetch_commit` returns `Unsupported`. In both error cases the HTTPS callback receives the error without a POST. The client never substitutes a branch tip.

Handle `FetchRejected` in exhaustive matches on `GitError` and `https.Failure`. `Fetch.finish`, `Fetch.finish_pack`, `FetchCommits.finish`, `FetchBundleChanges.finish`, `FetchAll.finish` and `FetchAll.finish_bundle` return this error if the upload response contains only one Git error packet with a message. If the server advertises shallow boundaries, `finish_bundle` returns `Unsupported` first. `FetchRejected` omits the server's text. HTTP errors remain separate.

With the [update example](examples/update/), save the advertisement as `upload.refs`. Run `pin-want HEX` to write the request to standard output on Unix. Send the bytes to the [upload service](#using-another-http-client) and save the response as `response` (up to 72 MiB). Run `pin-info HEX` to print both IDs or `pin-read HEX PATH` to read a file.

### Fetching several commits

For a push event, call `server.fetch_commits(ids, done where depth = 2)`. Pass an `Array[String] val` of 1 through 2,048 commit IDs. Skip empty events. Check that the event contains all the commits you need. The library only requests the IDs you supply and their history up to the requested depth.

The same ID, capability and depth rules apply as for [one commit](#fetching-an-exact-commit). After discovery the client requests each distinct ID once in a single POST. Repeats count toward the limit. The callback receives an `Array[git.Snapshot] val` in input order, including repeats, or one `https.Failure`. A missing requested commit or root tree fails the batch. A missing parent can still fail a later comparison.

Each snapshot retains the entire shared pack's decoded objects. The [pack limits](#limits) apply to the whole batch. Each call to `additions` has its own limits. Process one snapshot per actor behavior. Use smaller batches to limit work and memory.

On Unix, run `fetch HOST /OWNER/REPO.git --added dir=.release-notes id=HEX id=HEX` with the [fetch example](examples/fetch/). Use `dir=` for all paths. This output includes links and submodules. Use `Snapshot.additions` directly if you need the modes. Check the arguments before launch because the Pony runtime consumes its own switches. Capture standard output as raw bytes and keep it out of CI logs. For each commit the example writes each added path followed by a NUL byte, then one extra NUL byte. An empty group has just one NUL byte. The example buffers up to 16 MiB including separators. Require exit status zero and one complete group per ID with no trailing data. A write failure can truncate the output even on success.

### Finding paths added by a commit

For one commit, call `server.fetch_commit(hex, done where depth = 2)`. On success, send the snapshot to your actor and call `snapshot.additions(".release-notes")`. The result contains full paths under that directory, including nested files. Omit the directory to search the whole tree.

```pony
use git = "git"

primitive AddedNotes
  fun apply(snapshot: git.Snapshot): (Array[String] val | git.GitError) =>
    match \exhaustive\ snapshot.additions(".release-notes")
    | let err: git.GitError => err
    | let added: Array[git.Addition] val =>
      let paths = recover iso Array[String] end
      for item in added.values() do
        let mode = item.entry.mode
        if (mode == "100644") or (mode == "100755") then
          paths.push(item.path)
        end
      end
      consume paths
    end
```

This example returns the paths of new regular files under `.release-notes`. A release notes bot must also exclude `next-release.md` and version archives such as `0.8.0.md` before processing PR notes.

The comparison uses the first parent. A root commit adds every leaf. If the first parent is unavailable, `additions` returns `MissingObject`. A move to a new path counts as an addition. A content or mode change at an existing file path does not. This matches a recursive Git tree comparison with rename detection off. GitHub can classify a move as a rename.

A merge can repeat additions from another commit in the event. Keep one copy of each path. To edit a branch, read each path again with `branch.file(path)` on the latest branch snapshot, including on each retry. Handle a removed or replaced file before editing. `branch.blob(item.entry)` can return the old contents.

If the history fits the [limits](#limits), you can use one `fetch_all` and call `Repository.at_id` for each event commit. Check that `snapshot.commit.hex` equals the commit ID you passed to `Repository.at_id`. Stop if a commit is missing. Process one commit per actor behavior to limit temporary storage.

With a saved bundle, run `update bundle-added HEX dir=.release-notes` in the directory with `repo.bundle`. Use `dir=` for the whole tree. The example requires a commit ID and writes NUL-separated paths on Unix. It includes links and submodules.

### Choosing a tag from one listing

Use `server.discover_for_fetch(done)` when you need to see the available versions before you choose one. Calling `server.fetch_pack` after `server.discover` gets a second listing. A tag can move between the two requests.

1. Send the `https.AdvertisedRefs` result to your actor. Check `listing.refs` for full names such as `refs/tags/0.8.0`. Each ID identifies the ref tip. For an annotated tag this is the tag object.
2. Call `listing.fetch_pack(name, done)`. It requests that exact ID from the original server. The default depth is one. Use `where depth = 0` for full history. The server can refuse the old ID. The client never follows a replacement.
3. Send the result to your actor. `fetch_pack` calls `done` immediately on the calling actor if the name is missing or if you request a positive depth without shallow support. Otherwise a network actor calls it. On success, use `result.snapshot.commit.hex` as the pin and [save the pack](#saving-one-pinned-snapshot).

The listing retains the server and its credentials. Keep it only while you need to fetch. Use it only while the endpoint serves the same trusted repository. Give a selector only `listing.refs` if it needs no network access. A map key can retain the entire advertisement. Use `snapshot.name` to keep just the name.

In a fresh private directory, run the [fetch example](examples/fetch/) with one or more literal tag names in preference order.

```sh
fetch github.com /ponylang/msgpack.git --select tag=0.8.0 tag=0.7.0
```

The example selects the first listed match in argument order. It does no version comparison. If the fetch fails, the command stops without requesting another tag. The example prints only the commit ID. For the selected name and direct ID, use `result.snapshot.name` and `result.snapshot.tip.hex`. Use the same argument, file and output checks as for `--pack` below.

### Selecting the default branch

Call `listing.head_target()` on the result of `Server.discover_for_fetch` to read the [advertised HEAD target](#reading-the-remote-head-target). The method reads the same listing as `listing.refs`. It makes no network requests. Anyone with the listing can fetch repeatedly from that repository with the server’s credentials. Share only the name and IDs with code that needs no network access.

In a fresh private directory, run the [fetch example](examples/fetch/) with a single `default-branch` argument after `--select`.

```sh
fetch github.com /ponylang/msgpack.git --select default-branch
```

The example requires a target under `refs/heads/` and matching IDs for HEAD and that branch. It stops before the fetch if either ref is missing, the mapping is absent or invalid, or the IDs differ. It calls `listing.fetch_pack` with the branch name to request the listed ID at depth one. The server can refuse that ID if the branch moves. On success the example saves `saved/objects.pack` and prints the commit ID. Use the same file and output checks as for [a pinned snapshot](#saving-one-pinned-snapshot).

### Saving one pinned snapshot

Use a single pack when you need one revision offline. To keep all the branch and tag names as well, [save a bundle](#saving-a-dependency-for-offline-use).

Call `server.fetch_pack("refs/tags/0.8.0", done)` for a named ref or `server.fetch_commit_pack(hex, done)` for a locked commit. Both default to depth one. Use `where depth = 0` to request all available history. The callback receives a `git.PackedSnapshot` or an `https.Failure`. With another HTTP client, use `Fetch.finish_pack` in place of `Fetch.finish`.

1. Read the revision through `result.snapshot`. For an annotated tag, check `snapshot.tip.hex` against the tag ID you selected. Record `snapshot.commit.hex` as the pin. Keep the pin in a trusted place separate from the cache.
2. Send the result to your actor before writing to disk. Save `result.pack` as binary data in a new private file. Check the write result and `file.errno()` after closing. Keep the file within the same access scope as the repository. Keeping `result.pack` in memory can retain the entire upload response. The server can send extra objects. To omit them, [build a pack from the snapshot](#packing-one-commit-and-its-tree).
3. Check the file size before reading. Allow at most 64 MiB. Call `ReadPack(bytes, pin)` and require `snapshot.commit.hex == pin` for an exact commit. The reader can also peel a tag ID. The reopened snapshot has no ref name. You can read files. On Linux with a case-sensitive filesystem, you can also [export directories](#exporting-one-directory). Use the snapshot to create a branch on a server that has the source objects. With sufficient history, you can also [fast-forward a branch](#advancing-a-branch). To edit files on an existing branch, fetch it by name.

A shallow pack can omit parents. Check that you can read or export the required files before publishing the pin. A valid pack can lack objects needed for later lookups.

On Unix, run the following commands in a private directory. Start with no `saved` entry. Use absolute paths for both example binaries or put them on your search path.

```sh
fetch github.com /ponylang/msgpack.git --pack ref=refs/tags/0.8.0
```

For an existing pin, use `id=HEX` instead of `ref=NAME`. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and a 40-digit lowercase hexadecimal commit ID followed by a newline. Check the ID against any expected pin. Discard partial output on failure. To read the version offline, set `PIN` to the verified commit ID and run the following command.

```sh
(cd saved && update offline "$PIN" VERSION)
```

On case-sensitive Linux, you can export the saved tree or just one directory. Use a fresh destination under a private, trusted parent. The examples write output under `saved`. Set `dir=` to a path relative to the root of the pinned tree. Set `out=` to the destination on disk. Keep both prefixes.

```sh
(cd saved && update offline-export "$PIN" out=dependency)
(cd saved && update offline-export-dir "$PIN" dir=msgpack out=package)
```

Both commands require the exact lowercase commit ID. They reject an annotated tag object ID even if the pack contains its target. Check the exit status before using the files. A write failure can leave a partial directory. The [directory export limits](#exporting-one-directory) apply.

### Packing one commit and its tree

Call `snapshot.pack_bytes()` to save one revision from a larger repository. The result is a binary `String` or a `GitError`. Keep `snapshot.commit.hex` as a trusted pin separate from the pack. Reopen the pack with `git.ReadPack(bytes, pin)` and check that the returned commit matches the pin.

The new pack includes the selected commit, all its directory trees and the blobs for files and symbolic links. It preserves empty directories and repeated references to the same object. Each distinct object ID has one full record. Record order is unspecified. The pack omits parent commits, tag objects and unrelated objects. It does not follow submodule links. The pack carries no ref names or shallow boundary. A history walk can return `MissingObject`.

**Check who can read the contents.** All selected objects keep their original bodies, including commit messages, signatures, parent IDs, submodule IDs and link targets. The writer skips submodules even if their IDs are all zeros. A missing file, link or directory object gives `MissingObject`.

Each call compresses synchronously and allocates a complete pack. Allow 100,000 entries across distinct trees. Count each tree once, including entries for submodules. Packing does not construct paths. It can succeed even when a later path lookup exceeds the depth limit. The [pack writer limits](#writing-a-pack-of-selected-objects) also apply. A malformed tree, an unexpected object kind or an exceeded limit gives `InvalidData`.

On Unix, put the source `objects.pack` in a private directory. Set `UPDATE` to the absolute path of the example and `PIN` to the full lowercase commit ID. In that directory, run `"$UPDATE" offline-pack "$PIN" >snapshot.pack` with a fresh output path. Redirecting to the input path truncates the source. Check the exit status and reopen the result before using it. A failed write can truncate output even at exit 0.

### Archiving a snapshot

Use `snapshot.tar_bytes()` to package a commit without creating a working tree. The result is a binary `String` with an uncompressed USTAR archive or a `GitError`. The same tree produces the same bytes. The archive has no enclosing directory or commit ID. Keep the ID with the artifact.

**Check which files you publish.** The archive contains raw tracked files. `tar_bytes()` ignores attributes, including `export-ignore` and `export-subst`. A tracked secret can appear even when Git would omit it.

The archive lists directories first, including empty ones, then files. Each group follows Git tree traversal order. Directories and executable files use mode 0755. Other files use 0644. User IDs, group IDs and modification times are zero. Names keep their original bytes. Only unpack trusted archives into fresh private directories on case-sensitive systems that preserve those bytes.

Each path must fit in 100 bytes or split at a slash into a prefix of up to 155 bytes and a suffix of up to 100 bytes. The rule applies to each parent directory too. A path that does not fit, a path deeper than 64 components, a backslash, a link or a submodule gives `Unsupported`. A missing tree or blob gives `MissingObject`. Malformed trees, unexpected object types and excess data give `InvalidData`.

`tar_bytes()` allows 100,000 entries, 16 MiB of paths, 128 MiB of tree and file data and 256 MiB of output. Repeated objects count each time. Allow memory for the snapshot, paths and entire output at once, plus allocator overhead.

On Unix, run the example from a private directory with `objects.pack`. Supply a full lowercase commit ID from a trusted source. The command rejects annotated tag IDs. Redirect standard output to a new file. Keep the bytes out of logs.

```sh
update offline-tar "$PIN" > source.tar
```

Check for exit 0. A failed output write can still leave a truncated archive with a successful exit. Before publishing, compare the length or digest with a trusted value. Listing the archive can succeed without the final blocks.

### Refreshing one saved pack

Use `--refresh-pack` to follow one ref when the full history exceeds the [reader limits](#limits). Start with a trusted, complete `objects.pack` from a depth-one fetch. Use the same repository, server and access rights. Keep the file stable in a private directory without a `saved` entry. For example, run this command from the directory that contains the pack.

```sh
fetch github.com /ponylang/msgpack.git --refresh-pack ref=refs/tags/0.8.0
```

The example calls `Server.discover_for_fetch` once. It passes the advertised ID to `ReadPack`. For an annotated tag the pack must contain the tag object too. If the ID, a tag target or the root tree is missing, the example calls `AdvertisedRefs.fetch_pack` at depth one. The request uses the same listing. It sends no old IDs from the cache. The server can move the ref after discovery.

Check for exit 0 and one of these two output lines. In both cases `HEX` is the 40-digit lowercase commit ID after peeling tags.

- `cached HEX` means the reader found the commit and its root tree in `objects.pack`. The client skipped the POST.
- `HEX` alone means the example wrote a new pack to `saved/objects.pack`. The original file stays in place.

Other errors stop the command. Discard partial output on failure. A cache hit does not verify all files or prove the ref stayed at the same ID. Check any expected pin and [export the files you need](#saving-one-pinned-snapshot) before replacing a pack. Keep older packs for pins you still use.

### Saving a dependency for offline use

Use `Server.fetch_bundle` to get the same refs as `fetch_all` and the bytes of a Git version 2 bundle. The callback receives a `git.Bundle` or an `https.Failure`. Send the bundle to your actor before you write to disk. The [fetch example](examples/fetch/) saves `saved/repo.bundle` when you supply `--bundle` after the host and repository path. Run it in a private working directory. It fails if `saved` exists. Discard partial output after an error.

1. Call `bundle.repository.snapshot("refs/tags/v1")` to select a version from this fetch. Record `snapshot.commit.hex` as the pin. For an annotated tag, `snapshot.tip.hex` identifies the tag itself. If you selected a tip before this fetch, compare its ID with `snapshot.tip.hex` before accepting the pin.
2. Open a new file in a private directory and call `file.writev(bundle.chunks)`. Dispose of the file and check both the write result and `file.errno()`. Keep older bundles while you use their pins. A branch rewrite or tag deletion can remove a commit from later fetches.
3. To reopen the file, check its size before reading it. Allow at most 72 MiB. Pass the bytes to `ReadBundle` once. Use `repository.at_id(pin)` to read files or export the pinned commit without a network connection. Verify that you can read the required files or export the intended directory or snapshot before you publish the pin.

To use the update example with a saved bundle, run `bundle-info`, `bundle-read`, `bundle-id`, [`bundle-object`](#reading-an-object-by-id), [`bundle-added`](#finding-paths-added-by-a-commit), `bundle-export` or [`bundle-export-dir`](#exporting-one-directory) in the directory with `repo.bundle`. For a saved single ref, `export` grants the required file permissions and `limited-export` shows what happens without `FileChmod`.

The pack checksum excludes the refs. Keep pins in a trusted location. The reader accepts a header of up to 8 MiB with up to 100,000 names of at most 1,024 bytes each. It accepts HEAD and full names under `refs/`. It checks the pack and each named tip. A later file or history lookup can still return `MissingObject`. Version 3 bundles and bundles with prerequisites return `Unsupported`. The writer rejects servers that advertise shallow boundaries.

### Exporting one directory

On case-sensitive Linux, call `snapshot.export_directory("src/package", destination)` to write the contents of `src/package` directly into a fresh directory. For example, `src/package/main.pony` becomes `main.pony` there. Use a literal repository path with no leading or trailing slash or backslashes. For an empty path, the method returns `InvalidRequest`. Use `export_to` to export the whole tree.

A symlink or submodule outside the selected directory does not prevent export. The method never follows one. If the selected directory contains a link or submodule, the method returns `Unsupported` before any writes. The [export limits](#limits) start at the selected directory. To find the directory, the method reads up to 100,000 entries across all ancestor directories. The path can contain up to 64 components and 4,096 bytes.

Choose a destination under an existing private, trusted parent. Grant `FileStat`, `FileMkdir`, `FileLookup`, `FileCreate`, `FileRead`, `FileWrite` and `FileChmod`. Keep other writers out during export. Discard any partial directory after `ExportFailed`.

With a saved `repo.bundle`, run `update bundle-export-dir HEX dir=src/package out=chosen`. Use a full lowercase commit ID for `HEX`. The example rejects a tag object ID. Pass each prefixed argument as one string. Reject arguments starting with `-pony` or `--pony` before launching the example.

### Refreshing a saved bundle

Call `server.refresh_bundle(saved, done)` with a trusted `Repository` from `ReadBundle` or `bundle.repository`. Use the same repository and access rights that supplied the bundle. Opening a bundle checks and decompresses the entire pack. Keep the open repository for repeated checks.

- `git.RefsUnchanged` means the selected refs matched at discovery. Keep the saved bundle. The client skips the POST.
- A `git.Bundle` contains a full replacement. Save it separately so older pins remain available.
- An `https.Failure` means the refresh failed. The client returns `MissingRef` if no selected refs remain. Otherwise, it returns `Unsupported` before upload if the server advertises shallow boundaries.

The comparison uses the full names and direct IDs of HEAD, branches and tags. It ignores remote pull refs and peeled tag records. An extra name in the saved bundle triggers a download. If HEAD switches between two branches at the same commit, its ID stays the same. To edit files on an existing branch, select it by its full name.

Matching refs cannot establish that a cache contains every object. Use `fetch_bundle` for a missing, untrusted or incomplete cache.

Run `fetch github.com /ponylang/msgpack.git --refresh` in a private directory with `repo.bundle` from that repository. Check the exit status first. On success, use the original file for `unchanged` or the new file for `saved/repo.bundle`. The example creates `saved` when it writes a replacement. The write fails if `saved` already exists. A previous output file can remain in place after an error or a match.

With another transport, call `Remote.refresh_bundle(saved)` after discovery. Only a `FetchAll` result requires a POST. Use `finish_bundle` on the response. On Unix, `update want-refresh` reads `repo.bundle` and `upload.refs`. Capture standard output in memory and check the exit status.

- Exit 2 means the refs match. Skip the POST.
- Exit 0 means the example prepared a request. Require a nonempty request that ends in `00000009done` and a newline. Standard output cannot report write failures. Send the request to the upload service. Run `update bundle` with the original advertisement and the new `response`.
- Exit 1 indicates an error. Discard the output.

### Reusing objects in a private cache

Use `server.refresh_private_bundle(saved, done)` only with a complete bundle from the **same trusted repository with the same access rights**. It can disclose up to 256 old commit IDs to the server. It keeps old objects even after a branch or tag disappears. Keep the cache private.

1. Pass the `Bundle` from `fetch_bundle` or open the saved bytes with `ReadBundle.retain(data)`. Handle a `GitError` before contacting the server. The bundle format does not identify the server or prove that history is complete.
2. On `RefsUnchanged`, keep the original. On `Bundle`, save its chunks in order to a new file as for [offline use](#saving-a-dependency-for-offline-use). On `https.Failure`, discard any partial output. The client makes no automatic retry.
3. Verify the pins and files you need before replacing the cache. An old pin can still work offline after the server drops the commit. Use `fetch_bundle` to start fresh when access changes, to remove old cache data or to recover from missing objects. Both refresh methods can report unchanged refs and leave old data in place.

The client compares HEAD, branches and tags. If every selected ID was already a direct tip of HEAD, a branch or a tag in the saved bundle, the client can reuse the pack without a POST. The names can change. Otherwise it requests the other tip IDs in one POST. It offers old commits from HEAD and branches that still have the same names. The server can send objects the cache already has.

Each input pack and the combined pack must fit the [reader limits](#limits). The client checks both inputs independently. If the packs overlap, it encodes the new objects in full. The combined pack can exceed the limit even when the download is small. Allow memory for both inputs, decoded objects and the result. A refresh can retain large amounts of deleted history. If the cache exceeds a limit, the client returns `InvalidData`. This can also indicate a malformed reply. You can request a separate `fetch_bundle` to compact the cache. Keep the old file while your pins depend on it.

Successive HTTPS refreshes share objects in memory. Keeping the latest bundle can also keep the network actors that allocated those objects alive. In a long-running client, periodically read the saved file again on your own actor. Call `ReadBundle.retain` on those bytes and release earlier bundles, repositories and snapshots.

With a separate HTTP client, call `remote.refresh_private_bundle(saved)`. It returns `RefsUnchanged`, `Bundle`, `MissingRef`, `Unsupported` or `FetchBundleChanges`. Only `FetchBundleChanges` needs a POST. The request retains the private cache. Give the transport only `body`. Pass the response to `finish` to get a `Bundle` or a `GitError`.

For the [fetch example](examples/fetch/), use `--refresh-private` in place of `--refresh`. It reads `repo.bundle` and prints `unchanged` or the path to the new file. Check the exit status first.

### Advancing a branch

Use `snapshot.fast_forward(ref_name, observed)` to move an existing branch to the snapshot's commit. Supply a full name such as `refs/heads/stable` and the direct `ObjectId` you observed for that branch. Select a trusted source commit. Use an ordinary, nonsymbolic destination in the same trusted repository. The server must already have the commit and its history. The proposal sends an empty pack.

The search follows parent links until it finds the observed commit or exhausts the available history. A complete search without a match gives `Conflict`. A search with missing commits and no match gives `MissingObject`. Fetch more history to retry that search. If the observed branch ID equals `snapshot.commit`, the method returns `NoChanges` without checking the server.

Use `Update.push` with a fresh receive advertisement. The server must support `report-status`. A missing or changed destination in the advertisement gives `StaleRef`. Git also checks the old ID when it receives the request. A move away and back to the observed ID passes these checks. The request does not guard the source ref. Check the reply with `Push.finish`. After a lost reply, inspect the destination. A pending push can still complete.

On Unix, run the [update example](examples/update/) in a fresh private directory. Use [saved messages](#using-another-http-client) from one repository. Set `UPDATE` to the absolute path of the executable and `OLD_ID` to the trusted destination ID. Save the upload advertisement as `upload.refs`, the reply to `want refs/heads/main` as `response` and the receive advertisement as `receive.refs`. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" fast-forward refs/heads/main refs/heads/stable "id=$OLD_ID"
```

Capture standard output in memory. Exit 2 means the observed IDs already match. Send only a complete, nonempty request after exit 0. Save only this POST's reply as `status`. Keep all inputs unchanged and repeat with `check-fast-forward`. Require exit 0 from the check. The reply identifies the destination by name alone. An old reply for the same name can pass the check.

### Deleting a temporary branch

Save the branch name and its direct commit ID when you decide which build to clean up. Read a fresh upload advertisement from the same repository. Call `remote.delete_branch("refs/heads/temp/build", expected)` with that saved `ObjectId`. The result is an `Update` or a `GitError`. A missing branch gives `MissingRef`. A different ID gives `StaleRef`.

Use a trusted server that protects the default branch and other important branches. The operation does not check for unmerged work. Keep the branch nonsymbolic throughout the operation. Git can follow a symbolic ref and delete its target. The server must retain the old object until the push completes and enforce the old ID check. A move away from the expected ID and back to it passes the check.

Call `Update.push` with a fresh receive advertisement. The server must support `report-status` and `delete-refs`. A missing or changed branch now gives `StaleRef`. Check the reply with `Push.finish`. After a lost reply, inspect the branch again. A pending push can still complete.

On Unix, run the [update example](examples/update/) in a fresh private directory. Save the [advertisements](#using-another-http-client) as `upload.refs` and `receive.refs`. Set `UPDATE` to the absolute path of the executable and `EXPECTED` to the saved 40-digit lowercase hexadecimal ID. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" delete-branch-if refs/heads/temp/build "id=$EXPECTED"
```

Capture the complete binary output in memory. Send only a complete, nonempty request after exit 0. Save only this POST's reply as `status`. Keep the inputs unchanged. Repeat the command with `check-delete-branch-if`. Require exit 0 from the check.

### Creating a branch from a snapshot

Use `snapshot.create_branch("refs/heads/topic")` to propose a branch at the snapshot's commit. A snapshot from an annotated tag uses the commit under the tag. Use `snapshot.edit_new_branch(name, changes, author, message)` to propose a new branch with one additional commit. Both methods prepare one push. To start an independent history with no parent, use `CreateBranch`.

For example, a job can fetch the default branch, prepare a file update on a new topic branch and open a pull request after the server confirms the push. Use the same edit rules as for `Snapshot.edit`. An unchanged tree gives `NoChanges` and no branch proposal. The source branch stays unchanged.

Use a trusted repository that has the source commit and its tree. Allow only ordinary, nonsymbolic destinations. Confirm that the selected source commit is correct. The push does not check the current source ref. Pass a fresh receive advertisement to `Update.push`. The server must support `report-status`. An advertised destination gives `StaleRef`. If another writer creates the branch later, the server can reject the push. Check the reply with `Push.finish`. After a lost reply, inspect the destination before retrying. A pending push can still complete.

On Unix, run the [update example](examples/update/) in a fresh private directory. Set `UPDATE` to the absolute path of the executable. Keep the [saved messages](#using-another-http-client) from the same repository. Save the upload advertisement as `upload.refs`, the reply to `shallow-want refs/heads/main` as `response` and the receive advertisement as `receive.refs`. Use trusted input files. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" shallow-edit-new-branch refs/heads/main refs/heads/topic lib/version version.txt
```

Each pair after the branch names gives a repository path and a local input file. Use `shallow-branch` with just the branch names to create the branch without edits. Capture the complete binary output in memory. Exit 2 during preparation means the edit leaves the tree unchanged. Send only a complete, nonempty request after exit 0. Save only this POST's reply as `status`. Keep all inputs unchanged. Repeat the command with `check-` before the operation name. Require exit 0 from the check.

### Setting the executable bit

Use `git.Put.with_executable("bin/run", data, true)` to set mode 100755. Pass `false` to set mode 100644. Supply the complete file contents even when only the mode changes. Mark only trusted files executable.

The ordinary `git.Put(path, data)` preserves the executable bit on existing files during edits and replay. New files and complete replacements default to mode 100644. An explicit choice applies to both edits and complete trees. Replay still checks for concurrent changes to the mode and object ID.

On Unix, use the [update example](examples/update/) in a fresh private directory. Set `UPDATE` to the absolute path of the executable. Reject arguments starting with `-pony` or `--pony` before launch. Save the new contents as `value`. Keep the [saved messages](#using-another-http-client) from one repository. Save the upload advertisement as `upload.refs`, the reply to `want refs/heads/main` as `response` and the receive advertisement as `receive.refs`.

Run `"$UPDATE" edit-mode refs/heads/main bin/run 100755`. For a depth-one fetch, use `shallow-want` and `shallow-edit-mode` together. Capture the complete binary output in memory. Exit 2 during preparation means the tree is unchanged. Send only a complete, nonempty request after exit 0. Save only this POST's reply as `status`. Keep the inputs unchanged. Repeat the command with `check-edit-mode` or `check-shallow-edit-mode` to match the request. Require exit 0 from the check.

### Publishing a generated site

Use a dedicated branch. On the first deployment, call `CreateBranch`. On later deployments, fetch the branch at depth one and call `Snapshot.replace_all_files` with the complete array of `Put` operations, a signature and a message. The new commit has the previous tip as its only parent. The method returns `NoChanges` for an identical tree.

Before you start the [update example](examples/update/), reject any argument that starts with `-pony` or `--pony`. This includes repository paths and local filenames for `create`, `replace`, `shallow-replace` and their checks. The Pony runtime can remove such arguments or exit successfully before the example runs. Use the library directly if you need these names.

Give `create`, `replace` or `shallow-replace` a full branch name and the complete set of repository paths paired with local filenames. For `replace` and `shallow-replace`, capture standard output in memory on Unix. Check the exit status before you send a request.

- Exit 2 means the site is unchanged. Skip the POST. Earlier versions used exit 0 for this case.
- Exit 0 means the example prepared a request. Require nonempty output. Standard output cannot report write failures.
- Exit 1 indicates an error. Discard the output.

Keep the original arguments, advertisements, fetch response and source files for the check. Save only the reply to this POST as `status`. A previous reply for the same branch can also pass the check. Run the same command with the `check-` prefix and the same arguments. Exit 0 means the server confirmed the change. If the reply is missing or malformed, skip the check and inspect the remote before you retry.

**Replacement removes every omitted path.** An empty array clears the site. Output files default to mode 100644. Use [`Put.with_executable`](#setting-the-executable-bit) to choose the mode. This operation can replace directories with files and files with directories. Use `Snapshot.edit` to keep other files and existing executable bits.

When the site changes, the writer can omit blobs that the parent commit already uses for regular or executable files. A file can move to a different path and still use the same blob. The writer checks up to 8 MiB of parent trees, 100,000 entries and 64 levels. If the scan reaches a limit or cannot read a tree, the writer includes all blobs it could not confirm. The input limits still apply to all files.

For a later depth-one fetch, allow room in the [reader limits](#limits) for the commit, all trees and all distinct blobs. Even a single tree with 100,000 distinct blobs exceeds the 100,000-object limit.

If another publisher wins the race, check the latest deployment before publishing again. A newer build may already be live.

### Using another HTTP client

Use Git Smart HTTP protocol v0. Keep all requests on the same trusted repository. Check HTTP status and content type before passing a body to the package. Treat all bodies and file contents as raw bytes.

1. GET `info/refs?service=git-upload-pack`. Pass the body to `Discover.upload`. Inspect `Remote.refs` for full ref names and object IDs.
2. Call `Remote.fetch("refs/heads/main")` or `Remote.fetch_commit(hex)`. POST `Fetch.body` to `git-upload-pack` and pass the response to `Fetch.finish`. Use [`Fetch.finish_pack`](#saving-one-pinned-snapshot) for detached offline reads. To reconstruct a named snapshot to edit files on an existing branch, save the advertisement, ref name, depth and response together.
3. Use `Snapshot.file` and `Snapshot.entries` to inspect the commit. To read several files from a listing, pass each file entry directly to `Snapshot.blob`. On Linux, `Snapshot.export_to` writes a fresh directory. Choose a case-sensitive filesystem under a private, trusted parent. Export rejects symlinks, submodules and names that contain backslashes.
4. Prepare an `Update` or [`AtomicTags`](#publishing-a-version-tag).
5. GET `info/refs?service=git-receive-pack` and pass the body to `Update.push` or `AtomicTags.push`. POST `Push.body` to `git-receive-pack`. Pass the response to `Push.finish`. Only `None` confirms success.

For several commit IDs, call `Remote.fetch_commits(ids, depth)` in step 2. POST `FetchCommits.body` and pass the response to `FetchCommits.finish`.

For the combined fetch, call `Remote.fetch_all()` in step 2. Send `FetchAll.body` and pass the response to either `FetchAll.finish` for a repository or `FetchAll.finish_bundle` to also keep a bundle. For a server with shallow boundaries, save the advertisement and upload response together and use `FetchAll.finish`. If you saved an advertisement and response from an earlier combined fetch, call `Discover.upload`, `Remote.fetch_all` and `FetchAll.finish_bundle` with the saved data. A tag that names a blob appears in `Repository.refs`. Opening that tag as a commit returns `Unsupported`.

For each service, use `application/x-<service>-advertisement` for discovery, `application/x-<service>-request` for POST and `application/x-<service>-result` for the result.

### Archiving release notes

Use two `Put` edits to archive a file and clear the original in one commit. The [update example](examples/update/) reads `.release-notes/next-release.md`, copies the exact bytes to `.release-notes/1.2.3.md` and empties the source. It requires a regular source with mode 100644 and an unused archive path. Supply a version with three groups of ASCII digits separated by dots.

When you publish notes from an announcement revision, compare its draft with the draft in the fetched branch before each push. Stop if the bytes differ. Otherwise you could archive notes that belong to the next release. The update example checks only the branch you fetched. The [retry example](#checking-the-announced-draft) can compare both revisions.

Use a private directory on Unix. Reject arguments that start with `-pony` or `--pony` before launching the example. Keep all [Git messages](#using-another-http-client) from the same trusted repository. Before sending either request, require exit 0 and capture the complete, nonempty standard output in memory.

1. Save the upload advertisement as `upload.refs`. Run `update shallow-want refs/heads/main`. Send the request to upload-pack and save the reply as `response`.
2. Save the receive advertisement as `receive.refs`. Run `update shallow-rotate refs/heads/main version=1.2.3`. Save the proposed commit ID from the 40 bytes at offset 45 of the push request. Send the request to receive-pack only after you check the proposed change.
3. Save only that push’s reply as `status`. Keep the same input files. Run `update check-shallow-rotate refs/heads/main version=1.2.3`. Exit 0 from the check confirms success.

For a full fetch, use `want`, `rotate` and `check-rotate`. If the server rejects the push, check both paths again before you prepare another rotation.

If the reply is missing or malformed, fetch again. Run `update shallow-commit refs/heads/main` after a shallow fetch or `update commit refs/heads/main` after a full fetch. Compare the printed ID without its trailing newline with the proposed commit ID. A match confirms the commit is on the branch. A different tip leaves the result uncertain. Stop and check the branch history. Library callers can keep `Update.new_id` for the [ancestry check](#retrying-a-push).

For `Snapshot.edit`, `Snapshot.edit_new_branch` and `Snapshot.replay`, the writer can omit a blob when an edited regular or executable file already has those bytes in the expected parent. It requires the blob in the snapshot and checks only the paths in the edit. The input still counts toward the [edit limit](#limits).

### Publishing a version tag

Use `Snapshot.annotate_and_delete_tag` to create an annotated version tag and delete a release trigger in one push. Use one trusted repository. The version tag must be absent. The trigger must be an ordinary tag with its original ID. A move away and back to the same ID passes this check.

Check these server conditions before use. Discovery alone cannot confirm them.

- Neither name may be a symbolic ref. Git can follow a symbolic ref and delete its target. This also applies to `Remote.delete_tag`.
- The server must retain the original trigger object until the push completes. This also applies to `Remote.delete_tag`. If another writer moves the trigger and the server prunes the old object, Git can delete the replacement and report success. The client cannot detect this case.
- Every server that handles the request must honor atomic pushes from discovery through completion. Otherwise one change can succeed alone.

1. Before release preparation, keep the `TagRef` from `Remote.tag_ref("refs/tags/release-1")` or from `Snapshot.tag_ref()` on that tag. Its ID identifies the tag object for an annotated tag. If the trigger comes from a CI event, compare the direct ID with the event's expected tag ID. Stop on a mismatch.
2. Fetch the commit to publish. It can differ from the trigger commit. Call `target.annotate_and_delete_tag("refs/tags/v1", who, message, trigger)`. Keep the resulting `AtomicTags` proposal.
3. Call `server.push(proposal, done)`. The server must advertise `atomic`, `report-status` and `delete-refs`. The callback receives `Unsupported` if a capability is missing. It receives `StaleRef` if the server advertises the destination, omits the trigger or advertises a different trigger ID. The client never splits the transaction.

Only `done(None)` confirms success. A mixed reply gives `UnknownOutcome`. Either ref may have changed. After `UnknownOutcome`, check both names in one new discovery. Look for `proposal.created_id` at `proposal.created_name` and the absence of `proposal.deleted.name`. The server can still be processing the push. Do not retry automatically.

The update example uses the part after `refs/tags/` in the annotation. Both `annotate` and `atomic` write `Version v1` followed by a newline for `refs/tags/v1`. Use `refs/tags/0.8.1` for `Version 0.8.1`. Use the same binary to prepare and check a push. The annotation affects the tag ID.

The [update example](examples/update/) reads saved messages. Save the initial upload advertisement as `old.refs`. Fetch the target branch with `shallow-want` and keep its `upload.refs` and `response`. Save the receive advertisement as `receive.refs`. Run `update shallow-atomic refs/heads/main refs/tags/v1 refs/tags/release-1` and capture standard output in memory on Unix. On exit 0, keep a copy of the request and send the complete, nonempty output to receive-pack. The first command contains the proposed tag ID in the 40 bytes at offset 45.

Save only that POST's reply as `status`. Keep the inputs and run `update check-shallow-atomic` with the same three arguments. Exit 0 from the check confirms success. If the reply is missing, unreadable or larger than 8 MiB, the check reports an unknown outcome. Inspect both refs. For a full fetch use `want`, `atomic` and `check-atomic` instead.

#### Checking the tag from a CI event

A tag can move before your job starts. The upload and receive listings can then agree on a replacement. Keep the full tag name and its direct object ID from a trusted event for the same repository. For an annotated tag, a peeled commit ID cannot identify the annotation. If the event only supplies a commit ID, obtain the original tag ID from a trusted record before deleting the tag.

Use the same server conditions and Unix push procedure as above. Reject arguments starting with `-pony` or `--pony` before launch. The Pony runtime can consume them or exit before the program runs. Pass `id=HEX` as the last argument. Use exactly 40 lowercase hexadecimal digits and a nonzero ID.

- To delete an announcement tag, save the upload listing as `upload.refs` and the receive listing as `receive.refs`. Run `update delete-if refs/tags/announce-0.8.1 "id=$ANNOUNCEMENT_ID"`. The example compares the ID with the tag in `upload.refs`. It needs no pack.
- To publish a version and delete the release trigger, prepare the same files as for `shallow-atomic`. Run `update shallow-atomic-if refs/heads/main refs/tags/0.8.1 refs/tags/release-0.8.1 "id=$TRIGGER_ID"`. The example compares the ID with the trigger in `old.refs`. For a full fetch use `atomic-if`.

Both commands also check the receive listing. A mismatch gives `StaleRef` before the example writes a request. After sending the request, save the reply as `status`. Run the same command with `check-` before the operation name and exactly the same arguments and input files. For a deletion with an unknown outcome, inspect the tag before taking further action. A pending push can still complete.

The original `delete` and `atomic` commands check the saved listings alone. Use the commands ending in `-if` to check the direct tag ID from a CI event. Older versions of `delete` ignore extra arguments.

### Moving a release tag

Use `snapshot.replace_tag_with_commit(observed)` to move an existing tag such as `refs/tags/latest-release`. Obtain the `TagRef` with `Remote.tag_ref` or `Snapshot.tag_ref` from the same trusted repository as the snapshot. Use only ordinary, nonsymbolic tags. A server can follow a symbolic ref and update its target. The server must already have the destination commit. To create a missing tag, use `snapshot.tag_commit(name)`.

**Replacement creates a lightweight tag even when the old tag was annotated.** The new ref points directly to `snapshot.commit`. This can move the tag backwards. Confirm that the destination commit is eligible before preparing the replacement. A matching direct ID gives `NoChanges` based on the observation alone.

Pass the proposal to `Update.push` with the receive advertisement from that repository. Without `report-status`, this returns `Unsupported`. Otherwise, a changed or missing tag in the advertisement gives `StaleRef`. A later change can cause the server to reject the push. A move away and back to the same ID passes the check. The update does not guard the source branch. After a conflict, check which release should win before preparing another push.

For the [update example](examples/update/), set `UPDATE` to the absolute path of the executable. Work in a fresh private Unix directory for each attempt. Set `OLD_TAG_ID` to the trusted old direct tag ID. Save only the upload advertisement as `upload.refs`. Verify the selected commit ID on the trusted source branch. Fetch that branch with `shallow-want` and save its reply as `response`. Save the receive advertisement as `receive.refs`. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" shallow-replace-tag-if refs/heads/main refs/tags/latest-release "id=$OLD_TAG_ID"
```

Capture standard output as raw bytes in memory. Exit 2 means the observed tag already points directly to the selected commit. Send no request. Require exit 0 and a complete, nonempty request before sending it to the same repository. Save only this POST’s reply as `status`. An earlier success for the same tag can pass the check because the reply identifies the ref by name alone. Keep all inputs unchanged and repeat the command with `check-shallow-replace-tag-if`. Only a successful check confirms the update. If the reply is missing or invalid, inspect the remote tag before deciding whether to retry. A pending push can still complete.

### Retrying a push

A lost reply can follow a successful push. For an edit to an existing branch, fetch the branch again and check `Snapshot.includes` with the proposed commit ID. For a tag, compare the advertised object ID with the proposed ID. Two annotated tags can point to the same commit and still differ.

For deletion, check that the exact branch or tag in `Update.name` is absent. This check requires continued access to the same refs. A server can hide an existing branch or tag. Absence alone does not identify the writer.

For branch creation, compare the advertised destination ID with `Update.new_id`. A match confirms the desired state at discovery time. It does not identify the writer. A different ID leaves the outcome unresolved. Another writer can create the branch at a descendant of your proposed commit, so ancestry alone is insufficient. Stop on a mismatch. Only prepare edits against a competing branch if you intend to share it and have checked its contents.

After a rejected edit to an existing branch, `Snapshot.replay` checks ancestry and compares the original modes and object IDs of the edited paths. A change to another file can still affect the edit. Check all inputs before replay. For example, if a changelog entry depends on a version number, read the version again. Recompute the edit if necessary.

#### Checking a saved commit ID

A new process can check a proposed edit to an existing branch after a lost reply. Parse the saved ID with `git.ObjectId.from_hex(text)?`. Supply exactly 40 lowercase hexadecimal digits. The constructor rejects the all-zero ID. Parsing checks only the spelling. Use the commit ID, even if a tag points to that commit.

Fetch the same trusted branch again and call `snapshot.includes(id)`. The method returns `true` if the ID matches the branch tip or any ancestor, including ancestors reached through a merge. A complete search without a match returns `false`. If the search finds no match and lacks history, it returns `MissingObject`. Try a greater fetch depth if you need more history.

Use the [fetch example](examples/fetch/) only if the same repository accepts anonymous reads on port 443 with the default CA certificates. For any other endpoint or access scope, create an `https.Server` with the original port, trust roots and credentials and call `fetch`.

For the read-only command, set `ID` to the saved commit ID. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
fetch HOST /OWNER/REPO.git --includes ref=refs/heads/main "id=$ID" depth=16
```

Use a full branch name and one through five decimal digits for depth. Zero requests all available history. The largest depth is 65535. Require exit 0 and exactly `included` or `absent` followed by a newline. Missing history without a match gives exit 1. An error or incomplete output leaves the result unresolved.

Use a branch that accepts only fast-forward updates. The server can still complete a pending push after you get `absent`. Never repeat an append on that evidence alone.

### Concurrent edits to one file

The [retry example](examples/retry/) appends text to an existing file. **It pushes to the specified branch.** Use a trusted test repository that accepts anonymous HTTPS pushes. For all retry commands, require a direct branch ref throughout the operation and permit only fast-forward updates. Run `make https-test ssl=libressl config=debug` with the nightly compiler to exercise the example on a local TLS server.

Build with `make https-example ssl=libressl`. Run `retry` as follows.

```text
build/release/libressl/retry --push HOST PORT /path.git refs/heads/BRANCH file=PATH entry=TEXT [ca=CA_FILE]
```

Use a trusted endpoint and a trusted CA file if you supply one. Pass each argument as a single string. Keep the `file=`, `entry=` and `ca=` prefixes. The Pony runtime processes options such as `--ponyhelp` before the example runs.

The example appends the literal entry and one newline to the existing bytes. It uses a sample CI identity. Include a unique event ID in each entry to distinguish concurrent runs.

On `StaleRef` or `Rejected`, the example fetches at depth one and recomputes the append with `Snapshot.edit`. It allows five retries after the first attempt. A production bot can add a delay between attempts and stop early on permanent rejections.

On `UnknownOutcome`, the example checks `Snapshot.includes` at depth two. If `Snapshot.includes` returns `MissingObject`, the example fetches again at depth four. It never sends another push after a lost reply. Even if the old tip is still visible, the server might still apply the proposal.

- Exit 0 means Git confirmed the push or the example found the proposed commit in the branch history. Standard output contains the commit ID.
- Exit 1 indicates a definite failure, including retry exhaustion.
- Exit 2 means the outcome is unresolved. [Check the commit ID](#checking-a-saved-commit-id) on the `Unresolved` line in standard error. If the server applies that push, running the command again can append a duplicate entry.

#### Updating VERSION

**This command can push a commit to the branch.** Use the [retry example](examples/retry/) with a trusted test repository that accepts anonymous HTTPS pushes. Require a direct branch ref and fast-forward updates throughout the operation.

```text
build/release/libressl/retry --push-version HOST PORT /path.git refs/heads/BRANCH version=1.2.3 event=HEX [ca=CA_FILE]
```

Reject arguments that start with `-pony` or `--pony` before launch. The runtime can consume them before the example runs. Keep the `version=`, `event=` and `ca=` prefixes.

Supply the trusted release event’s nonzero commit ID as 40 lowercase hexadecimal digits. Resolve an annotated tag to its commit first. Pass three groups of ASCII digits separated by dots. The example preserves leading zeros. It limits the version to 1,006 bytes so that `refs/tags/release-` and the version fit the library’s ref limit. The caller must check that the version belongs to this event. The example does not check the tag or version order. It does not check whether the event commit is an ancestor of the branch tip.

The example fetches the event once and the branch before each attempt. Each depth-one fetch can transfer a full tree. Both revisions must contain a regular or executable `VERSION` file. If `VERSION` on the branch contains exactly the requested version followed by one LF byte, the example prints `unchanged` and stops. Otherwise the file must still have the event’s exact bytes. The example replaces those bytes and keeps the latest file mode. It leaves other paths alone.

Follow the [retry and exit rules](#concurrent-edits-to-one-file) with one additional success result. On exit 0, require a full commit ID or `unchanged`. Either result must end with exactly one LF byte. Capture the output as bytes. `unchanged` describes the last branch read. A sixth rejection ends the command with exit 1 without another read. After a lost reply, matching file contents alone cannot confirm a push.

The command leaves any local checkout untouched. Refresh it before the next job uses it. Check the intended release commit before tagging. A later commit can change `VERSION` even when the push succeeded.

#### Collecting release notes

The [retry example](examples/retry/) also demonstrates how a CI job can collect several files in one commit. **This command pushes a commit that deletes each named file from the branch.** Use a trusted test repository that permits anonymous HTTPS pushes and only fast-forward branch updates. Require a direct branch ref throughout the operation.

```text
build/release/libressl/retry --push-notes HOST PORT /path.git refs/heads/BRANCH note=first.md note=second.md [ca=CA_FILE]
```

Use `--added dir=.release-notes` to find added paths. Discard paths without the exact `.release-notes/` prefix. Remove only that prefix. Skip names that still contain a slash. Taking the basename of a nested file can select an unrelated file for deletion. Remove duplicate names across commits.

Select the files before running the command. Pass one to 100 distinct filenames directly under `.release-notes`, in the order you want to append them. Each name needs a nonempty stem and a `.md` suffix. The example rejects slashes, backslashes, `next-release.md` and version names like `1.2.3.md` with three groups of ASCII digits. Each full repository path can contain up to 4,096 bytes. Reject arguments that start with `-pony` or `--pony` before launch. Keep each `note=` prefix.

The example appends to `.release-notes/next-release.md` or creates it if absent. It preserves the existing bytes. For each selected file it removes trailing ASCII whitespace and appends the remaining bytes and two line feeds. Use LF line endings. The destination and inputs must be regular or executable files. The example accepts up to 64 MiB of input including the existing destination. Each filename counts separately even when two files contain the same bytes. The [edit limit](#limits) also applies to the result.

The example calls `Snapshot.edit` once per attempt with a `Put` and one `Remove` per source. It follows the same [retry and exit rules](#concurrent-edits-to-one-file) as the single entry command. **A retry can consume another writer’s changes to the named files.** Use this command only when you want the latest contents at those paths. If a source disappears, the example stops before pushing a new proposal.

#### Removing unneeded release notes

**This command pushes a commit that deletes the selected files.** Use a trusted test repository that permits anonymous HTTPS pushes and only fast-forward branch updates. Require a direct branch ref throughout the operation.

```text
build/release/libressl/retry --push-remove-notes HOST PORT /path.git refs/heads/BRANCH event=HEX note=first.md note=second.md [ca=CA_FILE]
```

For a merged PR without a changelog label, confirm which files the PR added and which branch received them. Use the [same filename and argument rules](#collecting-release-notes) as for collection. Pass the full lowercase ID from the push event’s `head_commit.id` as `event=HEX`. The example does not check PR labels or additions. It does not verify that the event commit is an ancestor of the branch tip.

The command [fetches that commit](#fetching-an-exact-commit) once. Before each removal attempt, it checks that every selected file is readable and still has the same blob ID and mode. A missing or changed file stops the whole edit. The check cannot distinguish a replacement with identical bytes and mode. The command leaves the draft and other files alone. If the removal leaves `.release-notes` empty, the commit omits that directory.

Follow the [retry and exit rules](#concurrent-edits-to-one-file). Require exit 0 and one full commit ID followed by a newline before using the output. If the result is unresolved, check the proposed ID before taking further action.

#### Checking the announced draft

**This command pushes a commit that archives and empties the draft.** Use a trusted test repository that permits anonymous HTTPS pushes and only fast-forward branch updates. Require a direct branch ref throughout the operation.

```text
build/release/libressl/retry --push-rotate HOST PORT /path.git refs/heads/BRANCH version=1.2.3 announced=HEX [ca=CA_FILE]
```

Record the exact commit that the publishing job used to read `.release-notes/next-release.md`. Pass its full lowercase ID as `announced=HEX`. If the job checked out the branch after a tag triggered it, the tag can point to a different commit. Verify that the version, commit and branch belong to the same release. Reject arguments that start with `--pony` before launch.

The command [fetches the announced commit](#fetching-an-exact-commit) once and keeps the draft's blob ID. Before each push, it checks that the branch has the same draft ID and that both drafts have mode 100644. It stops if `.release-notes/1.2.3.md` already exists. It uses the same [archive rules](#archiving-release-notes) as `update rotate`. The library permits up to 4,096 bytes in the archive path. Check the filename limits on machines that check out the branch.

Other files can change between attempts. The command does not check whether the announced commit is an ancestor of the branch tip. It does not compare other files. It requests only a branch update. Follow the [retry and exit rules](#concurrent-edits-to-one-file). Require exit 0 and one full commit ID followed by a newline before using the output. After an unresolved push, check the proposed ID before taking further action.

### Limits

The reader permits 100,000 advertised refs including HEAD. It permits 100,000 local refs excluding HEAD. Ref names can contain up to 1,024 bytes. The local reader descends up to 64 directories under `refs` and follows up to 16 symbolic ref links. Each tree can contain up to 100,000 entries except during [path history](#finding-changes-to-one-path) and [line attribution](#tracing-line-origins), which allow up to 1,000,000 entries per page.

Decoding runs synchronously on the calling actor. The HTTPS client does this work on a network actor. Limit response sizes in the transport. The reader accepts at most 8 MiB of advertisement data, 64 MiB of pack data, 100,000 objects and 128 MiB of decoded data including delta instructions and results. Delta instructions with their size headers must total at least four bytes per delta. The reader accepts at most 30 distance codes in a dynamic DEFLATE block. The reader allows 200,000 DEFLATE blocks, 64 delta levels and 32 tag levels when peeling. Paths can have up to 64 components and 4,096 bytes. Export counts each occurrence of a tree or file against 128 MiB and permits 100,000 entries with a total of 16 MiB of relative paths. Edits allow 128 MiB for the original trees on edited paths and 64 MiB for the contents of all puts, rebuilt trees and the commit. This limit counts duplicate input before deduplication. SHA-1 identifies Git objects. Authenticate the server separately.

For `Snapshot.additions` and `OpenRepository.additions`, each side can read 100,000 entries and 128 MiB of tree data across all directory listings. The limits include ancestor listings and repeated visits to shared trees. The comparison can build up to 16 MiB of paths, counting the full path to each directory it descends into and each new leaf. It skips matching subtrees and does not read blobs.

The pack writer uses pure Pony zlib compression. The writer starts a fixed Huffman block for each object of at least 64 bytes. The writer uses stored blocks (uncompressed data) when the fixed block would save no space. For objects larger than 65,535 bytes, it checks the output after the first 32 KiB of input. If the output exceeds the input by more than 1/32 of the input size, the writer switches to stored blocks. Stopping early can save CPU time on incompressible data. The writer can skip a repetitive suffix that would compress well. For a push, compression runs on the actor that prepares the update. For a private refresh with overlapping packs, compression runs on the actor that calls `FetchBundleChanges.finish`. The HTTPS client calls it on a network actor. Git object IDs stay the same across encodings.

The library does not update a working tree or Git index. It does not implement general rebase or merge. See the [update example](examples/update/) for the steps that use saved messages. Run `make integration` for a complete exchange with a local Git server, including a push race and replay.

## API Documentation

Run `make docs` to generate the API documentation for both packages in `build/git-docs`.
