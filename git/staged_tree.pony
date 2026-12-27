class val StagedTree
  """
  The directory trees built from one staging index. Share these
  objects only with callers who can read the staged names and IDs.
  """
  let root: GitObject
    """
    The root tree. Use root.id to build a commit with CommitTree.
    """
  let objects: Array[GitObject] val
    """
    One object per distinct tree ID in unspecified order. This array
    includes root. It excludes file contents and submodule commits.
    Pass it to WritePack or OpenRepository.from_objects.
    """

  new val _create(top: GitObject, trees: Array[GitObject] val) =>
    root = top
    objects = trees
