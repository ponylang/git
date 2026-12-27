class val PathHistory
  """
  One page of first-parent history for a literal path. The newest change
  in traversal order comes first. An empty page can have a next commit.
  Resume at next_commit until it is None.
  """
  let changes: Array[ObjectId] val
  let next_commit: (ObjectId | None)

  new val _create(ids: Array[ObjectId] val, next: (ObjectId | None)) =>
    changes = ids
    next_commit = next

primitive _PathHistory
  fun apply(
    store: (_Objects | _IndexedStore),
    start: ObjectId,
    peel: Bool,
    parts: Array[String] val,
    limit: USize,
    bytes: USize = _HistoryLimits.bytes(),
    entries: USize = _HistoryLimits.entries())
    : (PathHistory | GitError)
  =>
    let page =
      match \exhaustive\ _FirstParent.page(store, start, peel, limit + 1)
      | let commits: Array[CommitInfo] val => commits
      | let err: GitError => return err
      end
    let budget = _ListingBudget(bytes, entries)
    let changes = recover iso Array[ObjectId] end
    var previous: (Entry | None) = None
    var child: (ObjectId | None) = None
    for (i, info) in page.pairs() do
      let entry =
        match \exhaustive\ _HistoryEntry(store, info.tree, parts, budget)
        | let err: GitError => return err
        | let item: (Entry | None) => item
        end
      match child
      | let id: ObjectId =>
        if not _same(previous, entry) then changes.push(id) end
      end
      if i == limit then
        return PathHistory._create(consume changes, info.id)
      end
      child = info.id
      previous = entry
    end
    // A root commit adds every path present in its tree.
    match child
    | let id: ObjectId => if previous isnt None then changes.push(id) end
    end
    PathHistory._create(consume changes, None)

  fun _same(a: (Entry | None), b: (Entry | None)): Bool =>
    match (a, b)
    | (None, None) => true
    | (let left: Entry, let right: Entry) =>
      (left.mode == right.mode) and (left.id == right.id)
    else false
    end

primitive _HistoryEntry
  fun apply(
    store: (_Objects | _IndexedStore),
    root: ObjectId,
    parts: Array[String] val,
    budget: _ListingBudget)
    : (Entry | None | GitError)
  =>
    var tree = root
    try
      for (i, part) in parts.pairs() do
        let obj =
          match \exhaustive\ _Read._get(store, tree._raw()?)
          | let item: _Object => item
          | let err: GitError => return err
          end
        var found = false
        for entry in budget(obj)?.values() do
          if entry.name == part then
            if (i + 1) == parts.size() then return entry end
            if entry.mode != "40000" then return None end
            tree = entry.id
            found = true
            break
          end
        end
        if not found then return None end
      end
      None
    else
      InvalidData
    end
