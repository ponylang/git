class _StagedDiff
  let _index: Array[IndexEntry] val
  embed _trees: _ListingBudget
  embed _path: _PathBudget
  let _changes: Array[TreeChange] = Array[TreeChange]
  var _next: USize = 0
  var _failure: GitError = InvalidData

  new create(
    index: Array[IndexEntry] val,
    bytes: USize = 134_217_728,
    entries: USize = _Tree.limit(),
    paths: USize = 16_777_216)
  =>
    _index = index
    _trees = _ListingBudget(bytes, entries)
    _path = _PathBudget(paths)

  fun ref apply(base: (((_Objects | _IndexedStore), String) | None))
    : (Array[TreeChange] | GitError)
  =>
    try
      _skip_intent()?
      match base
      | (let store: (_Objects | _IndexedStore), let root: String) =>
        _walk(store, root, "", 0)?
      end
      while _next < _index.size() do _add(_index(_next)?)? end
      _changes
    else
      _failure
    end

  fun ref _skip_intent() ? =>
    while _next < _index.size() do
      if not _index(_next)?.intent_to_add then break end
      _next = _next + 1
    end

  fun ref _add(item: IndexEntry) ? =>
    _changes.push(TreeChange._create(item.path, None, item))
    _next = _next + 1
    _skip_intent()?

  fun ref _walk(
    store: (_Objects | _IndexedStore),
    root: String,
    prefix: String,
    depth: USize)
    ?
  =>
    match \exhaustive\ _Read._get(store, root)
    | let obj: _Object =>
      for item in _trees(obj)?.values() do
        let path = _path(prefix, item.name, depth)?
        if item.mode == "40000" then
          _walk(store, item.id._raw()?, path, depth + 1)?
        else
          _leaf(path, item)?
        end
      end
    | let err: GitError =>
      _failure = err
      error
    end

  fun ref _leaf(path: String, old: Entry) ? =>
    // Git sorts directories with a trailing slash. A depth-first walk
    // therefore visits leaves in the same byte order as the flat index.
    while _next < _index.size() do
      let item = _index(_next)?
      if item.path < path then
        _add(item)?
      elseif item.path == path then
        if (item.mode != old.mode) or (item.id != old.id) then
          _changes.push(TreeChange._create(item.path, old, item))
        end
        _next = _next + 1
        _skip_intent()?
        return
      else
        break
      end
    end
    _changes.push(TreeChange._create(path, old, None))
