# Merging trees and picking commits

## Merging tree changes

Use `git.MergeLeaves` when two jobs change files in the same tree. Supply complete leaf lists for a common ancestor and both revisions. If you [find several merge bases](git-guide-ancestry.md#finding-merge-bases), resolve them first. Picking an arbitrary base can change the result even when the merge reports no conflict. Select the same root in all three. Check each listing before use. A missing path means deletion. Leaf lists omit empty directories.

```pony
match \exhaustive\ git.MergeLeaves(where base = original, left = draft, right = latest)
| let leaves: Array[git.TreeLeaf] val =>
  match \exhaustive\ git.WriteTree.from_paths(leaves)
  | let trees: git.StagedTree => env.out.print(trees.root.id.hex)
  | git.InvalidRequest => env.err.print("Cannot build the merged tree.")
  end
| let conflict: git.PathConflict => env.err.print(conflict.string())
| git.InvalidRequest => env.err.print("Check the three input lists.")
end
```

The merge compares the mode and ID together at each path. If the sides agree, it keeps their choice. If one side matches the base, it takes the other side. Otherwise it reports a conflict. Changing the mode on one side and the contents on the other causes a conflict. The merge does not read objects or infer renames. Two different renames can leave two copies. A rename and a deletion keep the renamed file.

Use `git.MergeLeaves.merge_modes(original, draft, latest)` to merge the executable bit separately from the blob ID. This rule applies only when all three files at a path have mode `100644` or `100755`. Keep a mode change from either side. Keep a content change from either side if the other side kept the original contents or made the same edit. Two different content changes still conflict. All other paths use the rules of `MergeLeaves`.

For example, one branch can mark a script executable while the other edits it. The result contains the edited script with its executable bit set. Review the merged contents before running the script.

`PathConflict.path` gives the first disputed path in raw byte order. If no individual path conflicts, the merge checks whether a selected file also serves as a directory. In that case `path` gives the first such file and `descendant` gives the first path below it. Otherwise `descendant` is `None`. Both paths can contain sensitive data and control bytes. Use `string()` for a diagnostic without paths.

Supply each array in any order. The merge checks all inputs before it reports a conflict. It returns `InvalidRequest` for duplicate paths, zero IDs or a file that also serves as a directory in one input. Each input can contain up to 100,000 leaves and 16 MiB of full paths. The merge preserves the input arrays. It returns the selected leaves in raw path order. They can retain input buffers. The result can exceed the limits of another merge, [tree writer](git-guide-trees.md#building-trees-from-paths) or [index writer](git-guide-indexing.md#building-an-index-from-paths).

On Unix, set `UPDATE` to the absolute path of the example executable. Prepare three stable regular files named `base.leaves`, `left.leaves` and `right.leaves` in a fresh private directory outside the worktree. Use the [tree.paths format](git-guide-trees.md#building-trees-from-paths) and its 24 MiB file limit for each listing. Check producer exit codes and verify completeness independently. Run `"$UPDATE" merge-leaves >tree.paths` with a new output file. Exit 0 gives the merged listing. Exit 2 means a conflict. Exit 1 means invalid input, a read failure or a usage error. A truncated listing can still be valid. Verify the complete output before use. Keep it out of logs.

Use `merge-modes` in place of `merge-leaves` to merge executable bits separately. Both commands use the same files and exit codes.

## Picking independent changes

The [update example](https://github.com/ponylang/git/tree/main/examples/update/) can apply one commit to a different parent in the same stable local repository. It prepares a pack for review. It leaves the refs, index and working tree alone.

On Unix, run `"$UPDATE" pick-commit SOURCE ONTO "$SOURCE_GIT_DIR" >pick.pack` in a fresh private directory. Supply two nonzero commit IDs of 40 lowercase hexadecimal digits. Reject runtime options before launch. Use a trusted repository. Check the source author and your authority to reuse that identity. Inspect the message, encoding, file modes and changes before you publish the result. The pack can contain personal data and untrusted bytes.

The source must have one parent. The example reads that parent, the source and the destination with `OpenRepository.info` and `OpenRepository.tree_leaves`. The [local read limits](git-guide-trees.md#reading-one-local-snapshot) apply to each call. The example rebuilds each tree with `WriteTree.from_paths` and checks its ID. This rejects empty subdirectories that would disappear from the leaf lists.

The example uses [MergeLeaves](#merging-tree-changes) with the source parent as the base. It compares the mode and object ID together. It treats a move as a removal and an addition. It does not merge file contents, follow renames or consult attributes or merge drivers. Check the result for changes that depend on other paths.

On success, `CommitTree` records the destination as the only parent. It keeps the source message bytes and [author header](git-guide-commits.md#reusing-an-identity-header). The committer is `CI Bot <ci@example.org> 1700000000 +0000`. The example omits optional headers, including signatures and encoding declarations. It does not run hooks.

| Exit | Meaning |
| --- | --- |
| 0 | A pack with the commit and each distinct result tree |
| 1 | Invalid arguments, unsupported data, missing objects or a limit failure |
| 2 | The leaf changes conflict |
| 3 | The result tree matches the destination |

The example checks for conflicts before it validates the author and message for writing. It checks for an unchanged tree after that validation. Discard output on any failure. Even at exit 0 a failed write can truncate the pack. Clear inherited Git settings before you verify the pack in an isolated repository. Verify its checksum, objects, expected commit and complete tree before use. The [pack limits](git-guide-objects.md#writing-a-pack-of-selected-objects) include a maximum of 100,000 objects. Allow one for the commit and up to 99,999 distinct trees. The pack omits the parent, blobs and submodule commits. The example does not check that leaf objects exist.
