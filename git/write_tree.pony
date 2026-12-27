use "collections"

primitive WriteTree
  """
  Create one Git tree object without looking up its children.
  """

  fun apply(entries: Array[Entry] box): (GitObject | InvalidRequest) =>
    """
    Sort the entries in Git order and return the tree. Leave the input
    order unchanged. Accept an empty array. Return InvalidRequest for
    duplicate names, zero IDs, more than 100,000 entries or a tree body
    over 64 MiB. This call does not check the kinds of the named objects.
    """
    _write(entries, _Commit.limit())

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
