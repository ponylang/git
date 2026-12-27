class _TreeLeaves
  embed _trees: _ListingBudget
  embed _path: _PathBudget
  var failure: GitError = InvalidData

  new create(
    bytes: USize = 134_217_728,
    entries: USize = _Tree.limit(),
    paths: USize = 16_777_216)
  =>
    _trees = _ListingBudget(bytes, entries)
    _path = _PathBudget(paths)

  fun ref apply(
    store: (_Objects | _IndexedStore),
    root: String,
    visitor: (_StagedDiff | _WriteIndex | _ListLeaves),
    prefix: String = "",
    depth: USize = 0)
    ?
  =>
    match \exhaustive\ _Read._get(store, root)
    | let obj: _Object =>
      for item in _trees(obj)?.values() do
        let path = _path(prefix, item.name, depth)?
        if item.mode == "40000" then
          apply(store, item.id._raw()?, visitor, path, depth + 1)?
        else
          visitor._leaf(path, item)?
        end
      end
    | let err: GitError =>
      failure = err
      error
    end
