"""
Check whitespace and conflict markers with DiffLines.check.
Compare raw file bodies with DiffLines. Render hunks with DiffLines.unified.
Count insertions and deletions with DiffLines.stats.
Use DiffLines.numstat to distinguish binary changes from line counts.
Score two file bodies for possible moves with BlobSimilarity.
Use ExactRenames to pair exact moves in a complete comparison. Choose
prefer_basename to pair ambiguous moves as well.
Use Repository.detect_renames or OpenRepository.detect_renames to include
possible moves with edits.
Apply exact unified hunks to one file with ApplyHunks.
Undo them with ApplyHunks.reverse and the patched file.
Combine changes to different paths with MergeLeaves.
Use MergeLeaves.merge_modes to merge executable bits separately.
Combine edits to one file with MergeLines.
Compute an ID from raw bytes with ObjectId.from_body.
Assemble a repository with OpenRepository.from_objects.
Use Repository.with_refs to replace the names in a new view of the store.
Build a tree from immediate entries with WriteTree.
Build all directories from a list of leaves with WriteTree.from_paths.
Build a commit from a tree and ordered parents with CommitTree.
Build an annotated tag for a direct target with WriteTag.
Set a UTC offset with Signature.with_offset_minutes.
Reuse a stored identity with Signature.from_header.
Use GitObject.from_body for a kind and raw body. Decode a loose object
with GitObject.from_loose and encode one with GitObject.loose_bytes.
Set or clear the executable bit on a file with Put.with_executable.
Use Remote.head_target to read the advertised name of HEAD.
Use OpenRepository for a stable local Git directory.
Use OpenRepository.entries to list one local directory.
Start at a tree ID with tree_entries, tree_leaves, lookup_tree_entry or
tree_file on Repository or OpenRepository.
Use Snapshot.leaves or OpenRepository.leaves to list files, links and
submodules recursively.
Use Snapshot.lookup_entry or OpenRepository.lookup_entry for the mode
and ID at one path.
Use IndexPack to generate the matching pack index for a saved pack.
Build a staging index with Snapshot.index_bytes or OpenRepository.index_bytes.
Use WriteIndex.from_paths for version 2 or WriteIndex.from_paths_v4 for
version 4 with a complete list of leaves.
OpenRepository.index_bytes uses pack indexes and skips the whole-pack checksum.
Use ReadIndex for staging index bytes in memory.
Use OpenRepository.index to read the staging index without opening objects.
Use OpenRepository.staged_tree_id to compute the staged tree ID.
Use OpenRepository.staged_tree to build the root and nested tree objects.
Use OpenRepository.diff_staged to compare the index with a commit.
With a base ID, it uses pack indexes and skips the whole-pack checksum.
Use OpenRepository.refs for names and IDs alone. Use OpenRepository.file to
read a single path without loading the whole tree. On Linux use
OpenRepository.export_directory to extract one directory. Use
OpenRepository.snapshot or OpenRepository.at_id for a complete local tree
without parent history. Use OpenRepository.includes for ancestry and
OpenRepository.additions for paths added since the first parent.
Use CompareHistory or OpenRepository.compare_history to count commits
ahead and behind and get all merge bases in one call.
Use reachable_commits on Snapshot, Repository or OpenRepository to list
a commit and all its ancestors.
Use CommitRange or OpenRepository.commit_range to list commits reachable
from a tip that are absent from the base history.
Use MergeBases to find all best common ancestors of two snapshots.
Use OpenRepository.merge_bases for two local object IDs.
Compare directory tree IDs with Repository.diff_trees or
OpenRepository.diff_trees. Pass None for an empty side.
Use DiffTrees to compare two snapshots. Compare commits with
OpenRepository.diff for a local directory or Repository.diff for
one store. Pass commit IDs or tags that lead to commits.
Use short_id on Repository, Snapshot or OpenRepository for display.
Use matching_ids on Repository, Snapshot or OpenRepository to list
all names in that store that start with a given ID prefix.
List all nonzero object IDs in a decoded store with Repository.object_ids.
Write a pack of selected objects with WritePack.
Use ReadPack.repository to decode a pack once for repeated queries.
Use Repository.read_object to read objects without opening a snapshot.
Read history without trees with Repository.info, Repository.tag_info,
Repository.first_parent_log and Repository.resolve_ancestor.
Check ancestry with Repository.includes. Compare two histories in
the same store with Repository.compare_history, Repository.merge_bases
or Repository.commit_range.
Use Snapshot.read_object or OpenRepository.read_object to read raw objects.
Use read_objects on any of these stores to read a batch in request order.
Use GitObject.parse to inspect one body without reading linked objects.
Use peel_object to follow annotated tags to a commit, tree or blob.
Use Snapshot.resolve_ancestor or OpenRepository.resolve_ancestor to
select a commit by parent number.
Use OpenRepository.head to read HEAD without resolving symbolic refs.
Use OpenRepository.info to inspect a local commit and find its parents.
The OpenRepository methods read_object, read_objects, peel_object, entries,
leaves, tree_entries, tree_leaves, lookup_tree_entry, tree_file,
lookup_entry, file, snapshot, at_id, export_directory, resolve_ancestor,
line_origins, resume_line_origins, path_history, short_id, matching_ids,
info, tag_info, first_parent_log, diff,
diff_trees, merge_bases, compare_history, commit_range, reachable_commits,
nearest_first_parent_tags, includes and additions use pack indexes.
They skip the whole-pack checksum. OpenRepository.detect_renames
also uses pack indexes and skips the whole-pack checksum when
candidate blobs are necessary.
Use OpenRepository.tag_info or Snapshot.tag_info to inspect an annotated tag.
Use Snapshot.info to inspect commits in memory.
Read the subject and body with CommitInfo.message_parts.
Read dates with CommitInfo.author_time and CommitInfo.committer_time.
Follow the first parent with Snapshot.first_parent_log
or OpenRepository.first_parent_log.
Use nearest_first_parent_tags on Repository or OpenRepository to find
the nearest commit with a matching tag on that line and its matching names.
Pass tag_prefix to select a literal prefix after refs/tags/.
Find changes to a literal path with Repository.path_history,
Snapshot.path_history or OpenRepository.path_history.
Use line_origins and resume_line_origins on the same types to find
which first-parent commit introduced each line of a regular file.
Use ReadPack for a single self-contained pack and a pinned object ID.

For a remote repository, start with Discover.upload. Select a ref with
Remote.fetch or an exact commit ID with Remote.fetch_commit. Pass the
server response to Fetch.finish to get a Snapshot or Fetch.finish_pack to
retain the pack for ReadPack.
Use Remote.fetch_commits and FetchCommits.finish to fetch several commit
IDs in one pack. To read HEAD, branches and tags together, use
Remote.fetch_all and FetchAll.finish to get a Repository.
Use FetchAll.finish_bundle to save the refs and pack together.
Use ReadBundle to open a saved bundle. Remote.refresh_bundle compares
its refs with a new advertisement. For a complete private cache from
the same trusted repository and access scope, ReadBundle.retain and
Remote.refresh_private_bundle can reuse old objects. This can send old
commit IDs to the server and keep deleted history.
Use Snapshot.additions to list paths added relative to the first parent.

Use Snapshot.pack_bytes to pack the selected commit and its tree without
parent commits or unrelated objects.
Use Snapshot.tar_bytes to archive the raw tree, including files that
export-ignore would hide.
Use Snapshot.file to read one file or Snapshot.export_to to write a new
directory on Linux. Use Snapshot.export_directory to write just one
directory's contents. Use Snapshot.edit when the branch points
directly to a commit.
Use Snapshot.fast_forward to advance a branch to the snapshot's commit.
Use Remote.delete_branch to propose deletion at a known branch tip.
Use Snapshot.create_branch to branch from a commit. To include edits,
use Snapshot.edit_new_branch. Use CreateBranch for a new history with
the complete set of files. For later deployments
Snapshot.replace_all_files replaces the entire tree.
Use Snapshot.replace_tag_with_commit to move a tag to the snapshot's commit.
Use Snapshot.annotate_and_delete_tag to create a version tag and delete
a trigger tag in one transaction. Pass a fresh receive advertisement to
Update.push or AtomicTags.push and verify the response with Push.finish.
After a lost reply to an edit of an existing branch, fetch the branch
again and check Snapshot.includes with the saved commit ID. For branch
creation, compare the advertised destination ID with the proposed ID.

Use git/https for a client with verified TLS and optional Basic credentials.
You can also supply your own HTTP client. Send each request to the
repository that supplied the refs. Use raw bytes for protocol messages
and file contents. Keep the response sizes within the limits in the README.
"""
