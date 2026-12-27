use "files"
use "collections"

class val Entry
  """
  One tree entry. Mode is Git's octal text, including 40000 for directories,
  120000 for symlinks and 160000 for submodules. Names contain raw bytes.
  """
  let name: String
  let mode: String
  let id: ObjectId

  new val create(name': String, id': ObjectId, mode': String) ? =>
    """
    Supply one name, a nonzero ID and a canonical mode. Use 100644
    for a regular file, 100755 for an executable, 40000 for a directory,
    120000 for a symbolic link or 160000 for a submodule.
    Reject empty names, slash, NUL, dot, dot-dot and any ASCII case
    of .git.
    The constructor does not check that the object exists or that its
    kind matches the mode. An entry does not prove membership
    in a snapshot, even if Snapshot.blob succeeds.
    """
    _Path.check(name')?
    _Tree.check_mode(mode')?
    if id'.hex == _Names.zero() then error end
    name = name'
    mode = mode'
    id = id'

  new val _create(n: String, m: String, raw: String) =>
    name = n
    mode = m
    id = ObjectId._create(raw)

  new val _staged(item: IndexEntry) =>
    name = _Path.basename(item.path)
    mode = item.mode
    id = item.id

  new val _at_path(entry: Entry, path: String) =>
    // Retaining the original name or mode would keep the tree body alive.
    name = path.trim(path.size() - entry.name.size())
    mode = entry.mode.clone()
    id = entry.id

  fun _key(): String =>
    if mode == "40000" then name + "/" else name end

primitive _Path
  fun max_bytes(): USize => 4096
  fun max_depth(): USize => 64

  fun basename(path: String): String =>
    try path.trim(path.rfind("/")?.usize() + 1) else path end

  fun parts(path: String): Array[String] val ? =>
    if path.size() > max_bytes() then error end
    let items: Array[String] val = recover val path.split_by("/") end
    if (items.size() == 0) or (items.size() > max_depth()) then error end
    for part in items.values() do check(part)? end
    items

  fun check(name: String) ? =>
    if name.contains("/") or name.contains("\x00") then error end
    _component(name, 0, name.size())?

  fun validate(path: String) ? =>
    // Avoid allocating strings for millions of index path components.
    if path.size() > max_bytes() then error end
    var start: USize = 0
    var depth: USize = 1
    for i in Range[USize].till(0, path.size()) do
      let b = path(i)?
      if b == 0 then error end
      if b == '/' then
        if depth >= max_depth() then error end
        _component(path, start, i)?
        depth = depth + 1
        start = i + 1
      end
    end
    _component(path, start, path.size())?

  fun _component(path: String, start: USize, stop: USize) ? =>
    if start == stop then error end
    if path(start)? != '.' then return end
    match stop - start
    | 1 => error
    | 2 => if path(start + 1)? == '.' then error end
    | 4 => if path.trim(start, stop).lower() == ".git" then error end
    end

primitive _Tree
  fun check_mode(mode: String) ? =>
    match mode
    | "100644" | "100755" | "40000" | "120000" | "160000" => None
    else error
    end

  fun entry_size(mode: String, name: String): USize ? =>
    // The space, NUL and raw object ID take another 22 bytes.
    (mode.size() +? name.size()) +? 22

  fun encode(entries: Map[String, Entry] box, budget: USize): String ? =>
    // Git compares directory names as if they ended in a slash.
    let keys = Array[String](entries.size())
    var bytes: USize = 0
    for e in entries.values() do
      bytes = bytes +? entry_size(e.mode, e.name)?
      if bytes > budget then error end
      keys.push(e._key())
    end
    var body = recover iso String(bytes) end
    for key in Sort[Array[String], String](keys).values() do
      let name =
        if _Suffix(key, "/") then key.trim(0, key.size() - 1) else key end
      let e = entries(name)?
      body = _Tree.append(consume body, e.mode, name, e.id)?
    end
    consume body

  fun append(
    body: String iso,
    mode: String,
    name: String,
    id: (ObjectId | String))
    : String iso^ ?
  =>
    recover iso
      let out: String ref = consume body
      out .> append(mode) .> push(' ') .> append(name) .> push(0)
      match \exhaustive\ id
      | let oid: ObjectId => _Hex.decode_into(oid.hex, out)?
      | let raw: String => out.append(raw)
      end
      out
    end

  fun limit(): USize => 100_000

  fun apply(obj: _Object, remaining: USize = _Tree.limit())
    : Array[Entry] val ?
  =>
    if obj.kind != 2 then error end
    parse(obj.body, remaining)?

  fun parse(data: String, remaining: USize): Array[Entry] val ? =>
    let entries = recover iso Array[Entry] end
    let seen = Set[String]
    var pos: USize = 0
    var last: String = ""
    while pos < data.size() do
      let space = data.find(" ", pos.isize())?.usize()
      let mode = data.trim(pos, space)
      check_mode(mode)?
      let stop = data.find("\x00", space.isize())?.usize()
      let name = data.trim(space + 1, stop)
      _Path.check(name)?
      if seen.contains(name) or (seen.size() >= remaining) then error end
      seen.set(name)
      pos = stop + 21
      if pos > data.size() then error end
      let entry = Entry._create(name, mode, data.trim(stop + 1, pos))
      let key = entry._key()
      if key <= last then error end
      last = key
      entries.push(entry)
    end
    consume entries

primitive _Read
  fun pinned(hex: String, objects: _Objects): (Snapshot | GitError) =>
    try snapshot("", pin(hex)?, objects)
    else InvalidRequest
    end

  fun pin(hex: String): ObjectId ? =>
    if hex.size() != 40 then error end
    ObjectId._create(_Hex.decode(hex)?)

  fun header(data: String, key: String, pos: USize = 0): String ? =>
    let start = pos + key.size()
    let stop = start + 40
    if not data.at(key, pos.isize()) or (data(stop)? != '\n') then error end
    _Hex.decode(data.trim(start, stop))?

  fun snapshot(name: String, id: ObjectId, objects: _Objects, peel: Bool = true)
    : (Snapshot | GitError)
  =>
    match \exhaustive\ target(id, objects, peel)
    | (let commit: ObjectId, let tree: String) =>
      Snapshot._create(name, id, commit, tree, objects)
    | let err: GitError => err
    end

  fun read_object(objects: (_Objects | _IndexedStore), id: ObjectId)
    : (GitObject | GitError)
  =>
    try
      match \exhaustive\ _get(objects, id._raw()?)
      | let item: _Object => GitObject._create(id, item)?
      | let err: GitError => err
      end
    else
      InvalidData
    end

  fun batch_limit(): USize => 1_000

  fun read_objects(
    objects: (_Objects | _IndexedStore),
    ids: Array[ObjectId] box,
    bytes: USize = _ObjectLimits.decoded())
    : (Array[GitObject] val | GitError)
  =>
    if ids.size() > batch_limit() then return InvalidRequest end
    let result = recover iso Array[GitObject](ids.size()) end
    var remaining = bytes
    for id in ids.values() do
      match \exhaustive\ read_object(objects, id)
      | let item: GitObject =>
        if item.body.size() > remaining then return InvalidData end
        remaining = remaining - item.body.size()
        result.push(item)
      | let err: GitError => return err
      end
    end
    consume result

  fun tag_limit(): USize => 32

  fun peel_object(
    objects: (_Objects | _IndexedStore),
    id: ObjectId,
    cache: (Map[String, TagInfo] | None) = None)
    : (GitObject | GitError)
  =>
    var current = id
    var expected: (ObjectKind | None) = None
    for depth in Range[USize].through(0, tag_limit()) do
      // Cache individual annotations so shared chains still count
      // every link and check each declared type.
      let allow_tag =
        (depth < tag_limit()) and ((expected is None) or (expected is TagKind))
      let info =
        match \exhaustive\ _peel_step(objects, current, cache, allow_tag)
        | let annotation: TagInfo => annotation
        | let item: GitObject =>
          if (expected isnt None) and (expected isnt item.kind) then
            return InvalidData
          end
          return item
        | let err: GitError => return err
        end
      current = info.target
      expected = info.target_kind
    end
    InvalidData

  fun _peel_step(
    objects: (_Objects | _IndexedStore),
    id: ObjectId,
    cache: (Map[String, TagInfo] | None),
    allow_tag: Bool)
    : (GitObject | TagInfo | GitError)
  =>
    match cache
    | let known: Map[String, TagInfo] =>
      try
        let hit = known(id.hex)?
        if not allow_tag then return InvalidData end
        return hit
      end
    end
    match \exhaustive\ read_object(objects, id)
    | let item: GitObject =>
      if item.kind isnt TagKind then return item end
      if not allow_tag then return InvalidData end
      let annotation =
        try TagInfo._parse(id, item.body)? else return InvalidData end
      match cache
      | let tags: Map[String, TagInfo] => tags(id.hex) = annotation
      end
      annotation
    | let err: GitError => err
    end

  fun _get(objects: (_Objects | _IndexedStore), key: String)
    : (_Object | GitError)
  =>
    match \exhaustive\ objects
    | let map: _Objects => try map(key)? else MissingObject end
    | let store: _IndexedStore => store.get(key)
    end

  fun target(id: ObjectId, objects: (_Objects | _IndexedStore), peel: Bool)
    : ((ObjectId, String) | GitError)
  =>
    match \exhaustive\ commit_target(id, objects, peel)
    | (let commit: ObjectId, let tree: String) =>
      match \exhaustive\ _get(objects, tree)
      | let root: _Object =>
        if root.kind != 2 then return InvalidData end
        (commit, root.id)
      | let err: GitError => err
      end
    | let err: GitError => err
    end

  fun reachable_target(objects: (_Objects | _IndexedStore), id: ObjectId)
    : (Array[ObjectId] val | GitError)
  =>
    match \exhaustive\ commit_target(id, objects, true)
    | (let tip: ObjectId, _) => _HistoryWalk(objects, objects).range(None, tip)
    | let err: GitError => err
    end

  fun includes_target(
    objects: (_Objects | _IndexedStore),
    id: ObjectId,
    ancestor: ObjectId)
    : (Bool | GitError)
  =>
    match \exhaustive\ commit_target(id, objects, true)
    | (let commit: ObjectId, _) => includes(objects, commit, ancestor)
    | let err: GitError => err
    end

  fun includes(
    objects: (_Objects | _IndexedStore),
    commit: ObjectId,
    ancestor: ObjectId)
    : (Bool | GitError)
  =>
    try
      let wanted = ancestor._raw()?
      let seen = Set[String]
      let todo = Array[String] .> push(commit._raw()?)
      var missing = false
      while todo.size() > 0 do
        let id = todo.pop()?
        if seen.contains(id) then continue end
        seen.set(id)
        let obj =
          match \exhaustive\ _get(objects, id)
          | let found: _Object => found
          | MissingObject =>
            missing = true
            continue
          | let err: GitError => return err
          end
        if obj.kind != 1 then return InvalidData end
        _Read.header(obj.body, "tree ")?
        if id == wanted then return true end
        var pos: USize = 46
        while obj.body.at("parent ", pos.isize()) do
          todo.push(_Read.header(obj.body, "parent ", pos)?)
          pos = pos + 48
        end
      end
      if missing then MissingObject else false end
    else
      InvalidData
    end

  fun diff(
    objects: (_Objects | _IndexedStore),
    base: ObjectId,
    tip: ObjectId)
    : (Array[TreeChange] | GitError)
  =>
    match \exhaustive\ commit_target(base, objects, true)
    | (_, let old: String) =>
      match \exhaustive\ commit_target(tip, objects, true)
      | (_, let fresh: String) => _TreeDiff(objects, objects)(old, fresh)
      | let err: GitError => err
      end
    | let err: GitError => err
    end

  fun history_pair(
    objects: (_Objects | _IndexedStore),
    left: ObjectId,
    right: ObjectId)
    : ((ObjectId, ObjectId) | GitError)
  =>
    match \exhaustive\ _Read.commit_target(left, objects, true)
    | (let a: ObjectId, _) =>
      match \exhaustive\ _Read.commit_target(right, objects, true)
      | (let b: ObjectId, _) => (a, b)
      | let err: GitError => err
      end
    | let err: GitError => err
    end

  fun commit_target(
    id: ObjectId,
    objects: (_Objects | _IndexedStore),
    peel: Bool)
    : ((ObjectId, String) | GitError)
  =>
    try
      var raw = id._raw()?
      for i in Range[USize].through(0, tag_limit()) do
        let obj =
          match \exhaustive\ _get(objects, raw)
          | let result: _Object => result
          | let err: GitError => return err
          end
        match obj.kind
        | 4 =>
          if not peel then return Unsupported end
          raw = header(obj.body, "object ")?
        | 1 =>
          let tree = header(obj.body, "tree ")?
          return (ObjectId._create(raw), tree)
        else return Unsupported
        end
      end
      InvalidData
    else
      InvalidData
    end

  fun trees(
    objects: (_Objects | _IndexedStore),
    selected: Map[String, _Object],
    root: _Object,
    limit: USize)
    : (None | GitError)
  =>
    try
      let pending = [root]
      var left = limit
      while pending.size() > 0 do
        let items = _Tree(pending.pop()?, left)?
        left = left - items.size()
        for e in items.values() do
          if e.mode == "160000" then continue end
          let id = e.id._raw()?
          let is_dir = e.mode == "40000"
          // Indexed reads add the object to selected during lookup.
          let seen = is_dir and selected.contains(id)
          match \exhaustive\ _get(objects, id)
          | let obj: _Object =>
            match objects
            | let store: _Objects => selected(id) = obj
            end
            if is_dir then
              if obj.kind != 2 then return InvalidData end
              if not seen then pending.push(obj) end
            elseif obj.kind != 3 then
              return InvalidData
            end
          | let err: GitError => return err
          end
        end
      end
      None
    else
      InvalidData
    end

  fun tree_root(objects: (_Objects | _IndexedStore), id: ObjectId)
    : (String | GitError)
  =>
    let raw = try id._raw()? else return InvalidData end
    match \exhaustive\ _get(objects, raw)
    | let obj: _Object => if obj.kind == 2 then raw else Unsupported end
    | let err: GitError => err
    end

  fun entries(
    objects: (_Objects | _IndexedStore),
    raw: String,
    remaining: USize)
    : (Array[Entry] val | GitError)
  =>
    match \exhaustive\ _get(objects, raw)
    | let obj: _Object =>
      try _Tree(obj, remaining.min(_Tree.limit()))? else InvalidData end
    | let err: GitError => err
    end

  fun list_directory(
    objects: (_Objects | _IndexedStore),
    root: String,
    path: String,
    budget: USize)
    : (Array[Entry] val | GitError)
  =>
    match \exhaustive\ _directory(objects, root, path, budget)
    | (let id: String, let remaining: USize) => entries(objects, id, remaining)
    | let err: GitError => err
    end

  fun directory(
    objects: (_Objects | _IndexedStore),
    root: String,
    path: String,
    budget: USize)
    : (String | GitError)
  =>
    match \exhaustive\ _directory(objects, root, path, budget)
    | (let id: String, _) => id
    | let err: GitError => err
    end

  fun _directory(
    objects: (_Objects | _IndexedStore),
    root: String,
    path: String,
    budget: USize)
    : ((String, USize) | GitError)
  =>
    if path == "" then return (root, budget) end
    match \exhaustive\ lookup(objects, root, path, budget)
    | (let e: Entry, let remaining: USize) =>
      if e.mode != "40000" then return InvalidRequest end
      try (e.id._raw()?, remaining) else InvalidData end
    | let err: GitError => err
    end

  fun lookup(
    objects: (_Objects | _IndexedStore),
    root: String,
    path: String,
    budget: USize)
    : ((Entry, USize) | GitError)
  =>
    var remaining = budget
    let parts = try _Path.parts(path)? else return InvalidRequest end
    var tree = root
    for (i, part) in parts.pairs() do
      match \exhaustive\ entries(objects, tree, remaining)
      | let list: Array[Entry] val =>
        remaining = remaining - list.size()
        var found = false
        for e in list.values() do
          if e.name == part then
            if (i + 1) == parts.size() then return (e, remaining) end
            if e.mode != "40000" then return InvalidRequest end
            tree = try e.id._raw()? else return InvalidData end
            found = true
            break
          end
        end
        if not found then return MissingPath end
      | let err: GitError => return err
      end
    end
    MissingPath

  fun lookup_entry(
    objects: (_Objects | _IndexedStore),
    root: String,
    path: String,
    budget: USize)
    : (Entry | GitError)
  =>
    match \exhaustive\ lookup(objects, root, path, budget)
    | (let item: Entry, _) => Entry._at_path(item, path)
    | let err: GitError => err
    end

  fun file(
    objects: (_Objects | _IndexedStore),
    root: String,
    path: String,
    budget: USize)
    : (String | GitError)
  =>
    match \exhaustive\ lookup(objects, root, path, budget)
    | (let e: Entry, _) => blob(objects, e)
    | let err: GitError => err
    end

  fun blob(objects: (_Objects | _IndexedStore), entry: Entry)
    : (String | GitError)
  =>
    if (entry.mode != "100644") and (entry.mode != "100755") then
      return InvalidRequest
    end
    let id = try entry.id._raw()? else return InvalidData end
    match \exhaustive\ _get(objects, id)
    | let obj: _Object => if obj.kind == 3 then obj.body else InvalidData end
    | let err: GitError => err
    end

class val Snapshot
  """
  A commit in memory. The tip names the selected object, which can be a
  tag. The commit names the result of peeling the tip. Paths are relative
  to the root tree and always use forward slashes.
  """
  let name: String
  let tip: ObjectId
  let commit: ObjectId
  let _root: String
  let _objects: _Objects

  new val _create(
    ref_name: String,
    original: ObjectId,
    target: ObjectId,
    root: String,
    objects: _Objects)
  =>
    name = ref_name
    tip = original
    commit = target
    _root = root
    _objects = objects

  fun pack_bytes(): (String | GitError) =>
    """
    Build a version 2 pack for this commit and its tree. Keep commit.hex
    separately to reopen the pack with ReadPack. Include empty trees
    and symlink blobs. Keep submodule links without following them.
    Omit tag objects, parent commits and unrelated objects. The original
    bodies still contain metadata such as parent and submodule IDs.
    Write one full record per distinct object ID. Record order is
    unspecified.

    A missing tree or blob gives MissingObject. A malformed tree, wrong
    object kind or exceeded limit gives InvalidData. Allow 100,000
    entries across distinct trees. Count each tree once. The WritePack
    limits also apply. Compression runs synchronously.
    """
    _SnapshotPack(this)

  fun index_bytes(): (String | GitError) =>
    """
    Build a version 2 SHA-1 staging index from this snapshot. Return the
    bytes without writing files. Use stage zero and omit empty directories.
    Preserve leaf modes and IDs. Set the other stat fields to zero.
    A missing tree gives MissingObject. Leaf objects can be absent.

    Allow 128 MiB and 100,000 entries across tree visits. Allow 16 MiB
    of paths including prefixes, 4,096 bytes and 64 components per path.
    Limit the resulting index to 16 MiB. Exceeding a limit or finding
    a zero leaf ID gives InvalidData.
    """
    recover val _WriteIndex()(_objects, _root) end

  fun leaves(): (Array[TreeLeaf] val | GitError) =>
    """
    List files, links and submodules in path byte order. Visit every
    directory but omit directories from the result. A missing tree gives
    MissingObject. Leaf objects can be absent. Preserve even zero leaf IDs.

    Allow 128 MiB of tree data and 100,000 entries across tree visits.
    Each visit counts, including repeated subtrees. Allow 16 MiB of paths
    including prefixes, 4,096 bytes and 64 components per path.
    Exceeding a limit gives InvalidData.
    """
    recover val _ListLeaves(_objects, _root) end

  fun entries(path: String = ""): (Array[Entry] val | GitError) =>
    """
    List a directory in Git order. Omit the path for the root.
    """
    match \exhaustive\ _directory(path)
    | let id: String => _Read.entries(_objects, id, _Tree.limit())
    | let err: GitError => err
    end

  fun _directory(path: String, budget: USize = USize.max_value())
    : (String | GitError)
  =>
    _Read.directory(_objects, _root, path, budget)

  fun lookup_entry(path: String): (Entry | GitError) =>
    """
    Return the basename, mode and ID at a nonempty literal path.
    Read the containing directories, up to 100,000 entries each.
    The last component can name a directory, file, link or submodule.
    The ID can be all zeros or name a missing object.
    The basename can retain the supplied path.

    An absent component gives MissingPath. A missing tree on the way
    gives MissingObject. An invalid path or a path through a file,
    link or submodule gives InvalidRequest.
    """
    _Read.lookup_entry(_objects, _root, path, USize.max_value())

  fun file(path: String): (String | GitError) =>
    """
    Read the exact bytes of a regular or executable file at this commit.
    Reject symlinks, submodules and directories.
    """
    _Read.file(_objects, _root, path, USize.max_value())

  fun blob(entry: Entry): (String | GitError) =>
    """
    Read a regular or executable file directly by ID. Use this when walking
    a listing from entries. The object store can include other commits.
    This lookup does not check the entry's location in this commit.
    """
    _Read.blob(_objects, entry)

  fun val additions(directory: String = ""): (Array[Addition] val | GitError) =>
    """
    List new leaf paths under a directory in Git tree order. Omit the
    directory for the entire tree. Use a literal repository-relative path
    with no trailing slash. Return InvalidRequest for an invalid path.
    Compare with the first parent or with an empty tree for a root commit.
    Return MissingObject for a missing first parent or required tree.

    A move to a new path counts as an addition. Changing an existing leaf
    does not. Include links and submodules without following them.
    A missing directory or a leaf at the selected path has no children.
    """
    recover val _Additions(_objects, commit, _root)(directory) end

  fun resolve_ancestor(suffix: String, id: (ObjectId | None) = None)
    : (ObjectId | None | GitError)
  =>
    """
    Follow a nonempty chain of ^N and ~N steps from the snapshot commit
    or a supplied commit ID. Use ^N for parent N in commit order, starting
    at 1. Use ~N for N first-parent steps. Omit N for 1. Zero leaves the
    commit unchanged. Accept decimal digits including leading zeros.

    Return None for a parent number beyond the parent list. A selected
    parent with no object gives MissingObject. Check each commit as in
    info, including the final commit. An explicit tag ID gives Unsupported.

    Allow 4,096 suffix bytes, numbers up to 100,000 and 1,000 parent
    steps in total. Invalid suffixes give InvalidRequest. More than
    500,000 parent IDs across visited commits gives InvalidData.
    """
    match \exhaustive\ _Ancestor.parse(suffix)
    | let steps: Array[USize] val =>
      let start =
        match id
        | let pin: ObjectId => pin
        else commit
        end
      _Ancestor(_objects, start, false, steps)
    | InvalidRequest => InvalidRequest
    end

  fun line_origins(path: String, limit: USize): (LineOrigins | GitError) =>
    """
    Trace the lines of one regular file in this commit. Supply a literal
    relative path. Return MissingPath for an absent path, InvalidRequest
    for an invalid path, nonregular file or limit outside 1 through 1,000,
    and MissingObject for a missing required object.

    Each page follows up to limit first-parent steps. It stops after
    one comparison of different blobs. Each insertion belongs to the
    child commit. Use the alignments and limits of DiffLines. Ignore
    changes to the executable bit. Do not follow renames. At a root,
    assign the remaining lines to the root. If the parent lacks a
    regular file at this path, assign them to the child. Stop once
    every line has an origin.

    Allow 500,000 parent IDs, 128 MiB of tree bodies and 1,000,000
    entries per page. Count every visit and all parents of each commit
    read. Excess gives InvalidData. Local snapshots can lack history.
    Use OpenRepository.line_origins for local reads.
    """
    let parts = try _OriginPath(path, limit)? else return InvalidRequest end
    _LineWalk(_objects).start(commit, false, parts, limit)

  fun resume_line_origins(cursor: OriginCursor, limit: USize)
    : (LineOrigins | GitError)
  =>
    """
    Continue against the same objects with a fresh page budget.
    Use the limits and errors of line_origins.
    """
    if not _FirstParent.valid(limit) then return InvalidRequest end
    cursor._resume(_LineWalk(_objects), limit)

  fun path_history(
    path: String,
    limit: USize,
    id: (ObjectId | None) = None)
    : (PathHistory | GitError)
  =>
    """
    Examine 1 to 1,000 commits in first-parent order from this commit
    or an explicit commit ID. Reject other limits or invalid paths with
    InvalidRequest. Compare the mode and ID at a literal repository path
    with the first parent. Count a path present at a root as an addition.
    A missing component or a file above the path means absence. Include
    directories, links and submodules. Do not follow renames or read blobs.

    Read one extra parent when available. Resume at its ID even if this
    page has no changes. Apply the checks from first_parent_log to the
    whole walk, including that parent. Allow 128 MiB of tree bodies and
    1,000,000 tree entries in total. Count repeated visits. Excess gives
    InvalidData. A missing commit or required tree gives MissingObject.
    """
    if not _FirstParent.valid(limit) then return InvalidRequest end
    let parts = try _Path.parts(path)? else return InvalidRequest end
    let start =
      match id
      | let oid: ObjectId => oid
      else commit
      end
    _PathHistory(_objects, start, false, parts, limit)

  fun first_parent_log(limit: USize, id: (ObjectId | None) = None)
    : (Array[CommitInfo] val | GitError)
  =>
    """
    Read up to limit commits starting at this snapshot's commit or the
    supplied commit ID. Follow only the first parent at each merge.
    Resume at the first parent of the last result. Stop at a root or
    the limit without reading further. An explicit tag ID gives Unsupported.

    Use a limit from 1 to 1,000. Other limits give InvalidRequest.
    Each page allows 500,000 parent IDs across all returned commits,
    including side parents. More gives InvalidData. The checks from info
    apply to each commit. A missing commit within the page gives
    MissingObject instead of a partial result.
    """
    match id
    | let start: ObjectId => _FirstParent(_objects, start, false, limit)
    else _FirstParent(_objects, commit, false, limit)
    end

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
    Share a Snapshot only with callers who can read the entire store.
    For narrower access, pass selected bytes or entries.
    See OpenRepository.matching_ids for input rules, order and limits.
    """
    let found = try _Matches(prefix)? else return InvalidRequest end
    found.scan(_objects)

  fun read_objects(ids: Array[ObjectId] box)
    : (Array[GitObject] val | GitError)
  =>
    """
    Read raw objects in request order. Keep repeated IDs. An empty
    request returns an empty array. Use the rules of read_object for
    each ID. A local snapshot can omit parents and other objects.
    Return the first error without partial results. More than 1,000
    IDs gives InvalidRequest. More than 128 MiB of bodies including
    repetitions gives InvalidData.
    """
    _Read.read_objects(_objects, ids)

  fun read_object(id: ObjectId): (GitObject | GitError) =>
    """
    Read the exact object by ID without peeling tags. A missing object
    gives MissingObject. Check that the caller can access this object.
    The store can contain objects unrelated to this commit. This call
    does not check reachability, file modes or paths.
    """
    _Read.read_object(_objects, id)

  fun peel_object(id: ObjectId): (GitObject | GitError) =>
    """
    Follow annotated tags in this store to a commit, tree or blob.
    Authorize the entire chain. The store can contain unrelated objects.
    See OpenRepository.peel_object for tag checks, limits and errors.
    """
    _Read.peel_object(_objects, id)

  fun tag_info(id: (ObjectId | None) = None): (TagInfo | None | GitError) =>
    """
    Inspect the direct tip or another object in this snapshot's store.
    Return None for an object other than an annotated tag, including
    the commit at a lightweight tag. A missing object gives MissingObject.
    See OpenRepository.tag_info for the expected headers.
    """
    match id
    | let selected: ObjectId => _TagInfo(_objects, selected)
    else _TagInfo(_objects, tip)
    end

  fun info(id: (ObjectId | None) = None): (CommitInfo | GitError) =>
    """
    Inspect this snapshot's commit or a specific commit in its store.
    Pass a parent ID from CommitInfo.parents to follow history. A missing
    commit returns MissingObject. Indexed and shallow snapshots can lack
    parents. An explicit ID must name a commit. Tags return Unsupported.
    This method checks more headers than opening a snapshot does. It
    returns InvalidData for missing author or committer lines, a missing
    blank line before the message or more than 100,000 parents.
    """
    match id
    | let target: ObjectId => _Info(_objects, target, false)
    else _Info(_objects, commit, false)
    end

  fun reachable_commits(): (Array[ObjectId] val | GitError) =>
    """
    List this commit and all its ancestors once each. Children precede
    their parents. The order between independent commits can vary.

    Follow all stored parent links. A missing parent gives MissingObject.
    Local snapshots can omit parents. Use OpenRepository.reachable_commits
    to read the history from disk.

    Check the tree ID and consecutive parent headers of each commit.
    Skip author fields, messages and tree contents. Invalid links, more
    than 100,000 commits or more than 500,000 links give InvalidData.
    """
    _HistoryWalk(_objects, _objects).range(None, commit)

  fun includes(ancestor: ObjectId): (Bool | GitError) =>
    """
    Check whether this commit equals or descends from ancestor. After a lost
    reply for an edit to an existing branch, check the proposed commit.
    For branch creation, compare the destination ID directly. Another
    writer can create the branch at a descendant of the proposed tip.
    For an annotated tag pass its peeled Snapshot.commit as the ancestor.
    Use ObjectId.from_hex for a commit ID saved by a previous run.
    False means a complete search found no match. An incomplete search
    without a match returns MissingObject.
    """
    _Read.includes(_objects, commit, ancestor)

  fun edit(changes: Array[Edit] box, author: Signature, message: String)
    : (Update | GitError)
  =>
    """
    Propose one commit on an explicit refs/heads/ branch. Use each path once.
    Supply a nonempty message without NUL bytes and include any final newline.
    Refuse edits through symlinks, submodules and files. Return NoChanges
    if the tree stays the same. The pack can omit blobs already present
    at edited paths in the parent. All puts count toward the edit limit.
    """
    if not _branch() then return InvalidRequest end
    _Commit(
      name, commit, _objects, _root, changes.values(), author, message
      where complete = false, old_id = commit)

  fun fast_forward(ref_name: String, observed: ObjectId): (Update | GitError) =>
    """
    Advance a branch from its observed direct ID to this snapshot's commit.
    Supply a full refs/heads/ name for an ordinary, nonsymbolic branch.
    Use a trusted repository that has this commit and its history.
    The push checks the destination only. Verify the source yourself.

    Return NoChanges if the observed ID already matches. This does not
    check the current branch. A complete search without a path to the
    observed commit gives Conflict. An incomplete search without a match
    gives MissingObject. On servers with report-status, Update.push
    returns StaleRef for a changed or absent destination in discovery.
    """
    if not _Names.branch_name(ref_name) then return InvalidRequest end
    if observed == commit then return NoChanges end
    match \exhaustive\ includes(observed)
    | true => _point_at_commit(ref_name, observed)
    | false => Conflict
    | let err: GitError => err
    end

  fun create_branch(ref_name: String): (Update | GitError) =>
    """
    Propose a new branch at this snapshot's commit. Supply a full
    refs/heads/ name. The server must have the commit. Use only a
    nonsymbolic destination in the same trusted repository. On servers
    with report-status, Update.push returns StaleRef if the receive
    advertisement lists the destination. A later creation can cause
    the receiver to reject the push.
    The proposal does not guard the source ref against later changes.
    """
    if not _Names.branch_name(ref_name) then return InvalidRequest end
    _point_at_commit(ref_name, None)

  fun edit_new_branch(
    ref_name: String,
    changes: Array[Edit] box,
    author: Signature,
    message: String)
    : (Update | GitError)
  =>
    """
    Propose a new branch with one commit on top of this snapshot.
    Use the destination and server requirements of create_branch.
    The server must have the parent and its tree. Use the edit rules
    of Snapshot.edit. An unchanged tree gives NoChanges and no branch.
    Use create_branch to keep the existing commit instead.
    """
    if not _Names.branch_name(ref_name) then return InvalidRequest end
    _Commit(
      ref_name, commit, _objects, _root, changes.values(), author, message
      where complete = false, old_id = None)

  fun replace_all_files(
    files: Array[Put] box,
    author: Signature,
    message: String)
    : (Update | GitError)
  =>
    """
    Propose a commit with the complete file set for an explicit branch.
    Use this for generated output. Files default to mode 100644. The commit
    drops all other paths, including links and submodules. An empty array
    clears the branch contents. Use distinct paths without file and
    directory conflicts. Supply a nonempty message without NUL bytes and
    include any final newline. Return NoChanges for an identical tree.
    The pack can omit blobs for files in the parent tree. All input files
    still count toward the edit limit.
    """
    if not _branch() then return InvalidRequest end
    _Commit(
      name, commit, _objects, _root, files.values(), author, message
      where complete = true, old_id = commit)

  fun _branch(): Bool => name.at("refs/heads/") and (tip == commit)

  fun tag_ref(): (TagRef | InvalidRequest) =>
    """
    Keep the tag name and direct ID from this snapshot. Return
    InvalidRequest for a branch, HEAD or a snapshot without a name.
    """
    if not _Names.tag_name(name) then return InvalidRequest end
    TagRef._create(name, tip)

  fun tag_commit(ref_name: String): (Update | GitError) =>
    """
    Propose a new lightweight tag on this commit. Supply a full refs/tags/
    name. The server must have the commit. On servers with report-status,
    Update.push returns StaleRef for an advertised tag.
    """
    if not _Names.tag_name(ref_name) then return InvalidRequest end
    _point_at_commit(ref_name, None)

  fun replace_tag_with_commit(observed: TagRef): (Update | GitError) =>
    """
    Replace an existing tag with a lightweight tag on this commit.
    This can discard an annotation or move a tag backwards. Use only
    ordinary, nonsymbolic tags. Observe the tag and push to the same
    trusted repository as the snapshot. It must have this commit.

    Return NoChanges when the observed direct ID already names this
    commit. This does not check the current state of the server. For a
    proposal, Update.push checks the observed ID again. A move away and
    back to the same ID passes that check.
    """
    if observed.id == commit then return NoChanges end
    _point_at_commit(observed.name, observed.id)

  fun _point_at_commit(ref_name: String, old: (ObjectId | None))
    : (Update | GitError)
  =>
    try
      Update._create(ref_name, old, commit, _WritePack(recover val [] end)?)
    else
      InvalidData
    end

  fun annotate(ref_name: String, tagger: Signature, message: String)
    : (Update | GitError)
  =>
    """
    Propose a new annotated tag on this commit. Supply a full refs/tags/
    name and a nonempty message without NUL bytes. Include any final newline.
    The server must have the commit. On servers with report-status,
    Update.push returns StaleRef for an advertised tag.
    """
    match \exhaustive\ _annotation(ref_name, tagger, message)
    | (let id: ObjectId, let pack: String) =>
      Update._create(ref_name, None, id, pack)
    | let err: GitError => err
    end

  fun _annotation(ref_name: String, tagger: Signature, message: String)
    : ((ObjectId, String) | GitError)
  =>
    if not _Names.tag_name(ref_name) or not _Commit.valid(message) then
      return InvalidRequest
    end
    let body =
      try
        WriteTag._body(
          commit, CommitKind, ref_name, tagger, message, _Commit.limit())?
      else
        return InvalidRequest
      end
    try
      let obj = _Object(4, body)?
      let pack = _WritePack(recover val [obj] end)?
      (ObjectId._create(obj.id), pack)
    else
      InvalidData
    end

  fun annotate_and_delete_tag(
    ref_name: String,
    tagger: Signature,
    message: String,
    trigger: TagRef)
    : (AtomicTags | GitError)
  =>
    """
    Propose an annotated tag on this commit and deletion of the trigger
    in one atomic push. Use the same inputs as annotate and the trigger
    observed before preparing the release. The commits can differ.
    Use a new name distinct from the trigger in the same trusted
    repository. Neither name may be a symbolic ref. The server must
    honor atomic pushes and retain the original trigger object until
    the push completes. See AtomicTags for the server requirements.
    """
    if ref_name == trigger.name then return InvalidRequest end
    match \exhaustive\ _annotation(ref_name, tagger, message)
    | (let id: ObjectId, let pack: String) =>
      AtomicTags._create(ref_name, id, pack, trigger)
    | let err: GitError => err
    end

  fun tar_bytes(): (String | GitError) =>
    """
    Return a deterministic, uncompressed USTAR archive of this tree.
    Include empty directories and raw file contents. Ignore attributes,
    including export-ignore and export-subst. Check the contents before
    publishing. Omit the root and commit metadata. Use zero timestamps
    and owner IDs, mode 0755 for directories and executable files, and
    0644 for other files.

    Return Unsupported for links, submodules, backslashes, paths deeper
    than 64 components or names that do not fit. A path can use 100 bytes
    plus an optional prefix of up to 155 bytes and a separating slash.
    Return MissingObject for a missing tree or blob. Return InvalidData
    for malformed trees, unexpected object types or excess data.
    Allow 100,000 entries, 16 MiB of paths, 128 MiB of trees and files
    and 256 MiB of output. Count each occurrence of a repeated object.
    Hold the entire archive in memory.
    """
    recover val _Export(_objects).tar_bytes(_root) end

  fun export_to(destination: FilePath): (None | GitError) =>
    """
    Export regular files into a new directory on case-sensitive Linux.
    Supply a new path under an existing private, trusted parent. No process
    may modify it during export. Reject links, submodules and
    names with backslashes before writing. Grant FileMkdir and FileStat,
    plus FileLookup for child paths. For files also grant FileCreate,
    FileRead, FileWrite and FileChmod.
    ExportFailed can leave a partial directory. Never reuse that directory.
    """
    ifdef linux then
      let plan = _Export(_objects)
      let result = plan.collect(_root)
      if result isnt None then return result end
      plan.write(destination)
    else
      Unsupported
    end

  fun export_directory(path: String, destination: FilePath)
    : (None | GitError)
  =>
    """
    Export the contents of one directory on case-sensitive Linux.
    Supply a nonempty repository-relative path without a trailing slash
    or backslashes. Use export_to for the whole tree. Return InvalidRequest
    for a bad path or a leaf and MissingPath for an absent directory.

    The destination, permissions and failure rules match export_to.
    To find the directory, the method reads up to 100,000 entries
    across all ancestor directories.
    Export limits apply from the selected directory. A link or submodule
    inside it prevents export. Export does not require objects used only
    by sibling paths.
    """
    ifdef linux then
      let plan = _Export(_objects)
      let result = plan.collect_directory(_root, path)
      if result isnt None then return result end
      plan.write(destination)
    else
      Unsupported
    end

  fun replay(
    original: Snapshot,
    changes: Array[Edit] box,
    author: Signature,
    message: String)
    : (Update | GitError)
  =>
    """
    Apply the same edits after a rejected push. Require the same branch,
    the same commit or a descendant, and unchanged modes and IDs at every
    edited path. Check any other inputs to the edits yourself. After an
    uncertain push, first check includes with the previous proposal's
    commit ID. As with edit, the pack can omit blobs already present
    at edited paths in the new parent.
    """
    if (name != original.name) or not _branch() or not original._branch() then
      return InvalidRequest
    end
    match \exhaustive\ includes(original.commit)
    | let err: GitError => return err
    | false => return Conflict
    | true => None
    end
    let reader: _TreeReader = _TreeReader
    try
      let batch: _Changes = _Changes
      for change in changes.values() do batch.add(change)? end
      let check = _CompareTrees(original._store(), _objects, reader)
      if not check.same(batch, original._tree_id(), _root)? then
        return Conflict
      end
      edit(changes, author, message)
    else
      reader.failure
    end

  fun _store(): _Objects => _objects
  fun _tree_id(): String => _root

primitive ReadPack
  """
  Open a snapshot or repository from a self-contained version 2 pack.
  """
  fun apply(pack: String, hex: String): (Snapshot | GitError) =>
    """
    Supply the bytes starting at PACK and a 40-digit lowercase object ID.
    ReadPack peels annotated tags. For a saved upload response use
    Fetch.finish for one ref or exact commit. Use FetchCommits.finish
    for several commit IDs or FetchAll.finish for HEAD, branches and tags.
    A snapshot from ReadPack has an empty name.
    It cannot edit files on an existing branch. With sufficient history
    it can fast-forward a branch. It can supply the parent for
    Snapshot.edit_new_branch if the server has that commit and its tree.
    """
    if hex.size() != 40 then return InvalidRequest end
    try
      let objects: _Objects = recover val _Pack.read(pack)? end
      _Read.pinned(hex, objects)
    else
      InvalidData
    end

  fun repository(pack: String): (Repository | InvalidData) =>
    """
    Decode a self-contained version 2 pack once for repeated queries.
    Accept empty packs and packs without commits. The repository has no
    refs. Use read_object for an exact ID or at_id to open a snapshot.
    Give access only to callers who can read every object in the pack.

    The input limit is 64 MiB. See [Limits](git-guide-limits.md) for other
    bounds. Return InvalidData for malformed, unsupported or oversized
    packs. Require all delta bases. A later query can still report a
    missing object or malformed body.
    """
    try
      let objects: _Objects = recover val _Pack.read(pack)? end
      Repository._create(recover val Map[String, ObjectId] end, objects)
    else
      InvalidData
    end
