primitive ReadIndex
  """
  Decode the bytes of a SHA-1 staging index without opening a repository.
  """

  fun apply(data: String)
    : (Array[IndexEntry] val | InvalidData | Unsupported)
  =>
    """
    Supply a complete version 2, 3 or 4 index with a checksum.
    Return entries in path and stage order. Preserve modes, conflict
    stages and flags. Ignore the other stat fields and optional
    extensions. This call does not check the object store or validate
    a staged tree.

    Allow 16 MiB each for input and expanded paths, 100,000 entries,
    4,096 bytes per path and 64 components per path. Excess input and
    inputs shorter than 32 bytes give InvalidData. After the signature
    check, an all-zero checksum gives Unsupported. Unsupported versions,
    required extensions, empty paths and sparse directory entries also
    give Unsupported. Other malformed records give InvalidData.
    """
    _StagingIndex(data)
