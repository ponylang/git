primitive WriteIndex
  """
  Build a version 2 SHA-1 staging index in memory.
  """

  fun from_paths(leaves: Array[TreeLeaf] box): (String | InvalidRequest) =>
    """
    Supply a complete list of leaves in any order. The input order
    stays unchanged. An empty list gives an empty index. The writer
    does not check the object store or read the working tree.

    Each entry has stage zero, no extended flags and zero stat fields
    except for the mode. The index has no extensions. Return
    InvalidRequest for duplicate paths, file and directory conflicts,
    zero IDs, more than 100,000 leaves or more than 16 MiB of output.
    The directory limit for WriteTree.from_paths does not apply.
    """
    try
      let rows = _SortedLeaves(leaves, _Tree.limit(), _StagingIndex.limit())?
      recover val _WriteIndex().from_rows(rows)? end
    else
      InvalidRequest
    end
