# Local repositories

Use a filesystem that can reliably list the repository directories. On [affected Pony versions](https://github.com/ponylang/ponyc/issues/9034), a directory read error can hide a loose ref. A lookup can then return an older packed ID without reporting an error. An incomplete listing can also hide the index and make the staging area appear empty.

For a local checkout, pass the `.git` directory to `OpenRepository`. For a bare repository, pass its root. Use `Repository.snapshot("HEAD")` or supply a full ref name. Use `Repository.at_id` to read a locked revision. To edit files on an existing branch, select it by its full name. A pinned or tagged snapshot can supply the parent for a [new branch](git-guide-branches.md#creating-a-branch-from-a-snapshot).

If you only need names and IDs, call `OpenRepository.refs(dir)`. It returns the same immutable map as `Repository.refs` without reading the object database. For example, filter the keys by the prefix `refs/tags/` to list tags. The map contains the target ID for each resolved symbolic ref. It omits symbolic refs with missing targets, such as an unborn HEAD. The method returns `InvalidRequest` for a NUL in the path and `ReadFailed` for a read or permission failure. It returns `InvalidData` when it detects a format error or exceeds a limit. This includes symbolic ref cycles and chains longer than 16 links.

A direct ID can name a missing object. For an annotated tag, it names the tag object. Use `Repository.snapshot` when you need the commit. The [update example](https://github.com/ponylang/git/tree/main/examples/update/) prints one direct ID with `update local-id HEAD .git`. Replace `HEAD` with a full ref name to read another ID. Reject arguments starting with `-pony` or `--pony` before launch. Check for exit 0 and a full 40-digit lowercase hexadecimal ID followed by a newline.

Use a trusted, stable Git directory with loose or packed refs. `OpenRepository(dir)` scans loose objects and self-contained packs with matching index filenames. It does not use the index contents or run hooks. All object files share the [pack limits](git-guide-limits.md). You can still use `OpenRepository.refs(dir)` when the objects exceed these limits. Both methods reject misplaced headers in `packed-refs`. Each peeled ID must immediately follow a ref record. The reader limits metadata to 8 MiB and checks the total of 250,000 directory entries after each directory listing. Linked worktrees, alternates, reftable and concurrent changes are outside this contract. Reopen the directory after changes.

## Reading HEAD

Use `git.OpenRepository.head(dir)` to find out which ref a checkout selected. A `String` gives the immediate full ref name. A detached HEAD gives an `ObjectId`. Check for a `GitError` before using either value. Two branches can share a commit, so the resolved ID alone cannot tell you which branch is current.

The reader does not follow symbolic refs. For an unborn branch it returns the name even though the branch has no commit yet. An alias or a cycle can also give a name. Use `OpenRepository.refs(dir)` to resolve HEAD. The two reads need a stable directory.

Use a trusted SHA-1 Git directory with reliable listings, at most 250,000 directory entries and the rights `FileRead`, `FileStat` and `FileLookup`. Only the HEAD file supplies data. Use a full ref name of up to 1,024 bytes after `ref:` and one space, or a full lowercase ID, with at most one trailing LF. A missing or malformed HEAD gives `InvalidData`. If the Git directory or its HEAD file is a symlink, the reader returns `ReadFailed`.

Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `local-head .git`. Reject arguments starting with `-pony` or `--pony` before launch. Require exit 0 and a complete line. The output starts with `refs/` for a symbolic name. Otherwise expect a 40-digit lowercase hexadecimal ID. Treat ref names as untrusted bytes.
