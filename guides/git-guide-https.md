# HTTPS

Use a compiler that includes [the TLS hostname check](https://github.com/ponylang/ponyc/pull/6528).

Build both HTTPS examples with `make https-example ssl=openssl_3.0.x` for OpenSSL 3. Run `build/release/openssl_3.0.x/fetch github.com /ponylang/msgpack.git refs/heads/main VERSION`. For LibreSSL, replace `openssl_3.0.x` with `libressl` in both commands.

Create an `https.Server` with a trusted host and repository path. Use `discover` to list refs, `fetch` to read a snapshot and `push` to send an update. The [fetch example](https://github.com/ponylang/git/tree/main/examples/fetch/) reads one file. For private repositories, supply `https.Basic(username, token)?` as the optional `credentials` argument. Only share the server with code that can use those credentials. The client checks the certificate and host name. For a private server you can specify a trusted PEM file of certificate authorities with the `roots` argument. The HTTPS client rejects redirects.

Use `Server.fetch_all` to read a small repository in one upload-pack request after discovery. It requests the advertised HEAD, branches and tags. It skips other namespaces such as `refs/pull/`. Each distinct tip appears once in the request. Use the resulting `Repository` to list tags, open a branch or read a locked commit by ID. Fetch again to refresh the repository. Each `fetch_all` requests a self-contained pack.

For every branch push, ensure the destination is never a symbolic ref. Git can follow a symbolic branch and change another ref. The advertised ID alone cannot tell you whether the branch is symbolic.

Choose an explicit branch such as `refs/heads/main` to update that branch. The default fetch requests all history. Pass `where depth = 1` for a shallow snapshot. If `Snapshot.includes` or `Snapshot.replay` needs more history, it can return `MissingObject`. Fetch again with a larger depth.

Call `Snapshot.edit` with an array of `Put` and `Remove` operations, a `Signature` and a message. For tags use [`Snapshot.replace_tag_with_commit`](git-guide-publishing.md#moving-a-release-tag), `Snapshot.tag_commit`, `Snapshot.annotate` or `Remote.delete_tag`. To [branch from a snapshot](git-guide-branches.md#creating-a-branch-from-a-snapshot), call `Snapshot.create_branch` or `Snapshot.edit_new_branch`. To start an independent history, call `CreateBranch` with the full branch name, a complete array of `Put` operations, a signature and a message. This proposes a commit with no parents. The push requires the branch to be absent. Send the resulting `Update` to the same repository. Only the callback receiving `None` confirms success.

## Reading the remote HEAD target

Use `Server.discover` over HTTPS or pass the upload-pack advertisement to `Discover.upload`. On success, call `remote.head_target()` to read the full name the server advertises for symbolic HEAD. Two branches can point to the same commit. Use the advertised name to distinguish them.

A missing mapping gives `None`. The server can omit the mapping even when HEAD names a branch. A malformed target or conflicting HEAD mappings give `InvalidData`. Treat the name as untrusted. The server can hide the target ref. If you need a branch, require the `refs/heads/` prefix. Check `remote.refs` and your access rules before selecting it. A later `Server.fetch` requests a new listing. The refs can change between calls.

Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `remote-head` in a private directory that contains the upload-pack advertisement in `upload.refs`. The command prints the name and a newline for a mapping. It prints nothing for `None`. Check the exit status first. A failed write can also give empty output at exit 0. Use the library when you need to distinguish these cases.

## Fetching an exact commit

For a CI event or a locked dependency, call `server.fetch_commit(hex, done)`. Give it the full 40-character lowercase commit ID. With an annotated tag, use `snapshot.commit.hex`. If you request the tag object's own ID and the server sends it, `Fetch.finish` returns `Unsupported`. The [fetch example](https://github.com/ponylang/git/tree/main/examples/fetch/) takes `--commit HEX VERSION` after the host and repository path.

The default depth is one. Use `where depth = 0` for all available history. Positive depths require the server's `shallow` capability. The snapshot has an empty name. Both `tip` and `commit` identify the requested commit. You can read files, export the tree or propose a tag. Fetch a branch by name to edit it.

The client discovers refs first. `Remote.fetch_commit` returns `InvalidRequest` for a malformed or all-zero ID. For an ID absent from the advertised refs and peeled tag targets, the client requires `allow-reachable-sha1-in-want`. If a required capability is missing, `Remote.fetch_commit` returns `Unsupported`. In both error cases the HTTPS callback receives the error without a POST. The client never substitutes a branch tip.

Handle `FetchRejected` in exhaustive matches on `GitError` and `https.Failure`. `Fetch.finish`, `Fetch.finish_pack`, `FetchCommits.finish`, `FetchBundleChanges.finish`, `FetchAll.finish` and `FetchAll.finish_bundle` return this error if the upload response contains only one Git error packet with a message. If the server advertises shallow boundaries, `finish_bundle` returns `Unsupported` first. `FetchRejected` omits the server's text. HTTP errors remain separate.

With the [update example](https://github.com/ponylang/git/tree/main/examples/update/), save the advertisement as `upload.refs`. Run `pin-want HEX` to write the request to standard output on Unix. Send the bytes to the [upload service](git-guide-publishing.md#using-another-http-client) and save the response as `response` (up to 72 MiB). Run `pin-info HEX` to print both IDs or `pin-read HEX PATH` to read a file.

## Fetching several commits

For a push event, call `server.fetch_commits(ids, done where depth = 2)`. Pass an `Array[String] val` of 1 through 2,048 commit IDs. Skip empty events. Check that the event contains all the commits you need. The HTTPS client requests only the IDs you supply and their history up to the requested depth.

The same ID, capability and depth rules apply as for [one commit](#fetching-an-exact-commit). After discovery the client requests each distinct ID once in a single POST. Repeats count toward the limit. The callback receives an `Array[git.Snapshot] val` in input order, including repeats, or one `https.Failure`. A missing requested commit or root tree fails the batch. A missing parent can still fail a later comparison.

Each snapshot retains the entire shared pack's decoded objects. The [pack limits](git-guide-limits.md#limits) apply to the whole batch. Each call to `additions` has its own limits. Process one snapshot per actor behavior. Use smaller batches to limit work and memory.

On Unix, run `fetch HOST /OWNER/REPO.git --added dir=.release-notes id=HEX id=HEX` with the [fetch example](https://github.com/ponylang/git/tree/main/examples/fetch/). Use `dir=` for all paths. This output includes links and submodules. Use `Snapshot.additions` directly if you need the modes. Check the arguments before launch because the Pony runtime consumes its own switches. Capture standard output as raw bytes and keep it out of CI logs. For each commit the example writes each added path followed by a NUL byte, then one extra NUL byte. An empty group has just one NUL byte. The example buffers up to 16 MiB including separators. Require exit status zero and one complete group per ID with no trailing data. A write failure can truncate the output even on success.

## Finding paths added by a commit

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

If the history fits the [limits](git-guide-limits.md#limits), you can use one `fetch_all` and call `Repository.at_id` for each event commit. Check that `snapshot.commit.hex` equals the commit ID you passed to `Repository.at_id`. Stop if a commit is missing. Process one commit per actor behavior to limit temporary storage.

With a saved bundle, run `update bundle-added HEX dir=.release-notes` in the directory with `repo.bundle`. Use `dir=` for the whole tree. The example requires a commit ID and writes NUL-separated paths on Unix. It includes links and submodules.

## Choosing a tag from one listing

Use `server.discover_for_fetch(done)` when you need to see the available versions before you choose one. Calling `server.fetch_pack` after `server.discover` gets a second listing. A tag can move between the two requests.

1. Send the `https.AdvertisedRefs` result to your actor. Check `listing.refs` for full names such as `refs/tags/0.8.0`. Each ID identifies the ref tip. For an annotated tag this is the tag object.
2. Call `listing.fetch_pack(name, done)`. It requests that exact ID from the original server. The default depth is one. Use `where depth = 0` for full history. The server can refuse the old ID. The client never follows a replacement.
3. Send the result to your actor. `fetch_pack` calls `done` immediately on the calling actor if the name is missing or if you request a positive depth without shallow support. Otherwise a network actor calls it. On success, use `result.snapshot.commit.hex` as the pin and [save the pack](git-guide-offline.md#saving-one-pinned-snapshot).

The listing retains the server and its credentials. Keep it only while you need to fetch. Use it only while the endpoint serves the same trusted repository. Give a selector only `listing.refs` if it needs no network access. A map key can retain the entire advertisement. Use `snapshot.name` to keep just the name.

In a fresh private directory, run the [fetch example](https://github.com/ponylang/git/tree/main/examples/fetch/) with one or more literal tag names in preference order.

```sh
fetch github.com /ponylang/msgpack.git --select tag=0.8.0 tag=0.7.0
```

The example selects the first listed match in argument order. It does no version comparison. If the fetch fails, the command stops without requesting another tag. The example prints only the commit ID. For the selected name and direct ID, use `result.snapshot.name` and `result.snapshot.tip.hex`. Use the same argument, file and output checks as for [`--pack`](git-guide-offline.md#saving-one-pinned-snapshot).

## Selecting the default branch

Call `listing.head_target()` on the result of `Server.discover_for_fetch` to read the [advertised HEAD target](#reading-the-remote-head-target). The method reads the same listing as `listing.refs`. It makes no network requests. Anyone with the listing can fetch repeatedly from that repository with the server’s credentials. Share only the name and IDs with code that needs no network access.

In a fresh private directory, run the [fetch example](https://github.com/ponylang/git/tree/main/examples/fetch/) with a single `default-branch` argument after `--select`.

```sh
fetch github.com /ponylang/msgpack.git --select default-branch
```

The example requires a target under `refs/heads/` and matching IDs for HEAD and that branch. It stops before the fetch if either ref is missing, the mapping is absent or invalid, or the IDs differ. It calls `listing.fetch_pack` with the branch name to request the listed ID at depth one. The server can refuse that ID if the branch moves. On success the example saves `saved/objects.pack` and prints the commit ID. Use the same file and output checks as for [a pinned snapshot](git-guide-offline.md#saving-one-pinned-snapshot).
