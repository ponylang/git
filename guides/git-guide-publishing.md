# HTTP requests and release tags

## Using another HTTP client

Use Git Smart HTTP protocol v0. Keep all requests on the same trusted repository. Check HTTP status and content type before passing a body to the package. Treat all bodies and file contents as raw bytes.

1. GET `info/refs?service=git-upload-pack`. Pass the body to `Discover.upload`. Inspect `Remote.refs` for full ref names and object IDs.
2. Call `Remote.fetch("refs/heads/main")` or `Remote.fetch_commit(hex)`. POST `Fetch.body` to `git-upload-pack` and pass the response to `Fetch.finish`. Use [`Fetch.finish_pack`](git-guide-offline.md#saving-one-pinned-snapshot) for detached offline reads. To reconstruct a named snapshot to edit files on an existing branch, save the advertisement, ref name, depth and response together.
3. Use `Snapshot.file` and `Snapshot.entries` to inspect the commit. To read several files from a listing, pass each file entry directly to `Snapshot.blob`. On Linux, `Snapshot.export_to` writes a fresh directory. Choose a case-sensitive filesystem under a private, trusted parent. Export rejects symlinks, submodules and names that contain backslashes.
4. Prepare an `Update` or [`AtomicTags`](#publishing-a-version-tag).
5. GET `info/refs?service=git-receive-pack` and pass the body to `Update.push` or `AtomicTags.push`. POST `Push.body` to `git-receive-pack`. Pass the response to `Push.finish`. Only `None` confirms success.

For several commit IDs, call `Remote.fetch_commits(ids, depth)` in step 2. POST `FetchCommits.body` and pass the response to `FetchCommits.finish`.

For the combined fetch, call `Remote.fetch_all()` in step 2. Send `FetchAll.body` and pass the response to either `FetchAll.finish` for a repository or `FetchAll.finish_bundle` to also keep a bundle. For a server with shallow boundaries, save the advertisement and upload response together and use `FetchAll.finish`. If you saved an advertisement and response from an earlier combined fetch, call `Discover.upload`, `Remote.fetch_all` and `FetchAll.finish_bundle` with the saved data. A tag that names a blob appears in `Repository.refs`. Opening that tag as a commit returns `Unsupported`.

For each service, use `application/x-<service>-advertisement` for discovery, `application/x-<service>-request` for POST and `application/x-<service>-result` for the result.

## Archiving release notes

Use two `Put` edits to archive a file and clear the original in one commit. The [update example](https://github.com/ponylang/git/tree/main/examples/update/) reads `.release-notes/next-release.md`, copies the exact bytes to `.release-notes/1.2.3.md` and empties the source. It requires a regular source with mode 100644 and an unused archive path. Supply a version with three groups of ASCII digits separated by dots.

When you publish notes from an announcement revision, compare its draft with the draft in the fetched branch before each push. Stop if the bytes differ. Otherwise you could archive notes that belong to the next release. The update example checks only the branch you fetched. The [retry example](git-guide-retries.md#checking-the-announced-draft) can compare both revisions.

Use a private directory on Unix. Reject arguments that start with `-pony` or `--pony` before launching the example. Keep all [Git messages](#using-another-http-client) from the same trusted repository. Before sending either request, require exit 0 and capture the complete, nonempty standard output in memory.

1. Save the upload advertisement as `upload.refs`. Run `update shallow-want refs/heads/main`. Send the request to upload-pack and save the reply as `response`.
2. Save the receive advertisement as `receive.refs`. Run `update shallow-rotate refs/heads/main version=1.2.3`. Save the proposed commit ID from the 40 bytes at offset 45 of the push request. Send the request to receive-pack only after you check the proposed change.
3. Save only that push’s reply as `status`. Keep the same input files. Run `update check-shallow-rotate refs/heads/main version=1.2.3`. Exit 0 from the check confirms success.

For a full fetch, use `want`, `rotate` and `check-rotate`. If the server rejects the push, check both paths again before you prepare another rotation.

If the reply is missing or malformed, fetch again. Run `update shallow-commit refs/heads/main` after a shallow fetch or `update commit refs/heads/main` after a full fetch. Compare the printed ID without its trailing newline with the proposed commit ID. A match confirms the commit is on the branch. A different tip leaves the result uncertain. Stop and check the branch history. Library callers can keep `Update.new_id` for the [ancestry check](git-guide-retries.md#retrying-a-push).

For `Snapshot.edit`, `Snapshot.edit_new_branch` and `Snapshot.replay`, the writer can omit a blob when an edited regular file, executable file or symbolic link already has those bytes in the expected parent. It requires the blob in the snapshot and checks only the paths in the edit. The input still counts toward the [edit limit](git-guide-limits.md#limits).

## Publishing a version tag

Use `Snapshot.annotate_and_delete_tag` to create an annotated version tag and delete a release trigger in one push. Use one trusted repository. The version tag must be absent. The trigger must be an ordinary tag with its original ID. A move away and back to the same ID passes this check.

Check these server conditions before use. Discovery alone cannot confirm them.

- Neither name may be a symbolic ref. Git can follow a symbolic ref and delete its target. This also applies to `Remote.delete_tag`.
- The server must retain the original trigger object until the push completes. This also applies to `Remote.delete_tag`. If another writer moves the trigger and the server prunes the old object, Git can delete the replacement and report success. The client cannot detect this case.
- Every server that handles the request must honor atomic pushes from discovery through completion. Otherwise one change can succeed alone.

After you confirm these conditions, publish the tag.

1. Before release preparation, keep the `TagRef` from `Remote.tag_ref("refs/tags/release-1")` or from `Snapshot.tag_ref()` on that tag. Its ID identifies the tag object for an annotated tag. If the trigger comes from a CI event, compare the direct ID with the event's expected tag ID. Stop on a mismatch.
2. Fetch the commit to publish. It can differ from the trigger commit. Call `target.annotate_and_delete_tag("refs/tags/v1", who, message, trigger)`. Keep the resulting `AtomicTags` proposal.
3. Call `server.push(proposal, done)`. The server must advertise `atomic`, `report-status` and `delete-refs`. The callback receives `Unsupported` if a capability is missing. It receives `StaleRef` if the server advertises the destination, omits the trigger or advertises a different trigger ID. The client never splits the transaction.

Only `done(None)` confirms success. A mixed reply gives `UnknownOutcome`. Either ref may have changed. After `UnknownOutcome`, check both names in one new discovery. Look for `proposal.created_id` at `proposal.created_name` and the absence of `proposal.deleted.name`. The server can still be processing the push. Do not retry automatically.

The update example uses the part after `refs/tags/` in the annotation. Both `annotate` and `atomic` write `Version v1` followed by a newline for `refs/tags/v1`. Use `refs/tags/0.8.1` for `Version 0.8.1`. Use the same binary to prepare and check a push. The annotation affects the tag ID.

The [update example](https://github.com/ponylang/git/tree/main/examples/update/) reads saved messages. Save the initial upload advertisement as `old.refs`. Fetch the target branch with `shallow-want` and keep its `upload.refs` and `response`. Save the receive advertisement as `receive.refs`. Run `update shallow-atomic refs/heads/main refs/tags/v1 refs/tags/release-1` and capture standard output in memory on Unix. On exit 0, keep a copy of the request and send the complete, nonempty output to receive-pack. The first command contains the proposed tag ID in the 40 bytes at offset 45.

Save only that POST's reply as `status`. Keep the inputs and run `update check-shallow-atomic` with the same three arguments. Exit 0 from the check confirms success. If the reply is missing, unreadable or larger than 8 MiB, the check reports an unknown outcome. Inspect both refs. For a full fetch use `want`, `atomic` and `check-atomic` instead.

## Checking the tag from a CI event

A tag can move before your job starts. The upload and receive listings can then agree on a replacement. Keep the full tag name and its direct object ID from a trusted event for the same repository. For an annotated tag, a peeled commit ID cannot identify the annotation. If the event only supplies a commit ID, obtain the original tag ID from a trusted record before deleting the tag.

Use the same server conditions and Unix push procedure as above. Reject arguments starting with `-pony` or `--pony` before launch. The Pony runtime can consume them or exit before the program runs. Pass `id=HEX` as the last argument. Use exactly 40 lowercase hexadecimal digits and a nonzero ID.

- To delete an announcement tag, save the upload listing as `upload.refs` and the receive listing as `receive.refs`. Run `update delete-if refs/tags/announce-0.8.1 "id=$ANNOUNCEMENT_ID"`. The example compares the ID with the tag in `upload.refs`. It needs no pack.
- To publish a version and delete the release trigger, prepare the same files as for `shallow-atomic`. Run `update shallow-atomic-if refs/heads/main refs/tags/0.8.1 refs/tags/release-0.8.1 "id=$TRIGGER_ID"`. The example compares the ID with the trigger in `old.refs`. For a full fetch use `atomic-if`.

Both commands also check the receive listing. A mismatch gives `StaleRef` before the example writes a request. After sending the request, save the reply as `status`. Run the same command with `check-` before the operation name and exactly the same arguments and input files. For a deletion with an unknown outcome, inspect the tag before taking further action. A pending push can still complete.

The original `delete` and `atomic` commands check the saved listings alone. Use the commands ending in `-if` to check the direct tag ID from a CI event. Older versions of `delete` ignore extra arguments.

## Moving a release tag

Use `snapshot.replace_tag_with_commit(observed)` to move an existing tag such as `refs/tags/latest-release`. Obtain the `TagRef` with `Remote.tag_ref` or `Snapshot.tag_ref` from the same trusted repository as the snapshot. Use only ordinary, nonsymbolic tags. A server can follow a symbolic ref and update its target. The server must already have the destination commit. To create a missing tag, use `snapshot.tag_commit(name)`.

**Replacement creates a lightweight tag even when the old tag was annotated.** The new ref points directly to `snapshot.commit`. This can move the tag backwards. Confirm that the destination commit is eligible before preparing the replacement. A matching direct ID gives `NoChanges` based on the observation alone.

Pass the proposal to `Update.push` with the receive advertisement from that repository. Without `report-status`, this returns `Unsupported`. Otherwise, a changed or missing tag in the advertisement gives `StaleRef`. A later change can cause the server to reject the push. A move away and back to the same ID passes the check. The update does not guard the source branch. After a conflict, check which release should win before preparing another push.

For the [update example](https://github.com/ponylang/git/tree/main/examples/update/), set `UPDATE` to the absolute path of the executable. Work in a fresh private Unix directory for each attempt. Set `OLD_TAG_ID` to the trusted old direct tag ID. Save only the upload advertisement as `upload.refs`. Verify the selected commit ID on the trusted source branch. Fetch that branch with `shallow-want` and save its reply as `response`. Save the receive advertisement as `receive.refs`. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" shallow-replace-tag-if refs/heads/main refs/tags/latest-release "id=$OLD_TAG_ID"
```

Capture standard output as raw bytes in memory. Exit 2 means the observed tag already points directly to the selected commit. Send no request. Require exit 0 and a complete, nonempty request before sending it to the same repository. Save only this POST’s reply as `status`. An earlier success for the same tag can pass the check because the reply identifies the ref by name alone. Keep all inputs unchanged and repeat the command with `check-shallow-replace-tag-if`. Only a successful check confirms the update. If the reply is missing or invalid, inspect the remote tag before deciding whether to retry. A pending push can still complete.
