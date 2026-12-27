use "collections"

primitive WriteTree
  """
  Build a directory or a hierarchy of trees from object IDs.
  """

  fun apply(entries: Array[Entry] box): (GitObject | InvalidRequest) =>
    """
    Sort the entries in Git order and return the tree. Leave the input
    order unchanged. Accept an empty array. Return InvalidRequest for
    duplicate names, zero IDs, more than 100,000 entries or a tree body
    over 64 MiB. This call does not check the kinds of the named objects.
    """
    _write(entries, _Commit.limit())

  fun from_paths(leaves: Array[TreeLeaf] box): (StagedTree | InvalidRequest) =>
    """
    Build the root and all nested trees from a complete list of leaves.
    Supply paths in any order. The input order stays unchanged. Empty
    input gives an empty root. A leaf list omits empty subdirectories.

    Return InvalidRequest for duplicate paths, file and directory
    conflicts, zero IDs or excess input. Allow 100,000 leaves, 16 MiB
    of full leaf paths and 100,000 directories including the root.
    Count identical directories separately. The writer does not look
    up the objects named by the leaves.
    """
    _from_paths(leaves, _Tree.limit(), 16_777_216, _Tree.limit())

  fun _from_paths(
    leaves: Array[TreeLeaf] box,
    count: USize,
    bytes: USize,
    trees: USize)
    : (StagedTree | InvalidRequest)
  =>
    try
      let rows = _SortedLeaves(leaves, count, bytes)?
      let items = recover iso Array[IndexEntry](leaves.size()) end
      for row in rows.values() do
        let leaf = row.leaf
        let entry = leaf.entry
        items.push(IndexEntry._create(leaf.path, entry.mode, entry.id, 0, 0))
      end
      _StagedTree(consume items, trees).build() as StagedTree
    else
      InvalidRequest
    end

  fun _write(entries: Array[Entry] box, budget: USize)
    : (GitObject | InvalidRequest)
  =>
    if entries.size() > _Tree.limit() then return InvalidRequest end
    try
      let by_name = Map[String, Entry](entries.size())
      var remaining = budget
      for e in entries.values() do
        if e.id.hex == _Names.zero() then return InvalidRequest end
        remaining = remaining -? _Tree.entry_size(e.mode, e.name)?
        let count = by_name.size()
        by_name(e.name) = e
        if by_name.size() == count then return InvalidRequest end
      end
      GitObject.from_body(TreeKind, _Tree.encode(by_name, budget)?)?
    else
      InvalidRequest
    end
