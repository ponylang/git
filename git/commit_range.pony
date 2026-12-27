primitive CommitRange
  """
  List the commits reachable from tip that are not reachable from base.
  This is the two-dot range base..tip.
  """
  fun apply(base: Snapshot, tip: Snapshot): (Array[ObjectId] val | GitError) =>
    """
    Return each ID once. Children precede their parents. The order
    between independent commits is unspecified. Unrelated histories
    give all commits reachable from tip.

    Equal IDs give an empty array without following parents. Otherwise
    supply the full base history. The tip walk stops at any ID in that
    history. Only the base store needs the shared commits. A missing
    required commit gives MissingObject. Use the same commit checks and
    per-side limits as MergeBases.
    """
    _HistoryWalk(base._store(), tip._store()).range(base.commit, tip.commit)
