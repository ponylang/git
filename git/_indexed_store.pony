use "collections"
use "files"

class _IndexedStore
  let _local: _Local
  let _dir: FilePath
  let _items: Set[String]
  let _budget: _Budget
  embed _crc: _Crc32 = _Crc32
  embed _packs: Array[_IndexedPack] = Array[_IndexedPack]
  embed _loose: Map[String, Set[String]] = Map[String, Set[String]]
  // Keep delta bases out of the snapshot. Repacking must not make
  // history or unrelated blobs visible to a caller.
  let _selected: Map[String, _Object] = Map[String, _Object]

  new create(
    reader: _Local,
    dir: FilePath,
    items: Set[String],
    budget: _Budget = _Budget)
  =>
    _local = reader
    _dir = dir
    _items = items
    _budget = budget

  fun ref matching_ids(found: _Matches): (Array[ObjectId] val | GitError) =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _matching_ids(found)
      | let err: GitError => err
      end
    _close()
    result

  fun ref _matching_ids(found: _Matches): (Array[ObjectId] val | GitError) =>
    let suffix = found.prefix.trim(2)
    let fanout = found.prefix.trim(0, 2)
    try
      for pack in _packs.values() do pack.matching_ids(found)? end
      if _items.contains(fanout) then
        let names =
          try _local._list(_dir.join(fanout)?)?
          else return _local.failure()
          end
        for name in names.values() do
          if (name.size() == 38) and name.at(suffix) then
            let raw = try _Hex.decode(fanout + name)? else continue end
            found.add(raw)?
          end
        end
      end
      found.result()
    else
      InvalidData
    end

  fun ref _prepare(index_limit: USize): (None | GitError) =>
    if not _items.contains("pack") then return None end
    try
      let dir = _dir.join("pack")?
      let files = _local._list(dir)?
      let names = Array[String]
      for name in files.values() do
        if name.at("pack-") and _Suffix(name, ".pack") then
          if (name.size() != 50) or (names.size() >= _Index.packs()) then
            return InvalidData
          end
          names.push(name)
        end
      end
      var remaining = index_limit
      // Duplicates can have different encodings and decoding costs.
      for name in Sort[Array[String], String](names).values() do
        let idx: String = name.trim(0, 45) + ".idx"
        if not files.contains(idx) then return InvalidData end
        let data = _local._read(dir.join(idx)?, remaining)?
        remaining = remaining - data.size()
        (let file, let size) = _local._open(dir.join(name)?)?
        match \exhaustive\ _open(file, size, name.trim(5, 45), data)
        | let pack: _IndexedPack => _packs.push(pack)
        | let err: GitError =>
          file.dispose()
          return err
        end
      end
      None
    else
      _local.failure()
    end

  fun _open(file: File, size: USize, hex: String, data: String)
    : (_IndexedPack | GitError)
  =>
    match \exhaustive\ _Index.check_size(size)
    | None => None
    | let err: (InvalidData | Unsupported) => return err
    end
    try
      let header = _PackRange(file, 0, 12)?
      let trailer = _PackRange(file, size - 20, 20)?
      match \exhaustive\ _Index(data, header, trailer, size, hex)
      | let index: _PackIndex => _IndexedPack(file, index)
      | let err: GitError => err
      end
    else
      ReadFailed
    end

  fun ref get(id: String): (_Object | GitError) =>
    try return _selected(id)? end
    for pack in _packs.values() do
      match \exhaustive\ pack.find(id, _budget, _crc)
      | None => None
      | let obj: _Object =>
        _selected(obj.id) = obj
        return obj
      | let err: GitError => return err
      end
    end
    let hex = _Hex(id)
    let prefix = hex.trim(0, 2)
    if not _items.contains(prefix) then return MissingObject end
    try
      let dir = _dir.join(prefix)?
      if not _loose.contains(prefix) then
        _loose(prefix) = _local._list(dir)?
      end
      let suffix = hex.trim(2)
      if not _loose(prefix)?.contains(suffix) then return MissingObject end
      let data = _local._read(dir.join(suffix)?, _budget.encoded)?
      let obj = _Loose(data, _budget)?
      if obj.id != id then return InvalidData end
      _selected(obj.id) = obj
      obj
    else
      _local.failure()
    end

  fun ref load(
    id: ObjectId,
    limit: USize = _Tree.limit(),
    index_limit: USize = _Index.limit())
    : ((ObjectId, String, Map[String, _Object]) | GitError)
  =>
    try
      match \exhaustive\ _resolve(id, index_limit)
      | (let commit: ObjectId, let root: String) =>
        let complete = _Read.trees(this, _selected, _selected(root)?, limit)
        match \exhaustive\ complete
        | None => (commit, root, _selected)
        | let err: GitError => err
        end
      | let err: GitError => err
      end
    else
      InvalidData
    then
      _close()
    end

  fun ref resolve_ancestor(id: ObjectId, steps: Array[USize] val)
    : (ObjectId | None | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _Ancestor(this, id, true, steps)
      | let err: GitError => err
      end
    _close()
    result

  fun ref line_origins(
    id: ObjectId,
    peel: Bool,
    parts: Array[String] val,
    limit: USize)
    : (LineOrigins | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _LineWalk(this).start(id, peel, parts, limit)
      | let err: GitError => err
      end
    _close()
    result

  fun ref resume_line_origins(cursor: OriginCursor, limit: USize)
    : (LineOrigins | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => cursor._resume(_LineWalk(this), limit)
      | let err: GitError => err
      end
    _close()
    result

  fun ref path_history(
    id: ObjectId,
    peel: Bool,
    parts: Array[String] val,
    limit: USize)
    : (PathHistory | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _PathHistory(this, id, peel, parts, limit)
      | let err: GitError => err
      end
    _close()
    result

  fun ref nearest_first_parent_tags(
    refs: Map[String, ObjectId] val,
    start: ObjectId,
    peel: Bool,
    tag_prefix: String box = "")
    : (TaggedCommit | None | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _NearTags(this, refs, start, peel where tag_prefix = tag_prefix)
      | let err: GitError => err
      end
    _close()
    result

  fun ref first_parent_log(id: ObjectId, peel: Bool, limit: USize)
    : (Array[CommitInfo] val | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _FirstParent(this, id, peel, limit)
      | let err: GitError => err
      end
    _close()
    result

  fun ref read_objects(ids: Array[ObjectId] box)
    : (Array[GitObject] val | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _Read.read_objects(this, ids)
      | let err: GitError => err
      end
    _close()
    result

  fun ref read_object(id: ObjectId): (GitObject | GitError) =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _Read.read_object(this, id)
      | let err: GitError => err
      end
    _close()
    result

  fun ref peel_object(id: ObjectId): (GitObject | GitError) =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _Read.peel_object(this, id)
      | let err: GitError => err
      end
    _close()
    result

  fun ref tag_info(id: ObjectId): (TagInfo | None | GitError) =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _TagInfo(this, id)
      | let err: GitError => err
      end
    _close()
    result

  fun ref info(id: ObjectId): (CommitInfo | GitError) =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _Info(this, id, true)
      | let err: GitError => err
      end
    _close()
    result

  fun ref read_entries(id: ObjectId, path: String)
    : (Array[Entry] val | GitError)
  =>
    let result =
      match \exhaustive\ _resolve(id, _Index.limit())
      | (_, let root: String) =>
        _Read.list_directory(this, root, path, _Tree.limit())
      | let err: GitError => err
      end
    _close()
    result

  fun ref read_file(id: ObjectId, path: String): (String | GitError) =>
    let result =
      match \exhaustive\ _resolve(id, _Index.limit())
      | (_, let root: String) => _Read.file(this, root, path, _Tree.limit())
      | let err: GitError => err
      end
    _close()
    result

  fun ref read_entry(id: ObjectId, path: String): (Entry | GitError) =>
    let result =
      match \exhaustive\ _resolve(id, _Index.limit())
      | (_, let root: String) =>
        _Read.lookup_entry(this, root, path, _Tree.limit())
      | let err: GitError => err
      end
    _close()
    result

  fun ref export_directory(id: ObjectId, path: String, destination: FilePath)
    : (None | GitError)
  =>
    let plan = _Export(this)
    let result =
      match \exhaustive\ _resolve(id, _Index.limit())
      | (_, let root: String) => plan.collect_directory(root, path)
      | let err: GitError => err
      end
    _close()
    if result isnt None then return result end
    plan.write(destination)

  fun ref commit_range(base: ObjectId, tip: ObjectId)
    : (Array[ObjectId] val | GitError)
  =>
    let result =
      match \exhaustive\ _history_pair(base, tip)
      | (let a: ObjectId, let b: ObjectId) =>
        _HistoryWalk(this, this).range(a, b)
      | let err: GitError => err
      end
    _close()
    result

  fun ref compare_history(left: ObjectId, right: ObjectId)
    : (HistoryComparison | GitError)
  =>
    let result =
      match \exhaustive\ _history_pair(left, right)
      | (let a: ObjectId, let b: ObjectId) => _HistoryWalk(this, this)(a, b)
      | let err: GitError => err
      end
    _close()
    result

  fun ref _history_pair(left: ObjectId, right: ObjectId)
    : ((ObjectId, ObjectId) | GitError)
  =>
    match _prepare(_Index.limit())
    | let err: GitError => return err
    end
    _Read.history_pair(this, left, right)

  fun ref reachable_commits(id: ObjectId): (Array[ObjectId] val | GitError) =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _Read.reachable_target(this, id)
      | let err: GitError => err
      end
    _close()
    result

  fun ref includes(id: ObjectId, ancestor: ObjectId): (Bool | GitError) =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _Read.includes_target(this, id, ancestor)
      | let err: GitError => err
      end
    _close()
    result

  fun ref index_bytes(id: ObjectId): (String ref | GitError) =>
    let result =
      match \exhaustive\ _resolve(id, _Index.limit())
      | (_, let root: String) => _WriteIndex()(this, root)
      | let err: GitError => err
      end
    _close()
    result

  fun ref leaves(id: ObjectId): (Array[TreeLeaf] | GitError) =>
    let result =
      match \exhaustive\ _resolve(id, _Index.limit())
      | (_, let root: String) => _ListLeaves(this, root)
      | let err: GitError => err
      end
    _close()
    result

  fun ref diff_staged(base: ObjectId, items: Array[IndexEntry] val)
    : (Array[TreeChange] | GitError)
  =>
    let result =
      match \exhaustive\ _resolve(base, _Index.limit())
      | (_, let root: String) => _StagedDiff(items)((this, root))
      | let err: GitError => err
      end
    _close()
    result

  fun ref _tree_root(root: ObjectId): (String | GitError) =>
    match \exhaustive\ _prepare(_Index.limit())
    | None => _Read.tree_root(this, root)
    | let err: GitError => err
    end

  fun ref tree_leaves(root: ObjectId): (Array[TreeLeaf] | GitError) =>
    let result =
      match \exhaustive\ _tree_root(root)
      | let raw: String => _ListLeaves(this, raw)
      | let err: GitError => err
      end
    _close()
    result

  fun ref tree_entries(root: ObjectId, path: String)
    : (Array[Entry] val | GitError)
  =>
    let result =
      match \exhaustive\ _tree_root(root)
      | let raw: String => _Read.list_directory(this, raw, path, _Tree.limit())
      | let err: GitError => err
      end
    _close()
    result

  fun ref lookup_tree_entry(root: ObjectId, path: String): (Entry | GitError) =>
    let result =
      match \exhaustive\ _tree_root(root)
      | let raw: String => _Read.lookup_entry(this, raw, path, _Tree.limit())
      | let err: GitError => err
      end
    _close()
    result

  fun ref tree_file(root: ObjectId, path: String): (String | GitError) =>
    let result =
      match \exhaustive\ _tree_root(root)
      | let raw: String => _Read.file(this, raw, path, _Tree.limit())
      | let err: GitError => err
      end
    _close()
    result

  fun ref diff_trees(base: (ObjectId | None), tip: (ObjectId | None))
    : (Array[TreeChange] | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _TreeDiff(this, this).roots(base, tip)
      | let err: GitError => err
      end
    _close()
    result

  fun ref detect_renames(search: _RenameSearch)
    : (Array[RenameChange] val | GitError)
  =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => search.detect(this)
      | let err: GitError => err
      end
    _close()
    result

  fun ref diff(base: ObjectId, tip: ObjectId): (Array[TreeChange] | GitError) =>
    let result =
      match \exhaustive\ _prepare(_Index.limit())
      | None => _Read.diff(this, base, tip)
      | let err: GitError => err
      end
    _close()
    result

  fun ref additions(id: ObjectId, directory: String)
    : (Array[Addition] | GitError)
  =>
    let result =
      match \exhaustive\ _resolve(id, _Index.limit())
      | (let commit: ObjectId, let root: String) =>
        _Additions(this, commit, root)(directory)
      | let err: GitError => err
      end
    _close()
    result

  fun ref _close() =>
    for pack in _packs.values() do pack.dispose() end

  fun ref _resolve(id: ObjectId, index_limit: USize)
    : ((ObjectId, String) | GitError)
  =>
    match \exhaustive\ _prepare(index_limit)
    | let err: GitError => err
    | None => _Read.target(id, this, true)
    end
