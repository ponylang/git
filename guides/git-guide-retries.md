# Retries and concurrent edits

## Retrying a push

A lost reply can follow a successful push. For an edit to an existing branch, fetch the branch again and check `Snapshot.includes` with the proposed commit ID. For a tag, compare the advertised object ID with the proposed ID. Two annotated tags can point to the same commit and still differ.

For deletion, check that the exact branch or tag in `Update.name` is absent. This check requires continued access to the same refs. A server can hide an existing branch or tag. Absence alone does not identify the writer.

For branch creation, compare the advertised destination ID with `Update.new_id`. A match confirms the desired state at discovery time. It does not identify the writer. A different ID leaves the outcome unresolved. Another writer can create the branch at a descendant of your proposed commit, so ancestry alone is insufficient. Stop on a mismatch. Only prepare edits against a competing branch if you intend to share it and have checked its contents.

After a rejected edit to an existing branch, `Snapshot.replay` checks ancestry and compares the original modes and object IDs of the edited paths. A change to another file can still affect the edit. Check all inputs before replay. For example, if a changelog entry depends on a version number, read the version again. Recompute the edit if necessary.

## Checking a saved commit ID

A new process can check a proposed edit to an existing branch after a lost reply. Parse the saved ID with `git.ObjectId.from_hex(text)?`. Supply exactly 40 lowercase hexadecimal digits. The constructor rejects the all-zero ID. Parsing checks only the spelling. Use the commit ID, even if a tag points to that commit.

Fetch the same trusted branch again and call `snapshot.includes(id)`. The method returns `true` if the ID matches the branch tip or any ancestor, including ancestors reached through a merge. A complete search without a match returns `false`. If the search finds no match and lacks history, it returns `MissingObject`. Try a greater fetch depth if you need more history.

Use the [fetch example](https://github.com/ponylang/git/tree/main/examples/fetch/) only if the same repository accepts anonymous reads on port 443 with the default CA certificates. For any other endpoint or access scope, create an `https.Server` with the original port, trust roots and credentials and call `fetch`.

For the read-only command, set `ID` to the saved commit ID. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
fetch HOST /OWNER/REPO.git --includes ref=refs/heads/main "id=$ID" depth=16
```

Use a full branch name and one through five decimal digits for depth. Zero requests all available history. The largest depth is 65535. Require exit 0 and exactly `included` or `absent` followed by a newline. Missing history without a match gives exit 1. An error or incomplete output leaves the result unresolved.

Use a branch that accepts only fast-forward updates. The server can still complete a pending push after you get `absent`. Never repeat an append on that evidence alone.

## Concurrent edits to one file

The [retry example](https://github.com/ponylang/git/tree/main/examples/retry/) appends text to an existing file. **It pushes to the specified branch.** Use a trusted test repository that accepts anonymous HTTPS pushes. For all retry commands, require a direct branch ref throughout the operation and permit only fast-forward updates. Run `make https-test ssl=libressl config=debug` with the nightly compiler to exercise the example on a local TLS server.

Build `retry` with `make https-example ssl=libressl`.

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

## Updating VERSION

**This command can push a commit to the branch.** Use the [retry example](https://github.com/ponylang/git/tree/main/examples/retry/) with a trusted test repository that accepts anonymous HTTPS pushes. Require a direct branch ref and fast-forward updates throughout the operation.

```text
build/release/libressl/retry --push-version HOST PORT /path.git refs/heads/BRANCH version=1.2.3 event=HEX [ca=CA_FILE]
```

Reject arguments that start with `-pony` or `--pony` before launch. The runtime can consume them before the example runs. Keep the `version=`, `event=` and `ca=` prefixes.

Supply the trusted release event’s nonzero commit ID as 40 lowercase hexadecimal digits. Resolve an annotated tag to its commit first. Pass three groups of ASCII digits separated by dots. The example preserves leading zeros. It limits the version to 1,006 bytes so that `refs/tags/release-` and the version fit the library’s ref limit. The caller must check that the version belongs to this event. The example does not check the tag or version order. It does not check whether the event commit is an ancestor of the branch tip.

The example fetches the event once and the branch before each attempt. Each depth-one fetch can transfer a full tree. Both revisions must contain a regular or executable `VERSION` file. If `VERSION` on the branch contains exactly the requested version followed by one LF byte, the example prints `unchanged` and stops. Otherwise the file must still have the event’s exact bytes. The example replaces those bytes and keeps the latest file mode. It leaves other paths alone.

Follow the [retry and exit rules](#concurrent-edits-to-one-file) with one additional success result. On exit 0, require a full commit ID or `unchanged`. Either result must end with exactly one LF byte. Capture the output as bytes. `unchanged` describes the last branch read. A sixth rejection ends the command with exit 1 without another read. After a lost reply, matching file contents alone cannot confirm a push.

The command leaves any local checkout untouched. Refresh it before the next job uses it. Check the intended release commit before tagging. A later commit can change `VERSION` even when the push succeeded.

## Collecting release notes

The [retry example](https://github.com/ponylang/git/tree/main/examples/retry/) also demonstrates how a CI job can collect several files in one commit. **This command pushes a commit that deletes each named file from the branch.** Use a trusted test repository that permits anonymous HTTPS pushes and only fast-forward branch updates. Require a direct branch ref throughout the operation.

```text
build/release/libressl/retry --push-notes HOST PORT /path.git refs/heads/BRANCH note=first.md note=second.md [ca=CA_FILE]
```

Run the [fetch example](git-guide-https.md#fetching-several-commits) with `--added dir=.release-notes` to find added paths. Discard paths without the exact `.release-notes/` prefix. Remove only that prefix. Skip names that still contain a slash. Taking the basename of a nested file can select an unrelated file for deletion. Remove duplicate names across commits.

Select the files before running the command. Pass one to 100 distinct filenames directly under `.release-notes`, in the order you want to append them. Each name needs a nonempty stem and a `.md` suffix. The example rejects slashes, backslashes, `next-release.md` and version names like `1.2.3.md` with three groups of ASCII digits. Each full repository path can contain up to 4,096 bytes. Reject arguments that start with `-pony` or `--pony` before launch. Keep each `note=` prefix.

The example appends to `.release-notes/next-release.md` or creates it if absent. It preserves the existing bytes. For each selected file it removes trailing ASCII whitespace and appends the remaining bytes and two line feeds. Use LF line endings. The destination and inputs must be regular or executable files. The example accepts up to 64 MiB of input including the existing destination. Each filename counts separately even when two files contain the same bytes. The [edit limit](git-guide-limits.md#limits) also applies to the result.

The example calls `Snapshot.edit` once per attempt with a `Put` and one `Remove` per source. It follows the same [retry and exit rules](#concurrent-edits-to-one-file) as the single entry command. **A retry can consume another writer’s changes to the named files.** Use this command only when you want the latest contents at those paths. If a source disappears, the example stops before pushing a new proposal.

## Removing unneeded release notes

**This command pushes a commit that deletes the selected files.** Use a trusted test repository that permits anonymous HTTPS pushes and only fast-forward branch updates. Require a direct branch ref throughout the operation.

```text
build/release/libressl/retry --push-remove-notes HOST PORT /path.git refs/heads/BRANCH event=HEX note=first.md note=second.md [ca=CA_FILE]
```

For a merged PR without a changelog label, confirm which files the PR added and which branch received them. Use the [same filename and argument rules](#collecting-release-notes) as for collection. Pass the full lowercase ID from the push event’s `head_commit.id` as `event=HEX`. The example does not check PR labels or additions. It does not verify that the event commit is an ancestor of the branch tip.

The command [fetches that commit](git-guide-https.md#fetching-an-exact-commit) once. Before each removal attempt, it checks that every selected file is readable and still has the same blob ID and mode. A missing or changed file stops the whole edit. The check cannot distinguish a replacement with identical bytes and mode. The command leaves the draft and other files alone. If the removal leaves `.release-notes` empty, the commit omits that directory.

Follow the [retry and exit rules](#concurrent-edits-to-one-file). Require exit 0 and one full commit ID followed by a newline before using the output. If the result is unresolved, check the proposed ID before taking further action.

## Checking the announced draft

**This command pushes a commit that archives and empties the draft.** Use a trusted test repository that permits anonymous HTTPS pushes and only fast-forward branch updates. Require a direct branch ref throughout the operation.

```text
build/release/libressl/retry --push-rotate HOST PORT /path.git refs/heads/BRANCH version=1.2.3 announced=HEX [ca=CA_FILE]
```

Record the exact commit that the publishing job used to read `.release-notes/next-release.md`. Pass its full lowercase ID as `announced=HEX`. If the job checked out the branch after a tag triggered it, the tag can point to a different commit. Verify that the version, commit and branch belong to the same release. Reject arguments that start with `-pony` or `--pony` before launch.

The command [fetches the announced commit](git-guide-https.md#fetching-an-exact-commit) once and keeps the draft's blob ID. Before each push, it checks that the branch has the same draft ID and that both drafts have mode 100644. It stops if `.release-notes/1.2.3.md` already exists. It uses the same [archive rules](git-guide-publishing.md#archiving-release-notes) as `update rotate`. The archive path can contain up to 4,096 bytes. Check the filename limits on machines that check out the branch.

Other files can change between attempts. The command does not check whether the announced commit is an ancestor of the branch tip. It does not compare other files. It requests only a branch update. Follow the [retry and exit rules](#concurrent-edits-to-one-file). Require exit 0 and one full commit ID followed by a newline before using the output. After an unresolved push, check the proposed ID before taking further action.
