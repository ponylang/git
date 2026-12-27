# Files and directories

If you already have a snapshot, call `snapshot.file("VERSION")` to read the file at that commit. Use `snapshot.entries()` to list the root directory or `snapshot.entries("docs")` to list a subdirectory. Both operations can return a `GitError`.

## Listing one local directory

Call `git.OpenRepository.entries(dir, "HEAD", "docs")` to list the immediate children of `docs`. Omit the path to list the root. The [local file rules](#reading-one-local-file) apply to targets, permissions, path syntax and indexed reads. The limit of 100,000 entries includes the selected listing and all its ancestor listings.

The result is an immutable array of `Entry` values in Git order or a `GitError`. Each entry has a raw byte name, a mode and an object ID. The directory mode is `"40000"`. A listing can include symlinks and submodules. The reader does not follow them. It checks the trees along the path. It can list an entry even when the object it names is missing, unless the reader needs that object as a delta base.

On Unix, run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `dir=` for the root or `dir=PATH` for a directory. Use a full lowercase ID for `entries-pin`. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
build/release/update entries HEAD .git dir= >root.bin
build/release/update entries-pin "$COMMIT_ID" .git dir=docs >docs.bin
```

Each record contains a six-digit octal mode, a space, the 40-digit lowercase ID, a tab, the raw name and a NUL byte. The example pads the directory mode to `040000`. Capture the output as bytes and keep it out of CI logs. Names can include tabs and newlines. Check the exit status. A failed write can truncate the output even at exit 0. Use the library directly when you need the complete listing.

## Listing all leaf paths

Call `snapshot.leaves()` or `git.OpenRepository.leaves(dir, "HEAD")` to list files, links and submodules recursively. The local reader follows the [local file rules](#reading-one-local-file) for targets, rights and indexed reads. It follows annotated tags to a commit and walks its trees. It does not follow leaf entries.

The result is an immutable array of `TreeLeaf` values in path byte order or a `GitError`. Each leaf has a repository-relative `path` and an `entry` with a basename, mode and ID. The list omits directories. A missing tree gives `MissingObject`. A leaf ID can be all zeros or name a missing object. Check for a regular or executable file before using `snapshot.blob(leaf.entry)`.

The walk allows up to 100,000 entries and 128 MiB of tree data. Each visit counts, including repeated subtrees. Paths can total up to 16 MiB including directory prefixes. Each path can have up to 64 components and 4,096 bytes. Exceeding a limit gives `InvalidData`.

On Unix, run `build/release/update leaves HEAD .git` or `build/release/update leaves-pin "$COMMIT_ID" .git`. Use the [directory listing precautions and output format](#listing-one-local-directory). The last field contains the full repository-relative path.

## Reading one local file

Call `git.OpenRepository.file(dir, "HEAD", "VERSION")` when you need only one file. For a branch or tag, use its full ref name. For a pin, pass `git.ObjectId.from_hex(hex)?` as the second argument. A string always means a ref name. An ID skips ref discovery. The reader peels annotated tags to commits.

Use the same trusted, stable Git directory, permissions and [pack limits](git-guide-trees.md#reading-one-local-snapshot) as for a local snapshot. The reader checks the indexes, the objects along the selected path and any delta bases it needs. It reads up to 100,000 entries across those directory listings. A missing sibling blob does not prevent a read. A malformed listing, a missing object on the path or a damaged delta base can still stop it.

Supply a repository path with forward slashes. The result contains the raw bytes of a regular or executable file or a `GitError`. The reader rejects symlinks and submodules. It never follows them. Use `OpenRepository.snapshot` to read many files from the same tree.

On Unix, the [update example](https://github.com/ponylang/git/tree/main/examples/update/) writes file bytes to standard output. Reject arguments that start with `-pony` or `--pony` before launch. Use the library directly for paths with these prefixes. The `file-pin` command requires 40 lowercase hexadecimal digits and rejects the all-zero ID. Check the exit status and verify the output before using it. A failed write can truncate the output even when the command exits with status 0.

```sh
build/release/update file HEAD .git VERSION
build/release/update file-pin "$COMMIT_ID" .git VERSION
```

## Exporting one local directory

On case-sensitive Linux, use `OpenRepository.export_directory(dir, target, path, destination)` to extract a package without opening the whole snapshot. Use the same stable Git directory, file permissions and target as for [one local file](#reading-one-local-file). Supply a nonempty path relative to the repository root. The [directory export rules](git-guide-offline.md#exporting-one-directory) apply. Use a fresh destination outside the repository under a private, trusted parent.

The reader checks the target commit and reads the trees along the path. It loads the selected files and any required delta bases. A missing sibling blob outside the selection does not prevent export unless a selected object needs that blob as a delta base. The [pack, index and object limits](git-guide-trees.md#reading-one-local-snapshot) apply across the operation. The reader allows 100,000 entries in the ancestor listings and another 100,000 in the selected tree. A link or submodule inside the selection gives `Unsupported`.

The reader closes the packs before writing. A read failure leaves the destination untouched. If writing fails, `ExportFailed` can leave a partial directory. Discard it and start with a new destination.

```sh
build/release/update indexed-export-dir HEAD ../project/.git dir=packages out=source
build/release/update indexed-export-dir-pin "$PIN" ../project/.git dir=packages out=pinned
```

Use a full lowercase object ID for `PIN`. Reject arguments starting with `-pony` or `--pony` before launch. Check the exit status before using the files.
