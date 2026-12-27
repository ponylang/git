class val TreeLeaf
  """
  A file, link or submodule in a commit. The path starts at the
  repository root. The entry gives the basename, mode and object ID.
  Both path and basename contain raw bytes.
  """
  let path: String
  let entry: Entry

  new val _create(p: String, item: Entry) =>
    path = p
    entry = Entry._at_path(item, p)

class _ListLeaves
  let _items: Array[TreeLeaf] = Array[TreeLeaf]

  fun ref apply(store: (_Objects | _IndexedStore), root: String)
    : (Array[TreeLeaf] | GitError)
  =>
    let walk = _TreeLeaves
    try
      walk(store, root, this)?
      _items
    else
      walk.failure
    end

  fun ref _leaf(path: String, item: Entry) =>
    _items.push(TreeLeaf._create(path, item))
