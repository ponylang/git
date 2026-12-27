class val TreeChange
  """
  A changed leaf path relative to the compared roots. An addition has
  no before entry. A deletion has no after entry. A change between two leaves
  has both entries, even when only the mode changes.
  """
  let path: String
  let before: (Entry | None)
  let after: (Entry | None)

  new val _create(
    p: String,
    old: (Entry | None),
    fresh: (Entry | IndexEntry | None))
  =>
    path = p
    before =
      match old
      | let entry: Entry => Entry._at_path(entry, p)
      end
    after =
      match fresh
      | let entry: IndexEntry => Entry._staged(entry)
      | let entry: Entry => Entry._at_path(entry, p)
      end

primitive DiffTrees
  """
  Compare snapshots from the same or different stores.
  """
  fun apply(base: Snapshot, tip: Snapshot)
    : (Array[TreeChange] val | GitError)
  =>
    """
    Return changes in path byte order without rename detection.
    Treat links and submodules as leaves. Skip equal trees and file
    contents. A missing required tree gives MissingObject.

    Allow 100,000 entries and 128 MiB of tree data per side. Allow
    16 MiB of paths across both sides, including directory prefixes.
    Limit each constructed path to 64 components and 4096 bytes.
    Exceeding a limit returns InvalidData.
    """
    recover val
      _TreeDiff(base._store(), tip._store())(base._tree_id(), tip._tree_id())
    end

class _DiffCursor
  let _entries: Array[Entry] val
  var _next: USize = 0
  var key: String = ""

  new create(entries: Array[Entry] val) ? =>
    _entries = entries
    if entries.size() > 0 then
      key = entries(0)?._key()
    end

  fun ref take(): Entry ? =>
    let item = _entries(_next)?
    _next = _next + 1
    // A directory key includes a slash. Build it once even if the
    // opposite cursor has many entries before this one.
    key = if _next < _entries.size() then _entries(_next)?._key() else "" end
    item

class _TreeDiff
  let _base: (_Objects | _IndexedStore)
  let _tip: (_Objects | _IndexedStore)
  embed _before: _ListingBudget
  embed _after: _ListingBudget
  let _changes: Array[TreeChange] = Array[TreeChange]
  embed _path: _PathBudget
  var _failure: GitError = InvalidData

  new create(
    base: (_Objects | _IndexedStore),
    tip: (_Objects | _IndexedStore),
    bytes: USize = 134_217_728,
    entries: USize = _Tree.limit(),
    paths: USize = 16_777_216)
  =>
    _base = base
    _tip = tip
    _before = _ListingBudget(bytes, entries)
    _after = _ListingBudget(bytes, entries)
    _path = _PathBudget(paths)

  fun ref apply(old: String, fresh: String): (Array[TreeChange] | GitError) =>
    try
      if old != fresh then _walk(old, fresh, "", 0)? end
      _changes
    else
      _failure
    end

  fun ref roots(base: (ObjectId | None), tip: (ObjectId | None))
    : (Array[TreeChange] | GitError)
  =>
    try
      let old = _raw(base)?
      let left = _list(_base, old, _before where root = true)?
      let fresh = _raw(tip)?
      if old != fresh then
        let right = _list(_tip, fresh, _after where root = true)?
        _merge(left, right, "", 0)?
      end
      _changes
    else
      _failure
    end

  fun _raw(id: (ObjectId | None)): String ? =>
    match id
    | let value: ObjectId => value._raw()?
    else ""
    end

  fun ref _list(
    store: (_Objects | _IndexedStore),
    id: String,
    budget: _ListingBudget,
    root: Bool = false)
    : Array[Entry] val ?
  =>
    if id == "" then return recover val Array[Entry] end end
    match \exhaustive\ _Read._get(store, id)
    | let obj: _Object =>
      if root and (obj.kind != 2) then
        _failure = Unsupported
        error
      end
      budget(obj)?
    | let err: GitError =>
      _failure = err
      error
    end

  fun ref _walk(old: String, fresh: String, prefix: String, depth: USize) ? =>
    let left = _list(_base, old, _before)?
    let right = _list(_tip, fresh, _after)?
    _merge(left, right, prefix, depth)?

  fun ref _merge(
    old: Array[Entry] val,
    fresh: Array[Entry] val,
    prefix: String,
    depth: USize)
    ?
  =>
    let left = _DiffCursor(old)?
    let right = _DiffCursor(fresh)?
    while (left.key != "") or (right.key != "") do
      if (right.key == "") or ((left.key != "") and (left.key < right.key)) then
        _change(prefix, depth, left.take()?, None)?
      elseif (left.key == "") or (right.key < left.key) then
        _change(prefix, depth, None, right.take()?)?
      else
        let a = left.take()?
        let b = right.take()?
        if (a.mode != b.mode) or (a.id != b.id) then
          _change(prefix, depth, a, b)?
        end
      end
    end

  fun ref _change(
    prefix: String,
    depth: USize,
    old: (Entry | None),
    fresh: (Entry | None))
    ?
  =>
    let item =
      match old
      | let entry: Entry => entry
      else fresh as Entry
      end
    let path = _path(prefix, item.name, depth)?
    if item.mode == "40000" then
      _walk(_dir(old)?, _dir(fresh)?, path, depth + 1)?
    else
      _changes.push(TreeChange._create(path, old, fresh))
    end

  fun _dir(item: (Entry | None)): String ? =>
    match item
    | let entry: Entry => entry.id._raw()?
    else ""
    end
