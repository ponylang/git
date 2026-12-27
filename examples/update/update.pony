"""
Use diff-check with DiffLines.check to check whitespace and conflict markers.
Compare raw file bodies with DiffLines. Render hunks with DiffLines.unified.
Use diff-stat to count insertions and deletions in before and after.
Use diff-numstat with DiffLines.numstat to report binary changes separately.
Use similarity to score the file bodies in before and after.
Use exact-renames to pair unique moves in a local comparison.
Use match-renames to also pair ambiguous moves by basename and path order.
Use detect-renames to include possible moves with edits.
Use apply-hunks to apply hunks to the original file in before.
Use reverse-hunks with the patched file in after and the same hunks.
Use merge-leaves to combine complete leaf lists relative to a common base.
Use merge-modes to merge executable bits separately.
Use pick-commit to apply independent changes to a different parent.
It writes a pack with one commit and the result trees.
Use merge-lines to combine changes in left and right relative to base.
Use objects-pin to read several local objects with OpenRepository.read_objects.
Compute an ID from raw bytes with ObjectId.from_body.
Assemble a repository with OpenRepository.from_objects.
Use local-message-pin with CommitInfo.message_parts for the subject and body.
Build a commit from a tree and ordered parents with CommitTree.
Set a UTC offset with Signature.with_offset_minutes.
Use commit-tree-author to reuse an author with Signature.from_header.
Read the advertised name of HEAD with Remote.head_target.
Read the immediate HEAD name or detached ID with OpenRepository.head.
List all leaf paths with OpenRepository.leaves.
Look up a path with OpenRepository.lookup_entry.
Display short IDs with OpenRepository.short_id and Repository.short_id.
List matching names with OpenRepository.matching_ids.
Compute a tree ID with OpenRepository.staged_tree_id.
Use staged-tree-pack to pack the trees from OpenRepository.staged_tree.
Find commits that change a path with OpenRepository.path_history.
Trace lines with OpenRepository.line_origins and resume_line_origins.
Prepare a temporary branch deletion with Remote.delete_branch.
Follow merge parents with OpenRepository.resolve_ancestor.
Build a pack index with IndexPack.
Read a saved staging index with read-index and ReadIndex.
Build staging index bytes with OpenRepository.index_bytes.
Use make-index with WriteIndex.from_paths to build an index from a
complete list of leaves. Use make-index-v4 with WriteIndex.from_paths_v4
for version 4 with path compression.
Set the executable bit with Put.with_executable.
List one local directory with OpenRepository.entries.
Use tree_entries, tree_leaves, lookup_tree_entry and tree_file on
Repository or OpenRepository to read a tree by ID without a commit.
List the full history with OpenRepository.reachable_commits or
Repository.reachable_commits for a saved pack.
List commits in a two-dot range with OpenRepository.commit_range.
Read staging entries and conflict stages with OpenRepository.index.
Read exact object bytes with OpenRepository.read_object.
Inspect one object with GitObject.parse.
Follow annotated tags with OpenRepository.peel_object.
Compare staged changes with OpenRepository.diff_staged.
Write selected objects to a new pack with WritePack.
Build one tree with WriteTree. Use make-trees with WriteTree.from_paths
to build a pack of trees from the output of leaves.
Build an annotated tag with WriteTag.
List saved object IDs with Repository.object_ids.
Read an object from a saved pack with ReadPack.repository.
Compare commits in a saved pack with pack-diff and Repository.diff.
Use diff-trees or pack-diff-trees to compare directory tree IDs.
Use pack-path-history with Repository.path_history on a pack without blobs.
Use pack-nearest-tags with Repository.with_refs to supply names for a pack.
Use pack-log with Repository.first_parent_log to read a commit-only pack.
Use pack-ahead-behind and pack-range to compare histories in a saved pack
with Repository.compare_history and Repository.commit_range.
Read a bundled object with Repository.read_object.
Count commits ahead and behind with OpenRepository.compare_history.
Find all best common ancestors with OpenRepository.merge_bases.
Compare commits with OpenRepository.diff. Pass commit IDs or annotated
tags that lead to commits.
Read commit metadata and parent IDs with OpenRepository.info.
Use local-times or local-times-pin for author and committer dates.
Use nearest-tags or nearest-tags-pin to find first-parent tags.
To select short tag names by prefix, put prefix=v after the directory
or before the first assignment for pack-nearest-tags.
Use first-parent or first-parent-pin to list commits along the first parent.
Use local-tag or local-tag-pin to read an annotated tag.
Read a local file with OpenRepository.file and a ref or an object ID.
Save one commit and its tree with offline-pack and Snapshot.pack_bytes.
Archive a saved commit with offline-tar and Snapshot.tar_bytes.
Export a tree or one directory from a saved pack and a commit ID.
Export one local directory through OpenRepository.export_directory.
Check local ancestry and list added paths through pack indexes.
Use fast-forward to advance an existing branch from an observed ID.
Use branch or edit-new-branch to create a branch from a snapshot.
Pass the full tag ref to annotate or atomic. The message uses the short name.
Use replace-tag-if to replace a tag at an observed direct ID.
Use delete-if or atomic-if to check a direct tag ID from a CI event.
Read snapshots and prepare branch and tag updates from saved Git messages.
"""
