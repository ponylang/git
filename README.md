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

Build the HTTPS example with `make https-example ssl=openssl_3.0.x` for OpenSSL 3. Run `build/release/openssl_3.0.x/fetch github.com /ponylang/msgpack.git refs/heads/main VERSION`. For LibreSSL, replace `openssl_3.0.x` with `libressl` in both commands.

### Local repositories

For a local checkout, pass the `.git` directory to `OpenRepository`. For a bare repository, pass its root. Use `Repository.snapshot("HEAD")` or supply a full ref name. Use `Repository.at_id` to read a locked revision. Only snapshots from explicit branch names support branch edits.

Use a trusted, stable Git directory with loose or packed refs. The reader scans loose objects and self-contained packs with matching index filenames. It does not use the index contents or run hooks. All object files share the pack limits below. The reader limits metadata to 8 MiB and checks the total of 250,000 directory entries after each directory listing. Linked worktrees, alternates, reftable and concurrent changes are outside this contract. Reopen the directory after changes.

### HTTPS

Create an `https.Server` with a trusted host and repository path. Use `discover` to list refs, `fetch` to read a snapshot and `push` to send an update. The [fetch example](examples/fetch/) reads one file. For private repositories, supply `https.Basic(username, token)?` as the optional `credentials` argument. Only share the server with code that can use those credentials. The client checks the certificate and host name. For a private server you can specify a trusted PEM file of certificate authorities with the `roots` argument. It rejects redirects.

Use `Server.fetch_all` to read a small repository in one upload-pack request after discovery. It requests the advertised HEAD, branches and tags. It skips other namespaces such as `refs/pull/`. Each distinct tip appears once in the request. Use the resulting `Repository` to list tags, open a branch or read a locked commit by ID. Fetch again to refresh the repository. Each fetch requests a self-contained pack. To keep locked revisions on disk, [use another HTTP client](#using-another-http-client) and save both responses. `Server.fetch_all` returns the in-memory repository only. A tag deletion or branch rewrite can make an older commit unavailable in a later fetch.

Choose an explicit branch such as `refs/heads/main` to prepare a commit. The default fetch requests all history. Pass `where depth = 1` for a shallow snapshot. If `Snapshot.includes` or `Snapshot.replay` needs more history, it can return `MissingObject`. Fetch again with a larger depth.

Call `Snapshot.edit` with an array of `Put` and `Remove` operations, a `Signature` and a message. For tags use `Snapshot.tag_commit`, `Snapshot.annotate` or `Remote.delete_tag`. To start a new branch, call `CreateBranch` with the full branch name, a complete array of `Put` operations, a signature and a message. This proposes a commit with no parents. The push requires the branch to be absent. Send the resulting `Update` to the same repository. Only the callback receiving `None` confirms success.

### Publishing a generated site

Use a dedicated branch. On the first deployment, call `CreateBranch`. On later deployments, fetch the branch at depth one and call `Snapshot.replace_all_files` with the complete array of `Put` operations, a signature and a message. The new commit has the previous tip as its only parent. The method returns `NoChanges` for an identical tree.

**Replacement removes every omitted path.** An empty array clears the site. All output files have mode 100644. This operation can replace directories with files and files with directories. Use `Snapshot.edit` to keep other files and existing executable bits.

When the site changes, the push request includes every distinct blob, including unchanged assets. For a later depth-one fetch, allow room in the [reader limits](#limits) for the commit, all trees and all distinct blobs. Even a single tree with 100,000 distinct blobs exceeds the 100,000-object limit.

If another publisher wins the race, check the latest deployment before publishing again. A newer build may already be live.

### Using another HTTP client

Use Git Smart HTTP protocol v0. Keep all requests on the same trusted repository. Check HTTP status and content type before passing a body to the package. Treat all bodies and file contents as raw bytes.

1. GET `info/refs?service=git-upload-pack`. Pass the body to `Discover.upload`. Inspect `Remote.refs` for full ref names and object IDs.
2. Call `Remote.fetch("refs/heads/main")`. POST `Fetch.body` to `git-upload-pack` and pass the response to `Fetch.finish`. To cache the snapshot, save the advertisement, selected name, depth and response together.
3. Use `Snapshot.file` and `Snapshot.entries` to inspect the commit. To read several files from a listing, pass each file entry directly to `Snapshot.blob`. On Linux, `Snapshot.export_to` writes a fresh directory. Choose a case-sensitive filesystem under a private, trusted parent. Export rejects symlinks, submodules and names that contain backslashes.
4. Prepare an `Update` as above.
5. GET `info/refs?service=git-receive-pack` and pass the body to `Update.push`. POST `Push.body` to `git-receive-pack`. Pass the response to `Push.finish`. Only `None` confirms success.

For the combined fetch, call `Remote.fetch_all()` in step 2. Send `FetchAll.body` and pass the response to `FetchAll.finish`. Save the advertisement and response together. To reopen them offline, call `Discover.upload`, `Remote.fetch_all` and `FetchAll.finish` with the saved data. A tag that names a blob appears in `Repository.refs`. Opening that tag as a commit returns `Unsupported`.

For each service, use `application/x-<service>-advertisement` for discovery, `application/x-<service>-request` for POST and `application/x-<service>-result` for the result.

### Retrying a push

A lost reply can follow a successful push. Fetch the branch again and check `Snapshot.includes` with the proposed commit ID. For a tag, compare the advertised object ID with the proposed ID. For deletion, check that the tag is absent. This check requires continued access to the same refs. A server can hide an existing tag. Two annotated tags can point to the same commit and still differ.

If another publisher creates a branch first, fetch that branch and prepare edits against its contents.

After a rejected edit to an existing branch, `Snapshot.replay` checks ancestry and compares the original modes and object IDs of the edited paths. A change to another file can still affect the edit. Check all inputs before replay. For example, if a changelog entry depends on a version number, read the version again. Recompute the edit if necessary.

### Limits

The reader permits 100,000 advertised refs including HEAD. It permits 100,000 local refs excluding HEAD. Ref names can contain up to 1,024 bytes. The local reader descends up to 64 directories under `refs` and follows up to 16 symbolic ref links. Each tree can contain up to 100,000 entries.

Decoding runs synchronously on the calling actor. The HTTPS client does this work on a network actor. Limit response sizes in the transport. The reader accepts at most 8 MiB of advertisement data, 64 MiB of pack data, 100,000 objects and 128 MiB of decoded data including delta instructions and results. It allows 200,000 DEFLATE blocks, 64 delta levels and 32 tag levels. Paths can have up to 64 components and 4,096 bytes. Export counts each occurrence of a tree or file against 128 MiB and permits 100,000 entries with a total of 16 MiB of relative paths. Edits allow 128 MiB for the original trees on edited paths and 64 MiB for the contents of all puts, rebuilt trees and the commit. This limit counts duplicate input before deduplication. SHA-1 identifies Git objects. Authenticate the server separately.

The library does not update a working tree or Git index. It does not implement general rebase or merge. See the [update example](examples/update/) for the steps that use saved messages. Run `make integration` for a complete exchange with a local Git server, including a push race and replay.

## API Documentation

Run `make docs` to generate the API documentation for both packages in `build/git-docs`.
