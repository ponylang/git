use "collections"

class val Addition
  """
  A new leaf path in a commit. The path starts at the repository root.
  The entry gives the basename, mode and object ID in that commit.
  """
  let path: String
  let entry: Entry

  new val _create(p: String, e: Entry) =>
    path = p
    entry = e

class _ListingBudget
  var _bytes: USize
  var _entries: USize

  new create(max_bytes: USize, max_entries: USize) =>
    _bytes = max_bytes
    _entries = max_entries

  fun ref apply(obj: _Object): Array[Entry] val ? =>
    _bytes = _bytes -? obj.body.size()
    let items = _Tree(obj, _entries)?
    _entries = _entries - items.size()
    items

class _PathBudget
  var _paths: USize

  new create(paths: USize) => _paths = paths

  fun ref apply(prefix: String, name: String, depth: USize): String ? =>
    if depth >= _Path.max_depth() then error end
    let sep = if prefix == "" then "" else "/" end
    let size = prefix.size() + sep.size() + name.size()
    if size > _Path.max_bytes() then error end
    _paths = _paths -? size
    recover val
      String(size) .> append(prefix) .> append(sep) .> append(name)
    end

class _Additions
  let _commit: ObjectId
  let _root: String
  let _store: (_Objects | _IndexedStore)
  embed _before: _ListingBudget
  embed _after: _ListingBudget
  let _added: Array[Addition] = Array[Addition]
  embed _path: _PathBudget
  var _failure: GitError = InvalidData

  new create(
    store: (_Objects | _IndexedStore),
    commit: ObjectId,
    root: String,
    bytes: USize = 134_217_728,
    entries: USize = _Tree.limit(),
    paths: USize = 16_777_216)
  =>
    _commit = commit
    _root = root
    _store = store
    _before = _ListingBudget(bytes, entries)
    _after = _ListingBudget(bytes, entries)
    _path = _PathBudget(paths)

  fun ref apply(directory: String): (Array[Addition] | GitError) =>
    let parts: Array[String] val =
      if directory == "" then recover val Array[String] end
      else try _Path.parts(directory)? else return InvalidRequest end
      end
    try
      var old = _parent_tree()?
      var fresh = _root
      var prefix: String = ""
      for (i, part) in parts.pairs() do
        if fresh == old then return _added end
        fresh = _child(fresh, part, _after)?
        if fresh == "" then return _added end
        old = _child(old, part, _before)?
        if fresh == old then return _added end
        prefix = _path(prefix, part, i)?
      end
      if old != fresh then _walk(old, fresh, prefix, parts.size())? end
      _added
    else
      _failure
    end

  fun ref _parent_tree(): String ? =>
    let commit = _object(_commit._raw()?)?
    // A tree header occupies 46 bytes. Only the first parent is the base.
    if not commit.body.at("parent ", 46) then return "" end
    let id = ObjectId._create(_Read.header(commit.body, "parent ", 46)?)
    match \exhaustive\ _Read.target(id, _store where peel = false)
    | (_, let tree: String) => tree
    | Unsupported => error
    | let err: GitError =>
      _failure = err
      error
    end

  fun ref _object(id: String): _Object ? =>
    match \exhaustive\ _Read._get(_store, id)
    | let obj: _Object => obj
    | let err: GitError =>
      _failure = err
      error
    end

  fun ref _list(id: String, budget: _ListingBudget): Array[Entry] val ? =>
    budget(_object(id)?)?

  fun ref _child(id: String, name: String, budget: _ListingBudget): String ? =>
    if id != "" then
      for item in _list(id, budget)?.values() do
        if (item.name == name) and (item.mode == "40000") then
          return item.id._raw()?
        end
      end
    end
    ""

  fun ref _walk(old: String, fresh: String, prefix: String, depth: USize) ? =>
    // Git sorts directories with a trailing slash. A change of kind can
    // move a name past its siblings, so compare by name in the new order.
    let previous =
      if old != "" then
        let entries = _list(old, _before)?
        let index = Map[String, Entry](entries.size())
        for entry in entries.values() do index(entry.name) = entry end
        index
      end
    for item in _list(fresh, _after)?.values() do
      let prior =
        match previous
        | let index: Map[String, Entry] => try index(item.name)? end
        end
      if item.mode == "40000" then
        var base: String = ""
        match prior
        | let dir: Entry =>
          if dir.mode == "40000" then
            if dir.id == item.id then continue end
            base = dir.id._raw()?
          end
        end
        let path = _path(prefix, item.name, depth)?
        _walk(base, item.id._raw()?, path, depth + 1)?
      elseif (prior is None) or ((prior as Entry).mode == "40000") then
        let path = _path(prefix, item.name, depth)?
        _added.push(Addition._create(path, item))
      end
    end
