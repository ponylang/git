# Line changes and patches

## Comparing lines

Call `git.DiffLines(where before = old, after = fresh)` with two file bodies. To use a [tree change](git-guide-changes.md#comparing-two-commits), read each regular or executable entry with `blob` on the corresponding snapshot. Pass the blob bytes even for an empty file. Substitute `""` for an absent entry. Handle read failures separately. The blob reader rejects links and submodules. Keep the tree change for file status. A mode change or an added empty file can give zero line changes.

The result is an immutable array of `LineChange` values or `InvalidData`. Each change has two `LineRange` values, `before` and `after`. The `offset` counts preceding lines. A `count` of zero marks a gap. For example, an insertion at the start has a `before` offset and count of zero. For a nonempty range, add one to its offset to get the first line number. Sum the counts on each side to get the numbers of deleted and inserted lines.

The `bytes` field contains the exact lines in the range. LF ends a line and belongs to it. A nonempty tail adds a line. The comparison treats all data as text and preserves every byte. A range can retain its entire input. Treat the contents as untrusted.

The comparison minimizes the total number of inserted and deleted lines. Each pair of consecutive changes has at least one unchanged line between them. Several alignments can give the same minimum. Git can choose different lines.

Allow up to 16 MiB and 100,000 lines per input. After removing common lines at both ends, the search allows up to 2,048 insertions plus deletions if both sides still have lines. The comparison allows 16,777,216 line comparisons in total. Each equal-length comparison also charges the length of one line against a 128 MiB budget. Exceeding a limit gives `InvalidData` without partial results.

The call runs synchronously. Even a pair of small files can require several MiB of temporary storage. When comparing many files, process one pair per actor behavior so the runtime can collect temporary data between calls.

In a private directory, save the two bodies as stable files named `before` and `after`. Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `diff-lines`. For each change it prints the old offset, old count, new offset and new count on one line, separated by spaces. Check for exit 0. A failed write can truncate the output even at exit 0. Use the library when you need every change.

## Counting line changes

Use `git.DiffLines.stats(before, after)` to count inserted and deleted lines. The result is a `git.LineStats` with `insertions` and `deletions`, or `InvalidData`. Replacing one line with another counts as one deletion and one insertion. Equal inputs within the limits give two zeros.

The [line comparison rules and limits](#comparing-lines) apply. The search counts changes without storing the full edit history. The counts do not retain the file bodies. All bytes count as text, including NUL. Git can report different counts with its default heuristics or binary file handling.

Save the two bodies as `before` and `after` in a private directory. Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `diff-stat` and check the exit status. Require one complete line with two decimal counts separated by a tab, insertions first. Check for the final newline. A failed write can truncate the output even at exit 0.

Use `git.DiffLines.numstat(before, after)` to distinguish binary changes from line counts. The method compares the contents of two files. It ignores paths, modes, attributes and Git configuration. It cannot distinguish an absent file from an empty one if you pass an empty string for both.

The first matching rule determines the result.

| Condition | Result |
| --- | --- |
| Either body exceeds 16 MiB | `InvalidData` |
| The bytes match | `None` |
| Either body contains NUL in its first 8,000 bytes | `BinaryDiff` |
| All other inputs | The result of `DiffLines.stats`, including its limits |

With the same files, run `diff-numstat` in the update example. It writes nothing for equal bodies. For binary changes it writes two dashes separated by a tab and ends the line with LF. For text changes it uses the same format as `diff-stat`. Check the exit status. A failed write can also give empty output at exit 0. Use the library to determine whether the bodies match.

## Checking line changes

Use `git.DiffLines.check(before, after)` to check a proposed change in CI. The result is an immutable array of `LineIssue` values or `InvalidData`. The [line comparison rules and limits](#comparing-lines) apply. Each affected line appears once in file order. Its `offset` counts the lines before it in `after`. A line can have several findings. The result retains no file contents.

Three checks apply to inserted lines only.

- `trailing_whitespace` flags a space, tab or CR immediately before LF or the end of the file. This includes the CR in CRLF.
- `space_before_tab` flags a space before a tab in the initial run of spaces and tabs on a nonblank line.
- `conflict_marker` checks the start of the line. It flags seven identical `<` or `>` bytes followed by a space. It also flags seven identical `=` or `|` bytes followed by a space, tab, CR or the end of the line.

The fourth check compares the number of trailing blank lines. A blank line has no content or contains only spaces, tabs and CR before its optional LF. If the count grows, `new_blank_at_end` flags the first line of the trailing run. This can be an unchanged line. For example, deleting the last line of `one\n\ntwo\n` exposes the blank line at offset 1.

The rules apply to all bytes, including NUL. They ignore Git configuration and attributes. Results can differ from `git diff --check` for binary data, files containing only blank lines, unlabeled conflict markers or different alignments.

Save the inputs as `before` and `after` in a private directory. Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `diff-check`. Each output line gives the offset followed by the applicable words `trailing`, `indent`, `marker` and `blank` in that order, separated by spaces. Exit 0 means the check ran, even when it found issues. A failed write can truncate the output. Use the library for a CI decision.

## Rendering unified diff hunks

Use `git.DiffLines.unified(old, fresh)` to show edits with three unchanged lines on each side where available. To show only the edits, use `git.DiffLines.unified(old, fresh where context = 0)`. The method joins hunks when the context overlaps or touches. It uses the [same comparison and limits](#comparing-lines) and holds the output in memory.

The result is a binary `String` or `InvalidData`. Equal inputs within the limits give an empty string. A hunk starts with a line such as `@@ -1,2 +1,2 @@`. A space marks context, `-` marks a deletion and `+` marks an insertion. For a line without a final LF, the formatter adds LF and a separate `\ No newline at end of file` line. The output omits file headers and function names.

Run `update diff-hunks` with the same `before` and `after` files. Redirect the output to a file. It can include secrets, terminal control codes and other raw bytes. Check the exit status and use the library when you need complete output.

## Applying unified diff hunks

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

## Merging file contents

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

On Unix, set `UPDATE` to the absolute path of the example executable. In a private directory, save three stable files named `base`, `left` and `right`. Run the [update example](https://github.com/ponylang/git/tree/main/examples/update/) with `"$UPDATE" merge-lines >merged`. Use a new output file. Redirecting to an input file truncates it before the command starts. Exit 0 gives the merged bytes on standard output. Exit 2 means a conflict. Exit 1 means a usage error, read failure or comparison limit. The output can include secrets and terminal control codes. Keep it out of logs. A failed write can truncate output even at exit 0. Use the library when you need the complete file.
