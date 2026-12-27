primitive WriteIndex
  """
  Build a version 2 or version 4 SHA-1 staging index in memory.
  """

  fun from_paths(leaves: Array[TreeLeaf] box): (String | InvalidRequest) =>
    """
    Build a version 2 index. Supply a complete list of leaves in any
    order. The input order stays unchanged. An empty list gives an
    empty index. The writer does not check the object store or read
    the working tree.

    Each entry has stage zero, no extended flags and zero stat fields
    except for the mode. The index has no extensions. Return
    InvalidRequest for duplicate paths, file and directory conflicts,
    zero IDs, more than 100,000 leaves or more than 16 MiB of output.
    The directory limit for WriteTree.from_paths does not apply.
    """
    _from_paths(leaves, false)

  fun from_paths_v4(leaves: Array[TreeLeaf] box): (String | InvalidRequest) =>
    """
    Build a version 4 index. Each path shares its common prefix with
    the previous path in byte order. Apply the same rules as from_paths.
    Allow up to 16 MiB of full paths and 16 MiB of encoded output.
    """
    _from_paths(leaves, true)

  fun _from_paths(leaves: Array[TreeLeaf] box, v4: Bool)
    : (String | InvalidRequest)
  =>
    try
      let rows = _SortedLeaves(leaves, _Tree.limit(), _StagingIndex.limit())?
      recover val _WriteIndex(where v4 = v4).from_rows(rows)? end
    else
      InvalidRequest
    end
