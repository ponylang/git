use "collections"
use "files"

primitive OpenRepository
  """
  Read a stable, trusted .git directory or bare repository. Use
  from_objects to assemble a repository in memory without file access.
  """
  fun apply(dir: FilePath): (Repository | GitError) =>
    """
    Supply the Git directory itself. Use the files ref backend and SHA-1
    objects. Grant FileRead, FileStat and FileLookup.
    Do not modify or repack the repository while opening it.
    Open again to see changes.
    """
    let result: ((Map[String, ObjectId] val, _Objects) | GitError) =
      recover val _Local(dir).load() end
    match \exhaustive\ result
    | (let names: Map[String, ObjectId] val, let store: _Objects) =>
      Repository._create(names, store)
    | let err: GitError => err
    end

  fun from_objects(objects: Array[GitObject] box)
    : (Repository | InvalidRequest | InvalidData)
  =>
    """
    Assemble a repository without refs. Accept an empty selection.
    Return InvalidRequest for duplicate IDs or more than 100,000
    objects. Return InvalidData for more than 128 MiB of body bytes.
    The repository shares the immutable bodies. A slice can retain
    a larger allocation.

    This call does not parse bodies or follow links. Treat the bytes
    as untrusted. Queries can fail if a required object is absent.
    Share the repository and its snapshots only with callers who can
    read every selected object.
    """
    _from_objects(objects, _ObjectLimits.objects(), _ObjectLimits.decoded())

  fun _from_objects(objects: Array[GitObject] box, count: USize, bytes: USize)
    : (Repository | InvalidRequest | InvalidData)
  =>
    if objects.size() > count then return InvalidRequest end
    let store = recover iso Map[String, _Object](objects.size()) end
    var remaining = bytes
    try
      for obj in objects.values() do
        let item = _Object.from_git_object(obj)?
        let before = store.size()
        store(item.id) = item
        if store.size() == before then return InvalidRequest end
        remaining = remaining -? item.body.size()
      end
      Repository._create(recover val Map[String, ObjectId] end, consume store)
    else
      InvalidData
    end

  fun leaves(dir: FilePath, target: (String | ObjectId))
    : (Array[TreeLeaf] val | GitError)
  =>
    """
    List leaf paths as in Snapshot.leaves. Use the same directory,
    rights and indexed read limits as file. A string selects HEAD or
    a full ref name. An ObjectId skips refs. Follow tags to a commit.
    A raw tree ID gives Unsupported. Walk the trees without following
    leaf entries. Packed objects can require delta bases.
    """
    recover val _Local(dir).leaves(target) end

  fun index_bytes(dir: FilePath, target: (String | ObjectId))
    : (String | GitError)
  =>
    """
    Build a staging index as in Snapshot.index_bytes. Skip the saved index
    and working tree. Use the same rights and indexed read limits as file.
    A String selects HEAD or a full ref name. For a pin, pass an ObjectId.
    Follow annotated tags to a commit. A raw tree ID gives Unsupported.
    """
    recover val _Local(dir).index_bytes(target) end

  fun staged_tree(dir: FilePath): (StagedTree | GitError) =>
    """
    Build the root and all nested tree objects from the staging index.
    Use the same rights, index rules and limits as staged_tree_id.
    Count each directory toward the tree limit even when several
    directories have identical contents. A missing index gives one
    empty tree. A conflict between bodies with the same tree ID gives
    InvalidData.

    Read only the index. The named objects can be absent. This call
    does not write any objects or change the index.
    """
    match \exhaustive\ _Local(dir).merged_index()
    | let items: Array[IndexEntry] val => _StagedTree(items).build()
    | let err: GitError => err
    end

  fun staged_tree_id(dir: FilePath): (ObjectId | GitError) =>
    """
    Compute the tree ID for the staging index. Use the rights and
    limits of index. Skip intent-to-add entries and include all other
    stage-zero entries. A missing index gives the empty tree ID.
    Conflicts give Unsupported. A file and directory at the same path
    or more than 100,000 trees including the root give InvalidData.

    Ignore the optional tree cache. Empty directories have no entries.
    If a commit contains empty subdirectories, the result can differ from
    CommitInfo.tree even when diff_staged reports no changes.

    Read only the index. The named objects can be absent. This method
    does not write any tree objects or change the staging index.
    """
    match \exhaustive\ _Local(dir).merged_index()
    | let items: Array[IndexEntry] val => _StagedTree(items)()
    | let err: GitError => err
    end

  fun index(dir: FilePath): (Array[IndexEntry] val | GitError) =>
    """
    Read the staging index of a stable, trusted SHA-1 Git directory.
    Grant FileRead, FileStat and FileLookup. Read only the file named
    index in this directory. A missing index gives an empty array.
    An incomplete directory listing can hide the index. Use a filesystem
    that lists the directory reliably. Entries follow path and stage order.
    This operation does not check objects, refs or the working tree.

    Read versions 2 through 4 with a checksum. Split indexes, sparse
    directory entries and omitted checksums give Unsupported. An empty
    path also gives Unsupported because split indexes can omit paths.
    Allow 4,096 bytes and 64 components per path. Allow
    16 MiB each for input and expanded paths, 100,000 entries and
    250,000 names in the directory. Exceeding a limit gives InvalidData.
    """
    _Local(dir).index()

  fun head(dir: FilePath)
    : (String | ObjectId | InvalidRequest | ReadFailed | InvalidData)
  =>
    """
    Read HEAD from a stable, trusted SHA-1 Git directory. Return the
    immediate full ref name or a detached object ID. A symbolic name
    can refer to an unborn branch or another symbolic ref. This method
    does not follow refs or check the object.

    Grant FileRead, FileStat and FileLookup. Use a reliable directory
    listing with at most 250,000 entries. A missing or malformed HEAD
    gives InvalidData. Allow one optional trailing LF.
    If the directory or HEAD is a symlink, return ReadFailed.

    A symbolic HEAD starts with "ref: " and a full refs/ name of up
    to 1,024 bytes. A detached HEAD must meet the ObjectId.from_hex
    rules for a nonzero ID of 40 lowercase hexadecimal digits.
    """
    _Local(dir).head()

  fun refs(dir: FilePath)
    : (Map[String, ObjectId] val | InvalidRequest | ReadFailed | InvalidData)
  =>
    """
    Read only the refs of a stable, trusted SHA-1 Git directory with
    the files ref backend. Grant FileRead, FileStat and FileLookup.

    Omit symbolic refs with missing targets, including an unborn HEAD.
    Return InvalidData for cycles or chains longer than 16 links.
    Each ID names the direct target. An annotated tag names the tag
    object. This operation never checks whether the objects exist.
    """
    _Local(dir).refs()

  fun snapshot(dir: FilePath, name: String): (Snapshot | GitError) =>
    """
    Open one complete tree from HEAD or a full ref name. Supply a
    stable, trusted Git directory as for apply. Also grant FileSeek.
    Use an explicit branch name to edit files on an existing branch.

    Read loose objects and selected records from v2 packs with v2
    indexes and ordinary offsets. Check the indexes, selected records
    and delta bases. Skip the checksum over the entire pack. A missing
    blob anywhere in the tree fails the open. Skip gitlink targets.
    The snapshot omits parent history.
    """
    _select(dir, name)

  fun at_id(dir: FilePath, hex: String): (Snapshot | GitError) =>
    """
    Open one complete tree by a full lowercase commit or annotated tag
    ID. Use the same directory, rights and limits as snapshot. Skip ref
    discovery. The result has no branch name or parent history.
    """
    try _select(dir, _Read.pin(hex)?) else InvalidRequest end

  fun resolve_ancestor(
    dir: FilePath,
    target: (String | ObjectId),
    suffix: String)
    : (ObjectId | None | GitError)
  =>
    """
    Follow ^N and ~N from HEAD, a full ref or an object ID. Use the
    directory and rights required by info. Peel annotated tags only
    at the start, including explicit tag IDs. Follow stored parents even
    in shallow repositories.
    See Snapshot.resolve_ancestor for syntax, parent selection and limits.
    The walk shares one indexed read budget.
    """
    match \exhaustive\ _Ancestor.parse(suffix)
    | let steps: Array[USize] val => _Local(dir).resolve_ancestor(target, steps)
    | InvalidRequest => InvalidRequest
    end

  fun line_origins(
    dir: FilePath,
    target: (String | ObjectId),
    path: String,
    limit: USize)
    : (LineOrigins | GitError)
  =>
    """
    Trace first-parent file lines in a stable local repository.
    Use the rights and targets of path_history. Only ref names can
    lead through annotated tags. Keep the objects stable between
    calls. See Snapshot.line_origins for the page limits and errors.
    """
    let parts = try _OriginPath(path, limit)? else return InvalidRequest end
    _Local(dir).line_origins(target, parts, limit)

  fun resume_line_origins(dir: FilePath, cursor: OriginCursor, limit: USize)
    : (LineOrigins | GitError)
  =>
    """
    Continue in the same object store without reading refs. Each page
    opens the pack indexes again and uses a fresh indexed read budget.
    Pass a limit from 1 through 1,000 first-parent steps.
    """
    if not _FirstParent.valid(limit) then return InvalidRequest end
    _Local(dir).resume_line_origins(cursor, limit)

  fun path_history(
    dir: FilePath,
    target: (String | ObjectId),
    path: String,
    limit: USize)
    : (PathHistory | GitError)
  =>
    """
    Find first-parent changes to one literal path in a stable repository.
    Use the directory, rights and targets from first_parent_log. Only
    ref names can lead through annotated tags. Resume with the returned
    next_commit ID. The indexed read limits apply to the whole page.
    See Snapshot.path_history for comparison rules, errors and limits.
    """
    if not _FirstParent.valid(limit) then return InvalidRequest end
    let parts = try _Path.parts(path)? else return InvalidRequest end
    _Local(dir).path_history(target, parts, limit)

  fun nearest_first_parent_tags(
    dir: FilePath,
    target: (String | ObjectId),
    tag_prefix: String box = "")
    : (TaggedCommit | None | GitError)
  =>
    """
    Find the nearest commit with a matching tag on the first-parent
    line. Use the directory and rights from first_parent_log. Read refs
    on every call, even for a pinned commit. All objects share one
    indexed read budget. Match tag_prefix against short tag names.
    See Repository.nearest_first_parent_tags for the rules.
    """
    _Local(dir).nearest_first_parent_tags(target, tag_prefix)

  fun first_parent_log(
    dir: FilePath,
    target: (String | ObjectId),
    limit: USize)
    : (Array[CommitInfo] val | GitError)
  =>
    """
    Read up to limit commits from a stable local repository in first-parent
    order, starting at target. Use the directory and rights required by
    info. HEAD and full ref names can lead through annotated tags. An
    explicit ObjectId must name a commit. A tag ID gives Unsupported.
    This keeps parent checks the same when you resume a walk. Follow
    stored parent links. Ignore shallow markers, grafts and replacement
    refs.

    Use a limit from 1 to 1,000. Other limits give InvalidRequest.
    See Snapshot.first_parent_log for page boundaries, errors and limits.
    Each call shares one set of indexes and object budgets across the page.
    """
    if not _FirstParent.valid(limit) then return InvalidRequest end
    _Local(dir).read_log(target, limit)

  fun short_id(dir: FilePath, id: ObjectId, minimum: USize = 7)
    : (String | GitError)
  =>
    """
    Return the shortest unique prefix of id with at least minimum digits.
    Set minimum to a value from 4 through 40. Other values give
    InvalidRequest. If the search succeeds but the full name is absent,
    return MissingObject.

    Use the same stable directory, rights and limits as matching_ids.
    Count names even if the object data is unreadable. A search prepares
    the pack indexes and lists at most one loose object directory.
    The length can reveal that other names share a prefix. Show the
    result only to callers who can see all object names. Keep full IDs
    for pins.
    """
    let prefix =
      try _ShortId.prefix(id, minimum)? else return InvalidRequest end
    _ShortId(id, minimum, matching_ids(dir, prefix))

  fun matching_ids(dir: FilePath, prefix: String)
    : (Array[ObjectId] val | GitError)
  =>
    """
    List matching object names in a trusted, stable SHA-1 Git directory.
    Use the rights and indexed read limits of read_object. Inspect only
    pack indexes, pack metadata and loose names in one object directory.
    Use reliable directory listings. The result can include unreachable
    objects or names with no readable object. Check access separately.

    Supply 4 to 40 lowercase hexadecimal digits. Other input gives
    InvalidRequest. Return distinct IDs in ascending order, including
    an empty array for no match. More than 100,000 gives InvalidData.
    Accept all-zero prefixes but exclude the all-zero ID.
    """
    let found = try _Matches(prefix)? else return InvalidRequest end
    _Local(dir).matching_ids(found)

  fun read_objects(dir: FilePath, ids: Array[ObjectId] box)
    : (Array[GitObject] val | GitError)
  =>
    """
    Read raw objects in request order with one set of pack indexes.
    Authorize every ID, including objects unreachable from refs. Use
    a stable directory and the rights of read_object. The batch shares
    the indexed read limits and skips the whole-pack checksum.

    Keep repeated IDs. An empty request returns an empty array without
    directory access. More than 1,000 IDs gives InvalidRequest. More
    than 128 MiB of bodies including repetitions gives InvalidData.
    Return the first error without partial results.
    """
    if ids.size() > _Read.batch_limit() then return InvalidRequest end
    if ids.size() == 0 then return recover val Array[GitObject] end end
    _Local(dir).read_objects(ids)

  fun read_object(dir: FilePath, id: ObjectId): (GitObject | GitError) =>
    """
    Read an object by ID from a stable, trusted SHA-1 Git directory.
    Use the same rights and indexed read limits as for file. Skip refs
    and return the object itself, even for an annotated tag.

    Authorize the ID before reading. The object can be unreachable
    from any ref. A missing ID gives MissingObject. A missing pack
    delta base gives InvalidData.
    """
    _Local(dir).read_object(id)

  fun peel_object(dir: FilePath, id: ObjectId): (GitObject | GitError) =>
    """
    Follow up to 32 annotated tags to the first commit, tree or blob.
    Return that object without parsing its body. For a non-tag ID this
    gives the same result as read_object.

    Check each tag as in tag_info. Require each declared target kind
    to match the next object. An invalid tag, a mismatch or a longer
    chain gives InvalidData. A missing object gives MissingObject.
    This operation does not verify signatures.

    Authorize access to the entire chain, even for objects unreachable
    from refs. Use the directory and rights from read_object. One
    indexed read budget covers all lookups. Skip ref discovery.
    """
    _Local(dir).peel_object(id)

  fun tag_info(dir: FilePath, target: (String | ObjectId))
    : (TagInfo | None | GitError)
  =>
    """
    Pass HEAD or a full ref name as a String. For a direct ID, pass an
    ObjectId. Use ObjectId.from_hex for hexadecimal text. Use the same
    stable directory and rights as for info. Read one object without
    peeling tags. A pack can require other objects as delta bases.
    Return None for a non-tag object, MissingRef for an absent ref and
    MissingObject for an absent object.

    Expect object, type and tag headers, an optional tagger header and
    a blank line. Reject empty values, NUL bytes in headers, invalid
    IDs and unknown kinds with InvalidData. The reader does not check
    name, identity or date syntax.
    """
    _Local(dir).read_tag(target)

  fun info(dir: FilePath, target: (String | ObjectId))
    : (CommitInfo | GitError)
  =>
    """
    Inspect HEAD, a full ref name or an object ID. Use the same stable
    Git directory, rights and target rules as for file. Peel annotated
    tags. Read the commit without following tree or parent links. The
    pack can require other objects as delta bases.

    Return InvalidData for missing or misplaced required headers,
    empty required header values, invalid tree or parent IDs or more
    than 100,000 parents. The reader does not check identity or date syntax.
    Return MissingObject for a missing commit.
    """
    _Local(dir).read_info(target)

  fun entries(dir: FilePath, target: (String | ObjectId), path: String = "")
    : (Array[Entry] val | GitError)
  =>
    """
    List the immediate entries of a directory in Git order. Omit the
    path for the root. Use the same repository, rights and target rules
    as for file. The reader needs the trees along the path, including
    the selected tree. It does not follow the entries in that tree.
    Objects named by those entries can be missing unless needed as delta bases.

    A missing component gives MissingPath. An invalid path or a path
    through or to a file, link or submodule gives InvalidRequest.
    A missing commit, tag in the chain or tree on the path gives
    MissingObject. A missing pack delta base gives InvalidData. The
    reader accepts up to 100,000 entries across all listings on the path.
    """
    _Local(dir).read_entries(target, path)

  fun lookup_entry(dir: FilePath, target: (String | ObjectId), path: String)
    : (Entry | GitError)
  =>
    """
    Look up one entry as in Snapshot.lookup_entry. Use the same
    directory, rights and target rules as file. Allow up to 100,000
    entries across all listings on the path. The final object can be
    missing unless the reader needs it as a delta base.
    """
    _Local(dir).read_entry(target, path)

  fun file(dir: FilePath, target: (String | ObjectId), path: String)
    : (String | GitError)
  =>
    """
    Read one regular or executable file from a trusted, stable repository.
    Pass HEAD, a full ref name or an ObjectId. A string always names a ref,
    even if it looks like a hex ID. An ObjectId skips ref discovery.
    The reader peels annotated tags to a commit.

    Use a repository path with forward slashes. MissingPath means a
    directory has no entry for a component. MissingObject means the
    repository lacks a required object. InvalidRequest indicates an
    invalid path, a non-directory ancestor or a non-file leaf.

    Grant the same rights as for snapshot. The reader checks the indexes
    and the records it needs for this path, including delta bases. It can
    read a file even if a sibling object is missing. It reads up to
    100,000 entries across the directory listings on this path.
    """
    _Local(dir).read_file(target, path)

  fun export_directory(
    dir: FilePath,
    target: (String | ObjectId),
    path: String,
    destination: FilePath)
    : (None | GitError)
  =>
    """
    Export the contents of one directory on case-sensitive Linux.
    Use the same stable Git directory, source rights and target as for file.
    The reader needs the commit and any tags it follows. Blobs outside
    the selection can be missing unless needed as delta bases.

    Supply a nonempty repository-relative path and a fresh destination
    outside the repository. Follow the destination requirements and limits
    of Snapshot.export_directory. A read error leaves the destination
    untouched. ExportFailed can leave a partial directory.
    """
    ifdef linux then
      _Local(dir).export_directory(target, path, destination)
    else
      Unsupported
    end

  fun merge_bases(dir: FilePath, left: ObjectId, right: ObjectId)
    : (Array[ObjectId] val | GitError)
  =>
    """
    Find all best common ancestors as in MergeBases. Use a stable Git
    directory with the same rights as for file. Skip ref discovery and
    peel annotated tags. Both walks share one indexed read budget.
    Follow stored parents regardless of shallow markers, replacement
    refs or grafts. The reader needs no trees or file contents.
    """
    match \exhaustive\ compare_history(dir, left, right)
    | let result: HistoryComparison => result.bases
    | let err: GitError => err
    end

  fun commit_range(dir: FilePath, base: ObjectId, tip: ObjectId)
    : (Array[ObjectId] val | GitError)
  =>
    """
    List the IDs in base..tip as in CommitRange. Use the same stable
    directory, rights and indexed read limits as merge_bases. Peel
    annotated tags. Follow stored parent links and ignore shallow
    markers, grafts and replacement refs.
    """
    _Local(dir).commit_range(base, tip)

  fun compare_history(dir: FilePath, local: ObjectId, upstream: ObjectId)
    : (HistoryComparison | GitError)
  =>
    """
    Count how many commits local is ahead of and behind upstream.
    Return the merge bases too. Use the same stable Git directory,
    rights, tag handling and history limits as merge_bases.
    """
    _Local(dir).compare_history(local, upstream)

  fun reachable_commits(dir: FilePath, target: (String | ObjectId))
    : (Array[ObjectId] val | GitError)
  =>
    """
    List the selected commit and its ancestors as in
    Repository.reachable_commits.
    Use a stable Git directory with the same rights as for file.
    Follow stored parents regardless of shallow markers, replacement
    refs or grafts. Tags, commits and delta bases share one indexed read budget.
    """
    _Local(dir).reachable_commits(target)

  fun includes(
    dir: FilePath,
    target: (String | ObjectId),
    ancestor: ObjectId)
    : (Bool | GitError)
  =>
    """
    Check whether the selected commit equals or descends from ancestor.
    Use the same directory, rights and target as for file. Pass a commit
    ID for ancestor, such as Snapshot.commit. The reader peels tags only
    for the target.
    Follow stored parents without reading their trees.
    Ignore replacement refs, grafts and the shallow boundary file.

    Return false only after a complete search. A missing parent without
    a match gives MissingObject. Other read errors stop the search.
    """
    _Local(dir).includes(target, ancestor)

  fun diff_staged(dir: FilePath, base: (ObjectId | None))
    : (Array[TreeChange] val | GitError)
  =>
    """
    Compare a commit with the staging index in path byte order. Pass
    None for an empty base. With no index, the result lists every base
    file as a deletion. Reject conflicts with Unsupported. Ignore intent-to-add
    entries. Skip refs and the working tree.

    Use the rights and limits of index. For a commit, also use the
    rights and indexed read limits of file. Peel annotated tags. Visit
    all base trees within 128 MiB and 100,000 entries. Limit base paths
    to 16 MiB including prefixes, 4096 bytes and 64 components per path.
    """
    recover val _Local(dir).diff_staged(base) end

  fun tree_leaves(dir: FilePath, root: ObjectId)
    : (Array[TreeLeaf] val | GitError)
  =>
    """
    List all leaves as in Repository.tree_leaves. Use the same stable
    Git directory, rights and indexed read limits as tree_entries.
    """
    recover val _Local(dir).tree_leaves(root) end

  fun tree_entries(dir: FilePath, root: ObjectId, path: String = "")
    : (Array[Entry] val | GitError)
  =>
    """
    List one directory as in Repository.tree_entries. Use a stable
    Git directory with the rights and indexed read limits of file.
    Skip ref discovery. Allow 100,000 entries across all directories
    on the path. A pack can require additional objects as delta bases.
    """
    _Local(dir).tree_entries(root, path)

  fun lookup_tree_entry(dir: FilePath, root: ObjectId, path: String)
    : (Entry | GitError)
  =>
    """
    Look up one entry as in Repository.lookup_tree_entry. Use the same
    directory, rights and cumulative limits as tree_entries.
    """
    _Local(dir).lookup_tree_entry(root, path)

  fun tree_file(dir: FilePath, root: ObjectId, path: String)
    : (String | GitError)
  =>
    """
    Read a file as in Repository.tree_file. Use the same directory,
    rights and cumulative limits as tree_entries.
    """
    _Local(dir).tree_file(root, path)

  fun diff_trees(
    dir: FilePath,
    base: (ObjectId | None),
    tip: (ObjectId | None))
    : (Array[TreeChange] val | GitError)
  =>
    """
    Compare two tree IDs as in Repository.diff_trees. Use the same
    stable directory, rights and indexed read limits as diff. Skip
    ref discovery. Even two empty sides require access to the object
    store and its pack indexes. A pack can require delta bases.
    """
    recover val _Local(dir).diff_trees(base, tip) end

  fun detect_renames(dir: FilePath, changes: Array[TreeChange] box)
    : (Array[RenameChange] val | GitError)
  =>
    """
    Pair exact and edited moves as in Repository.detect_renames.
    Keep the Git directory stable from comparison through detection.
    Use the same rights as diff. Detection uses its own indexed read
    budget. It skips directory access if no regular file pairs remain.
    A pack can require delta bases.
    """
    _DetectRenames(changes, _Local(dir))

  fun diff(dir: FilePath, base: ObjectId, tip: ObjectId)
    : (Array[TreeChange] val | GitError)
  =>
    """
    Compare two commits in a stable Git directory. Pass commit IDs or
    annotated tags that lead to commits. For tree IDs, use diff_trees.
    Use the same rights as for file. Skip ref discovery. Both sides
    share one indexed read budget. Equal trees can be missing unless
    the reader needs them as delta bases. See DiffTrees for the result
    order and traversal limits.
    """
    recover val _Local(dir).diff(base, tip) end

  fun additions(
    dir: FilePath,
    target: (String | ObjectId),
    directory: String = "")
    : (Array[Addition] val | GitError)
  =>
    """
    List new leaf paths relative to the first parent as in Snapshot.additions.
    Use the same directory, rights and target as for file. Omit directory
    for the whole tree. Follow the stored first parent even in a shallow
    repository. A missing first parent or required tree gives MissingObject.
    The comparison needs no file contents.
    """
    recover val _Local(dir).additions(target, directory) end

  fun _select(dir: FilePath, target: (String | ObjectId))
    : (Snapshot | GitError)
  =>
    let result: ((ObjectId, ObjectId, String, _Objects) | GitError) =
      recover val _Local(dir).select(target) end
    match \exhaustive\ result
    | (let id: ObjectId, let commit: ObjectId, let tree: String,
      let objects: _Objects)
    =>
      let name =
        match target
        | let n: String => n
        else ""
        end
      Snapshot._create(name, id, commit, tree, objects)
    | let err: GitError => err
    end

class val Repository
  """
  Refs and objects from a local directory, a fetch, a bundle, a pack or
  an explicit selection. A repository from ReadPack.repository or
  OpenRepository.from_objects starts without refs. Use with_refs to
  supply a set of names and direct IDs.
  A symbolic ref has the ID of its target. The local reader omits symbolic
  refs with missing targets, such as an unborn HEAD. It rejects cycles and
  chains longer than 16 links.
  """
  let refs: Map[String, ObjectId] val
  let _objects: _Objects

  new val _create(names: Map[String, ObjectId] val, objects: _Objects) =>
    refs = names
    _objects = objects

  fun with_refs(names: Map[String, ObjectId] box)
    : (Repository | InvalidRequest)
  =>
    """
    Return a repository with the same objects and only the supplied
    refs. An empty map clears all names in the result. This call copies
    the keys and map. It leaves the original repository unchanged.

    Supply up to 100,000 full names under refs/, each at most 1,024
    bytes, plus an optional HEAD. Use direct, nonzero IDs. Invalid
    names, zero IDs and excess entries give InvalidRequest. This call
    does not read or peel objects. A lookup can give MissingObject
    later.

    Names do not restrict access to objects. Verify branch and tag
    observations independently before you use them for updates.
    Matching refs cannot establish that a bundle is complete.
    """
    let count = names.size()
    let limit = _Names.limit()
    if (count > (limit + 1)) or ((count > limit) and not names.contains("HEAD"))
    then
      return InvalidRequest
    end
    let copied = recover iso Map[String, ObjectId](count) end
    for (name, id) in names.pairs() do
      if (name != "HEAD") and not _Names.valid(name) then
        return InvalidRequest
      end
      if id.hex == _Names.zero() then return InvalidRequest end
      copied(name.clone()) = id
    end
    Repository._create(consume copied, _objects)

  fun info(target: (String | ObjectId)): (CommitInfo | GitError) =>
    """
    Inspect a commit without reading its tree or parents. Pass HEAD or
    a full ref name as a String. Use ObjectId.from_hex for a saved ID.
    Follow up to 32 annotated tags using only their object headers.
    To check tag headers and declared target types, use peel_object
    and check for CommitKind. See OpenRepository.info for commit checks.

    A missing name gives MissingRef. A missing object gives MissingObject.
    Authorize access to the whole store. It can include unrelated objects.
    """
    match \exhaustive\ _target(target)
    | let id: ObjectId => _Info(_objects, id, true)
    | MissingRef => MissingRef
    end

  fun tag_info(target: (String | ObjectId)): (TagInfo | None | GitError) =>
    """
    Inspect one annotated tag without following its target. Select a
    ref or ID as for info. Return None for a non-tag object.
    See OpenRepository.tag_info for header checks and errors.
    """
    match \exhaustive\ _target(target)
    | let id: ObjectId => _TagInfo(_objects, id)
    | MissingRef => MissingRef
    end

  fun line_origins(target: (String | ObjectId), path: String, limit: USize)
    : (LineOrigins | GitError)
  =>
    """
    Trace lines of a regular file in first-parent order. Supply a commit
    ID or an exact ref name. Only ref names can lead through annotated
    tags. See Snapshot.line_origins for rules, limits and errors.
    """
    let parts = try _OriginPath(path, limit)? else return InvalidRequest end
    match \exhaustive\ _target(target)
    | let id: ObjectId =>
      let peel = _FirstParent.peel_start(target)
      _LineWalk(_objects).start(id, peel, parts, limit)
    | MissingRef => MissingRef
    end

  fun resume_line_origins(cursor: OriginCursor, limit: USize)
    : (LineOrigins | GitError)
  =>
    """
    Continue in the same history for up to 1,000 first-parent steps.
    Use the page limits of line_origins. This call ignores ref changes.
    """
    if not _FirstParent.valid(limit) then return InvalidRequest end
    cursor._resume(_LineWalk(_objects), limit)

  fun path_history(target: (String | ObjectId), path: String, limit: USize)
    : (PathHistory | GitError)
  =>
    """
    Find first-parent changes to one literal path. Use the targets
    from first_parent_log. Only ref names can lead through tags.
    Resume at next_commit even when the page has no changes.

    Supply the commits and trees along the path, including those for
    the extra parent at the page boundary. The walk skips file bodies.
    See Snapshot.path_history for comparison rules, errors and limits.
    """
    if not _FirstParent.valid(limit) then return InvalidRequest end
    let parts = try _Path.parts(path)? else return InvalidRequest end
    match \exhaustive\ _target(target)
    | let id: ObjectId =>
      _PathHistory(_objects, id, _FirstParent.peel_start(target), parts, limit)
    | MissingRef => MissingRef
    end

  fun nearest_first_parent_tags(
    target: (String | ObjectId),
    tag_prefix: String box = "")
    : (TaggedCommit | None | GitError)
  =>
    """
    Return the first commit with matching tags and all matching names.
    Match tag_prefix literally by bytes after refs/tags/ in each ref
    name. The empty prefix selects all tags. Use an exact ref name or
    a commit ID to start. The prefix does not restrict the start.
    A missing name gives MissingRef. Follow tags for names only.
    A noncommit start gives Unsupported.

    Check each annotation and declared target kind as in peel_object,
    including for the starting name. Check all selected tag refs even
    on an exact match. Ignore tags that lead to blobs or trees.
    Missing objects give MissingObject. Malformed tags give InvalidData.

    Check visited commits as in first_parent_log. Allow 100,000 commits
    and 500,000 parent links. Count every parent of each visited commit.
    Excess gives InvalidData. Stop before following a match's parents.
    Return None if no selected tag leads to a commit on this line.
    If no selected tag leads to any commit, check only the start.
    A pack by itself has no refs.
    """
    match \exhaustive\ _target(target)
    | let id: ObjectId =>
      _NearTags(
        _objects,
        refs,
        id,
        _FirstParent.peel_start(target)
        where tag_prefix = tag_prefix)
    | MissingRef => MissingRef
    end

  fun first_parent_log(target: (String | ObjectId), limit: USize)
    : (Array[CommitInfo] val | GitError)
  =>
    """
    Read up to limit commits without reading their trees. A ref can
    lead through tags. An ObjectId must name a commit. For a tag ID,
    pass the commit ID from info. To resume, pass the first parent ID
    of the last record. Stop if the record has no parents.

    Use a limit from 1 to 1,000. Other limits give InvalidRequest.
    See Snapshot.first_parent_log for page boundaries and errors.
    """
    if not _FirstParent.valid(limit) then return InvalidRequest end
    match \exhaustive\ _target(target)
    | let id: ObjectId =>
      _FirstParent(_objects, id, _FirstParent.peel_start(target), limit)
    | MissingRef => MissingRef
    end

  fun resolve_ancestor(target: (String | ObjectId), suffix: String)
    : (ObjectId | None | GitError)
  =>
    """
    Follow ^N and ~N from a ref or ID as for info. Follow tags only at
    the start. A missing parent position gives None. A missing commit
    gives MissingObject. See Snapshot.resolve_ancestor for syntax and
    limits. The walk does not read trees.
    """
    match \exhaustive\ _Ancestor.parse(suffix)
    | let steps: Array[USize] val =>
      match \exhaustive\ _target(target)
      | let id: ObjectId => _Ancestor(_objects, id, true, steps)
      | MissingRef => MissingRef
      end
    | InvalidRequest => InvalidRequest
    end

  fun reachable_commits(target: (String | ObjectId))
    : (Array[ObjectId] val | GitError)
  =>
    """
    List a commit and its ancestors as in Snapshot.reachable_commits.
    Supply an exact ref name or object ID. Follow up to 32 tag object
    headers regardless of the declared type. A tree or blob target
    gives Unsupported. A missing name gives MissingRef. A missing
    object gives MissingObject. The walk needs no trees or blobs.
    """
    match \exhaustive\ _target(target)
    | let id: ObjectId => _Read.reachable_target(_objects, id)
    | MissingRef => MissingRef
    end

  fun includes(target: (String | ObjectId), ancestor: ObjectId)
    : (Bool | GitError)
  =>
    """
    Check whether target equals or descends from ancestor. Select a ref
    or ID as for info. Follow tags only for target. Pass a commit ID for
    ancestor. The walk needs no trees. A missing parent without a match
    gives MissingObject. Other errors stop the search. The ancestry
    check accepts an all-zero tree ID. For the same ID, compare_history,
    merge_bases, commit_range and reachable_commits return InvalidData.
    """
    match \exhaustive\ _target(target)
    | let id: ObjectId => _Read.includes_target(_objects, id, ancestor)
    | MissingRef => MissingRef
    end

  fun tree_leaves(root: ObjectId): (Array[TreeLeaf] val | GitError) =>
    """
    List all leaves as in Snapshot.leaves. Paths start at root.
    Pass a tree ID as for tree_entries. Visit every directory.
    A missing tree gives MissingObject. Leaf objects can be absent.
    """
    match \exhaustive\ _Read.tree_root(_objects, root)
    | let raw: String => recover val _ListLeaves(_objects, raw) end
    | let err: GitError => err
    end

  fun tree_entries(root: ObjectId, path: String = "")
    : (Array[Entry] val | GitError)
  =>
    """
    List one directory as in Snapshot.entries. Omit path for the root.
    Supply a tree ID. A missing root gives MissingObject. A commit,
    tag or blob gives Unsupported. Authorize access to the whole store.

    Read only the trees on the path, including the selected directory.
    Allow 100,000 entries per directory. The objects named in the
    listing can be absent.
    """
    match \exhaustive\ _Read.tree_root(_objects, root)
    | let raw: String =>
      _Read.list_directory(_objects, raw, path, USize.max_value())
    | let err: GitError => err
    end

  fun lookup_tree_entry(root: ObjectId, path: String): (Entry | GitError) =>
    """
    Look up one entry as in Snapshot.lookup_entry. Start at a tree ID
    as for tree_entries. Supply a nonempty relative path. The entry
    can name a missing object.
    """
    match \exhaustive\ _Read.tree_root(_objects, root)
    | let raw: String =>
      _Read.lookup_entry(_objects, raw, path, USize.max_value())
    | let err: GitError => err
    end

  fun tree_file(root: ObjectId, path: String): (String | GitError) =>
    """
    Read a regular or executable file as in Snapshot.file. Start at a
    tree ID as for tree_entries. Read the trees on the path and the
    selected blob. A missing blob gives MissingObject.
    """
    match \exhaustive\ _Read.tree_root(_objects, root)
    | let raw: String => _Read.file(_objects, raw, path, USize.max_value())
    | let err: GitError => err
    end

  fun diff_trees(base: (ObjectId | None), tip: (ObjectId | None))
    : (Array[TreeChange] val | GitError)
  =>
    """
    Compare two directories from base to tip. Pass a tree ID for
    each root or None for an empty side. Paths start at these roots.
    Authorize access to the whole store.

    Check each supplied root, base first. Check equal IDs once.
    A missing root gives MissingObject. A non-tree root, including
    a tag, gives Unsupported. A malformed tree gives InvalidData.
    Skip equal subtrees and file contents. See DiffTrees for result
    order and traversal limits.
    """
    recover val _TreeDiff(_objects, _objects).roots(base, tip) end

  fun detect_renames(changes: Array[TreeChange] box)
    : (Array[RenameChange] val | GitError)
  =>
    """
    Supply one complete comparison before filtering. The caller must
    check its origin and completeness. Detection first applies
    ExactRenames.prefer_basename, with the same input limits and
    result order. It then compares unmatched regular additions and
    deletions with nonzero IDs. Detection ignores the executable bit.
    Edits at a single path stay intact.

    Reserve unique basename matches at 75% similarity or higher.
    For each remaining addition, keep up to four candidates. Prefer
    higher points, then matching basenames. Take available pairs in
    rank order down to 50%. A pair does not prove a directory move.

    Return InvalidRequest for invalid input or more than 4,096 possible
    regular pairs after exact matching. If both sides remain, read all
    candidate blobs. Propagate read errors. Return InvalidData for a
    non-blob, more than 16 MiB per body, more than 32 MiB of distinct
    bodies or more than 64 MiB of scoring work. Count both body sizes
    per pair unless the smaller size is less than half the larger.
    """
    _DetectRenames(changes, _objects)

  fun diff(base: ObjectId, tip: ObjectId): (Array[TreeChange] val | GitError) =>
    """
    Compare two commits in this store. Follow annotated tags using
    their object headers and read the tree header of each commit.
    A raw tree ID gives Unsupported. Equal trees can be absent, even
    at the root. Two all-zero tree IDs also give an empty diff.
    A missing required tree gives MissingObject.
    See DiffTrees for result order and traversal limits.
    """
    recover val _Read.diff(_objects, base, tip) end

  fun compare_history(local: ObjectId, upstream: ObjectId)
    : (HistoryComparison | GitError)
  =>
    """
    Count how many commits local is ahead of and behind upstream.
    Return all best common ancestors too. Follow tags at both starts
    as for info. Use the same history requirements and limits as
    CompareHistory. The walk needs no trees.
    """
    match \exhaustive\ _Read.history_pair(_objects, local, upstream)
    | (let a: ObjectId, let b: ObjectId) =>
      _HistoryWalk(_objects, _objects)(a, b)
    | let err: GitError => err
    end

  fun merge_bases(left: ObjectId, right: ObjectId)
    : (Array[ObjectId] val | GitError)
  =>
    """
    Return all best common ancestors in unspecified order. Unrelated
    histories give an empty array. Use the same tag rules and limits
    as compare_history.
    """
    match \exhaustive\ compare_history(left, right)
    | let result: HistoryComparison => result.bases
    | let err: GitError => err
    end

  fun commit_range(base: ObjectId, tip: ObjectId)
    : (Array[ObjectId] val | GitError)
  =>
    """
    List the commits in base..tip, children before parents. Follow tags
    at both starts as for info. See CommitRange for order, history
    requirements and limits. The walk needs no trees.
    """
    match \exhaustive\ _Read.history_pair(_objects, base, tip)
    | (let a: ObjectId, let b: ObjectId) =>
      _HistoryWalk(_objects, _objects).range(a, b)
    | let err: GitError => err
    end

  fun _target(target: (String | ObjectId)): (ObjectId | MissingRef) =>
    match \exhaustive\ target
    | let id: ObjectId => id
    | let name: String => try refs(name)? else MissingRef end
    end

  fun object_ids(): Array[ObjectId] val =>
    """
    List all nonzero IDs in this store in ascending hexadecimal order.
    Include objects that no ref reaches. The store can omit objects
    from the original repository. Share the list only with callers
    who can see the names of all objects in the store.
    """
    let names = Array[String](_objects.size())
    let zero = _Names.raw_zero()
    for raw in _objects.keys() do
      if raw != zero then names.push(raw) end
    end
    _SortedIds(names)

  fun short_id(id: ObjectId, minimum: USize = 7): (String | GitError) =>
    """
    Return a display prefix as in OpenRepository.short_id. Check only
    this store. Other stores can contain additional matches. A minimum
    below 40 requires a scan of all object names in this store.
    """
    let prefix =
      try _ShortId.prefix(id, minimum)? else return InvalidRequest end
    _ShortId(id, minimum, matching_ids(prefix))

  fun matching_ids(prefix: String): (Array[ObjectId] val | GitError) =>
    """
    List matching IDs in this store, including unrelated objects.
    The store can omit other matches from the original repository.
    Share a Repository only with callers who can read the entire store.
    For narrower access, pass selected bytes or entries.
    See OpenRepository.matching_ids for input rules, order and limits.
    """
    let found = try _Matches(prefix)? else return InvalidRequest end
    found.scan(_objects)

  fun read_objects(ids: Array[ObjectId] box)
    : (Array[GitObject] val | GitError)
  =>
    """
    Read raw objects in request order, including repeated IDs.
    Authorize each ID as for read_object. Use the limits and errors
    of Snapshot.read_objects.
    """
    _Read.read_objects(_objects, ids)

  fun read_object(id: ObjectId): (GitObject | GitError) =>
    """
    Read an exact object without opening a snapshot or peeling tags.
    A missing object gives MissingObject. Authorize the ID first.
    The store can include objects unreachable from the listed refs.
    """
    _Read.read_object(_objects, id)

  fun peel_object(id: ObjectId): (GitObject | GitError) =>
    """
    Follow annotated tags in this store to a commit, tree or blob.
    Authorize the entire chain. The store can contain unrelated objects.
    See OpenRepository.peel_object for tag checks, limits and errors.
    """
    _Read.peel_object(_objects, id)

  fun snapshot(name: String): (Snapshot | GitError) =>
    """
    Resolve HEAD or a full ref name. To edit files on an existing branch,
    use its full refs/heads/ name.
    """
    try _Read.snapshot(name, refs(name)?, _objects) else MissingRef end

  fun at_id(hex: String): (Snapshot | GitError) =>
    """
    Supply the full lowercase ID of a commit or an annotated tag that
    resolves to a commit. The repository must contain the root tree.
    Use peel_object for tags that point to blobs or trees.
    """
    _Read.pinned(hex, _objects)

class _Local
  let _dir: FilePath
  var _metadata: USize = 8_388_608
  var _entries: USize = 250_000
  var _failure: (ReadFailed | InvalidData) = InvalidData

  new create(dir: FilePath) => _dir = dir

  fun ref load()
    : ((Map[String, ObjectId] val, Map[String, _Object]) | GitError)
  =>
    let names =
      match \exhaustive\ refs()
      | let resolved: Map[String, ObjectId] val => resolved
      | let err: GitError => return err
      end
    try
      let objects: Map[String, _Object] = Map[String, _Object]
      _objects(_dir.join("objects")?, objects)?
      (names, objects)
    else
      _failure
    end

  fun ref index(): (Array[IndexEntry] val | GitError) =>
    match _access()
    | let err: (InvalidRequest | ReadFailed) => return err
    end
    try
      if not _has_entry("index")? then
        return recover val Array[IndexEntry] end
      end
      let path = _dir.join("index")?
      ReadIndex(_read(path, _StagingIndex.limit())?)
    else
      _failure
    end

  fun ref head()
    : (String | ObjectId | InvalidRequest | ReadFailed | InvalidData)
  =>
    match _access()
    | let err: (InvalidRequest | ReadFailed) => return err
    end
    try
      if not _has_entry("HEAD")? then return InvalidData end
      let limit = "ref: ".size() + _Names.max_length() + 1
      let value = _strip_lf(_read(_dir.join("HEAD")?, limit)?)
      if value.at("ref: ") then _symbolic(value)?
      else ObjectId.from_hex(value)?
      end
    else
      _failure
    end

  fun ref refs()
    : (Map[String, ObjectId] val | InvalidRequest | ReadFailed | InvalidData)
  =>
    match _access()
    | let err: (InvalidRequest | ReadFailed) => return err
    end
    _read_refs()

  fun ref _read_refs()
    : (Map[String, ObjectId] val | InvalidRequest | ReadFailed | InvalidData)
  =>
    try
      let top = _list(_dir)?
      if not top.contains("HEAD") then return InvalidData end
      let names: Map[String, String] = Map[String, String]
      if top.contains("packed-refs") then
        _packed(_metadata_file(_dir.join("packed-refs")?)?, names)?
      end
      let current = _metadata_file(_dir.join("HEAD")?)?
      _refs(_dir.join("refs")?, "refs/", names, 0)?
      names("HEAD") = current
      _resolve(names)?
    else
      _failure
    end

  fun _access(): (None | InvalidRequest | ReadFailed) =>
    if _dir.path.contains("\x00") then return InvalidRequest end
    let caps = _dir.caps
    if not (caps(FileRead) and caps(FileStat) and caps(FileLookup)) then
      return ReadFailed
    end
    None

  fun ref select(target: (String | ObjectId))
    : ((ObjectId, ObjectId, String, Map[String, _Object]) | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      match \exhaustive\ store.load(tip)
      | (let commit: ObjectId, let root: String,
        let objects: Map[String, _Object])
      =>
        (tip, commit, root, objects)
      | let err: GitError => err
      end
    | let err: GitError => err
    end

  fun ref resolve_ancestor(target: (String | ObjectId), steps: Array[USize] val)
    : (ObjectId | None | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.resolve_ancestor(tip, steps)
    | let err: GitError => err
    end

  fun ref nearest_first_parent_tags(
    target: (String | ObjectId),
    tag_prefix: String box)
    : (TaggedCommit | None | GitError)
  =>
    match _index_access()
    | let err: GitError => return err
    end
    let names =
      match \exhaustive\ _read_refs()
      | let found: Map[String, ObjectId] val => found
      | let err: GitError => return err
      end
    let tip =
      match \exhaustive\ target
      | let id: ObjectId => id
      | let name: String => try names(name)? else return MissingRef end
      end
    match \exhaustive\ _store()
    | let store: _IndexedStore =>
      let peel = _FirstParent.peel_start(target)
      store.nearest_first_parent_tags(names, tip, peel, tag_prefix)
    | let err: GitError => err
    end

  fun ref line_origins(
    target: (String | ObjectId),
    parts: Array[String] val,
    limit: USize)
    : (LineOrigins | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.line_origins(tip, _FirstParent.peel_start(target), parts, limit)
    | let err: GitError => err
    end

  fun ref resume_line_origins(cursor: OriginCursor, limit: USize)
    : (LineOrigins | GitError)
  =>
    match _index_access()
    | let err: GitError => return err
    end
    match \exhaustive\ _store()
    | let store: _IndexedStore => store.resume_line_origins(cursor, limit)
    | let err: GitError => err
    end

  fun ref path_history(
    target: (String | ObjectId),
    parts: Array[String] val,
    limit: USize)
    : (PathHistory | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.path_history(tip, _FirstParent.peel_start(target), parts, limit)
    | let err: GitError => err
    end

  fun ref read_log(target: (String | ObjectId), limit: USize)
    : (Array[CommitInfo] val | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.first_parent_log(tip, _FirstParent.peel_start(target), limit)
    | let err: GitError => err
    end

  fun ref read_objects(ids: Array[ObjectId] box)
    : (Array[GitObject] val | GitError)
  =>
    match _index_access()
    | let err: GitError => return err
    end
    match \exhaustive\ _store()
    | let store: _IndexedStore => store.read_objects(ids)
    | let err: GitError => err
    end

  fun ref read_object(id: ObjectId): (GitObject | GitError) =>
    match \exhaustive\ _indexed(id)
    | (_, let store: _IndexedStore) => store.read_object(id)
    | let err: GitError => err
    end

  fun ref peel_object(id: ObjectId): (GitObject | GitError) =>
    match \exhaustive\ _indexed(id)
    | (_, let store: _IndexedStore) => store.peel_object(id)
    | let err: GitError => err
    end

  fun ref read_tag(target: (String | ObjectId)): (TagInfo | None | GitError) =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) => store.tag_info(tip)
    | let err: GitError => err
    end

  fun ref read_info(target: (String | ObjectId)): (CommitInfo | GitError) =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) => store.info(tip)
    | let err: GitError => err
    end

  fun ref read_entries(target: (String | ObjectId), path: String)
    : (Array[Entry] val | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.read_entries(tip, path)
    | let err: GitError => err
    end

  fun ref read_file(target: (String | ObjectId), path: String)
    : (String | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.read_file(tip, path)
    | let err: GitError => err
    end

  fun ref read_entry(target: (String | ObjectId), path: String)
    : (Entry | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.read_entry(tip, path)
    | let err: GitError => err
    end

  fun ref export_directory(
    target: (String | ObjectId),
    path: String,
    destination: FilePath)
    : (None | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.export_directory(tip, path, destination)
    | let err: GitError => err
    end

  fun ref commit_range(base: ObjectId, tip: ObjectId)
    : (Array[ObjectId] val | GitError)
  =>
    match \exhaustive\ _indexed(base)
    | (_, let store: _IndexedStore) => store.commit_range(base, tip)
    | let err: GitError => err
    end

  fun ref compare_history(left: ObjectId, right: ObjectId)
    : (HistoryComparison | GitError)
  =>
    match \exhaustive\ _indexed(left)
    | (_, let store: _IndexedStore) => store.compare_history(left, right)
    | let err: GitError => err
    end

  fun ref reachable_commits(target: (String | ObjectId))
    : (Array[ObjectId] val | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.reachable_commits(tip)
    | let err: GitError => err
    end

  fun ref includes(target: (String | ObjectId), ancestor: ObjectId)
    : (Bool | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.includes(tip, ancestor)
    | let err: GitError => err
    end

  fun ref index_bytes(target: (String | ObjectId)): (String ref | GitError) =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) => store.index_bytes(tip)
    | let err: GitError => err
    end

  fun ref leaves(target: (String | ObjectId)): (Array[TreeLeaf] | GitError) =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) => store.leaves(tip)
    | let err: GitError => err
    end

  fun ref merged_index(): (Array[IndexEntry] val | GitError) =>
    match \exhaustive\ index()
    | let items: Array[IndexEntry] val =>
      for item in items.values() do
        if item.stage != 0 then return Unsupported end
      end
      items
    | let err: GitError => err
    end

  fun ref diff_staged(base: (ObjectId | None))
    : (Array[TreeChange] | GitError)
  =>
    match \exhaustive\ merged_index()
    | let items: Array[IndexEntry] val =>
      match base
      | let id: ObjectId =>
        match \exhaustive\ _indexed(id)
        | (_, let store: _IndexedStore) => store.diff_staged(id, items)
        | let err: GitError => err
        end
      else
        _StagedDiff(items)(None)
      end
    | let err: GitError => err
    end

  fun ref tree_leaves(root: ObjectId): (Array[TreeLeaf] | GitError) =>
    match \exhaustive\ _indexed(root)
    | (_, let store: _IndexedStore) => store.tree_leaves(root)
    | let err: GitError => err
    end

  fun ref tree_entries(root: ObjectId, path: String)
    : (Array[Entry] val | GitError)
  =>
    match \exhaustive\ _indexed(root)
    | (_, let store: _IndexedStore) => store.tree_entries(root, path)
    | let err: GitError => err
    end

  fun ref lookup_tree_entry(root: ObjectId, path: String): (Entry | GitError) =>
    match \exhaustive\ _indexed(root)
    | (_, let store: _IndexedStore) => store.lookup_tree_entry(root, path)
    | let err: GitError => err
    end

  fun ref tree_file(root: ObjectId, path: String): (String | GitError) =>
    match \exhaustive\ _indexed(root)
    | (_, let store: _IndexedStore) => store.tree_file(root, path)
    | let err: GitError => err
    end

  fun ref diff_trees(base: (ObjectId | None), tip: (ObjectId | None))
    : (Array[TreeChange] | GitError)
  =>
    match _index_access()
    | let err: GitError => return err
    end
    match \exhaustive\ _store()
    | let store: _IndexedStore => store.diff_trees(base, tip)
    | let err: GitError => err
    end

  fun ref detect_renames(search: _RenameSearch)
    : (Array[RenameChange] val | GitError)
  =>
    match _index_access()
    | let err: GitError => return err
    end
    match \exhaustive\ _store()
    | let store: _IndexedStore => store.detect_renames(search)
    | let err: GitError => err
    end

  fun ref diff(base: ObjectId, tip: ObjectId): (Array[TreeChange] | GitError) =>
    match \exhaustive\ _indexed(base)
    | (_, let store: _IndexedStore) => store.diff(base, tip)
    | let err: GitError => err
    end

  fun ref additions(target: (String | ObjectId), directory: String)
    : (Array[Addition] | GitError)
  =>
    match \exhaustive\ _indexed(target)
    | (let tip: ObjectId, let store: _IndexedStore) =>
      store.additions(tip, directory)
    | let err: GitError => err
    end

  fun ref matching_ids(found: _Matches): (Array[ObjectId] val | GitError) =>
    match _index_access()
    | let err: GitError => return err
    end
    match \exhaustive\ _store()
    | let store: _IndexedStore => store.matching_ids(found)
    | let err: GitError => err
    end

  fun _index_access(): (None | InvalidRequest | ReadFailed) =>
    match _access()
    | let err: (InvalidRequest | ReadFailed) => return err
    end
    if not _dir.caps(FileSeek) then return ReadFailed end
    try
      if FileInfo(_dir)?.symlink then return ReadFailed end
    else
      return ReadFailed
    end

  fun ref _store(): (_IndexedStore | GitError) =>
    try
      let dir = _dir.join("objects")?
      let items = _list(dir)?
      _IndexedStore(this, dir, items)
    else
      _failure
    end

  fun ref _indexed(target: (String | ObjectId))
    : ((ObjectId, _IndexedStore) | GitError)
  =>
    match _index_access()
    | let err: GitError => return err
    end
    let tip =
      match \exhaustive\ target
      | let id: ObjectId => id
      | let name: String =>
        match \exhaustive\ _read_refs()
        | let names: Map[String, ObjectId] val =>
          try names(name)? else return MissingRef end
        | let err: GitError => return err
        end
      end
    match \exhaustive\ _store()
    | let store: _IndexedStore => (tip, store)
    | let err: GitError => err
    end

  fun failure(): (ReadFailed | InvalidData) => _failure

  fun ref _list(dir: FilePath): Set[String] ? =>
    Set[String] .> union(_listing(dir)?.values())

  fun ref _has_entry(name: String): Bool ? =>
    _listing(_dir)?.contains(name, {(l, r) => l == r })

  fun ref _listing(dir: FilePath): Array[String] val ? =>
    _failure = ReadFailed
    if FileInfo(dir)?.symlink then error end
    let handle = Directory(dir)?
    let items: Array[String] val =
      try handle.entries()? else error then handle.dispose() end
    _failure = InvalidData
    _entries = _entries -? items.size()
    items

  fun ref _open(path: FilePath, limit: USize = -1): (File, USize) ? =>
    _failure = ReadFailed
    let info = FileInfo(path)?
    if not info.file or info.symlink then error end
    if info.size > limit then
      _failure = InvalidData
      error
    end
    let file = OpenFile(path) as File
    _failure = InvalidData
    (file, info.size)

  fun ref _read(path: FilePath, limit: USize): String ? =>
    (let file, let size) = _open(path, limit)?
    _failure = ReadFailed
    // read_string(0) can set FileEOF for an empty file.
    let data: String = if size == 0 then "" else file.read_string(size) end
    file.dispose()
    if (file.errno() isnt FileOK) or (data.size() != size) then error end
    _failure = InvalidData
    data

  fun ref _metadata_file(path: FilePath): String ? =>
    let data = _read(path, _metadata)?
    _metadata = _metadata - data.size()
    _strip_lf(data)

  fun _strip_lf(data: String): String =>
    if _Suffix(data, "\n") then data.trim(0, data.size() - 1) else data end

  fun _symbolic(value: String): String ? =>
    let target = value.trim(5)
    if not _Names.valid(target) then error end
    target

  fun _packed(data: String, names: Map[String, String] ref) ? =>
    var pos: USize = 0
    var can_peel = false
    while pos < data.size() do
      let first = pos == 0
      let stop = try data.find("\n", pos.isize())?.usize() else data.size() end
      let line = data.trim(pos, stop)
      pos = stop + 1
      if first and line.at("# pack-refs with: ") then continue end
      if line.at("^") then
        if not can_peel then error end
        can_peel = false
        _Names.check_id(line.trim(1))?
        continue
      end
      if line(40)? != ' ' then error end
      let name = line.trim(41)
      if not _Names.valid(name) or names.contains(name) then error end
      if names.size() >= _Names.limit() then error end
      let hex = line.trim(0, 40)
      _Names.check_id(hex)?
      names(name) = hex
      can_peel = true
    end

  fun ref _refs(
    dir: FilePath,
    prefix: String,
    names: Map[String, String] ref,
    depth: USize)
    ?
  =>
    if depth > 64 then error end
    for part in _list(dir)?.values() do
      if _Suffix(part, ".lock") then continue end
      let path = dir.join(part)?
      let name: String = prefix + part
      _failure = ReadFailed
      let info = FileInfo(path)?
      _failure = InvalidData
      if info.directory then
        _refs(path, name + "/", names, depth + 1)?
      else
        if not _Names.valid(name) then error end
        names(name) = _metadata_file(path)?
        if names.size() > _Names.limit() then error end
      end
    end

  fun _resolve(names: Map[String, String] box): Map[String, ObjectId] val ? =>
    let count = names.size()
    let result = recover iso Map[String, ObjectId](count) end
    for (name, value) in names.pairs() do
      var target = value
      var hops: USize = 0
      while target.at("ref: ") do
        let key = _symbolic(target)?
        if hops >= 16 then error end
        if not names.contains(key) then break end
        target = names(key)?
        hops = hops + 1
      end
      if not target.at("ref: ") then
        result(name) = ObjectId.from_hex(target)?
      end
    end
    consume result

  fun ref _objects(dir: FilePath, store: Map[String, _Object] ref) ? =>
    let budget: _Budget = _Budget
    for part in _list(dir)?.values() do
      let path = dir.join(part)?
      if part == "pack" then
        let files = _list(path)?
        for name in files.values() do
          if not name.at("pack-") or not _Suffix(name, ".pack") then
            continue
          end
          let hex = name.trim(5, name.size() - 5)
          if not files.contains("pack-" + hex + ".idx") then error end
          let data = _read(path.join(name)?, budget.encoded)?
          if (data.size() < 32) or
            (_Hex(data.trim(data.size() - 20)) != hex)
          then
            error
          end
          for obj in _Pack(budget).read(data)?.values() do
            _add(store, obj)?
          end
        end
      elseif part.size() == 2 then
        _Hex.decode(part)?
        for suffix in _list(path)?.values() do
          if suffix.size() != 38 then continue end
          let data = _read(path.join(suffix)?, budget.encoded)?
          let obj = _Loose(data, budget)?
          if _Hex(obj.id) != (part + suffix) then error end
          _add(store, obj)?
        end
      end
    end

  fun _add(store: Map[String, _Object] ref, obj: _Object) ? =>
    if store.contains(obj.id) then
      let old = store(obj.id)?
      if not old.matches(obj) then error end
    end
    store(obj.id) = obj

primitive _Loose
  fun apply(data: String, budget: _Budget): _Object ? =>
    budget.reserve(data.size(), 1)?
    (let raw, let stop) = budget.streams.inflate(data, 0, budget.decoded)?
    if stop != data.size() then error end
    budget.decoded = budget.decoded - raw.size()
    let space = raw.find(" ")?.usize()
    let kind: U8 =
      match raw.trim(0, space)
      | "commit" => 1
      | "tree" => 2
      | "blob" => 3
      | "tag" => 4
      else error
      end
    let sep = raw.find("\x00", space.isize())?.usize()
    let body = raw.trim(sep + 1)
    if raw.trim(space + 1, sep) != body.size().string() then error end
    _Object(kind, body)?
