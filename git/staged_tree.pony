class val StagedTree
  """
  The trees built from a staging index or a list of leaves. Share
  these objects only with callers who can read the names and IDs.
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
