class val HistoryComparison
  """
  Compare the commits reachable from a local commit and an upstream
  commit, including the two commits themselves. Each commit reachable
  from only one side counts once. Shared commits contribute to neither
  count.

  The ahead count includes only commits reachable from the local side
  alone. The behind count includes only commits reachable from upstream
  alone. The bases array contains every best common ancestor once in
  unspecified order. Unrelated histories have no bases.
  """
  let ahead: USize
  let behind: USize
  let bases: Array[ObjectId] val

  new val _create(a: USize, b: USize, best: Array[ObjectId] val) =>
    ahead = a
    behind = b
    bases = best

primitive CompareHistory
  """
  Find ahead and behind counts and merge bases in one call.
  """
  fun apply(local: Snapshot, upstream: Snapshot)
    : (HistoryComparison | GitError)
  =>
    """
    Count commits from the perspective of local. Use the same history
    requirements and limits as MergeBases. Equal commit IDs give two
    zero counts and one base without following parents.
    """
    _HistoryWalk(local._store(), upstream._store())(
      local.commit, upstream.commit)
