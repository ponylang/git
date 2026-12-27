# Commits and tags

## Parsing one object

Call `item.parse()` on a [GitObject](git-guide-objects.md#reading-an-object-by-id) to inspect the body you already have. The call needs no access to the repository. For example, you can read the tree ID from a commit even when the tree is missing.

| Object kind | Result | `parse-pin` output |
| --- | --- | --- |
| `CommitKind` | `CommitInfo` for this commit | Root tree ID and newline |
| `TagKind` | `TagInfo` for this tag | Immediate target ID and newline |
| `TreeKind` | `Array[Entry] val` with the immediate children in tree order | NUL-terminated records as in [`entries-pin`](git-guide-files.md#listing-one-local-directory) |
| `BlobKind` | The original body as a `String` | Decimal byte count and newline |

The parser returns `InvalidData` if the corresponding reader rejects the format. A tree can have up to 100,000 entries. The reader rejects names such as `..` and `.git`. A tree entry can contain the all-zero ID, which `ObjectId.from_hex` rejects.

Parsing leaves the raw body available. The result can retain the entire body. Treat all fields as untrusted. Parsing checks neither signatures nor linked objects.

On Unix, use `"$UPDATE" parse-pin "$ID" "$GIT_DIR"` with the same precautions as [`object-pin`](git-guide-objects.md#reading-an-object-by-id). Keep raw names out of logs. The output omits the object kind. Check `GitObject.kind` or use `object-pin` if you need it.

## Following annotated tags

Use `git.OpenRepository.peel_object(dir, id)`, `repo.peel_object(id)` or `snapshot.peel_object(id)` to get the first commit, tree or blob. For example, a tag can point to another tag that names a release file. Check for `BlobKind` before using the result as file contents. For a non-tag ID the result is the same as [read_object](git-guide-objects.md#reading-an-object-by-id).

Authorize access to the entire chain. Each tag can name an object outside the history you selected. The local reader skips refs and shares one indexed read budget across the chain. A missing target gives `MissingObject`.

The reader checks each tag as in [tag_info](git-guide-commits.md#inspecting-an-annotated-tag). It also checks the declared type against the next object. A mismatch, an invalid tag or more than 32 tags gives `InvalidData`. The reader does not verify signatures or parse the final body.

On Unix, use `"$UPDATE" peel-pin "$ID" "$GIT_DIR"` with the same precautions as [`object-pin`](git-guide-objects.md#reading-an-object-by-id). Check for exit 0 and a full lowercase ID followed by a newline.

## Building a commit

Call `git.CommitTree(tree, parents, author, message)` to create one [GitObject](git-guide-objects.md#reading-an-object-by-id) of kind `CommitKind`. Supply the ID of the result tree. Use `[]` for a root or an array of parent IDs in the order you want. For a merge, compute the result tree first. This call records the parents and tree you supply. It does not merge files, write a ref or check the linked objects.

For example, with a [CommitInfo](#inspecting-a-commit) named `tip`, call `git.CommitTree(tip.tree, [tip.id], author, message where committer = bot)` to record a child with the same tree. Use a `git.Signature` for each identity. The committer defaults to the author. If you [write a pack](git-guide-objects.md#writing-a-pack-of-selected-objects), include any linked objects the recipient needs. To include the [staged trees](git-guide-indexing.md#building-the-staged-trees), use `staged.root.id` for the commit and add `staged.objects` to the pack selection.

The writer preserves the message bytes, including any final newline. It returns `InvalidRequest` for a zero ID, duplicate parents, more than 100,000 parents, an empty message, a NUL byte in the message or a commit body over 64 MiB. Git's `commit-tree` can drop duplicate parents, accept empty messages or recode invalid UTF-8. Loose objects and packs have separate size limits.

On Unix, save the message in a stable regular file named `commit.message` in a fresh private directory. Run `"$UPDATE" commit-tree TREE [PARENT ...] >object.body` with full lowercase IDs. Before launch, check that each ID contains exactly 40 lowercase hexadecimal digits. The runtime can consume an option in place of a parent. The example uses `CI Bot <ci@example.org> 1700000000 +0000` for both identities. It writes the raw commit body. Require exit 0. A failed write can still truncate `object.body`. The expected length in bytes is 146 plus 48 per parent plus the message length. Verify the tree, ordered parents, identities, blank line and exact message bytes before you run `"$UPDATE" hash-object commit` to compute the ID.

## Reusing an identity header

To keep the original author when you record a change with a different committer, call `git.Signature.from_header(tip.author)?`. Pass the result to [CommitTree](#building-a-commit) with an explicit committer. You can also supply `tip.committer` or the string from `TagInfo.tagger`. The constructor preserves the bytes, including `-0000`. It checks syntax only. Verify the source and your authority to use the identity before you attribute a change.

Supply `Name <email> seconds ±HHMM` without a header name or final LF. The constructor raises an error for an invalid [date](#reading-commit-dates) or identity. Each of the name and email fields must contain 1 to 1,024 bytes. Exclude leading and trailing spaces, ASCII control bytes, DEL and angle brackets. The readers can return header values that the constructor rejects.

On Unix, follow the [commit example](#building-a-commit) and save the author value in a second stable regular file named `commit.author`. Omit the final LF. Run `"$UPDATE" commit-tree-author TREE [PARENT ...] >object.body`. The example uses the supplied author and the same CI bot as committer. Expect 106 bytes plus the author length, 48 bytes per parent and the message length. Apply the same argument and output checks. Keep the files private. They can contain personal data.

## Inspecting a commit

Use `OpenRepository.info(dir, "HEAD")` to read a commit from a stable local repository. Supply the same rights as for [`OpenRepository.file`](git-guide-files.md#reading-one-local-file). A string selects HEAD or a full ref name. An `ObjectId` skips ref discovery. Both forms follow annotated tags. The reader uses pack indexes and skips tree and parent traversal. It can still need other objects as delta bases.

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

On Unix, pass `local-message-pin ID .git` to the [update example](https://github.com/ponylang/git/tree/main/examples/update/) to print the subject, one LF and the body. An annotated tag ID selects the commit it names. Use `local-info HEAD .git` or `local-info-pin ID .git` to print the commit, tree and parent IDs on one line, then the author and committer on separate lines, then the original message.

For either pinned command, supply a nonzero ID of 40 lowercase hexadecimal digits. For all three commands, treat the output as untrusted bytes. Keep it out of CI logs. Reject arguments that start with `-pony` or `--pony` before launch. Check the exit status. A failed write can truncate the message even at exit 0. Use the library directly when you need the complete message.

## Writing a UTC offset

Use `git.Signature.with_offset_minutes(name, email, seconds, offset_minutes)?` for an author, committer or tagger. Supply the same Unix seconds as for `git.Signature(name, email, seconds)?`. The offset changes the local time shown for that instant. It leaves the seconds unchanged. Supply signed minutes east of UTC from -1,439 to 1,439. For example, -210 minutes gives `-0330` and -330 minutes gives `-0530`. The constructor rejects offsets outside this range.

You can reuse `seconds` and `offset_minutes` from a [GitTime](#reading-commit-dates). Both constructors write zero as `+0000`. Rebuilding an identity that used `-0000` changes the bytes and can change the object ID. To preserve the original spelling, [reuse the header](#reusing-an-identity-header). Keep the original object for an exact copy.

Try `commit-tree-offsets` in place of [commit-tree](#building-a-commit). The example uses -210 minutes for the author and 345 minutes for the committer. The headers contain `1700000000 -0330` and `1700000000 +0545`. The same input checks and body length calculation apply.

## Reading commit dates

Use `info.committer_time()` to read the date from the committer header. Use `info.author_time()` for the author header. A rebase can preserve the author date and change the committer date. Neither date proves when a change occurred. Clocks can disagree and a parent can have a later date than its child.

Each method returns a `GitTime` or `InvalidData` independently. Compare `seconds` directly with a Unix timestamp. The signed `offset_minutes` gives the local offset east of UTC. For example, `-0330` gives -210 minutes. Both zero offsets give 0.

The reader expects a space after the first `>`, an unsigned decimal `U64` without leading zeros, a space and a signed four-digit offset. It accepts hours from 00 to 23 and minutes from 00 to 59. Git can store other values. Use the raw fields on `CommitInfo` to inspect them.

On Unix, run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `local-times HEAD .git` or `local-times-pin ID .git`. It prints seconds and offset minutes on one line for the author, then one for the committer. It checks both dates before printing. Reject arguments that start with `-pony` or `--pony` before launch. Require exit 0 and exactly two newline-terminated lines. Each line must contain two decimal integers separated by one space.

## Building an annotated tag

Use `git.WriteTag(obj.id, obj.kind, "refs/tags/releases/v1", tagger, message)` to build a tag without creating a ref. Supply a `git.Signature` for the tagger. If you have only the direct target ID and kind, you can supply them without reading the object. Check that the target exists and matches the kind. For a nested tag, use the ID of the inner tag and `git.TagKind`.

Use a full tag ref. The writer removes one `refs/tags/` prefix for the internal name. It uses the library's ref rules. For example, it accepts `refs/tags/-release` even though Git's `tag` command rejects the short name `-release`. The result is a [GitObject](git-guide-objects.md#reading-an-object-by-id) of kind `TagKind`. The writer returns `InvalidRequest` for a zero target ID, an invalid tag ref, a ref over 1,024 bytes or a tag body over 64 MiB. Handle `InvalidData` separately if the [loose encoding](git-guide-objects.md#converting-loose-objects) or [pack](git-guide-objects.md#writing-a-pack-of-selected-objects) exceeds its limits.

The standalone writer keeps every message byte. It accepts empty messages and NUL bytes. [Snapshot.annotate](git-guide-publishing.md#publishing-a-version-tag) rejects both. A [TagInfo](git-guide-commits.md#inspecting-an-annotated-tag) message can contain a signature. Changing the headers can invalidate it. Keep the original object for an exact copy.

On Unix, save the message in a stable regular file named `tag.message` in a fresh private directory. Run `"$UPDATE" make-tag KIND ID REF >object.body`. Before launch, check that the kind is `blob`, `tree`, `commit` or `tag`, the ID has 40 lowercase hexadecimal digits and the ref is a full tag ref. The Pony runtime can remove options such as `--ponymaxthreads` before `Main` reads the arguments. The example uses `CI Bot <ci@example.org> 1700000000 +0000` as the tagger. Require exit 0. A failed write can still truncate the body. Verify the direct target, kind, internal name, tagger, blank line and message bytes before running `"$UPDATE" hash-object tag`.

## Inspecting an annotated tag

Use `git.OpenRepository.tag_info(dir, target)` to inspect a tag. A `String` always selects a ref. Pass `HEAD` or a full ref name. For a direct ID, pass an `ObjectId` such as `git.ObjectId.from_hex(hex)?`. `OpenRepository.tag_info` uses the same [directory rights and indexed read limits](git-guide-trees.md#reading-one-local-snapshot) as `OpenRepository.info`. In memory, use `snapshot.tag_info()` for the direct tip or `snapshot.tag_info(id)` for another object in its store.

The result is a `TagInfo`, `None` for a non-tag object such as the commit at a lightweight tag, or a `GitError`. A missing object gives `MissingObject`. The reader expects object, type and tag headers, an optional tagger header and a blank line before the message. Other layouts give `InvalidData`.

Use `info.id` for the tag object ID and `info.target` for the ID recorded in the object. The reader does not follow the target. The declared `target_kind` can be `CommitKind`, `TreeKind`, `BlobKind` or `TagKind`. For a nested tag, pass the target ID to the same method to inspect the next object. Limit the number of calls. Each local call opens the pack indexes again. The 32-level limit on peeling does not apply to a sequence of separate reads. The declared kind can be wrong. The internal name can differ from the ref name.

Treat the name, tagger and message as untrusted bytes. The message includes any signature. The tag reader does not verify the signature. Use `info.tagger_time()` for the [date](git-guide-commits.md#reading-commit-dates). It gives `None` for an absent tagger and `InvalidData` for a malformed date.

On Unix, the [update example](https://github.com/ponylang/git/tree/main/examples/update/) accepts `local-tag refs/tags/v1 .git` or `local-tag-pin ID .git`. Reject arguments that start with `-pony` or `--pony` before launch. Check the exit status. The example writes the raw tag body for an annotated tag and nothing for other objects. Keep this output out of logs. A failed write can truncate the output even at exit 0. Use the library to distinguish a non-tag from missing output.
