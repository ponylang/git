class val TreeLeaf
  """
  A file, link or submodule in a tree. The path starts at the
  repository root. The entry gives the basename, mode and object ID.
  Both path and basename contain raw bytes.
  """
  let path: String
  let entry: Entry

  new val create(path': String, id: ObjectId, mode: String) ? =>
    """
    Supply a relative path, a nonzero ID and a file, link or submodule
    mode from Entry. Use up to 64 valid name components separated by
    slashes and at most 4,096 bytes in total. This constructor does
    not check the object store.
    """
    _Path.validate(path')?
    if mode == "40000" then error end
    entry = Entry(_Path.basename(path'), id, mode)?
    path = path'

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
