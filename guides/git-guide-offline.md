# Offline snapshots and bundles

## Saving one pinned snapshot

Use a single pack when you need one revision offline. To keep all the branch and tag names as well, [save a bundle](#saving-a-dependency-for-offline-use).

Call `server.fetch_pack("refs/tags/0.8.0", done)` for a named ref or `server.fetch_commit_pack(hex, done)` for a locked commit. Both default to depth one. Use `where depth = 0` to request all available history. The callback receives a `git.PackedSnapshot` or an `https.Failure`. With another HTTP client, use `Fetch.finish_pack` in place of `Fetch.finish`.

1. Read the revision through `result.snapshot`. For an annotated tag, check `snapshot.tip.hex` against the tag ID you selected. Record `snapshot.commit.hex` as the pin. Keep the pin in a trusted place separate from the cache.
2. Send the result to your actor before writing to disk. Save `result.pack` as binary data in a new private file. Check the write result and `file.errno()` after closing. Keep the file within the same access scope as the repository. Keeping `result.pack` in memory can retain the entire upload response. The server can send extra objects. To omit them, [build a pack from the snapshot](#packing-one-commit-and-its-tree).
3. Check the file size before reading. Allow at most 64 MiB. Call `ReadPack(bytes, pin)` and require `snapshot.commit.hex == pin` for an exact commit. The reader can also peel a tag ID. The reopened snapshot has no ref name. You can read files. On Linux with a case-sensitive filesystem, you can also [export directories](#exporting-one-directory). Use the snapshot to create a branch on a server that has the source objects. With sufficient history, you can also [fast-forward a branch](git-guide-branches.md#advancing-a-branch). To edit files on an existing branch, fetch it by name.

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

## Packing one commit and its tree

Call `snapshot.pack_bytes()` to save one revision from a larger repository. The result is a binary `String` or a `GitError`. Keep `snapshot.commit.hex` as a trusted pin separate from the pack. Reopen the pack with `git.ReadPack(bytes, pin)` and check that the returned commit matches the pin.

The new pack includes the selected commit, all its directory trees and the blobs for files and symbolic links. It preserves empty directories and repeated references to the same object. Each distinct object ID has one full record. Record order is unspecified. The pack omits parent commits, tag objects and unrelated objects. It does not follow submodule links. The pack carries no ref names or shallow boundary. A history walk can return `MissingObject`.

**Check who can read the contents.** All selected objects keep their original bodies, including commit messages, signatures, parent IDs, submodule IDs and link targets. The writer skips submodules even if their IDs are all zeros. A missing file, link or directory object gives `MissingObject`.

Each call compresses synchronously and allocates a complete pack. Allow 100,000 entries across distinct trees. Count each tree once, including entries for submodules. Packing does not construct paths. It can succeed even when a later path lookup exceeds the depth limit. The [pack writer limits](git-guide-objects.md#writing-a-pack-of-selected-objects) also apply. A malformed tree, an unexpected object kind or an exceeded limit gives `InvalidData`.

On Unix, put the source `objects.pack` in a private directory. Set `UPDATE` to the absolute path of the example and `PIN` to the full lowercase commit ID. In that directory, run `"$UPDATE" offline-pack "$PIN" >snapshot.pack` with a fresh output path. Redirecting to the input path truncates the source. Check the exit status and reopen the result before using it. A failed write can truncate output even at exit 0.

## Archiving a snapshot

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

## Refreshing one saved pack

Use `--refresh-pack` to follow one ref when the full history exceeds the [reader limits](git-guide-limits.md#limits). Start with a trusted, complete `objects.pack` from a depth-one fetch. Use the same repository, server and access rights. Keep the file stable in a private directory without a `saved` entry. For example, run this command from the directory that contains the pack.

```sh
fetch github.com /ponylang/msgpack.git --refresh-pack ref=refs/tags/0.8.0
```

The example calls `Server.discover_for_fetch` once. It passes the advertised ID to `ReadPack`. For an annotated tag the pack must contain the tag object too. If the ID, a tag target or the root tree is missing, the example calls `AdvertisedRefs.fetch_pack` at depth one. The request uses the same listing. It sends no old IDs from the cache. The server can move the ref after discovery.

Check for exit 0 and one of these two output lines. In both cases `HEX` is the 40-digit lowercase commit ID after peeling tags.

- `cached HEX` means the reader found the commit and its root tree in `objects.pack`. The client skipped the POST.
- `HEX` alone means the example wrote a new pack to `saved/objects.pack`. The original file stays in place.

Other errors stop the command. Discard partial output on failure. A cache hit does not verify all files or prove the ref stayed at the same ID. Check any expected pin and [export the files you need](#saving-one-pinned-snapshot) before replacing a pack. Keep older packs for pins you still use.

## Saving a dependency for offline use

Use `Server.fetch_bundle` to get the same refs as `fetch_all` and the bytes of a Git version 2 bundle. The callback receives a `git.Bundle` or an `https.Failure`. Send the bundle to your actor before you write to disk. The [fetch example](https://github.com/ponylang/git/tree/main/examples/fetch/) saves `saved/repo.bundle` when you supply `--bundle` after the host and repository path. Run it in a private working directory. It fails if `saved` exists. Discard partial output after an error.

1. Call `bundle.repository.snapshot("refs/tags/v1")` to select a version from this fetch. Record `snapshot.commit.hex` as the pin. For an annotated tag, `snapshot.tip.hex` identifies the tag itself. If you selected a tip before this fetch, compare its ID with `snapshot.tip.hex` before accepting the pin.
2. Open a new file in a private directory and call `file.writev(bundle.chunks)`. Dispose of the file and check both the write result and `file.errno()`. Keep older bundles while you use their pins. A branch rewrite or tag deletion can remove a commit from later fetches.
3. To reopen the file, check its size before reading it. Allow at most 72 MiB. Pass the bytes to `ReadBundle` once. Use `repository.at_id(pin)` to read files or export the pinned commit without a network connection. Verify that you can read the required files or export the intended directory or snapshot before you publish the pin.

To use the update example with a saved bundle, run `bundle-info`, `bundle-read`, `bundle-id`, [`bundle-object`](git-guide-objects.md#reading-an-object-by-id), [`bundle-added`](git-guide-https.md#finding-paths-added-by-a-commit), `bundle-export` or [`bundle-export-dir`](#exporting-one-directory) in the directory with `repo.bundle`. For a saved single ref, `export` grants the required file permissions and `limited-export` shows what happens without `FileChmod`.

The pack checksum excludes the refs. Keep pins in a trusted location. The reader accepts a header of up to 8 MiB with up to 100,000 names of at most 1,024 bytes each. It accepts HEAD and full names under `refs/`. It checks the pack and each named tip. A later file or history lookup can still return `MissingObject`. Version 3 bundles and bundles with prerequisites return `Unsupported`. The writer rejects servers that advertise shallow boundaries.

## Exporting one directory

On case-sensitive Linux, call `snapshot.export_directory("src/package", destination)` to write the contents of `src/package` directly into a fresh directory. For example, `src/package/main.pony` becomes `main.pony` there. Use a literal repository path with no leading or trailing slash or backslashes. For an empty path, the method returns `InvalidRequest`. Use `export_to` to export the whole tree.

A symlink or submodule outside the selected directory does not prevent export. The method never follows one. If the selected directory contains a link or submodule, the method returns `Unsupported` before any writes. The [export limits](git-guide-limits.md#limits) start at the selected directory. To find the directory, the method reads up to 100,000 entries across all ancestor directories. The path can contain up to 64 components and 4,096 bytes.

Choose a destination under an existing private, trusted parent. Grant `FileStat`, `FileMkdir`, `FileLookup`, `FileCreate`, `FileRead`, `FileWrite` and `FileChmod`. Keep other writers out during export. Discard any partial directory after `ExportFailed`.

With a saved `repo.bundle`, run `update bundle-export-dir HEX dir=src/package out=chosen`. Use a full lowercase commit ID for `HEX`. The example rejects a tag object ID. Pass each prefixed argument as one string. Reject arguments starting with `-pony` or `--pony` before launching the example.

## Refreshing a saved bundle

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

## Reusing objects in a private cache

Use `server.refresh_private_bundle(saved, done)` only with a complete bundle from the **same trusted repository with the same access rights**. It can disclose up to 256 old commit IDs to the server. It keeps old objects even after a branch or tag disappears. Keep the cache private.

1. Pass the `Bundle` from `fetch_bundle` or open the saved bytes with `ReadBundle.retain(data)`. Handle a `GitError` before contacting the server. The bundle format does not identify the server or prove that history is complete.
2. On `RefsUnchanged`, keep the original. On `Bundle`, save its chunks in order to a new file as for [offline use](#saving-a-dependency-for-offline-use). On `https.Failure`, discard any partial output. The client makes no automatic retry.
3. Verify the pins and files you need before replacing the cache. An old pin can still work offline after the server drops the commit. Use `fetch_bundle` to start fresh when access changes, to remove old cache data or to recover from missing objects. Both refresh methods can report unchanged refs and leave old data in place.

The client compares HEAD, branches and tags. If every selected ID was already a direct tip of HEAD, a branch or a tag in the saved bundle, the client can reuse the pack without a POST. The names can change. Otherwise it requests the other tip IDs in one POST. It offers old commits from HEAD and branches that still have the same names. The server can send objects the cache already has.

Each input pack and the combined pack must fit the [reader limits](git-guide-limits.md#limits). The client checks both inputs independently. If the packs overlap, it encodes the new objects in full. The combined pack can exceed the limit even when the download is small. Allow memory for both inputs, decoded objects and the result. A refresh can retain large amounts of deleted history. If the cache exceeds a limit, the client returns `InvalidData`. This can also indicate a malformed reply. You can request a separate `fetch_bundle` to compact the cache. Keep the old file while your pins depend on it.

Successive HTTPS refreshes share objects in memory. Keeping the latest bundle can also keep the network actors that allocated those objects alive. In a long-running client, periodically read the saved file again on your own actor. Call `ReadBundle.retain` on those bytes and release earlier bundles, repositories and snapshots.

With a separate HTTP client, call `remote.refresh_private_bundle(saved)`. It returns `RefsUnchanged`, `Bundle`, `MissingRef`, `Unsupported` or `FetchBundleChanges`. Only `FetchBundleChanges` needs a POST. The request retains the private cache. Give the transport only `body`. Pass the response to `finish` to get a `Bundle` or a `GitError`.

For the [fetch example](https://github.com/ponylang/git/tree/main/examples/fetch/), use `--refresh-private` in place of `--refresh`. It reads `repo.bundle` and prints `unchanged` or the path to the new file. Check the exit status first.
