# Branch updates

Before you push, check that the destination branch is not a symbolic ref. Git can follow it and update another ref. The advertised ID alone cannot tell you whether the branch is symbolic.

## Advancing a branch

Use `snapshot.fast_forward(ref_name, observed)` to move an existing branch to the snapshot's commit. Supply a full name such as `refs/heads/stable` and the direct `ObjectId` you observed for that branch. Select a trusted source commit. Use an ordinary, nonsymbolic destination in the same trusted repository. The server must already have the commit and its history. The proposal sends an empty pack.

The search follows parent links until it finds the observed commit or exhausts the available history. A complete search without a match gives `Conflict`. A search with missing commits and no match gives `MissingObject`. Fetch more history to retry that search. If the observed branch ID equals `snapshot.commit`, the method returns `NoChanges` without checking the server.

Use `Update.push` with a fresh receive advertisement. The server must support `report-status`. A missing or changed destination in the advertisement gives `StaleRef`. Git also checks the old ID when it receives the request. A move away and back to the observed ID passes these checks. The request does not guard the source ref. Check the reply with `Push.finish`. After a lost reply, inspect the destination. A pending push can still complete.

On Unix, run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) in a fresh private directory. Use [saved messages](git-guide-publishing.md#using-another-http-client) from one repository. Set `UPDATE` to the absolute path of the executable and `OLD_ID` to the trusted destination ID. Save the upload advertisement as `upload.refs`, the reply to `want refs/heads/main` as `response` and the receive advertisement as `receive.refs`. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" fast-forward refs/heads/main refs/heads/stable "id=$OLD_ID"
```

Capture standard output in memory. Exit 2 means the observed IDs already match. Send only a complete, nonempty request after exit 0. Save only this POST's reply as `status`. Keep all inputs unchanged and repeat with `check-fast-forward`. Require exit 0 from the check. The reply identifies the destination by name alone. An old reply for the same name can pass the check.

## Deleting a temporary branch

Save the branch name and its direct commit ID when you decide which build to clean up. Read a fresh upload advertisement from the same repository. Call `remote.delete_branch("refs/heads/temp/build", expected)` with that saved `ObjectId`. The result is an `Update` or a `GitError`. A missing branch gives `MissingRef`. A different ID gives `StaleRef`.

Use a trusted server that protects the default branch and other important branches. The operation does not check for unmerged work. Keep the branch nonsymbolic throughout the operation. Git can follow a symbolic ref and delete its target. The server must retain the old object until the push completes and enforce the old ID check. A move away from the expected ID and back to it passes the check.

Call `Update.push` with a fresh receive advertisement. The server must support `report-status` and `delete-refs`. A missing or changed branch now gives `StaleRef`. Check the reply with `Push.finish`. After a lost reply, inspect the branch again. A pending push can still complete.

On Unix, run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) in a fresh private directory. Save the [advertisements](git-guide-publishing.md#using-another-http-client) as `upload.refs` and `receive.refs`. Set `UPDATE` to the absolute path of the executable and `EXPECTED` to the saved 40-digit lowercase hexadecimal ID. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" delete-branch-if refs/heads/temp/build "id=$EXPECTED"
```

Capture the complete binary output in memory. Send only a complete, nonempty request after exit 0. Save only this POST's reply as `status`. Keep the inputs unchanged. Repeat the command with `check-delete-branch-if`. Require exit 0 from the check.

## Creating a branch from a snapshot

Use `snapshot.create_branch("refs/heads/topic")` to propose a branch at the snapshot's commit. A snapshot from an annotated tag uses the commit under the tag. Use `snapshot.edit_new_branch(name, changes, author, message)` to propose a new branch with one additional commit. Both methods prepare one push. To start an independent history with no parent, use `CreateBranch`.

For example, a job can fetch the default branch, prepare a file update on a new topic branch and open a pull request after the server confirms the push. Use the same edit rules as for `Snapshot.edit`. An unchanged tree gives `NoChanges` and no branch proposal. The source branch stays unchanged.

Use a trusted repository that has the source commit and its tree. Allow only ordinary, nonsymbolic destinations. Confirm that the selected source commit is correct. The push does not check the current source ref. Pass a fresh receive advertisement to `Update.push`. The server must support `report-status`. An advertised destination gives `StaleRef`. If another writer creates the branch later, the server can reject the push. Check the reply with `Push.finish`. After a lost reply, inspect the destination before retrying. A pending push can still complete.

On Unix, run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) in a fresh private directory. Set `UPDATE` to the absolute path of the executable. Keep the [saved messages](git-guide-publishing.md#using-another-http-client) from the same repository. Save the upload advertisement as `upload.refs`, the reply to `shallow-want refs/heads/main` as `response` and the receive advertisement as `receive.refs`. Use trusted input files. Reject arguments starting with `-pony` or `--pony` before launch.

```sh
"$UPDATE" shallow-edit-new-branch refs/heads/main refs/heads/topic lib/version version.txt
```

Each pair after the branch names gives a repository path and a local input file. Use `shallow-branch` with just the branch names to create the branch without edits. Capture the complete binary output in memory. Exit 2 during preparation means the edit leaves the tree unchanged. Send only a complete, nonempty request after exit 0. Save only this POST's reply as `status`. Keep all inputs unchanged. Repeat the command with `check-` before the operation name. Require exit 0 from the check.

## Setting the executable bit

Use `git.Put.with_executable("bin/run", data, true)` to set mode 100755. Pass `false` to set mode 100644. Supply the complete file contents even when only the mode changes. Mark only trusted files executable.

The ordinary `git.Put(path, data)` preserves the executable bit on existing files during edits and replay. New files and complete replacements default to mode 100644. An explicit choice applies to both edits and complete trees. Replay still checks for concurrent changes to the mode and object ID.

On Unix, use the [update example](https://github.com/ponylang/git/tree/main/examples/update/) in a fresh private directory. Set `UPDATE` to the absolute path of the executable. Reject arguments starting with `-pony` or `--pony` before launch. Save the new contents as `value`. Keep the [saved messages](git-guide-publishing.md#using-another-http-client) from one repository. Save the upload advertisement as `upload.refs`, the reply to `want refs/heads/main` as `response` and the receive advertisement as `receive.refs`.

Run `"$UPDATE" edit-mode refs/heads/main bin/run 100755`. For a depth-one fetch, use `shallow-want` and `shallow-edit-mode` together. Capture the complete binary output in memory. Exit 2 during preparation means the tree is unchanged. Send only a complete, nonempty request after exit 0. Save only this POST's reply as `status`. Keep the inputs unchanged. Repeat the command with `check-edit-mode` or `check-shallow-edit-mode` to match the request. Require exit 0 from the check.

## Publishing a generated site

Use a dedicated branch. On the first deployment, call `CreateBranch`. On later deployments, fetch the branch at depth one and call `Snapshot.replace_all_files` with the complete array of `Put` operations, a signature and a message. The new commit has the previous tip as its only parent. The method returns `NoChanges` for an identical tree.

Before you start the [update example](https://github.com/ponylang/git/tree/main/examples/update/), reject any argument that starts with `-pony` or `--pony`. This includes repository paths and local filenames for `create`, `replace`, `shallow-replace` and their checks. The Pony runtime can remove such arguments or exit successfully before the example runs. Use the library directly if you need these names.

Give `create`, `replace` or `shallow-replace` a full branch name and the complete set of repository paths paired with local filenames. For `replace` and `shallow-replace`, capture standard output in memory on Unix. Check the exit status before you send a request.

- Exit 2 means the site is unchanged. Skip the POST. Earlier versions used exit 0 for this case.
- Exit 0 means the example prepared a request. Require nonempty output. Standard output cannot report write failures.
- Exit 1 indicates an error. Discard the output.

Keep the original arguments, advertisements, fetch response and source files for the check. Save only the reply to this POST as `status`. A previous reply for the same branch can also pass the check. Run the same command with the `check-` prefix and the same arguments. Exit 0 means the server confirmed the change. If the reply is missing or malformed, skip the check and inspect the remote before you retry.

**Replacement removes every omitted path.** An empty array clears the site. Output files default to mode 100644. Use [`Put.with_executable`](#setting-the-executable-bit) to choose the mode. This operation can replace directories with files and files with directories. Use `Snapshot.edit` to keep other files and existing executable bits.

When the site changes, the writer can omit blobs that the parent commit already uses for regular or executable files. A file can move to a different path and still use the same blob. The writer checks up to 8 MiB of parent trees, 100,000 entries and 64 levels. If the scan reaches a limit or cannot read a tree, the writer includes all blobs it could not confirm. The input limits still apply to all files.

For a later depth-one fetch, allow room in the [reader limits](git-guide-limits.md#limits) for the commit, all trees and all distinct blobs. Even a single tree with 100,000 distinct blobs exceeds the 100,000-object limit.

If another publisher wins the race, check the latest deployment before publishing again. A newer build may already be live.
